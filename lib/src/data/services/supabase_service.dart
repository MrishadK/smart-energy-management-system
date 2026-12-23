import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/energy_integrator.dart';
import '../../domain/services/kseb_tariff_engine.dart';
import '../providers/battery_config_provider.dart';
import '../providers/ota_session_provider.dart';
import 'auth_service.dart';
import 'mqtt_service.dart';

/// Single permanently configured home gateway. Authentication remains required.
const homeGatewayId = 'ESP32_MAIN_GATEWAY';
final activeDeviceIdProvider = FutureProvider<String?>((ref) async {
  return ref.watch(currentUserProvider) == null ? null : homeGatewayId;
});

enum DataRefreshRate {
  live(1, 'Live Stream (MQTT + Realtime)'),
  standard(5, 'Standard (5s)'),
  eco(30, 'Eco Mode (30s)');

  final int seconds;
  final String label;
  const DataRefreshRate(this.seconds, this.label);
}

class DataRefreshRateNotifier extends Notifier<DataRefreshRate> {
  static const _key = 'data_refresh_rate';

  @override
  DataRefreshRate build() {
    _loadSaved();
    return DataRefreshRate.live;
  }

  Future<void> _loadSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key);
    if (saved != null) {
      final match = DataRefreshRate.values.where((e) => e.name == saved);
      if (match.isNotEmpty) state = match.first;
    }
  }

  Future<void> setRate(DataRefreshRate rate) async {
    state = rate;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, rate.name);
  }
}

final dataRefreshRateProvider =
    NotifierProvider<DataRefreshRateNotifier, DataRefreshRate>(() {
      return DataRefreshRateNotifier();
    });

/// User-adjustable AC voltage cutoff (default 230 V) separating Inverter
/// output (< threshold) from KSEB utility grid bypass (>= threshold).
class GridVoltageThresholdNotifier extends Notifier<double> {
  static const _key = 'kseb_voltage_threshold';

  @override
  double build() {
    _load();
    return SolarTelemetry.defaultKsebVoltageThreshold;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getDouble(_key);
    if (saved != null && saved >= 200.0 && saved <= 260.0) {
      state = saved;
    }
  }

  Future<void> setThreshold(double volts) async {
    final clamped = volts.clamp(200.0, 260.0);
    state = clamped;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_key, clamped);
  }
}

final gridVoltageThresholdProvider =
    NotifierProvider<GridVoltageThresholdNotifier, double>(
      GridVoltageThresholdNotifier.new,
    );

/// Supabase REST synchronization health snapshot.
class SupabaseSyncHealth {
  final DateTime? lastSuccessAt;
  final DateTime? lastAttemptAt;
  final int consecutiveFailures;
  final int? lastLatencyMs;
  final String? lastError;

  const SupabaseSyncHealth({
    this.lastSuccessAt,
    this.lastAttemptAt,
    this.consecutiveFailures = 0,
    this.lastLatencyMs,
    this.lastError,
  });

  bool get isHealthy =>
      consecutiveFailures == 0 &&
      lastSuccessAt != null &&
      DateTime.now().difference(lastSuccessAt!).inSeconds < 120;
}

class MqttHealthStateNotifier extends Notifier<MqttHealthSnapshot> {
  @override
  MqttHealthSnapshot build() => const MqttHealthSnapshot();
  void setHealth(MqttHealthSnapshot next) => state = next;
}

final mqttHealthProvider =
    NotifierProvider<MqttHealthStateNotifier, MqttHealthSnapshot>(
      MqttHealthStateNotifier.new,
    );

class SupabaseHealthNotifier extends Notifier<SupabaseSyncHealth> {
  @override
  SupabaseSyncHealth build() => const SupabaseSyncHealth();
  void setHealth(SupabaseSyncHealth next) => state = next;
}

final supabaseSyncHealthProvider =
    NotifierProvider<SupabaseHealthNotifier, SupabaseSyncHealth>(
      SupabaseHealthNotifier.new,
    );

/// Supabase Realtime Postgres INSERT subscription health snapshot.
class RealtimeHealthSnapshot {
  final bool subscribed;
  final DateTime? lastEventAt;
  final int reconnectCount;
  final String statusLabel;

  const RealtimeHealthSnapshot({
    this.subscribed = false,
    this.lastEventAt,
    this.reconnectCount = 0,
    this.statusLabel = 'Initializing',
  });

  bool isFreshAt([DateTime? nowUtc, int thresholdSeconds = 14]) {
    if (!subscribed || lastEventAt == null) return false;
    final now = nowUtc ?? DateTime.now().toUtc();
    return now.difference(lastEventAt!.toUtc()).inSeconds < thresholdSeconds;
  }
}

class RealtimeHealthNotifier extends Notifier<RealtimeHealthSnapshot> {
  @override
  RealtimeHealthSnapshot build() => const RealtimeHealthSnapshot();
  void setHealth(RealtimeHealthSnapshot next) => state = next;
}

final realtimeHealthProvider =
    NotifierProvider<RealtimeHealthNotifier, RealtimeHealthSnapshot>(
      RealtimeHealthNotifier.new,
    );

/// Coordinated MQTT-primary + Supabase-fallback telemetry service.
///
/// - Uses [KeravoltMqttClient] for 1s live updates with strict TLS and backoff.
/// - Suppresses redundant Supabase polling while MQTT is healthy.
/// - Pauses timers/connections cleanly when the app is backgrounded.
/// - Retains a recent rolling live buffer in memory for smooth voltage trend & spark analysis.
class SupabaseService extends AsyncNotifier<SolarTelemetry> {
  KeravoltMqttClient? _mqtt;
  Timer? _pollingTimer;
  Timer? _backoffTimer;
  Timer? _realtimeReconnectTimer;
  RealtimeChannel? _realtimeChannel;
  DateTime? _lastRealtimeEvent;
  int _realtimeReconnects = 0;
  final List<String> _seenRealtimeKeys = [];
  bool _polling = false;
  bool _foreground = true;
  int _consecutiveHttpFailures = 0;
  DateTime? lastStoredAt;
  String? historyError;
  DateTime? _lastCacheWrite;
  int _generation = 0;
  final _rand = math.Random();
  final List<SolarTelemetry> _recentBuffer = [];

  List<SolarTelemetry> get recentBuffer => List.unmodifiable(_recentBuffer);

  Future<void> refreshReading() => _fetchFromSupabase(force: true);

  Future<void> reconnectMqtt() async {
    await _mqtt?.reconnectNow();
  }

  Future<void> _disposeRealtimeChannel() async {
    _realtimeReconnectTimer?.cancel();
    _realtimeReconnectTimer = null;
    final ch = _realtimeChannel;
    _realtimeChannel = null;
    if (ch != null) {
      try {
        await Supabase.instance.client.removeChannel(ch);
      } catch (_) {}
    }
  }

  Future<void> setAppForeground(bool inForeground) async {
    if (_foreground == inForeground) return;
    _foreground = inForeground;
    await _mqtt?.setForeground(inForeground);
    if (!inForeground) {
      _pollingTimer?.cancel();
      _backoffTimer?.cancel();
      unawaited(_disposeRealtimeChannel());
      ref
          .read(realtimeHealthProvider.notifier)
          .setHealth(
            RealtimeHealthSnapshot(
              subscribed: false,
              lastEventAt: _lastRealtimeEvent,
              reconnectCount: _realtimeReconnects,
              statusLabel: 'Paused (background)',
            ),
          );
    } else {
      final deviceId = ref.read(activeDeviceIdProvider).value;
      final rate = ref.read(dataRefreshRateProvider);
      if (deviceId != null && rate != DataRefreshRate.eco) {
        _subscribeRealtime(deviceId, _generation);
      }
      _scheduleCoordinatorTimer(rate);
      unawaited(_fetchFromSupabase(force: true));
    }
  }

  static String _cacheKey(String deviceId) => 'cached_telemetry_$deviceId';

  Future<SolarTelemetry?> _readCached(String deviceId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey(deviceId));
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return SolarTelemetry.fromJson(decoded, transport: 'cache');
      }
    } catch (_) {}
    return null;
  }

  Future<void> _writeCached(String deviceId, SolarTelemetry reading) async {
    if (!reading.hasAnyReading) return;
    final now = DateTime.now();
    if (_lastCacheWrite != null &&
        now.difference(_lastCacheWrite!) < const Duration(seconds: 15)) {
      return;
    }
    _lastCacheWrite = now;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey(deviceId), jsonEncode(reading.toJson()));
    } catch (_) {}
  }

  void _pushToBuffer(SolarTelemetry reading) {
    if (!reading.hasAnyReading) return;
    _recentBuffer.add(reading);
    if (_recentBuffer.length > 60) {
      _recentBuffer.removeRange(0, _recentBuffer.length - 60);
    }
  }

  @override
  FutureOr<SolarTelemetry> build() async {
    final refreshRate = ref.watch(dataRefreshRateProvider);
    final gateway = ref.watch(activeDeviceIdProvider.future);
    final generation = ++_generation;

    ref.onDispose(() {
      ++_generation;
      _pollingTimer?.cancel();
      _backoffTimer?.cancel();
      unawaited(_disposeRealtimeChannel());
      _lastRealtimeEvent = null;
      _seenRealtimeKeys.clear();
      unawaited(_mqtt?.dispose() ?? Future<void>.value());
      _mqtt = null;
      _polling = false;
      lastStoredAt = null;
      historyError = null;
      _lastCacheWrite = null;
      _recentBuffer.clear();
    });

    final deviceId = await gateway;
    if (generation != _generation || deviceId == null) {
      return const SolarTelemetry();
    }

    // 1. Seed immediately from local cache (explicitly marked transport='cache', never 'live')
    final cached = await _readCached(deviceId);
    if (generation != _generation) return cached ?? const SolarTelemetry();
    if (cached != null && cached.hasAnyReading) {
      lastStoredAt ??= cached.createdAt;
      state = AsyncData(cached);
    }

    // 2. Fetch latest row from Supabase
    final initialData = await _fetchFromSupabaseInitial(
      deviceId: deviceId,
      fallback: cached,
    );
    if (generation != _generation) return initialData;
    _pushToBuffer(initialData);

    // 3. Coordinate primary Supabase Realtime INSERT channel + optional MQTT + bounded REST fallback
    if (refreshRate != DataRefreshRate.eco) {
      _subscribeRealtime(deviceId, generation);
    } else {
      unawaited(_disposeRealtimeChannel());
      ref
          .read(realtimeHealthProvider.notifier)
          .setHealth(const RealtimeHealthSnapshot(statusLabel: 'Eco mode'));
    }
    if (refreshRate == DataRefreshRate.live) {
      _mqtt = KeravoltMqttClient(
        getFallbackWifiRssi: () => state.value?.wifiRssi ?? 0,
        onHealthChanged: (h) {
          if (generation != _generation) return;
          ref.read(mqttHealthProvider.notifier).setHealth(h);
        },
        onTelemetry: (telemetry) {
          if (generation != _generation) return;
          _ingestLiveTelemetry(deviceId, telemetry);
        },
      );
      unawaited(_mqtt!.start(deviceId: deviceId));
    } else {
      ref
          .read(mqttHealthProvider.notifier)
          .setHealth(const MqttHealthSnapshot());
    }

    _scheduleCoordinatorTimer(refreshRate);
    return initialData;
  }

  bool _recordAndCheckDedup(Map<String, dynamic> row, SolarTelemetry parsed) {
    final key =
        '${row['id'] ?? ""}_${parsed.createdAt?.toUtc().millisecondsSinceEpoch ?? 0}_${parsed.packetSequence ?? ""}';
    if (_seenRealtimeKeys.contains(key)) return false;
    _seenRealtimeKeys.add(key);
    if (_seenRealtimeKeys.length > 120) {
      _seenRealtimeKeys.removeRange(0, _seenRealtimeKeys.length - 120);
    }
    return true;
  }

  void _ingestLiveTelemetry(String deviceId, SolarTelemetry incoming) {
    if (!incoming.hasAnyReading) return;
    _pushToBuffer(incoming);
    final current = state.value;
    if (current != null &&
        current.createdAt != null &&
        incoming.createdAt != null &&
        incoming.createdAt!.isBefore(current.createdAt!)) {
      return;
    }
    state = AsyncData(incoming);
    unawaited(_writeCached(deviceId, incoming));
  }

  void _subscribeRealtime(String deviceId, int generation) {
    if (_realtimeChannel != null || generation != _generation || !_foreground) {
      return;
    }
    try {
      final channel = Supabase.instance.client.channel(
        'keravolt_live_$deviceId',
      );
      channel
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'telemetry_data',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'device_id',
              value: deviceId,
            ),
            callback: (payload) {
              if (generation != _generation) return;
              final row = payload.newRecord;
              if (row.isEmpty) return;
              final telemetry = SolarTelemetry.fromJson(
                row,
                transport: 'supabase',
              );
              if (!_recordAndCheckDedup(row, telemetry)) return;

              _lastRealtimeEvent = DateTime.now().toUtc();
              lastStoredAt = telemetry.createdAt;
              historyError = null;
              _consecutiveHttpFailures = 0;
              ref
                  .read(realtimeHealthProvider.notifier)
                  .setHealth(
                    RealtimeHealthSnapshot(
                      subscribed: true,
                      lastEventAt: _lastRealtimeEvent,
                      reconnectCount: _realtimeReconnects,
                      statusLabel: 'Subscribed (Realtime)',
                    ),
                  );
              ref
                  .read(supabaseSyncHealthProvider.notifier)
                  .setHealth(
                    SupabaseSyncHealth(
                      lastSuccessAt: DateTime.now(),
                      lastAttemptAt: DateTime.now(),
                      consecutiveFailures: 0,
                      lastLatencyMs: ref
                          .read(supabaseSyncHealthProvider)
                          .lastLatencyMs,
                    ),
                  );

              final mqttHealthy =
                  _mqtt?.health.isHealthy == true &&
                  telemetry.v6Diagnostics?.mqttEnabled == true;
              if (!mqttHealthy) {
                _ingestLiveTelemetry(deviceId, telemetry);
              }
            },
          )
          .subscribe((status, error) {
            if (generation != _generation) return;
            if (status == RealtimeSubscribeStatus.subscribed) {
              ref
                  .read(realtimeHealthProvider.notifier)
                  .setHealth(
                    RealtimeHealthSnapshot(
                      subscribed: true,
                      lastEventAt: _lastRealtimeEvent,
                      reconnectCount: _realtimeReconnects,
                      statusLabel: 'Subscribed',
                    ),
                  );
            } else if (status == RealtimeSubscribeStatus.timedOut ||
                status == RealtimeSubscribeStatus.channelError ||
                status == RealtimeSubscribeStatus.closed) {
              ref
                  .read(realtimeHealthProvider.notifier)
                  .setHealth(
                    RealtimeHealthSnapshot(
                      subscribed: false,
                      lastEventAt: _lastRealtimeEvent,
                      reconnectCount: _realtimeReconnects,
                      statusLabel: status == RealtimeSubscribeStatus.timedOut
                          ? 'Realtime timed out'
                          : 'Channel reconnecting',
                    ),
                  );
              unawaited(_disposeRealtimeChannel());
              if (_foreground &&
                  generation == _generation &&
                  _realtimeReconnectTimer?.isActive != true) {
                _realtimeReconnects++;
                _realtimeReconnectTimer = Timer(const Duration(seconds: 4), () {
                  if (_foreground && generation == _generation) {
                    _subscribeRealtime(deviceId, generation);
                  }
                });
              }
            }
          });
      _realtimeChannel = channel;
    } catch (_) {
      _realtimeChannel = null;
    }
  }

  void _scheduleCoordinatorTimer(DataRefreshRate refreshRate) {
    _pollingTimer?.cancel();
    if (!_foreground) return;

    final intervalSeconds = math.max(5, refreshRate.seconds);
    _pollingTimer = Timer.periodic(Duration(seconds: intervalSeconds), (_) {
      if (!_foreground) return;
      final mqttHealthy =
          _mqtt?.health.isHealthy == true &&
          state.value?.v6Diagnostics?.mqttEnabled == true;
      final realtimeHealthy =
          _lastRealtimeEvent != null &&
          DateTime.now().toUtc().difference(_lastRealtimeEvent!).inSeconds < 14;

      if (refreshRate != DataRefreshRate.eco &&
          (mqttHealthy || realtimeHealthy)) {
        return;
      }
      if (refreshRate != DataRefreshRate.eco && _realtimeChannel == null) {
        final devId = ref.read(activeDeviceIdProvider).value;
        if (devId != null) _subscribeRealtime(devId, _generation);
      }
      unawaited(_fetchFromSupabase());
    });
  }

  Future<SolarTelemetry> _fetchFromSupabaseInitial({
    required String deviceId,
    SolarTelemetry? fallback,
  }) async {
    final started = DateTime.now();
    try {
      final data = await Supabase.instance.client
          .from('telemetry_data')
          .select()
          .eq('device_id', deviceId)
          .order('created_at', ascending: false)
          .limit(1)
          .timeout(const Duration(seconds: 8));

      final latency = DateTime.now().difference(started).inMilliseconds;
      ref
          .read(supabaseSyncHealthProvider.notifier)
          .setHealth(
            SupabaseSyncHealth(
              lastSuccessAt: DateTime.now(),
              lastAttemptAt: started,
              consecutiveFailures: 0,
              lastLatencyMs: latency,
            ),
          );

      if (data.isEmpty) return fallback ?? const SolarTelemetry();
      final reading = SolarTelemetry.fromJson(
        data.first,
        transport: 'supabase',
      );
      lastStoredAt = reading.createdAt;
      historyError = null;
      _consecutiveHttpFailures = 0;
      unawaited(_writeCached(deviceId, reading));
      return reading;
    } catch (e) {
      _consecutiveHttpFailures++;
      historyError = 'Sync delayed';
      ref
          .read(supabaseSyncHealthProvider.notifier)
          .setHealth(
            SupabaseSyncHealth(
              lastSuccessAt: ref.read(supabaseSyncHealthProvider).lastSuccessAt,
              lastAttemptAt: started,
              consecutiveFailures: _consecutiveHttpFailures,
              lastError: 'Unable to reach cloud telemetry',
            ),
          );
      if (state.hasValue && state.value!.hasAnyReading) return state.value!;
      return fallback ?? const SolarTelemetry();
    }
  }

  Future<void> _fetchFromSupabase({bool force = false}) async {
    if (_polling || (!_foreground && !force)) return;
    _polling = true;
    final generation = _generation;
    final started = DateTime.now();
    try {
      final deviceId = await ref.read(activeDeviceIdProvider.future);
      if (deviceId == null) return;

      final data = await Supabase.instance.client
          .from('telemetry_data')
          .select()
          .eq('device_id', deviceId)
          .order('created_at', ascending: false)
          .limit(1)
          .timeout(const Duration(seconds: 8));

      if (generation != _generation) return;
      final latency = DateTime.now().difference(started).inMilliseconds;
      _consecutiveHttpFailures = 0;
      historyError = null;

      ref
          .read(supabaseSyncHealthProvider.notifier)
          .setHealth(
            SupabaseSyncHealth(
              lastSuccessAt: DateTime.now(),
              lastAttemptAt: started,
              consecutiveFailures: 0,
              lastLatencyMs: latency,
            ),
          );

      if (data.isNotEmpty) {
        final telemetry = SolarTelemetry.fromJson(
          data.first,
          transport: 'supabase',
        );
        lastStoredAt = telemetry.createdAt;

        final mqttHealthy =
            _mqtt?.health.isHealthy == true &&
            ref.read(dataRefreshRateProvider) == DataRefreshRate.live;

        if (mqttHealthy && state.hasValue) {
          final updated = state.value!.copyWith(wifiRssi: telemetry.wifiRssi);
          state = AsyncData(updated);
          unawaited(_writeCached(deviceId, updated));
        } else {
          _pushToBuffer(telemetry);
          state = AsyncData(telemetry);
          unawaited(_writeCached(deviceId, telemetry));
        }
      }
    } catch (_) {
      if (generation == _generation) {
        _consecutiveHttpFailures++;
        historyError = 'Cloud sync delayed';
        ref
            .read(supabaseSyncHealthProvider.notifier)
            .setHealth(
              SupabaseSyncHealth(
                lastSuccessAt: ref
                    .read(supabaseSyncHealthProvider)
                    .lastSuccessAt,
                lastAttemptAt: started,
                consecutiveFailures: _consecutiveHttpFailures,
                lastError: 'Cloud sync failed',
              ),
            );
        // Schedule single exponential-backoff retry with jitter on failure
        if (_foreground && _backoffTimer?.isActive != true) {
          final delaySec = math.min(
            60,
            5 * math.pow(2, math.min(4, _consecutiveHttpFailures - 1)).toInt(),
          );
          _backoffTimer = Timer(
            Duration(seconds: delaySec, milliseconds: _rand.nextInt(1000)),
            () {
              if (_foreground && generation == _generation) {
                unawaited(_fetchFromSupabase());
              }
            },
          );
        }
      }
    } finally {
      if (generation == _generation) _polling = false;
    }
  }

  void connect() {
    ref
        .read(supabaseConnectionStatusProvider.notifier)
        .setStatus(ConnectionStatus.connected);
  }

  void disconnect() {
    ref
        .read(supabaseConnectionStatusProvider.notifier)
        .setStatus(ConnectionStatus.disconnected);
  }

  Future<void> sendRelayCommand(bool isActive) async {
    final otaBusy =
        ref.read(otaSessionProvider).isBusy ||
        (state.value?.v6Diagnostics?.bleOtaActive == true);
    if (otaBusy) {
      throw Exception(
        'Relay commands are blocked while a firmware OTA update is in progress.',
      );
    }
    final isLive = state.value?.isFresh ?? false;
    final deviceId = await ref.read(activeDeviceIdProvider.future);
    if (deviceId == null) throw Exception('No active device found.');
    if (!isLive) {
      throw Exception(
        'Your Keravolt module is not reporting live telemetry. Verify power and connectivity first.',
      );
    }

    final res = await Supabase.instance.client
        .from('device_config')
        .update({
          'grid_relay_active': isActive,
          'control_mode': 'manual',
          'control_revision': DateTime.now().toUtc().toIso8601String(),
        })
        .eq('device_id', deviceId)
        .select();

    if (res.isEmpty) {
      throw Exception('Gateway configuration record not found.');
    }
    ref.invalidate(deviceConfigProvider);
  }

  Future<void> updateDeviceMultipliers({
    required double solarMultiplier,
    required double batteryMultiplier,
    required double currentOffset,
    required double currentDivisor,
  }) async {
    final isLive = state.value?.isFresh ?? false;
    final deviceId = await ref.read(activeDeviceIdProvider.future);
    if (deviceId == null) throw Exception('No active device found.');
    if (!isLive) {
      throw Exception(
        'Calibration changes require an active live gateway connection.',
      );
    }

    final res = await Supabase.instance.client
        .from('device_config')
        .update({
          'solar_voltage_multiplier': solarMultiplier,
          'battery_voltage_multiplier': batteryMultiplier,
          'current_sensor_offset': currentOffset,
          'current_sensor_divisor': currentDivisor,
        })
        .eq('device_id', deviceId)
        .select();

    if (res.isEmpty) {
      throw Exception('Device configuration not found.');
    }
    ref.invalidate(deviceConfigProvider);
  }
}

final supabaseServiceProvider =
    AsyncNotifierProvider<SupabaseService, SolarTelemetry>(() {
      return SupabaseService();
    });

final isLiveProvider = Provider<bool>((ref) {
  final telemetryAsync = ref.watch(supabaseServiceProvider);
  if (!telemetryAsync.hasValue) return false;
  return telemetryAsync.value!.isFresh;
});

class ConnectionStatusNotifier extends Notifier<ConnectionStatus> {
  @override
  ConnectionStatus build() => ConnectionStatus.disconnected;
  void setStatus(ConnectionStatus newStatus) => state = newStatus;
}

final supabaseConnectionStatusProvider =
    NotifierProvider<ConnectionStatusNotifier, ConnectionStatus>(() {
      return ConnectionStatusNotifier();
    });

// ─── Relay Command Lifecycle Controller (Phase 3.10) ────────────────────────

class RelayCommandNotifier extends Notifier<RelayCommandState> {
  @override
  RelayCommandState build() => const RelayCommandState();

  void startRequested({
    required String commandId,
    required int targetCmd,
    required String transport,
  }) {
    state = RelayCommandState(
      commandId: commandId,
      targetCmd: targetCmd,
      phase: RelayCommandPhase.requested,
      transport: transport,
      message: 'Sending command...',
      updatedAt: DateTime.now(),
    );
  }

  void markPending({String? message}) {
    if (state.phase == RelayCommandPhase.idle) return;
    state = RelayCommandState(
      commandId: state.commandId,
      targetCmd: state.targetCmd,
      phase: RelayCommandPhase.pending,
      transport: state.transport,
      message: message ?? 'Command sent · awaiting reported hardware state',
      updatedAt: DateTime.now(),
    );
  }

  void observeTelemetry(SolarTelemetry t) {
    if ((state.phase != RelayCommandPhase.pending &&
            state.phase != RelayCommandPhase.acknowledged) ||
        state.targetCmd == null) {
      return;
    }
    if (!t.isFresh) return;

    final matchesRevision =
        state.commandId != null &&
        t.ackRevision != null &&
        t.ackRevision == state.commandId;
    if (matchesRevision && state.phase == RelayCommandPhase.pending) {
      state = RelayCommandState(
        commandId: state.commandId,
        targetCmd: state.targetCmd,
        phase: RelayCommandPhase.acknowledged,
        transport: state.transport,
        message: 'Acknowledged by firmware · verifying relay output...',
        updatedAt: DateTime.now(),
      );
    }

    final bool confirmed;
    switch (state.targetCmd) {
      case 0:
        confirmed = t.relayStatus == false && t.autoMode != true;
        break;
      case 1:
        confirmed = t.relayStatus == true && t.autoMode != true;
        break;
      case 2:
        confirmed = t.autoMode == true;
        break;
      default:
        confirmed = false;
    }

    if (confirmed) {
      state = RelayCommandState(
        commandId: state.commandId,
        targetCmd: state.targetCmd,
        phase: RelayCommandPhase.applied,
        transport: state.transport,
        message: state.targetCmd == 2
            ? 'ESP32 reported Auto mode active (software state)'
            : state.targetCmd == 1
            ? 'ESP32 reported Grid relay ON (no physical feedback sensor — check LED/click)'
            : 'ESP32 reported Grid relay OFF (no physical feedback sensor — check LED/click)',
        updatedAt: DateTime.now(),
      );
    }
  }

  void markFailed(String error) {
    state = RelayCommandState(
      commandId: state.commandId,
      targetCmd: state.targetCmd,
      phase: RelayCommandPhase.failed,
      transport: state.transport,
      message: error,
      updatedAt: DateTime.now(),
    );
  }

  void reset() {
    state = const RelayCommandState();
  }
}

final relayCommandProvider =
    NotifierProvider<RelayCommandNotifier, RelayCommandState>(
      RelayCommandNotifier.new,
    );

// ─── Recent History & Time-Bucketed Charts (Phase 2.3 & 2.4) ─────────────────

/// Recent history (used for battery slope & solar drop detection).
/// Uses MQTT in-memory buffer when healthy and refreshes Supabase at most every 20s!
final telemetryHistoryProvider = FutureProvider<List<SolarTelemetry>>((
  ref,
) async {
  final deviceId = await ref.watch(activeDeviceIdProvider.future);
  if (deviceId == null) return [];

  final timer = Timer(const Duration(seconds: 10), () => ref.invalidateSelf());
  ref.onDispose(() => timer.cancel());

  final service = ref.read(supabaseServiceProvider.notifier);
  if (service.recentBuffer.length >= 8 &&
      ref.read(mqttHealthProvider).isHealthy) {
    return service.recentBuffer;
  }

  try {
    final data = await Supabase.instance.client
        .from('telemetry_data')
        .select(
          'created_at, solar_voltage, solar_current, solar_power, battery_voltage, grid_voltage, grid_current, grid_power, grid_frequency',
        )
        .eq('device_id', deviceId)
        .order('created_at', ascending: false)
        .limit(45)
        .timeout(const Duration(seconds: 8));
    return data
        .map((json) => SolarTelemetry.fromJson(json, transport: 'supabase'))
        .toList();
  } catch (_) {
    return service.recentBuffer;
  }
});

/// Aggregated time-bucket preserving min/max power spikes and integrated energy.
class TelemetryBucket {
  final DateTime timestamp;
  final double solarAvgW;
  final double solarMinW;
  final double solarMaxW;
  final double solarKwh;
  final double acAvgW;
  final double acMinW;
  final double acMaxW;
  final double acKwh;
  final double ksebAvgW;
  final double ksebKwh;
  final double inverterKwh;
  final double batteryAvgV;
  final double batteryMinV;
  final double batteryMaxV;
  final double gridAvgV;
  final double gridAvgHz;
  final int sampleCount;

  const TelemetryBucket({
    required this.timestamp,
    required this.solarAvgW,
    required this.solarMinW,
    required this.solarMaxW,
    required this.solarKwh,
    required this.acAvgW,
    required this.acMinW,
    required this.acMaxW,
    required this.acKwh,
    required this.ksebAvgW,
    required this.ksebKwh,
    required this.inverterKwh,
    required this.batteryAvgV,
    required this.batteryMinV,
    required this.batteryMaxV,
    required this.gridAvgV,
    required this.gridAvgHz,
    required this.sampleCount,
  });
}

class _RawHistoryCacheEntry {
  final List<SolarTelemetry> rows;
  final DateTime fetchedAt;
  const _RawHistoryCacheEntry(this.rows, this.fetchedAt);
}

final Map<String, _RawHistoryCacheEntry> _chartRawCache = {};
final Map<String, Future<List<SolarTelemetry>>> _inFlightChartQueries = {};

int bucketSecondsForWindow(Duration duration) {
  if (duration.inMinutes <= 30) return 20;
  if (duration.inHours <= 1) return 30;
  if (duration.inHours <= 6) return 180;
  if (duration.inHours <= 24) return 300;
  if (duration.inDays <= 7) return 1800;
  if (duration.inDays <= 31) return 3600;
  return 86400;
}

Future<List<SolarTelemetry>> _fetchIncrementalWindowRows({
  required String deviceId,
  required Duration duration,
}) async {
  final cacheKey = '${deviceId}_${duration.inSeconds}';
  final nowUtc = DateTime.now().toUtc();
  final fromDate = nowUtc.subtract(duration);

  final existing = _chartRawCache[cacheKey];
  if (existing != null &&
      DateTime.now().difference(existing.fetchedAt) <
          const Duration(seconds: 8)) {
    return existing.rows;
  }

  if (_inFlightChartQueries.containsKey(cacheKey)) {
    return _inFlightChartQueries[cacheKey]!;
  }

  final future = () async {
    try {
      const cols =
          'id, created_at, solar_voltage, solar_current, solar_power, battery_voltage, grid_voltage, grid_current, grid_power, grid_frequency';
      List<SolarTelemetry> merged;

      // Incremental retrieval: if we already have cached rows within this window, fetch only newer tail!
      if (existing != null &&
          existing.rows.isNotEmpty &&
          existing.rows.last.createdAt != null) {
        final tailSince = existing.rows.last.createdAt!
            .toUtc()
            .toIso8601String();
        final newRows = await Supabase.instance.client
            .from('telemetry_data')
            .select(cols)
            .eq('device_id', deviceId)
            .gt('created_at', tailSince)
            .order('created_at', ascending: true)
            .order('id', ascending: true)
            .limit(1000)
            .timeout(const Duration(seconds: 8));

        merged = [
          ...existing.rows.where(
            (r) =>
                r.createdAt != null && !r.createdAt!.toUtc().isBefore(fromDate),
          ),
          for (final r in newRows)
            SolarTelemetry.fromJson(r, transport: 'supabase'),
        ];
      } else {
        // Paginated retrieval avoiding Supabase's 1000-row silent truncation
        final collected = <SolarTelemetry>[];
        for (var offset = 0; offset < 12000; offset += 1000) {
          final rows = await Supabase.instance.client
              .from('telemetry_data')
              .select(cols)
              .eq('device_id', deviceId)
              .gte('created_at', fromDate.toIso8601String())
              .order('created_at', ascending: true)
              .order('id', ascending: true)
              .range(offset, offset + 999)
              .timeout(const Duration(seconds: 10));
          for (final r in rows) {
            collected.add(SolarTelemetry.fromJson(r, transport: 'supabase'));
          }
          if (rows.length < 1000) break;
        }
        merged = collected;
      }

      final norm = EnergyIntegrator.normalizeChronological(merged).sorted;
      _chartRawCache[cacheKey] = _RawHistoryCacheEntry(norm, DateTime.now());
      return norm;
    } finally {
      _inFlightChartQueries.remove(cacheKey);
    }
  }();

  _inFlightChartQueries[cacheKey] = future;
  return future;
}

/// Aggregates chronological raw telemetry into time buckets preserving min/max spikes.
List<TelemetryBucket> buildTelemetryBuckets(
  List<SolarTelemetry> raw, {
  required int bucketSeconds,
  required double ksebThreshold,
  required int maxGapSeconds,
}) {
  final sorted = EnergyIntegrator.normalizeChronological(raw).sorted;
  if (sorted.isEmpty) return const [];

  final bucketMs = math.max(1, bucketSeconds) * 1000;
  final grouped = <int, List<SolarTelemetry>>{};
  for (final item in sorted) {
    final epoch = item.createdAt!.toUtc().millisecondsSinceEpoch;
    final key = (epoch ~/ bucketMs) * bucketMs;
    (grouped[key] ??= <SolarTelemetry>[]).add(item);
  }

  final keys = grouped.keys.toList()..sort();
  final buckets = <TelemetryBucket>[];

  for (final key in keys) {
    final items = grouped[key]!;
    final integrated = EnergyIntegrator.integrate(
      items,
      maxGap: Duration(seconds: maxGapSeconds),
      ksebThresholdVolts: ksebThreshold,
    );

    final solarVals = items
        .where((e) => e.solarValid != false)
        .map((e) => e.displaySolarPower)
        .toList();
    final acVals = items
        .where((e) => e.gridValid != false && e.hasValidAcActivePower)
        .map((e) => e.gridAvailable ? e.gridPower : 0.0)
        .toList();
    final ksebVals = items
        .where((e) => e.gridValid != false && e.hasValidAcActivePower)
        .map((e) => e.ksebGridPower(ksebThreshold))
        .toList();
    final battVals = items
        .where((e) => e.batteryVoltageValid)
        .map((e) => e.batteryVoltage)
        .toList();
    final gridVVals = items
        .where((e) => e.gridAvailable)
        .map((e) => e.gridVoltage)
        .toList();
    final gridHzVals = items
        .where((e) => e.gridAvailable && e.gridFrequency > 0)
        .map((e) => e.gridFrequency)
        .toList();

    double avg(List<double> l) =>
        l.isEmpty ? 0.0 : l.reduce((a, b) => a + b) / l.length;

    buckets.add(
      TelemetryBucket(
        timestamp: DateTime.fromMillisecondsSinceEpoch(key, isUtc: true),
        solarAvgW: avg(solarVals),
        solarMinW: solarVals.isEmpty ? 0.0 : solarVals.reduce(math.min),
        solarMaxW: solarVals.isEmpty ? 0.0 : solarVals.reduce(math.max),
        solarKwh: integrated.solarKwh,
        acAvgW: avg(acVals),
        acMinW: acVals.isEmpty ? 0.0 : acVals.reduce(math.min),
        acMaxW: acVals.isEmpty ? 0.0 : acVals.reduce(math.max),
        acKwh: integrated.acTotalKwh,
        ksebAvgW: avg(ksebVals),
        ksebKwh: integrated.ksebGridKwh,
        inverterKwh: integrated.inverterAcKwh,
        batteryAvgV: avg(battVals),
        batteryMinV: battVals.isEmpty ? 0.0 : battVals.reduce(math.min),
        batteryMaxV: battVals.isEmpty ? 0.0 : battVals.reduce(math.max),
        gridAvgV: avg(gridVVals),
        gridAvgHz: avg(gridHzVals),
        sampleCount: items.length,
      ),
    );
  }

  return buckets;
}

/// Time-bucketed chart provider preferring server-side `get_telemetry_buckets` RPC
/// with incremental paginated client-side fallback. Refreshes every 20 seconds.
final chartBucketsProvider =
    FutureProvider.family<List<TelemetryBucket>, Duration>((
      ref,
      duration,
    ) async {
      final deviceId = await ref.watch(activeDeviceIdProvider.future);
      final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
      final config =
          ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
      if (deviceId == null) return [];

      final timer = Timer(
        const Duration(seconds: 10),
        () => ref.invalidateSelf(),
      );
      ref.onDispose(() => timer.cancel());

      final bucketSec = bucketSecondsForWindow(duration);
      final nowUtc = DateTime.now().toUtc();
      final fromUtc = nowUtc.subtract(duration);

      // 1. Try server-side bucket aggregation RPC first
      try {
        final rpcRows = await Supabase.instance.client
            .rpc(
              'get_telemetry_buckets',
              params: {
                'p_device_id': deviceId,
                'p_from': fromUtc.toIso8601String(),
                'p_to': nowUtc.toIso8601String(),
                'p_bucket_seconds': bucketSec,
                'p_kseb_threshold': ksebThreshold,
                'p_max_gap_seconds': config.maxIntegrationGapSeconds,
              },
            )
            .timeout(const Duration(seconds: 8));

        if (rpcRows is List && rpcRows.isNotEmpty) {
          return rpcRows.map((row) {
            final m = Map<String, dynamic>.from(row as Map);
            return TelemetryBucket(
              timestamp: DateTime.parse(m['bucket_start'].toString()).toUtc(),
              solarAvgW: (m['solar_avg_w'] as num?)?.toDouble() ?? 0.0,
              solarMinW: (m['solar_min_w'] as num?)?.toDouble() ?? 0.0,
              solarMaxW: (m['solar_max_w'] as num?)?.toDouble() ?? 0.0,
              solarKwh: (m['solar_kwh'] as num?)?.toDouble() ?? 0.0,
              acAvgW: (m['ac_avg_w'] as num?)?.toDouble() ?? 0.0,
              acMinW: (m['ac_min_w'] as num?)?.toDouble() ?? 0.0,
              acMaxW: (m['ac_max_w'] as num?)?.toDouble() ?? 0.0,
              acKwh: (m['ac_kwh'] as num?)?.toDouble() ?? 0.0,
              ksebAvgW: (m['kseb_avg_w'] as num?)?.toDouble() ?? 0.0,
              ksebKwh: (m['kseb_kwh'] as num?)?.toDouble() ?? 0.0,
              inverterKwh: (m['inverter_kwh'] as num?)?.toDouble() ?? 0.0,
              batteryAvgV: (m['battery_avg_v'] as num?)?.toDouble() ?? 0.0,
              batteryMinV: (m['battery_min_v'] as num?)?.toDouble() ?? 0.0,
              batteryMaxV: (m['battery_max_v'] as num?)?.toDouble() ?? 0.0,
              gridAvgV: (m['grid_avg_v'] as num?)?.toDouble() ?? 0.0,
              gridAvgHz: (m['grid_avg_hz'] as num?)?.toDouble() ?? 0.0,
              sampleCount: (m['sample_count'] as num?)?.toInt() ?? 0,
            );
          }).toList();
        }
      } catch (_) {
        // RPC not deployed yet — use incremental paginated client aggregation
      }

      try {
        final rawRows = await _fetchIncrementalWindowRows(
          deviceId: deviceId,
          duration: duration,
        );
        return buildTelemetryBuckets(
          rawRows,
          bucketSeconds: bucketSec,
          ksebThreshold: ksebThreshold,
          maxGapSeconds: config.maxIntegrationGapSeconds,
        );
      } catch (_) {
        return [];
      }
    });

/// Backwards-compatible raw/downsampled history provider mapped from incremental cache.
final chartHistoryProvider =
    FutureProvider.family<List<SolarTelemetry>, Duration>((
      ref,
      duration,
    ) async {
      final deviceId = await ref.watch(activeDeviceIdProvider.future);
      final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
      final config =
          ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
      if (deviceId != null) {
        try {
          final bucketSec = bucketSecondsForWindow(duration);
          final nowUtc = DateTime.now().toUtc();
          final fromUtc = nowUtc.subtract(duration);
          final rpcRows = await Supabase.instance.client
              .rpc(
                'get_telemetry_buckets_v2',
                params: {
                  'p_device_id': deviceId,
                  'p_from': fromUtc.toIso8601String(),
                  'p_to': nowUtc.toIso8601String(),
                  'p_bucket_seconds': bucketSec,
                  'p_kseb_threshold': ksebThreshold,
                  'p_max_gap_seconds': config.maxIntegrationGapSeconds,
                },
              )
              .timeout(const Duration(seconds: 8));

          if (rpcRows is List && rpcRows.isNotEmpty) {
            return rpcRows.map((row) {
              final m = Map<String, dynamic>.from(row as Map);
              final sAvgW = (m['solar_avg_w'] as num?)?.toDouble();
              final sAvgV = (m['solar_avg_v'] as num?)?.toDouble();
              final sAvgI = (m['solar_avg_i'] as num?)?.toDouble();
              final bAvgV = (m['battery_avg_v'] as num?)?.toDouble();
              final gAvgV = (m['grid_avg_v'] as num?)?.toDouble();
              final gAvgI = (m['grid_avg_i'] as num?)?.toDouble();
              final acAvgW = (m['ac_avg_w'] as num?)?.toDouble();
              final gAvgHz = (m['grid_avg_hz'] as num?)?.toDouble();
              final gAvgPf = (m['grid_avg_pf'] as num?)?.toDouble();
              return SolarTelemetry(
                solarVoltage: sAvgV ?? 0.0,
                solarCurrent: sAvgI ?? 0.0,
                solarPower: sAvgW ?? 0.0,
                solarVoltageValid: sAvgV != null,
                solarCurrentValid: sAvgI != null || sAvgW != null,
                solarValid: sAvgV != null || sAvgW != null,
                batteryVoltage: bAvgV ?? 0.0,
                batteryVoltageValid: bAvgV != null && bAvgV > 0.5,
                gridVoltage: gAvgV ?? 0.0,
                gridCurrent: gAvgI ?? 0.0,
                gridPower: acAvgW ?? 0.0,
                gridFrequency: gAvgHz ?? 0.0,
                gridPowerFactor: gAvgPf,
                gridPowerFactorValid: gAvgPf != null,
                gridAvailable: gAvgV != null && gAvgV > 5.0,
                gridValid: gAvgV != null || acAvgW != null,
                gridActivePowerMeasured: acAvgW != null,
                wifiRssi: (m['wifi_rssi_avg'] as num?)?.round() ?? 0,
                createdAt: DateTime.parse(m['bucket_start'].toString()).toUtc(),
              );
            }).toList();
          }
        } catch (_) {}
      }

      final buckets = await ref.watch(chartBucketsProvider(duration).future);
      return buckets
          .map(
            (b) => SolarTelemetry(
              solarVoltage: 0.0,
              solarPower: b.solarAvgW,
              batteryVoltage: b.batteryAvgV,
              batteryVoltageValid: b.batteryAvgV > 0.5,
              gridVoltage: b.gridAvgV,
              gridPower: b.acAvgW,
              gridFrequency: b.gridAvgHz,
              gridAvailable: b.gridAvgV > 5.0,
              gridValid: true,
              gridActivePowerMeasured: true,
              solarVoltageValid: false,
              solarCurrentValid: true,
              solarValid: true,
              createdAt: b.timestamp,
            ),
          )
          .toList();
    });

final deviceConfigProvider = FutureProvider<DeviceConfig?>((ref) async {
  final deviceId = await ref.watch(activeDeviceIdProvider.future);
  if (deviceId == null) return null;

  final data = await Supabase.instance.client
      .from('device_config')
      .select()
      .eq('device_id', deviceId)
      .maybeSingle()
      .timeout(const Duration(seconds: 8));

  if (data == null) return null;
  return DeviceConfig.fromJson(data);
});

Future<void> resetTelemetryData(WidgetRef ref) async {
  final deviceId = await ref.read(activeDeviceIdProvider.future);
  if (deviceId == null) throw Exception('No active device.');

  await Supabase.instance.client
      .from('telemetry_data')
      .delete()
      .eq('device_id', deviceId);

  final remaining = await Supabase.instance.client
      .from('telemetry_data')
      .select('created_at')
      .eq('device_id', deviceId)
      .limit(1);

  if (remaining.isNotEmpty) {
    throw Exception(
      'Database refused to delete records. Please check your Supabase Row Level Security (RLS) policies.',
    );
  }
  _chartRawCache.clear();
}

enum AnalyticsPeriod { day, week, month, year, lifetime }

class AnalyticsSummary {
  final double totalProductionKwh;
  final double ksebGridKwh;
  final double inverterAcKwh;
  final double acLoadKwh;
  final double? cumulativeCounterAcKwh;
  final double solarUptimeHours;
  final double peakSolarWatts;
  final double peakKsebWatts;
  final double peakInverterWatts;
  final double peakGridWatts;
  final double avgSolarWatts;
  final double avgBatteryVoltage;
  final int totalReadings;
  final int gapCount;
  final Duration coveredDuration;
  final Duration missingDuration;
  final double coveragePercent;
  final DateTime? lastReadingAt;

  const AnalyticsSummary({
    required this.totalProductionKwh,
    this.ksebGridKwh = 0,
    this.inverterAcKwh = 0,
    required this.acLoadKwh,
    this.cumulativeCounterAcKwh,
    required this.solarUptimeHours,
    this.peakSolarWatts = 0,
    this.peakKsebWatts = 0,
    this.peakInverterWatts = 0,
    this.peakGridWatts = 0,
    this.avgSolarWatts = 0,
    this.avgBatteryVoltage = 0,
    this.totalReadings = 0,
    this.gapCount = 0,
    this.coveredDuration = Duration.zero,
    this.missingDuration = Duration.zero,
    this.coveragePercent = 0,
    this.lastReadingAt,
  });
}

(DateTime fromUtc, DateTime toUtc) _periodWindowUtc(AnalyticsPeriod period) {
  final toUtc = DateTime.now().toUtc();
  final nowIst = toUtc.add(KsebTodPeriod.istOffset);
  final DateTime fromIst;

  switch (period) {
    case AnalyticsPeriod.day:
      fromIst = DateTime.utc(nowIst.year, nowIst.month, nowIst.day);
      break;
    case AnalyticsPeriod.week:
      final mon = nowIst.subtract(Duration(days: nowIst.weekday - 1));
      fromIst = DateTime.utc(mon.year, mon.month, mon.day);
      break;
    case AnalyticsPeriod.month:
      fromIst = DateTime.utc(nowIst.year, nowIst.month, 1);
      break;
    case AnalyticsPeriod.year:
      fromIst = DateTime.utc(nowIst.year, 1, 1);
      break;
    case AnalyticsPeriod.lifetime:
      fromIst = DateTime.utc(2020, 1, 1);
      break;
  }
  return (fromIst.subtract(KsebTodPeriod.istOffset), toUtc);
}

final analyticsSummaryProvider =
    FutureProvider.family<AnalyticsSummary, AnalyticsPeriod>((
      ref,
      period,
    ) async {
      final deviceId = await ref.watch(activeDeviceIdProvider.future);
      final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
      final config =
          ref.watch(batteryConfigProvider).value ?? const BatteryConfig();

      if (deviceId == null) {
        return const AnalyticsSummary(
          totalProductionKwh: 0,
          acLoadKwh: 0,
          solarUptimeHours: 0,
          totalReadings: 0,
        );
      }

      final refreshTimer = Timer(
        const Duration(seconds: 20),
        () => ref.invalidateSelf(),
      );
      ref.onDispose(() => refreshTimer.cancel());

      final (fromUtc, toUtc) = _periodWindowUtc(period);

      // 1. Prefer server-side trapezoidal SQL RPC `get_energy_analytics`
      try {
        final rpcResult = await Supabase.instance.client
            .rpc(
              'get_energy_analytics',
              params: {
                'p_device_id': deviceId,
                'p_from': fromUtc.toIso8601String(),
                'p_to': toUtc.toIso8601String(),
                'p_kseb_threshold': ksebThreshold,
                'p_max_gap_seconds': config.maxIntegrationGapSeconds,
              },
            )
            .timeout(const Duration(seconds: 10));

        if (rpcResult != null && rpcResult is Map) {
          final totalReadings =
              (rpcResult['total_readings'] as num?)?.toInt() ?? 0;
          if (totalReadings == 0) {
            return const AnalyticsSummary(
              totalProductionKwh: 0,
              acLoadKwh: 0,
              solarUptimeHours: 0,
              totalReadings: 0,
            );
          }

          final coveredSec =
              (rpcResult['covered_seconds'] as num?)?.round() ?? 0;
          final missingSec =
              (rpcResult['missing_seconds'] as num?)?.round() ?? 0;

          return AnalyticsSummary(
            totalProductionKwh:
                (rpcResult['solar_kwh'] as num?)?.toDouble() ?? 0.0,
            ksebGridKwh:
                (rpcResult['kseb_grid_kwh'] as num?)?.toDouble() ?? 0.0,
            inverterAcKwh:
                (rpcResult['inverter_ac_kwh'] as num?)?.toDouble() ?? 0.0,
            acLoadKwh: (rpcResult['ac_total_kwh'] as num?)?.toDouble() ?? 0.0,
            solarUptimeHours:
                (rpcResult['solar_uptime_hours'] as num?)?.toDouble() ?? 0.0,
            peakSolarWatts:
                (rpcResult['peak_solar_w'] as num?)?.toDouble() ?? 0.0,
            peakKsebWatts:
                (rpcResult['peak_kseb_w'] as num?)?.toDouble() ?? 0.0,
            peakInverterWatts:
                (rpcResult['peak_inverter_w'] as num?)?.toDouble() ?? 0.0,
            peakGridWatts: (rpcResult['peak_ac_w'] as num?)?.toDouble() ?? 0.0,
            avgSolarWatts:
                (rpcResult['avg_solar_w'] as num?)?.toDouble() ?? 0.0,
            avgBatteryVoltage:
                (rpcResult['avg_battery_v'] as num?)?.toDouble() ?? 0.0,
            totalReadings: totalReadings,
            gapCount: (rpcResult['gap_count'] as num?)?.toInt() ?? 0,
            coveredDuration: Duration(seconds: coveredSec),
            missingDuration: Duration(seconds: missingSec),
            coveragePercent:
                (rpcResult['coverage_pct'] as num?)?.toDouble() ?? 0.0,
            lastReadingAt: rpcResult['last_reading_at'] != null
                ? DateTime.tryParse(rpcResult['last_reading_at'].toString())
                : null,
          );
        }
      } catch (_) {
        // Fallback cleanly when SQL migration RPC is not yet deployed
      }

      // 2. Paginated client-side timestamp trapezoidal integration fallback
      try {
        final rawRows = <SolarTelemetry>[];
        const cols =
            'id, created_at, solar_voltage, solar_current, solar_power, battery_voltage, grid_voltage, grid_current, grid_power, grid_frequency';

        for (var offset = 0; offset < 25000; offset += 1000) {
          final rows = await Supabase.instance.client
              .from('telemetry_data')
              .select(cols)
              .eq('device_id', deviceId)
              .gte('created_at', fromUtc.toIso8601String())
              .lte('created_at', toUtc.toIso8601String())
              .order('created_at', ascending: true)
              .order('id', ascending: true)
              .range(offset, offset + 999)
              .timeout(const Duration(seconds: 10));

          if (rows.isEmpty) break;
          for (final r in rows) {
            rawRows.add(SolarTelemetry.fromJson(r, transport: 'supabase'));
          }
          if (rows.length < 1000) break;
        }

        if (rawRows.isEmpty) {
          return const AnalyticsSummary(
            totalProductionKwh: 0,
            acLoadKwh: 0,
            solarUptimeHours: 0,
            totalReadings: 0,
          );
        }

        final integrated = EnergyIntegrator.integrate(
          rawRows,
          maxGap: Duration(seconds: config.maxIntegrationGapSeconds),
          ksebThresholdVolts: ksebThreshold,
          windowStartUtc: fromUtc,
          windowEndUtc: toUtc,
        );

        final validBatt = rawRows.where((e) => e.batteryVoltageValid).toList();
        final avgBattV = validBatt.isEmpty
            ? 0.0
            : validBatt.map((e) => e.batteryVoltage).reduce((a, b) => a + b) /
                  validBatt.length;

        return AnalyticsSummary(
          totalProductionKwh: integrated.solarKwh,
          ksebGridKwh: integrated.ksebGridKwh,
          inverterAcKwh: integrated.inverterAcKwh,
          acLoadKwh: integrated.acTotalKwh,
          cumulativeCounterAcKwh: integrated.cumulativeCounterAcKwh,
          solarUptimeHours: integrated.solarUptimeHours,
          peakSolarWatts: integrated.peakSolarWatts,
          peakKsebWatts: integrated.peakKsebWatts,
          peakInverterWatts: integrated.peakInverterWatts,
          peakGridWatts: integrated.peakAcWatts,
          avgSolarWatts: integrated.avgSolarWatts,
          avgBatteryVoltage: avgBattV,
          totalReadings: integrated.validRecords,
          gapCount: integrated.gapCount,
          coveredDuration: integrated.coveredDuration,
          missingDuration: integrated.missingDuration,
          coveragePercent: integrated.coveragePercent,
          lastReadingAt: integrated.lastTimestamp,
        );
      } catch (_) {
        return const AnalyticsSummary(
          totalProductionKwh: 0,
          acLoadKwh: 0,
          solarUptimeHours: 0,
          totalReadings: 0,
        );
      }
    });

/// Yesterday's solar summary for historical day-over-day comparison (explicit IST midnight window).
final yesterdaySolarSummaryProvider = FutureProvider<EnergyIntegrationResult>((
  ref,
) async {
  final deviceId = await ref.watch(activeDeviceIdProvider.future);
  final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
  final config =
      ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
  if (deviceId == null) return const EnergyIntegrationResult.empty();

  final nowIst = DateTime.now().toUtc().add(KsebTodPeriod.istOffset);
  final todayIstMidnight = DateTime.utc(nowIst.year, nowIst.month, nowIst.day);
  final yestIstMidnight = todayIstMidnight.subtract(const Duration(days: 1));
  final fromUtc = yestIstMidnight.subtract(KsebTodPeriod.istOffset);
  final toUtc = todayIstMidnight.subtract(KsebTodPeriod.istOffset);

  try {
    final rpcResult = await Supabase.instance.client
        .rpc(
          'get_energy_analytics',
          params: {
            'p_device_id': deviceId,
            'p_from': fromUtc.toIso8601String(),
            'p_to': toUtc.toIso8601String(),
            'p_kseb_threshold': ksebThreshold,
            'p_max_gap_seconds': config.maxIntegrationGapSeconds,
            'p_tz': 'Asia/Kolkata',
          },
        )
        .timeout(const Duration(seconds: 10));

    if (rpcResult is Map) {
      final m = Map<String, dynamic>.from(rpcResult);
      final totalReadings = (m['total_readings'] as num?)?.toInt() ?? 0;
      if (totalReadings > 0) {
        return EnergyIntegrationResult(
          solarKwh: (m['solar_kwh'] as num?)?.toDouble() ?? 0,
          acTotalKwh: (m['ac_total_kwh'] as num?)?.toDouble() ?? 0,
          ksebGridKwh: (m['kseb_grid_kwh'] as num?)?.toDouble() ?? 0,
          inverterAcKwh: (m['inverter_ac_kwh'] as num?)?.toDouble() ?? 0,
          acNlKwh: (m['ac_nl_kwh'] as num?)?.toDouble() ?? 0,
          acOpKwh: (m['ac_op_kwh'] as num?)?.toDouble() ?? 0,
          acPkKwh: (m['ac_pk_kwh'] as num?)?.toDouble() ?? 0,
          ksebNlKwh: (m['kseb_nl_kwh'] as num?)?.toDouble() ?? 0,
          ksebOpKwh: (m['kseb_op_kwh'] as num?)?.toDouble() ?? 0,
          ksebPkKwh: (m['kseb_pk_kwh'] as num?)?.toDouble() ?? 0,
          solarUptimeHours: (m['solar_uptime_hours'] as num?)?.toDouble() ?? 0,
          peakSolarWatts: (m['peak_solar_w'] as num?)?.toDouble() ?? 0,
          avgSolarWatts: (m['avg_solar_w'] as num?)?.toDouble() ?? 0,
          peakKsebWatts: (m['peak_kseb_w'] as num?)?.toDouble() ?? 0,
          peakInverterWatts: (m['peak_inverter_w'] as num?)?.toDouble() ?? 0,
          peakAcWatts: (m['peak_ac_w'] as num?)?.toDouble() ?? 0,
          avgAcWatts: (m['avg_ac_w'] as num?)?.toDouble() ?? 0,
          totalInputRecords: totalReadings,
          validRecords: totalReadings,
          duplicateTimestamps: 0,
          invalidTimestampCount: 0,
          gapCount: (m['gap_count'] as num?)?.toInt() ?? 0,
          solarValidSamples: totalReadings,
          acValidSamples: totalReadings,
          coveredDuration: Duration(
            seconds: (m['covered_seconds'] as num?)?.round() ?? 0,
          ),
          missingDuration: Duration(
            seconds: (m['missing_seconds'] as num?)?.round() ?? 0,
          ),
          expectedDuration: const Duration(hours: 24),
          coveragePercent: (m['coverage_pct'] as num?)?.toDouble() ?? 0,
        );
      }
    }
  } catch (_) {}

  try {
    final rawRows = <SolarTelemetry>[];
    for (var offset = 0; offset < 25000; offset += 1000) {
      final rows = await Supabase.instance.client
          .from('telemetry_data')
          .select(
            'id, created_at, solar_voltage, solar_current, solar_power, battery_voltage, grid_voltage, grid_current, grid_power',
          )
          .eq('device_id', deviceId)
          .gte('created_at', fromUtc.toIso8601String())
          .lt('created_at', toUtc.toIso8601String())
          .order('created_at', ascending: true)
          .order('id', ascending: true)
          .range(offset, offset + 999)
          .timeout(const Duration(seconds: 8));
      for (final r in rows) {
        rawRows.add(SolarTelemetry.fromJson(r, transport: 'supabase'));
      }
      if (rows.length < 1000) break;
    }
    return EnergyIntegrator.integrate(
      rawRows,
      maxGap: Duration(seconds: config.maxIntegrationGapSeconds),
      ksebThresholdVolts: ksebThreshold,
      windowStartUtc: fromUtc,
      windowEndUtc: toUtc,
    );
  } catch (_) {
    return const EnergyIntegrationResult.empty();
  }
});
