import 'dart:async';
import 'dart:convert';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// BLE UUIDs matching the ESP32 firmware GATT server
const kWifiProvServiceUuid = '4fafc201-1fb5-459e-8fcc-c5c9c331914b';
const kWifiSsidCharUuid = 'beb5483e-36e1-4688-b7f5-ea07361b26a8';
const kWifiPassCharUuid = 'beb5483f-36e1-4688-b7f5-ea07361b26a8';
const kWifiStatusCharUuid = 'beb54840-36e1-4688-b7f5-ea07361b26a8';
const kWifiCmdCharUuid = 'beb54841-36e1-4688-b7f5-ea07361b26a8';

/// Provisioning states
enum ProvisioningStatus {
  idle,
  scanning,
  connecting,
  discovering,
  sendingCredentials,
  waitingForDevice,
  success,
  failed,
}

/// BLE scan result model
class KeravoltDevice {
  final BluetoothDevice device;
  final String name;
  final int rssi;

  const KeravoltDevice({
    required this.device,
    required this.name,
    required this.rssi,
  });
}

/// BLE provisioning state
class BleProvisioningState {
  final ProvisioningStatus status;
  final List<KeravoltDevice> discoveredDevices;
  final KeravoltDevice? connectedDevice;
  final String? errorMessage;
  final String? deviceId;

  const BleProvisioningState({
    this.status = ProvisioningStatus.idle,
    this.discoveredDevices = const [],
    this.connectedDevice,
    this.errorMessage,
    this.deviceId,
  });

  BleProvisioningState copyWith({
    ProvisioningStatus? status,
    List<KeravoltDevice>? discoveredDevices,
    KeravoltDevice? connectedDevice,
    String? errorMessage,
    String? deviceId,
  }) {
    return BleProvisioningState(
      status: status ?? this.status,
      discoveredDevices: discoveredDevices ?? this.discoveredDevices,
      connectedDevice: connectedDevice ?? this.connectedDevice,
      errorMessage: errorMessage,
      deviceId: deviceId ?? this.deviceId,
    );
  }
}

/// BLE service provider
class BleServiceNotifier extends Notifier<BleProvisioningState> {
  StreamSubscription? _scanSub;
  BluetoothCharacteristic? _ssidChar;
  BluetoothCharacteristic? _passChar;
  BluetoothCharacteristic? _statusChar;
  BluetoothCharacteristic? _cmdChar;

  @override
  BleProvisioningState build() {
    ref.onDispose(() {
      _scanSub?.cancel();
      FlutterBluePlus.stopScan();
    });
    return const BleProvisioningState();
  }

  /// Start scanning for Keravolt devices
  Future<void> startScan() async {
    state = state.copyWith(
      status: ProvisioningStatus.scanning,
      discoveredDevices: [],
      errorMessage: null,
    );

    try {
      // Stop any existing scan
      await FlutterBluePlus.stopScan();
      await _scanSub?.cancel();

      final devices = <String, KeravoltDevice>{};

      _scanSub = FlutterBluePlus.onScanResults.listen((results) {
        for (final r in results) {
          final name = r.advertisementData.advName;
          // Accept devices with "Keravolt" in name or matching service UUID
          if (name.toLowerCase().contains('keravolt') ||
              r.advertisementData.serviceUuids.any(
                (u) => u.toString().toLowerCase() == kWifiProvServiceUuid,
              )) {
            devices[r.device.remoteId.str] = KeravoltDevice(
              device: r.device,
              name: name.isNotEmpty ? name : 'Keravolt Device',
              rssi: r.rssi,
            );
            state = state.copyWith(discoveredDevices: devices.values.toList());
          }
        }
      });

      // Scan for 15 seconds
      await FlutterBluePlus.startScan(
        timeout: const Duration(seconds: 15),
        androidUsesFineLocation: false,
      );

      // Scan finished
      if (state.discoveredDevices.isEmpty) {
        state = state.copyWith(
          status: ProvisioningStatus.idle,
          errorMessage:
              'No Keravolt devices found. Make sure your device is powered on and in pairing mode.',
        );
      }
    } catch (e) {
      state = state.copyWith(
        status: ProvisioningStatus.idle,
        errorMessage: 'Bluetooth scan failed: $e',
      );
    }
  }

  /// Stop scanning
  Future<void> stopScan() async {
    await FlutterBluePlus.stopScan();
    await _scanSub?.cancel();
  }

  /// Connect to a discovered device
  Future<void> connectToDevice(KeravoltDevice device) async {
    state = state.copyWith(
      status: ProvisioningStatus.connecting,
      connectedDevice: device,
      errorMessage: null,
    );

    try {
      await device.device.connect(timeout: const Duration(seconds: 10));

      state = state.copyWith(status: ProvisioningStatus.discovering);

      // Discover services
      final services = await device.device.discoverServices();

      BluetoothService? provService;
      for (final s in services) {
        if (s.uuid.toString().toLowerCase() == kWifiProvServiceUuid) {
          provService = s;
          break;
        }
      }

      if (provService == null) {
        throw Exception('Provisioning service not found on device');
      }

      // Find characteristics
      for (final c in provService.characteristics) {
        final uuid = c.uuid.toString().toLowerCase();
        if (uuid == kWifiSsidCharUuid) _ssidChar = c;
        if (uuid == kWifiPassCharUuid) _passChar = c;
        if (uuid == kWifiStatusCharUuid) _statusChar = c;
        if (uuid == kWifiCmdCharUuid) _cmdChar = c;
      }

      if (_ssidChar == null || _passChar == null) {
        throw Exception('Required characteristics not found');
      }

      state = state.copyWith(status: ProvisioningStatus.idle);
    } catch (e) {
      await device.device.disconnect();
      state = state.copyWith(
        status: ProvisioningStatus.failed,
        errorMessage: 'Connection failed: $e',
        connectedDevice: null,
      );
    }
  }

  /// Send WiFi credentials to the device
  Future<void> sendWifiCredentials(String ssid, String password) async {
    if (_ssidChar == null || _passChar == null) {
      state = state.copyWith(
        status: ProvisioningStatus.failed,
        errorMessage: 'Not connected to device',
      );
      return;
    }

    state = state.copyWith(
      status: ProvisioningStatus.sendingCredentials,
      errorMessage: null,
    );

    try {
      // Write SSID
      await _ssidChar!.write(utf8.encode(ssid), withoutResponse: false);
      await Future.delayed(const Duration(milliseconds: 300));

      // Write password
      await _passChar!.write(utf8.encode(password), withoutResponse: false);
      await Future.delayed(const Duration(milliseconds: 300));

      // Send connect command
      if (_cmdChar != null) {
        await _cmdChar!.write(utf8.encode('CONNECT'), withoutResponse: false);
      }

      state = state.copyWith(status: ProvisioningStatus.waitingForDevice);

      // Poll status characteristic for up to 20 seconds
      String statusStr = '';
      for (int i = 0; i < 20; i++) {
        await Future.delayed(const Duration(seconds: 1));

        if (_statusChar != null) {
          try {
            final val = await _statusChar!.read();
            statusStr = utf8.decode(val).trim();
          } catch (_) {}
        }

        if (statusStr == 'CONNECTED') {
          // Try to read the device ID
          String? deviceId;
          if (_cmdChar != null) {
            try {
              await _cmdChar!.write(
                utf8.encode('GET_ID'),
                withoutResponse: false,
              );
              await Future.delayed(const Duration(milliseconds: 500));
              final idVal = await _statusChar!.read();
              final idStr = utf8.decode(idVal).trim();
              if (idStr.isNotEmpty && idStr != 'CONNECTED') {
                deviceId = idStr;
              }
            } catch (_) {}
          }

          state = state.copyWith(
            status: ProvisioningStatus.success,
            deviceId: deviceId ?? 'ESP32_MAIN_GATEWAY',
          );
          return;
        }

        if (statusStr == 'FAILED') {
          state = state.copyWith(
            status: ProvisioningStatus.failed,
            errorMessage:
                'Device could not connect to the WiFi network. Check the password and try again.',
          );
          return;
        }
      }

      // Timeout
      state = state.copyWith(
        status: ProvisioningStatus.failed,
        errorMessage:
            'Provisioning timed out. The device may still be connecting. Check your dashboard in a few minutes.',
      );
    } catch (e) {
      state = state.copyWith(
        status: ProvisioningStatus.failed,
        errorMessage: 'Failed to send credentials: $e',
      );
    }
  }

  /// Disconnect from current device
  Future<void> disconnect() async {
    try {
      await state.connectedDevice?.device.disconnect();
    } catch (_) {}
    _ssidChar = null;
    _passChar = null;
    _statusChar = null;
    _cmdChar = null;
    state = const BleProvisioningState();
  }

  /// Reset state
  void reset() {
    state = const BleProvisioningState();
  }
}

final bleServiceProvider =
    NotifierProvider<BleServiceNotifier, BleProvisioningState>(() {
      return BleServiceNotifier();
    });

/// Bluetooth adapter state
final bluetoothAdapterStateProvider = StreamProvider<BluetoothAdapterState>((
  ref,
) {
  return FlutterBluePlus.adapterState;
});
