import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

const _service = 'a9e10000-4b65-7261-766f-6c7400000001';
const _command = 'a9e10003-4b65-7261-766f-6c7400000001';
const _status = 'a9e10004-4b65-7261-766f-6c7400000001';
const _info = 'a9e10005-4b65-7261-766f-6c7400000001';
const _maxImage = 2031616;

class BleOtaStatus {
  final int state, error, received, total, capacity;
  final Uint8List nonce;
  BleOtaStatus(List<int> raw)
    : state = raw[1],
      error = raw[2],
      received = ByteData.sublistView(
        Uint8List.fromList(raw),
      ).getUint32(4, Endian.little),
      total = ByteData.sublistView(
        Uint8List.fromList(raw),
      ).getUint32(8, Endian.little),
      capacity = ByteData.sublistView(
        Uint8List.fromList(raw),
      ).getUint32(12, Endian.little),
      nonce = Uint8List.fromList(raw.sublist(16, 32));
  static BleOtaStatus parse(List<int> raw) {
    if (raw.length != 32 || raw[0] != 1) {
      throw StateError('Unsupported BLE OTA protocol');
    }
    return BleOtaStatus(raw);
  }

  String get errorLabel =>
      const <int, String>{
        1: 'Authorization failed',
        2: 'Invalid image size',
        3: 'Flash/image validation failed',
        4: 'Offset mismatch',
        5: 'SHA-256 mismatch',
        6: 'Transfer timeout',
        7: 'BLE disconnected',
        8: 'Cancelled',
        9: 'Protocol error',
        10: 'Busy',
      }[error] ??
      'Device error $error';
}

class BleOtaProgress {
  final int bytes, total;
  final double bytesPerSecond; // rolling current rate
  final double averageBytesPerSecond;
  final double peakBytesPerSecond;
  final int otaCapacityBytes;
  final Duration? estimatedRemaining;
  final String stage;
  const BleOtaProgress(
    this.bytes,
    this.total,
    this.bytesPerSecond,
    this.stage, {
    this.averageBytesPerSecond = 0,
    this.peakBytesPerSecond = 0,
    this.otaCapacityBytes = 0,
    this.estimatedRemaining,
  });
  double get fraction => total == 0 ? 0 : bytes / total;
}

class BleOtaResult {
  final String before, after;
  final bool bootVerified, expectedVersionMatched;
  final int bytesTransferred;
  final int otaCapacityBytes;
  final double averageBytesPerSecond;
  final double peakBytesPerSecond;
  final Duration elapsed;
  const BleOtaResult(
    this.before,
    this.after,
    this.bootVerified,
    this.expectedVersionMatched, {
    this.bytesTransferred = 0,
    this.otaCapacityBytes = 0,
    this.averageBytesPerSecond = 0,
    this.peakBytesPerSecond = 0,
    this.elapsed = Duration.zero,
  });
}

class BleGatewayProbeInfo {
  final String version;
  final String bootId;
  final int otaCapacityBytes;
  const BleGatewayProbeInfo({
    required this.version,
    required this.bootId,
    required this.otaCapacityBytes,
  });
}

/// Uses a dedicated connection. Suspend the legacy live BLE provider first;
/// its 25s stream timeout would otherwise disconnect during an update.
/// No credentials are stored here. The owner enters the private 64-hex OTA key.
class BleFirmwareUpdater {
  bool _cancel = false, _running = false;
  bool get isRunning => _running;
  void cancel() => _cancel = true;
  void _checkCancel() {
    if (_cancel) throw StateError('Cancelled by user');
  }

  Future<BleGatewayProbeInfo> probeGatewayInfo(BluetoothDevice device) async {
    if (_running) throw StateError('Update in progress');
    try {
      await _connect(device);
      final chars = await _chars(device);
      final rawInfo = utf8.decode(
        await chars[_info]!.read().timeout(const Duration(seconds: 10)),
      );
      final st = await _read(chars[_status]!);
      final parts = rawInfo.split('|');
      return BleGatewayProbeInfo(
        version: parts.isNotEmpty ? parts.first.trim() : rawInfo,
        bootId: parts.length >= 2 ? parts[1].trim() : '',
        otaCapacityBytes: st.capacity,
      );
    } finally {
      try {
        await device.disconnect();
      } catch (_) {}
    }
  }

  Future<BluetoothDevice> findGateway() async {
    if (Platform.isAndroid) {
      final p = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();
      if (p.values.any((s) => !s.isGranted)) {
        throw StateError('Bluetooth permissions required');
      }
    }
    await FlutterBluePlus.adapterState
        .where((s) => s == BluetoothAdapterState.on)
        .first
        .timeout(const Duration(seconds: 12));
    final devices = <String, BluetoothDevice>{};
    final sub = FlutterBluePlus.onScanResults.listen((results) {
      for (final r in results) {
        if (r.advertisementData.serviceUuids.any(
          (u) => u.toString().toLowerCase() == _service,
        )) {
          devices[r.device.remoteId.toString()] = r.device;
        }
      }
    });
    try {
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 6),
        androidUsesFineLocation: false,
      );
      await Future<void>.delayed(const Duration(seconds: 7));
    } finally {
      await FlutterBluePlus.stopScan();
      await sub.cancel();
    }
    if (devices.length != 1) {
      throw StateError(
        'Expected exactly one gateway; found ${devices.length}. Switch off other gateways or move closer.',
      );
    }
    return devices.values.single;
  }

  Future<Map<String, BluetoothCharacteristic>> _chars(
    BluetoothDevice device,
  ) async {
    final services = await device.discoverServices();
    final out = <String, BluetoothCharacteristic>{};
    for (final s in services) {
      if (s.uuid.toString().toLowerCase() != _service) continue;
      for (final c in s.characteristics) {
        out[c.uuid.toString().toLowerCase()] = c;
      }
    }
    if (!out.containsKey(_command) ||
        !out.containsKey(_status) ||
        !out.containsKey(_info)) {
      throw StateError('V6 BLE OTA service missing. First install V6 via USB.');
    }
    return out;
  }

  Future<void> _connect(BluetoothDevice device) async {
    await device.connect(timeout: const Duration(seconds: 15));
    if (Platform.isAndroid) {
      try {
        await device.requestMtu(247);
      } catch (_) {
        /* check actual MTU below */
      }
    }
  }

  Future<BleOtaStatus> _read(BluetoothCharacteristic c) async =>
      BleOtaStatus.parse(await c.read().timeout(const Duration(seconds: 15)));
  Future<void> _write(BluetoothCharacteristic c, List<int> bytes) async {
    await c
        .write(bytes, withoutResponse: false)
        .timeout(const Duration(seconds: 20));
  }

  Future<BleOtaStatus> _wait(
    BluetoothCharacteristic c,
    bool Function(BleOtaStatus) predicate, {
    Duration timeout = const Duration(seconds: 30),
    bool ignorePreviousError = false,
  }) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < timeout) {
      _checkCancel();
      final s = await _read(c);
      if (s.state == 3 && !ignorePreviousError) throw StateError(s.errorLabel);
      if (predicate(s)) return s;
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    throw TimeoutException('No firmware ACK');
  }

  Uint8List _u32(int v) {
    final d = ByteData(4)..setUint32(0, v, Endian.little);
    return d.buffer.asUint8List();
  }

  Uint8List _key(String hex) {
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(hex)) {
      throw ArgumentError('Enter the 64-hex BLE OTA secret');
    }
    return Uint8List.fromList(
      List.generate(
        32,
        (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16),
      ),
    );
  }

  Future<BleOtaResult> install({
    required BluetoothDevice device,
    required Uint8List image,
    required String secretHex,
    required String expectedVersion,
    required void Function(BleOtaProgress) onProgress,
  }) async {
    if (_running) throw StateError('An update is already running');
    if (image.length < 1024 || image.length > _maxImage || image[0] != 0xe9) {
      throw ArgumentError(
        'Select a classic ESP32 application .ino.bin, not a merged image, ZIP or partition file',
      );
    }
    final key = _key(secretHex.trim());
    _running = true;
    _cancel = false;
    BluetoothCharacteristic? command;
    bool started = false, finishSent = false;
    final clock = Stopwatch();
    try {
      onProgress(BleOtaProgress(0, image.length, 0, 'Connecting securely'));
      await _connect(device);
      final chars = await _chars(device);
      final cmd = chars[_command]!;
      command = cmd;
      final status = chars[_status]!;
      final before = utf8.decode(await chars[_info]!.read());
      final mtu = device.mtuNow;
      // START is 69 bytes, so ATT MTU >=72 is required.
      if (mtu < 72) {
        throw StateError(
          'Negotiated BLE MTU $mtu is too small (need at least 72).',
        );
      }
      final initial = await _read(status);
      if (initial.state == 1 || initial.state == 2) {
        throw StateError('Device already updating or restarting');
      }
      if (image.length > initial.capacity) {
        throw StateError('Firmware exceeds inactive OTA slot');
      }
      onProgress(
        BleOtaProgress(
          0,
          image.length,
          0,
          'Authenticating OTA session',
          otaCapacityBytes: initial.capacity,
        ),
      );
      final digest = sha256.convert(image).bytes, size = _u32(image.length);
      final mac = Hmac(sha256, key).convert([
        ...ascii.encode('KVOTA1'),
        ...initial.nonce,
        ...size,
        ...digest,
      ]).bytes;
      key.fillRange(0, key.length, 0);
      _checkCancel();
      started = true;
      await _write(cmd, [1, ...size, ...digest, ...mac]);
      // The old status can be ERROR from an earlier attempt. Only a new nonce identifies a processed START.
      final ack = await _wait(
        status,
        (s) => !_same(s.nonce, initial.nonce) && (s.state == 1 || s.state == 3),
        ignorePreviousError: true,
        timeout: const Duration(seconds: 40),
      );
      if (ack.state != 1) throw StateError(ack.errorLabel);
      if (ack.total != image.length || ack.received != 0) {
        throw StateError('Unexpected start ACK');
      }
      int offset = 0;
      final chunk = math.min(239, mtu - 8);
      clock.start();
      var peakBps = 0.0;
      var lastSampleMs = 0;
      var lastSampleBytes = 0;
      var currentBps = 0.0;
      while (offset < image.length) {
        _checkCancel();
        final end = math.min(image.length, offset + chunk);
        await _write(cmd, [2, ..._u32(offset), ...image.sublist(offset, end)]);
        final s = await _wait(status, (s) => s.state == 1 && s.received >= end);
        if (s.received != end || s.total != image.length) {
          throw StateError('Unexpected transfer ACK');
        }
        offset = end;
        final elapsedMs = math.max(1, clock.elapsedMilliseconds);
        final avgBps = offset * 1000.0 / elapsedMs;
        final winMs = elapsedMs - lastSampleMs;
        if (winMs >= 400 || offset == image.length) {
          currentBps = (offset - lastSampleBytes) * 1000.0 / math.max(1, winMs);
          if (currentBps > peakBps) peakBps = currentBps;
          lastSampleMs = elapsedMs;
          lastSampleBytes = offset;
        }
        if (avgBps > peakBps) peakBps = avgBps;
        final speedForEta = currentBps > 100 ? currentBps : avgBps;
        final remSec = speedForEta > 50
            ? (image.length - offset) / speedForEta
            : null;
        onProgress(
          BleOtaProgress(
            offset,
            image.length,
            currentBps > 0 ? currentBps : avgBps,
            'Transferring',
            averageBytesPerSecond: avgBps,
            peakBytesPerSecond: peakBps,
            otaCapacityBytes: initial.capacity,
            estimatedRemaining: remSec != null
                ? Duration(seconds: remSec.ceil())
                : null,
          ),
        );
      }
      final finalElapsed = clock.elapsed;
      final avgFinal =
          offset * 1000.0 / math.max(1, finalElapsed.inMilliseconds);
      _checkCancel();
      onProgress(
        BleOtaProgress(
          offset,
          image.length,
          avgFinal,
          'Verifying SHA-256 and image',
          averageBytesPerSecond: avgFinal,
          peakBytesPerSecond: peakBps,
          otaCapacityBytes: initial.capacity,
        ),
      );
      finishSent = true;
      await _write(cmd, [3]);
      await _wait(
        status,
        (s) => s.state == 2,
        timeout: const Duration(seconds: 30),
      );
      onProgress(
        BleOtaProgress(
          offset,
          image.length,
          0,
          'Image accepted; awaiting reboot',
          averageBytesPerSecond: avgFinal,
          peakBytesPerSecond: peakBps,
          otaCapacityBytes: initial.capacity,
        ),
      );
      // Device restarts after a short grace period. Avoid claiming a successful boot from upload alone.
      try {
        await device.disconnect();
      } catch (_) {}
      await Future<void>.delayed(const Duration(seconds: 6));
      String after = '';
      try {
        await _connect(device);
        final next = await _chars(device);
        after = utf8.decode(await next[_info]!.read());
      } catch (_) {
        /* report accepted image but unverified reboot */
      }
      final verified =
          after.isNotEmpty &&
          after != before &&
          after.split('|').length == 2 &&
          before.split('|').length == 2 &&
          after.split('|')[1] != before.split('|')[1];
      final versionMatched =
          verified && after.split('|').first == expectedVersion.trim();
      return BleOtaResult(
        before,
        after,
        verified,
        versionMatched,
        bytesTransferred: offset,
        otaCapacityBytes: initial.capacity,
        averageBytesPerSecond: avgFinal,
        peakBytesPerSecond: peakBps,
        elapsed: finalElapsed,
      );
    } catch (e) {
      if (started && !finishSent && command != null) {
        try {
          await _write(command, [4]);
        } catch (_) {}
      }
      if (finishSent) {
        throw StateError(
          'Finalization result uncertain. Check boot ID and firmware version before retrying. $e',
        );
      }
      rethrow;
    } finally {
      key.fillRange(0, key.length, 0);
      try {
        await device.disconnect();
      } catch (_) {}
      _running = false;
    }
  }

  bool _same(List<int> a, List<int> b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => a[i] == b[i]).every((x) => x);
}
