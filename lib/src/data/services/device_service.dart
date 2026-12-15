import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../domain/models/device.dart';

/// ─────────────────────────────────────────────────────────────
/// Device access & management.
///
/// Direct access: fetches all devices directly from `device_config`
/// without authentication or ownership checks.
/// ─────────────────────────────────────────────────────────────

SupabaseClient get _client => Supabase.instance.client;

/// All devices available in the system.
final accessibleDevicesProvider = FutureProvider<List<Device>>((ref) async {
  final Map<String, Device> byId = {};

  try {
    final devices = await _client
        .from('device_config')
        .select('device_id, description');

    for (final row in devices) {
      final d = Device.fromConfigJson(row);
      byId[d.deviceId] = d;
    }
  } catch (_) {
    // Network / errors → return whatever we resolved so far.
  }

  return byId.values.toList();
});

/// The device id the user is currently viewing. Persisted locally so the app
/// reopens on the same device. `null` means "fall back to the first accessible
/// device" (handled by `activeDeviceIdProvider`).
class SelectedDeviceIdNotifier extends Notifier<String?> {
  static const _key = 'selected_device_id';

  @override
  String? build() {
    _load();
    return null;
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_key);
    if (saved != null && saved.isNotEmpty) state = saved;
  }

  Future<void> select(String? deviceId) async {
    state = deviceId;
    final prefs = await SharedPreferences.getInstance();
    if (deviceId == null || deviceId.isEmpty) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, deviceId);
    }
  }
}

final selectedDeviceIdProvider =
    NotifierProvider<SelectedDeviceIdNotifier, String?>(
      SelectedDeviceIdNotifier.new,
    );

/// Imperative device operations.
/// Access via `ref.read(deviceActionsProvider)`.
class DeviceActions {
  final Ref ref;
  const DeviceActions(this.ref);

  /// Rename a device.
  Future<void> renameDevice({
    required String deviceId,
    required String name,
  }) async {
    await _client
        .from('device_config')
        .update({'description': name.trim()})
        .eq('device_id', deviceId);

    ref.invalidate(accessibleDevicesProvider);
  }
}

final deviceActionsProvider = Provider<DeviceActions>((ref) {
  return DeviceActions(ref);
});
