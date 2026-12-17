import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/solar_telemetry.dart';

enum MqttLinkStatus {
  unconfigured,
  disconnected,
  connecting,
  connected,
  backoffWaiting,
  pausedBackground,
}

class MqttCredentials {
  final String host;
  final int port;
  final String username;
  final String password;
  final String topic;
  final String commandTopic;
  final DateTime? expiresAt;
  final String origin; // 'edge_function' | 'device_local'

  const MqttCredentials({
    required this.host,
    this.port = 8883,
    required this.username,
    required this.password,
    this.topic = 'keravolt/live',
    this.commandTopic = 'keravolt/command',
    this.expiresAt,
    required this.origin,
  });

  bool get isExpired =>
      expiresAt != null &&
      DateTime.now().toUtc().isAfter(
        expiresAt!.subtract(const Duration(seconds: 60)),
      );
}

class MqttHealthSnapshot {
  final MqttLinkStatus status;
  final String? brokerHost;
  final String? credentialOrigin;
  final int reconnectCount;
  final int recentReconnects;
  final int messageCount;
  final int malformedCount;
  final int duplicateCount;
  final DateTime? lastConnectedAt;
  final DateTime? lastMessageAt;
  final String? lastError;

  const MqttHealthSnapshot({
    this.status = MqttLinkStatus.disconnected,
    this.brokerHost,
    this.credentialOrigin,
    this.reconnectCount = 0,
    this.recentReconnects = 0,
    this.messageCount = 0,
    this.malformedCount = 0,
    this.duplicateCount = 0,
    this.lastConnectedAt,
    this.lastMessageAt,
    this.lastError,
  });

  bool get isHealthy =>
      status == MqttLinkStatus.connected &&
      lastMessageAt != null &&
      DateTime.now().difference(lastMessageAt!).inSeconds < 15;
}

/// Resolves MQTT credentials securely without hardcoding shared broker passwords in source.
///
/// Priority:
/// 1. Authenticated Supabase Edge Function (`mqtt-token`) issuing scoped/short-lived credentials.
/// 2. User-configured per-device credentials saved locally on-device via Device Tools.
class MqttCredentialRepository {
  static const _kHost = 'mqtt_cfg_host';
  static const _kPort = 'mqtt_cfg_port';
  static const _kUser = 'mqtt_cfg_user';
  static const _kPass = 'mqtt_cfg_pass';
  static const _kTopic = 'mqtt_cfg_topic';

  MqttCredentials? _cachedEdgeCreds;

  Future<MqttCredentials?> resolve({required String deviceId}) async {
    if (_cachedEdgeCreds != null && !_cachedEdgeCreds!.isExpired) {
      return _cachedEdgeCreds;
    }

    // 1. Try authenticated Supabase Edge Function (`mqtt-token`)
    try {
      final session = Supabase.instance.client.auth.currentSession;
      if (session != null) {
        final res = await Supabase.instance.client.functions
            .invoke('mqtt-token', body: {'device_id': deviceId})
            .timeout(const Duration(seconds: 6));
        final data = res.data;
        if (data is Map<String, dynamic> &&
            data['host'] is String &&
            data['username'] is String &&
            data['password'] is String) {
          final creds = MqttCredentials(
            host: data['host'] as String,
            port: (data['port'] as num?)?.toInt() ?? 8883,
            username: data['username'] as String,
            password: data['password'] as String,
            topic: (data['topic'] as String?) ?? 'keravolt/live',
            commandTopic:
                (data['command_topic'] as String?) ?? 'keravolt/command',
            expiresAt: data['expires_at'] != null
                ? DateTime.tryParse(data['expires_at'].toString())
                : null,
            origin: 'edge_function',
          );
          _cachedEdgeCreds = creds;
          return creds;
        }
      }
    } catch (_) {
      // Edge Function may not be deployed yet — fall back to local device config
    }

    // 2. Per-device local configuration saved by user in Settings -> Device Tools
    final prefs = await SharedPreferences.getInstance();
    final host = prefs.getString(_kHost)?.trim();
    final user = prefs.getString(_kUser)?.trim();
    final pass = prefs.getString(_kPass);
    final port = prefs.getInt(_kPort) ?? 8883;
    final topic = prefs.getString(_kTopic)?.trim();

    if (host != null &&
        host.isNotEmpty &&
        user != null &&
        user.isNotEmpty &&
        pass != null &&
        pass.isNotEmpty) {
      return MqttCredentials(
        host: host,
        port: port,
        username: user,
        password: pass,
        topic: (topic != null && topic.isNotEmpty) ? topic : 'keravolt/live',
        origin: 'device_local',
      );
    }

    return null;
  }

  static Future<void> saveLocalCredentials({
    required String host,
    required int port,
    required String username,
    required String password,
    String topic = 'keravolt/live',
  }) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kHost, host.trim());
    await prefs.setInt(_kPort, port);
    await prefs.setString(_kUser, username.trim());
    await prefs.setString(_kPass, password);
    await prefs.setString(
      _kTopic,
      topic.trim().isEmpty ? 'keravolt/live' : topic.trim(),
    );
  }

  static Future<void> clearLocalCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kHost);
    await prefs.remove(_kPort);
    await prefs.remove(_kUser);
    await prefs.remove(_kPass);
    await prefs.remove(_kTopic);
  }

  static Future<
    ({String host, int port, String username, bool hasPassword, String topic})
  >
  loadMaskedSummary() async {
    final prefs = await SharedPreferences.getInstance();
    return (
      host: prefs.getString(_kHost) ?? '',
      port: prefs.getInt(_kPort) ?? 8883,
      username: prefs.getString(_kUser) ?? '',
      hasPassword: (prefs.getString(_kPass) ?? '').isNotEmpty,
      topic: prefs.getString(_kTopic) ?? 'keravolt/live',
    );
  }
}

/// Hardened MQTT live client with TLS verification, single-client guard,
/// exponential backoff + jitter, duplicate packet filtering, and health tracking.
class KeravoltMqttClient {
  final MqttCredentialRepository _credRepo;
  final void Function(SolarTelemetry reading) onTelemetry;
  final void Function(MqttHealthSnapshot health) onHealthChanged;
  final int Function() getFallbackWifiRssi;

  KeravoltMqttClient({
    MqttCredentialRepository? credRepo,
    required this.onTelemetry,
    required this.onHealthChanged,
    required this.getFallbackWifiRssi,
  }) : _credRepo = credRepo ?? MqttCredentialRepository();

  MqttServerClient? _client;
  StreamSubscription? _updatesSub;
  Timer? _reconnectTimer;
  final _rand = math.Random();
  final List<DateTime> _recentReconnectTimestamps = [];

  String _activeDeviceId = 'ESP32_MAIN_GATEWAY';
  bool _disposed = false;
  bool _connecting = false;
  bool _foreground = true;
  int _backoffAttempt = 0;
  int? _lastSeq;
  DateTime? _lastPacketTime;
  MqttHealthSnapshot _health = const MqttHealthSnapshot();

  MqttHealthSnapshot get health => _health;

  Future<void> start({required String deviceId}) async {
    _activeDeviceId = deviceId;
    if (_disposed || !_foreground) return;
    await _connectInternal();
  }

  Future<void> setForeground(bool inForeground) async {
    _foreground = inForeground;
    if (_disposed) return;
    if (!inForeground) {
      _reconnectTimer?.cancel();
      await _teardownClient();
      _emitHealth(
        _health.status == MqttLinkStatus.unconfigured
            ? MqttLinkStatus.unconfigured
            : MqttLinkStatus.pausedBackground,
      );
    } else {
      if (_health.status != MqttLinkStatus.connected && !_connecting) {
        _backoffAttempt = 0;
        await _connectInternal();
      }
    }
  }

  Future<void> reconnectNow() async {
    _backoffAttempt = 0;
    _reconnectTimer?.cancel();
    await _teardownClient();
    if (!_disposed && _foreground) {
      await _connectInternal();
    }
  }

  Future<void> _connectInternal() async {
    if (_disposed || _connecting || !_foreground) return;
    if (_client?.connectionStatus?.state == MqttConnectionState.connected) {
      return;
    }

    _connecting = true;
    _emitHealth(MqttLinkStatus.connecting, error: null);

    try {
      final creds = await _credRepo.resolve(deviceId: _activeDeviceId);
      if (_disposed || !_foreground) return;

      if (creds == null) {
        _emitHealth(
          MqttLinkStatus.unconfigured,
          error:
              'Configure MQTT broker credentials in Device Tools or deploy mqtt-token Edge Function.',
        );
        return;
      }

      await _teardownClient();

      final clientId =
          'keravolt_${_activeDeviceId}_${DateTime.now().millisecondsSinceEpoch % 100000}';
      final client = MqttServerClient.withPort(
        creds.host,
        clientId,
        creds.port,
      );
      client.secure = true;
      client.securityContext = SecurityContext.defaultContext;
      // Strict TLS certificate validation (never accept untrusted certificates)
      client.onBadCertificate = (_) => false;
      client.keepAlivePeriod = 20;
      client.connectTimeoutPeriod = 10000;
      client.logging(on: false);
      client.autoReconnect = false;

      client.onDisconnected = () {
        if (_disposed || _client != client) return;
        _scheduleReconnect('Broker disconnected');
      };

      client.connectionMessage = MqttConnectMessage()
          .withClientIdentifier(clientId)
          .authenticateAs(creds.username, creds.password)
          .startClean();

      _client = client;
      await client.connect().timeout(const Duration(seconds: 12));
      if (_disposed || _client != client) {
        client.disconnect();
        return;
      }

      if (client.connectionStatus?.state == MqttConnectionState.connected) {
        _backoffAttempt = 0;
        final now = DateTime.now();
        _recordReconnectTimestamp(now);
        _health = MqttHealthSnapshot(
          status: MqttLinkStatus.connected,
          brokerHost: creds.host,
          credentialOrigin: creds.origin,
          reconnectCount:
              _health.reconnectCount +
              (_health.lastConnectedAt != null ? 1 : 0),
          recentReconnects: _recentReconnectTimestamps.length,
          messageCount: _health.messageCount,
          malformedCount: _health.malformedCount,
          duplicateCount: _health.duplicateCount,
          lastConnectedAt: now,
          lastMessageAt: _health.lastMessageAt,
        );
        onHealthChanged(_health);

        client.subscribe(creds.topic, MqttQos.atMostOnce);
        _updatesSub = client.updates?.listen(_handleMessages);
      } else {
        _scheduleReconnect('MQTT handshake did not complete');
      }
    } catch (e) {
      if (!_disposed) {
        _scheduleReconnect(_sanitizeError(e));
      }
    } finally {
      _connecting = false;
    }
  }

  void _handleMessages(List<MqttReceivedMessage<MqttMessage>> messages) {
    if (_disposed) return;
    for (final msg in messages) {
      final payload = msg.payload;
      if (payload is! MqttPublishMessage) continue;
      final text = MqttPublishPayload.bytesToStringAsString(
        payload.payload.message,
      );

      try {
        final decoded = jsonDecode(text);
        if (decoded is! Map<String, dynamic>) {
          _incrementMalformed();
          continue;
        }
        final devId = decoded['device_id']?.toString();
        if (devId != null && devId != _activeDeviceId) continue;

        final age = (decoded['sample_age_ms'] as num?)?.toInt() ?? 0;
        if (age < 0 || age > 30000) {
          _incrementMalformed();
          continue;
        }

        final packetTime = DateTime.now().toUtc().subtract(
          Duration(milliseconds: age),
        );
        final seq =
            (decoded['seq'] ?? decoded['packet_seq'] ?? decoded['sequence'])
                as int?;

        // Duplicate / out-of-order guard
        if (seq != null && _lastSeq != null && seq == _lastSeq) {
          _incrementDuplicate();
          continue;
        }
        if (seq == null &&
            _lastPacketTime != null &&
            packetTime.isBefore(
              _lastPacketTime!.subtract(const Duration(milliseconds: 1500)),
            )) {
          _incrementDuplicate();
          continue;
        }

        _lastSeq = seq;
        _lastPacketTime = packetTime;

        decoded['created_at'] = packetTime.toIso8601String();
        decoded['wifi_rssi'] ??= getFallbackWifiRssi();
        final telemetry = SolarTelemetry.fromJson(decoded, transport: 'mqtt');
        if (!telemetry.hasAnyReading) {
          _incrementMalformed();
          continue;
        }

        _health = MqttHealthSnapshot(
          status: MqttLinkStatus.connected,
          brokerHost: _health.brokerHost,
          credentialOrigin: _health.credentialOrigin,
          reconnectCount: _health.reconnectCount,
          recentReconnects: _recentReconnectTimestamps.length,
          messageCount: _health.messageCount + 1,
          malformedCount: _health.malformedCount,
          duplicateCount: _health.duplicateCount,
          lastConnectedAt: _health.lastConnectedAt,
          lastMessageAt: DateTime.now(),
        );
        onHealthChanged(_health);
        onTelemetry(telemetry);
      } catch (_) {
        _incrementMalformed();
      }
    }
  }

  void _incrementMalformed() {
    _health = MqttHealthSnapshot(
      status: _health.status,
      brokerHost: _health.brokerHost,
      credentialOrigin: _health.credentialOrigin,
      reconnectCount: _health.reconnectCount,
      recentReconnects: _recentReconnectTimestamps.length,
      messageCount: _health.messageCount,
      malformedCount: _health.malformedCount + 1,
      duplicateCount: _health.duplicateCount,
      lastConnectedAt: _health.lastConnectedAt,
      lastMessageAt: _health.lastMessageAt,
      lastError: _health.lastError,
    );
    onHealthChanged(_health);
  }

  void _incrementDuplicate() {
    _health = MqttHealthSnapshot(
      status: _health.status,
      brokerHost: _health.brokerHost,
      credentialOrigin: _health.credentialOrigin,
      reconnectCount: _health.reconnectCount,
      recentReconnects: _recentReconnectTimestamps.length,
      messageCount: _health.messageCount,
      malformedCount: _health.malformedCount,
      duplicateCount: _health.duplicateCount + 1,
      lastConnectedAt: _health.lastConnectedAt,
      lastMessageAt: _health.lastMessageAt,
      lastError: _health.lastError,
    );
    onHealthChanged(_health);
  }

  void _recordReconnectTimestamp(DateTime now) {
    _recentReconnectTimestamps.add(now);
    _recentReconnectTimestamps.removeWhere(
      (t) => now.difference(t) > const Duration(minutes: 5),
    );
  }

  void _scheduleReconnect(String reason) {
    if (_disposed || !_foreground) return;
    _reconnectTimer?.cancel();
    final expSec = math.min(
      60,
      2 * math.pow(2, math.min(5, _backoffAttempt)).toInt(),
    );
    final jitterMs = _rand.nextInt(1200);
    _backoffAttempt++;
    _emitHealth(MqttLinkStatus.backoffWaiting, error: reason);
    _reconnectTimer = Timer(
      Duration(seconds: expSec, milliseconds: jitterMs),
      () {
        if (!_disposed && _foreground) _connectInternal();
      },
    );
  }

  String _sanitizeError(Object e) {
    final text = e.toString();
    // Never leak credentials if present in exception details
    if (text.toLowerCase().contains('password') || text.contains('@')) {
      return 'MQTT connection failed';
    }
    if (kDebugMode) return text.split('\n').first;
    return 'Unable to reach MQTT broker';
  }

  void _emitHealth(MqttLinkStatus status, {String? error}) {
    _health = MqttHealthSnapshot(
      status: status,
      brokerHost: _health.brokerHost,
      credentialOrigin: _health.credentialOrigin,
      reconnectCount: _health.reconnectCount,
      recentReconnects: _recentReconnectTimestamps.length,
      messageCount: _health.messageCount,
      malformedCount: _health.malformedCount,
      duplicateCount: _health.duplicateCount,
      lastConnectedAt: _health.lastConnectedAt,
      lastMessageAt: _health.lastMessageAt,
      lastError: error ?? _health.lastError,
    );
    onHealthChanged(_health);
  }

  Future<void> _teardownClient() async {
    await _updatesSub?.cancel();
    _updatesSub = null;
    final old = _client;
    _client = null;
    try {
      old?.disconnect();
    } catch (_) {}
  }

  Future<void> dispose() async {
    _disposed = true;
    _reconnectTimer?.cancel();
    await _teardownClient();
  }
}
