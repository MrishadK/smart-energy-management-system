import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Represents a firmware file in the Supabase storage bucket
class FirmwareFile {
  final String name;
  final String publicUrl;
  final DateTime? updatedAt;
  final int? sizeBytes;

  const FirmwareFile({
    required this.name,
    required this.publicUrl,
    this.updatedAt,
    this.sizeBytes,
  });

  /// Human-readable file size
  String get sizeLabel {
    if (sizeBytes == null) return '--';
    final kb = sizeBytes! / 1024;
    if (kb < 1024) return '${kb.toStringAsFixed(0)} KB';
    return '${(kb / 1024).toStringAsFixed(1)} MB';
  }

  /// Extract version from filename like "firmware_v1.2.bin" → "v1.2"
  String get version {
    final match = RegExp(r'v[\d.]+').firstMatch(name);
    return match?.group(0) ?? 'Unknown';
  }
}

/// Firmware bucket name in Supabase storage
const _kFirmwareBucket = 'firmware';

/// Provider that fetches all firmware files from the Supabase storage bucket
final firmwareListProvider = FutureProvider<List<FirmwareFile>>((ref) async {
  try {
    final files = await Supabase.instance.client.storage
        .from(_kFirmwareBucket)
        .list(
          searchOptions: const SearchOptions(
            sortBy: SortBy(column: 'updated_at', order: 'desc'),
          ),
        );

    final List<FirmwareFile> firmwares = [];

    for (final file in files) {
      // Skip folders (.emptyFolderPlaceholder) and non-.bin files
      if (!file.name.endsWith('.bin')) continue;

      final publicUrl = Supabase.instance.client.storage
          .from(_kFirmwareBucket)
          .getPublicUrl(file.name);

      firmwares.add(
        FirmwareFile(
          name: file.name,
          publicUrl: publicUrl,
          updatedAt: file.updatedAt != null
              ? DateTime.tryParse(file.updatedAt!)
              : null,
          sizeBytes: file.metadata?['size'] is int
              ? file.metadata!['size'] as int
              : null,
        ),
      );
    }

    return firmwares;
  } catch (e) {
    return [];
  }
});

/// Provider that returns the latest firmware file (if any)
final latestFirmwareProvider = Provider<FirmwareFile?>((ref) {
  final firmwares = ref.watch(firmwareListProvider).value;
  if (firmwares == null || firmwares.isEmpty) return null;
  return firmwares.first; // Already sorted by updated_at desc
});
