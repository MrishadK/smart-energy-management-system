import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain/models/solar_telemetry.dart';
import '../providers/ota_session_provider.dart';

const homeServiceUuid = 'a9e10000-4b65-7261-766f-6c7400000001';
const homeControlUuid = 'a9e10002-4b65-7261-766f-6c7400000001';
const homeTelemetryUuid = 'a9e10001-4b65-7261-766f-6c7400000001';

enum BleLinkStatus {
  disabled,
  adapterOff,
  permissionDenied,
  scanning,
  connecting,
  connected,
  backoffWaiting,
  disconnected,
}

class BleHealthSnapshot {
  final BleLinkStatus status;
  final String? deviceId;
  final int reconnectCount;
  final int packetsDecoded;
  final int packetsDropped;
  final DateTime? lastPacketAt;
  final String? message;

  const BleHealthSnapshot({
    this.status = BleLinkStatus.disabled,
    this.deviceId,
    this.reconnectCount = 0,
    this.packetsDecoded = 0,
    this.packetsDropped = 0,
    this.lastPacketAt,
    this.message,
  });
}

class BleHealthNotifier extends Notifier<BleHealthSnapshot> {
  @override
  BleHealthSnapshot build() => const BleHealthSnapshot();
  void update(BleHealthSnapshot next) => state = next;
}

final bleHealthProvider =
    NotifierProvider<BleHealthNotifier, BleHealthSnapshot>(
      BleHealthNotifier.new,
    );

class HomeBleCommandNotifier extends Notifier<BluetoothCharacteristic?> {
  @override
  BluetoothCharacteristic? build() => null;

  void setCharacteristic(BluetoothCharacteristic? value) => state = value;
}

final homeBleCommandProvider =
    NotifierProvider<HomeBleCommandNotifier, BluetoothCharacteristic?>(
      HomeBleCommandNotifier.new,
    );

/// Reassembles the firmware's 20-byte ATT frames with sequence mismatch recovery
/// and stale partial-frame eviction. Never emits partial or corrupt JSON.
class HomeBleDecoder {
  int? _sequence;
  int _count = 0;
  DateTime? _frameStartedAt;
  final _parts = <int, List<int>>{};

  int decodedPackets = 0;
  int droppedPackets = 0;

  Map<String, dynamic>? add(List<int> bytes, {DateTime? now}) {
    final ts = now ?? DateTime.now();
    if (bytes.length < 5 || bytes[0] != 0xa1) {
      droppedPackets++;
      return null;
    }

    final seq = bytes[1];
    final index = bytes[2];
    final count = bytes[3];
    // ESP32 V6.2 liveJSON emits up to ~1,400 bytes (~88 x 16-byte frames; firmware allows up to 255).
    if (count == 0 || count > 255 || index >= count) {
      droppedPackets++;
      _resetFrame();
      return null;
    }

    // Evict stale incomplete frame (> 6 seconds old) so multi-frame V6.2 bursts finish cleanly.
    if (_frameStartedAt != null &&
        ts.difference(_frameStartedAt!).inMilliseconds > 6000) {
      if (_parts.isNotEmpty) droppedPackets++;
      _resetFrame();
    }

    if (seq != _sequence || count != _count || index == 0) {
      if (_parts.isNotEmpty && _parts.length < _count) {
        droppedPackets++;
      }
      _parts.clear();
      _sequence = seq;
      _count = count;
      _frameStartedAt = ts;
    }

    _parts[index] = bytes.sublist(4);
    if (_parts.length != count) return null;

    try {
      final full = <int>[
        for (var i = 0; i < count; i++)
          if (_parts.containsKey(i)) ..._parts[i]!,
      ];
      if (full.isEmpty) {
        droppedPackets++;
        return null;
      }
      final json = jsonDecode(utf8.decode(full));
      if (json is Map<String, dynamic>) {
        decodedPackets++;
        return json;
      }
      droppedPackets++;
      return null;
    } catch (_) {
      droppedPackets++;
      return null;
    } finally {
      _resetFrame();
    }
  }

  void _resetFrame() {
    _parts.clear();
    _sequence = null;
    _count = 0;
    _frameStartedAt = null;
  }
}

const _kLastBleRemoteId = 'last_keravolt_ble_remote_id';

/// Resilient BLE telemetry stream with automatic reconnection, adapter/permission
/// handling, exponential backoff with jitter, and clean resource teardown.
final homeBleProvider = StreamProvider.autoDispose<SolarTelemetry>((
  ref,
) async* {
  final controller = StreamController<SolarTelemetry>();
  final healthNotifier = ref.read(bleHealthProvider.notifier);
  final commandState = ref.read(homeBleCommandProvider.notifier);
  final rand = math.Random();

  var disposed = false;
  var activeConnecting = false;
  BluetoothDevice? connectedDevice;
  StreamSubscription? packetsSub;
  StreamSubscription? connSub;
  StreamSubscription? adapterSub;
  int backoffAttempt = 0;
  int reconnectCount = 0;
  int directConnectFailures = 0;
  DateTime? lastPacketAt;
  final decoder = HomeBleDecoder();

  void setHealth(BleLinkStatus status, {String? deviceId, String? message}) {
    if (disposed) return;
    healthNotifier.update(
      BleHealthSnapshot(
        status: status,
        deviceId: deviceId,
        reconnectCount: reconnectCount,
        packetsDecoded: decoder.decodedPackets,
        packetsDropped: decoder.droppedPackets,
        lastPacketAt: lastPacketAt,
        message: message,
      ),
    );
  }

  bool isKeravoltDevice(BluetoothDevice device, {AdvertisementData? adv}) {
    final matchesUuid =
        adv?.serviceUuids.any(
          (u) => u.toString().toLowerCase() == homeServiceUuid,
        ) ??
        false;
    final advName = (adv?.advName ?? '').trim().toLowerCase();
    final platformName = device.platformName.trim().toLowerCase();
    return matchesUuid ||
        advName == 'keravolt_gateway' ||
        advName.contains('keravolt') ||
        platformName == 'keravolt_gateway' ||
        platformName.contains('keravolt');
  }

  Future<void> teardownConnection() async {
    await adapterSub?.cancel();
    adapterSub = null;
    await packetsSub?.cancel();
    packetsSub = null;
    await connSub?.cancel();
    connSub = null;
    commandState.setCharacteristic(null);
    final dev = connectedDevice;
    connectedDevice = null;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    if (dev != null) {
      try {
        await dev.disconnect();
      } catch (_) {}
    }
  }

  ref.onDispose(() {
    disposed = true;
    unawaited(teardownConnection());
    if (!controller.isClosed) unawaited(controller.close());
    healthNotifier.update(
      const BleHealthSnapshot(status: BleLinkStatus.disabled),
    );
  });

  Future<void> connectLoop() async {
    while (!disposed && !controller.isClosed) {
      if (activeConnecting) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        continue;
      }
      // Do not compete with BLE OTA transfers over the ESP32 single-client GATT link.
      if (ref.read(otaSessionProvider).isBusy) {
        setHealth(
          BleLinkStatus.backoffWaiting,
          message: 'Paused while firmware OTA update is running...',
        );
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      activeConnecting = true;
      try {
        // 1. Check Android BLE permissions cleanly
        if (Platform.isAndroid) {
          final statuses = await [
            Permission.bluetoothScan,
            Permission.bluetoothConnect,
          ].request();
          final denied = statuses.values.any(
            (s) => s.isDenied || s.isPermanentlyDenied || s.isRestricted,
          );
          if (denied) {
            setHealth(
              BleLinkStatus.permissionDenied,
              message:
                  'Bluetooth permissions denied. Grant Nearby Devices permission in system settings.',
            );
            activeConnecting = false;
            await Future<void>.delayed(const Duration(seconds: 10));
            continue;
          }
        }
        if (disposed) return;

        // 2. Ensure Bluetooth adapter is ON
        final currentAdapter = await FlutterBluePlus.adapterState.first;
        if (currentAdapter != BluetoothAdapterState.on) {
          setHealth(
            BleLinkStatus.adapterOff,
            message: 'Bluetooth is turned off. Waiting for adapter...',
          );
          await FlutterBluePlus.adapterState
              .where((s) => s == BluetoothAdapterState.on)
              .first;
          if (disposed) return;
        }

        // 3. Reuse already OS-connected / bonded Keravolt_Gateway first.
        // ESP32 stops advertising while connected, so scanning alone will miss it!
        final prefs = await SharedPreferences.getInstance();
        final savedRemoteId = prefs.getString(_kLastBleRemoteId);
        BluetoothDevice? target;

        try {
          final existing = <BluetoothDevice>[
            ...FlutterBluePlus.connectedDevices,
            ...await FlutterBluePlus.systemDevices([Guid(homeServiceUuid)]),
          ];
          for (final dev in existing) {
            final matchesSaved =
                savedRemoteId != null &&
                savedRemoteId.isNotEmpty &&
                dev.remoteId.str.toUpperCase() == savedRemoteId.toUpperCase();
            if (isKeravoltDevice(dev) || matchesSaved) {
              target = dev;
              setHealth(
                BleLinkStatus.connecting,
                deviceId: dev.remoteId.str,
                message: 'Reusing active Bluetooth link...',
              );
              if (!dev.isConnected) {
                await dev.connect(
                  autoConnect: false,
                  timeout: const Duration(seconds: 8),
                );
              }
              break;
            }
          }
        } catch (_) {
          target = null;
        }

        // 4. Try known last remoteId directly before full scan
        if (target == null &&
            savedRemoteId != null &&
            savedRemoteId.isNotEmpty &&
            directConnectFailures < 2) {
          setHealth(
            BleLinkStatus.connecting,
            deviceId: savedRemoteId,
            message: 'Reconnecting to known gateway...',
          );
          try {
            final candidate = BluetoothDevice.fromId(savedRemoteId);
            await candidate.connect(
              autoConnect: false,
              timeout: const Duration(seconds: 8),
            );
            target = candidate;
            directConnectFailures = 0;
          } catch (_) {
            directConnectFailures++;
            target = null;
            if (directConnectFailures >= 2) {
              await prefs.remove(_kLastBleRemoteId);
            }
          }
        }

        // 5. Scan if direct reconnect failed or no saved device
        if (target == null) {
          setHealth(
            BleLinkStatus.scanning,
            message: 'Scanning for Keravolt_Gateway...',
          );
          final scanCompleter = Completer<BluetoothDevice>();
          StreamSubscription? scanSub;
          scanSub = FlutterBluePlus.onScanResults.listen((results) {
            for (final r in results) {
              if (isKeravoltDevice(r.device, adv: r.advertisementData) &&
                  !scanCompleter.isCompleted) {
                scanCompleter.complete(r.device);
                break;
              }
            }
          });

          try {
            await FlutterBluePlus.startScan(
              timeout: const Duration(seconds: 12),
              androidUsesFineLocation: false,
            );
            // Also inspect cached scan results immediately in case device was already seen.
            for (final r in FlutterBluePlus.lastScanResults) {
              if (isKeravoltDevice(r.device, adv: r.advertisementData) &&
                  !scanCompleter.isCompleted) {
                scanCompleter.complete(r.device);
                break;
              }
            }
            target = await scanCompleter.future.timeout(
              const Duration(seconds: 13),
            );
          } finally {
            await scanSub.cancel();
            try {
              await FlutterBluePlus.stopScan();
            } catch (_) {}
          }

          if (disposed) return;
          setHealth(
            BleLinkStatus.connecting,
            deviceId: target.remoteId.str,
            message: 'Connecting to ${target.remoteId.str}...',
          );
          await target.connect(
            autoConnect: false,
            timeout: const Duration(seconds: 10),
          );
        }

        if (disposed) {
          await target.disconnect();
          return;
        }

        connectedDevice = target;
        directConnectFailures = 0;
        await prefs.setString(_kLastBleRemoteId, target.remoteId.str);

        // Give Android GATT cache a short settle window after connecting.
        await Future<void>.delayed(const Duration(milliseconds: 300));
        if (disposed) return;

        // Only request MTU 247 if current MTU is smaller (flutter_blue_plus auto-requests 512 on Android).
        if (Platform.isAndroid && target.mtuNow < 247) {
          try {
            await target.requestMtu(247).timeout(const Duration(seconds: 4));
          } catch (_) {}
        }

        // 6. Discover services & restore characteristics/notifications
        final services = await target.discoverServices();
        BluetoothCharacteristic? telemetryChar;
        BluetoothCharacteristic? controlChar;

        for (final service in services) {
          if (service.uuid.toString().toLowerCase() != homeServiceUuid) {
            continue;
          }
          for (final c in service.characteristics) {
            final uuid = c.uuid.toString().toLowerCase();
            if (uuid == homeTelemetryUuid) telemetryChar = c;
            if (uuid == homeControlUuid) controlChar = c;
          }
        }

        if (telemetryChar == null) {
          throw StateError('Live BLE telemetry characteristic missing');
        }

        final disconnectedCompleter = Completer<void>();
        adapterSub = FlutterBluePlus.adapterState.listen((state) {
          if (state != BluetoothAdapterState.on &&
              !disconnectedCompleter.isCompleted) {
            disconnectedCompleter.complete();
          }
        });
        connSub = target.connectionState.listen((state) {
          if (state == BluetoothConnectionState.disconnected &&
              !disconnectedCompleter.isCompleted) {
            disconnectedCompleter.complete();
          }
        });

        packetsSub = telemetryChar.onValueReceived.listen((bytes) {
          if (disposed || controller.isClosed) return;
          final json = decoder.add(bytes);
          if (json == null) return;
          if (json['device_id'] != null &&
              json['device_id'].toString().trim() != 'ESP32_MAIN_GATEWAY') {
            setHealth(
              BleLinkStatus.connected,
              deviceId: target?.remoteId.str,
              message:
                  'Connected, skipped packet from ${json['device_id']} (expected ESP32_MAIN_GATEWAY).',
            );
            return;
          }
          final age = (json['sample_age_ms'] as num?)?.toInt() ?? 0;
          if (age < 0 || age > 30000) return;
          json['created_at'] = DateTime.now()
              .toUtc()
              .subtract(Duration(milliseconds: age))
              .toIso8601String();
          final reading = SolarTelemetry.fromJson(json, transport: 'ble');
          lastPacketAt = DateTime.now();
          setHealth(
            BleLinkStatus.connected,
            deviceId: target?.remoteId.str,
            message:
                'Live via BLE · ${decoder.decodedPackets} pkts (${decoder.droppedPackets} dropped)',
          );
          controller.add(reading);
        }, onError: (_) {});

        try {
          await telemetryChar.setNotifyValue(true);
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 350));
          await telemetryChar.setNotifyValue(true);
        }
        if (!disposed) commandState.setCharacteristic(controlChar);

        backoffAttempt = 0;
        if (reconnectCount > 0 || savedRemoteId != null) {
          reconnectCount++;
        }
        setHealth(
          BleLinkStatus.connected,
          deviceId: target.remoteId.str,
          message: decoder.decodedPackets > 0
              ? 'Live via BLE · ${decoder.decodedPackets} pkts'
              : 'Connected, waiting for live BLE packets...',
        );
        activeConnecting = false;

        // Wait until disconnected or disposed
        await disconnectedCompleter.future;
      } catch (e) {
        if (!disposed) {
          final expSec = math.min(
            30,
            2 * math.pow(2, math.min(4, backoffAttempt)).toInt(),
          );
          final jitterMs = rand.nextInt(1000);
          backoffAttempt++;
          reconnectCount++;
          setHealth(
            BleLinkStatus.backoffWaiting,
            message: 'BLE reconnecting in ${expSec}s... ($e)',
          );
          await teardownConnection();
          activeConnecting = false;
          await Future<void>.delayed(
            Duration(seconds: expSec, milliseconds: jitterMs),
          );
          continue;
        }
      }
      activeConnecting = false;
      if (!disposed) {
        await teardownConnection();
      }
    }
  }

  unawaited(connectLoop());
  yield* controller.stream;
});
