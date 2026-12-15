// Domain model for an accessible Keravolt device.
//
// A device is a row in `device_config`.

class Device {
  /// The hardware id (matches `device_config.device_id`).
  final String deviceId;

  /// Optional friendly name the user set (stored in `device_config.description`).
  final String? description;

  /// Whether the current signed-in user owns this device.
  /// Hardcoded to true now since devices are directly accessed.
  final bool isOwner;

  const Device({
    required this.deviceId,
    this.description,
    this.isOwner = true,
  });

  /// A human-friendly label: the user's name if set, otherwise a tidy fallback
  /// derived from the hardware id (e.g. `ESP32_MAIN_GATEWAY` → `Main Gateway`).
  String get name {
    final desc = description?.trim();
    if (desc != null && desc.isNotEmpty) return desc;
    return _prettifyId(deviceId);
  }

  static String _prettifyId(String id) {
    // Strip a common vendor prefix and title-case the rest.
    var cleaned = id.replaceFirst(RegExp(r'^(ESP32|KERAVOLT)[_\-]?', caseSensitive: false), '');
    cleaned = cleaned.replaceAll(RegExp(r'[_\-]+'), ' ').trim();
    if (cleaned.isEmpty) return 'Keravolt Device';
    return cleaned
        .split(' ')
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
  }

  factory Device.fromConfigJson(
    Map<String, dynamic> json, {
    bool isOwner = true,
  }) {
    return Device(
      deviceId: json['device_id'] as String? ?? 'UNKNOWN',
      description: json['description'] as String?,
      isOwner: isOwner,
    );
  }

  Device copyWith({
    String? deviceId,
    String? description,
    bool? isOwner,
  }) {
    return Device(
      deviceId: deviceId ?? this.deviceId,
      description: description ?? this.description,
      isOwner: isOwner ?? this.isOwner,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Device &&
          runtimeType == other.runtimeType &&
          deviceId == other.deviceId &&
          description == other.description &&
          isOwner == other.isOwner;

  @override
  int get hashCode => Object.hash(deviceId, description, isOwner);
}
