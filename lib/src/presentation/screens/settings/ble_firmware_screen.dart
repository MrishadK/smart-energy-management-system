import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../data/providers/ota_session_provider.dart';
import '../../../data/providers/telemetry_provider.dart';
import '../../../data/services/ble_firmware_updater.dart';
import '../../themes/app_theme.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/settings_scaffold.dart';

class BleFirmwareScreen extends ConsumerStatefulWidget {
  const BleFirmwareScreen({super.key});

  @override
  ConsumerState<BleFirmwareScreen> createState() => _BleFirmwareScreenState();
}

class _BleFirmwareScreenState extends ConsumerState<BleFirmwareScreen> {
  static const _localApChannel = MethodChannel(
    'com.example.supply/live_service',
  );
  static const _defaultLocalApSsid = 'Keravolt-Gateway';
  static const _localWebOtaUrl = 'http://192.168.4.1';

  final _updater = BleFirmwareUpdater();
  final _secret = TextEditingController();
  final _version = TextEditingController();

  Uint8List? _image;
  String _file = '';
  String _statusMessage =
      'Ready. Select a local .bin or download from Supabase Storage.';
  bool _loadingCloud = false;
  bool _probingBle = false;

  BleOtaProgress? _progress;
  BleOtaResult? _lastResult;
  BleGatewayProbeInfo? _probeInfo;
  String? _latestBucketFirmwareName;
  String? _latestBucketVersion;
  List<FileObject> _bucketBinaries = const [];

  @override
  void initState() {
    super.initState();
    _fetchBucketCatalog();
  }

  @override
  void dispose() {
    _updater.cancel();
    _secret.clear();
    _secret.dispose();
    _version.dispose();
    super.dispose();
  }

  String _fmtBytes(int? bytes) {
    if (bytes == null || bytes <= 0) return 'Unavailable';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / 1024).toStringAsFixed(1)} KB';
  }

  String _fmtSpeed(double? bps) {
    if (bps == null || bps <= 0) return '--';
    return '${(bps / 1024.0).toStringAsFixed(1)} KB/s';
  }

  String _fmtEta(Duration? d) {
    if (d == null) return '--';
    if (d.inMinutes >= 1) {
      return '${d.inMinutes}m ${d.inSeconds.remainder(60)}s';
    }
    return '${d.inSeconds}s';
  }

  String? _extractSemver(String filename) {
    final m = RegExp(
      r'v?(\d+\.\d+(?:\.\d+)?)',
      caseSensitive: false,
    ).firstMatch(filename);
    return m?.group(1);
  }

  Future<void> _fetchBucketCatalog() async {
    try {
      final bucket = Supabase.instance.client.storage.from('firmware');
      final all = await bucket.list();
      final bins = all.where((f) => f.name.endsWith('.bin')).toList()
        ..sort((a, b) => b.name.compareTo(a.name));
      if (!mounted) return;
      setState(() {
        _bucketBinaries = bins;
        if (bins.isNotEmpty) {
          _latestBucketFirmwareName = bins.first.name;
          _latestBucketVersion = _extractSemver(bins.first.name);
        }
      });
    } catch (_) {}
  }

  void _setImage(String name, Uint8List bytes) {
    if (bytes.length < 1024 || bytes.length > 2031616 || bytes[0] != 0xe9) {
      throw StateError(
        'Invalid classic ESP32 application image header or size (0xE9 check failed).',
      );
    }
    final ver = _extractSemver(name);
    setState(() {
      _image = bytes;
      _file = name;
      if (ver != null) _version.text = ver;
      _progress = null;
      _statusMessage =
          'Verified 0xE9 app binary (${_fmtBytes(bytes.length)}). Enter 64-hex BLE OTA key to install.';
    });
  }

  Future<void> _copyText(String value, String label) async {
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$label copied: $value'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _openLocalWebOta() async {
    HapticFeedback.selectionClick();
    if (Platform.isAndroid) {
      try {
        await _localApChannel.invokeMethod<bool>('openLocalUrl', {
          'url': _localWebOtaUrl,
        });
        return;
      } catch (_) {}
    }
    await _copyText(_localWebOtaUrl, 'Local Web OTA URL');
  }

  Future<void> _pickLocal() async {
    try {
      final r = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['bin'],
        withData: true,
      );
      if (!mounted || r == null) return;
      final f = r.files.single;
      final bytes =
          f.bytes ??
          (f.path != null ? await File(f.path!).readAsBytes() : null);
      if (bytes == null) throw StateError('Unable to read selected file');
      _setImage(f.name, bytes);
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'File error: $e');
    }
  }

  Future<void> _pickFromSupabase() async {
    setState(() => _loadingCloud = true);
    try {
      await _fetchBucketCatalog();
      if (!mounted) return;
      final bucket = Supabase.instance.client.storage.from('firmware');
      final files = _bucketBinaries;
      if (files.isEmpty) {
        throw StateError('No .bin binaries found in Supabase firmware bucket');
      }
      final selected = await showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          backgroundColor: AppColors.surface,
          title: const Text('Supabase Firmware Repository'),
          children: [
            for (final f in files)
              SimpleDialogOption(
                onPressed: () => Navigator.pop(c, f.name),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Text(
                    f.name,
                    style: GoogleFonts.jetBrainsMono(fontSize: 12.5),
                  ),
                ),
              ),
          ],
        ),
      );
      if (selected == null || !mounted) return;
      final bytes = await bucket.download(selected);
      if (mounted) _setImage(selected, bytes);
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'Cloud download failed: $e');
    } finally {
      if (mounted) setState(() => _loadingCloud = false);
    }
  }

  Future<void> _probeBleGateway() async {
    if (_probingBle || ref.read(otaSessionProvider).isBusy) return;
    setState(() {
      _probingBle = true;
      _statusMessage = 'Probing gateway OTA partition capacity via BLE...';
    });
    final restoreBle = ref.read(bleEnabledProvider);
    final bleNotifier = ref.read(bleEnabledProvider.notifier);
    bleNotifier.setEnabled(false);
    try {
      await Future<void>.delayed(const Duration(milliseconds: 1200));
      final dev = await _updater.findGateway();
      final info = await _updater.probeGatewayInfo(dev);
      if (!mounted) return;
      setState(() {
        _probeInfo = info;
        _statusMessage =
            'Gateway v${info.version} · Boot ${info.bootId} · OTA capacity ${_fmtBytes(info.otaCapacityBytes)}';
      });
    } catch (e) {
      if (mounted) setState(() => _statusMessage = 'BLE probe failed: $e');
    } finally {
      bleNotifier.setEnabled(restoreBle);
      if (mounted) setState(() => _probingBle = false);
    }
  }

  Future<void> _install() async {
    final image = _image;
    if (image == null) return;
    final otaCtrl = ref.read(otaSessionProvider.notifier);
    if (!otaCtrl.tryStart(
      method: 'ble',
      targetVersion: _version.text.trim(),
      stageLabel: 'Preparing dedicated BLE OTA link...',
    )) {
      setState(
        () => _statusMessage =
            'Another firmware update session is already active.',
      );
      return;
    }

    final secret = _secret.text.trim();
    final version = _version.text.trim();
    if (!RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(secret) || version.isEmpty) {
      otaCtrl.finishFailure('Invalid key format or version');
      setState(
        () => _statusMessage =
            'Enter a valid 64-hex BLE OTA secret key and target firmware version.',
      );
      return;
    }

    final approved = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Start Verified BLE OTA?'),
        content: Text(
          'Binary: $_file (${_fmtBytes(image.length)})\n'
          'Expected Version: $version\n\n'
          '• Conflicting relay commands will stay locked during update.\n'
          '• SHA-256 + HMAC-SHA256 authentication will be verified before flash write.\n'
          '• ESP32 will reboot after final verification.\n'
          'Note: Do not interrupt power during transfer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Install via BLE'),
          ),
        ],
      ),
    );

    if (approved != true || !mounted) {
      otaCtrl.finishFailure('Cancelled before start');
      return;
    }

    final restoreBle = ref.read(bleEnabledProvider);
    final bleNotifier = ref.read(bleEnabledProvider.notifier);
    setState(() => _statusMessage = 'Scanning for ESP32 BLE OTA service...');
    bleNotifier.setEnabled(false);

    try {
      await Future<void>.delayed(const Duration(seconds: 2));
      final device = await _updater.findGateway();
      final result = await _updater.install(
        device: device,
        image: image,
        secretHex: secret,
        expectedVersion: version,
        onProgress: (p) {
          if (!mounted) return;
          otaCtrl.updateStage(p.stage);
          setState(() {
            _progress = p;
            _statusMessage = p.stage;
          });
        },
      );

      _lastResult = result;
      if (result.expectedVersionMatched) {
        otaCtrl.finishSuccess(
          verifiedVersion: result.after.split('|').first,
          bytesTransferred: result.bytesTransferred,
          avgBytesPerSec: result.averageBytesPerSecond,
          peakBytesPerSec: result.peakBytesPerSecond,
        );
        if (mounted) {
          setState(() {
            _statusMessage =
                'Firmware updated & reboot verified: ${result.after}';
          });
        }
      } else if (result.bootVerified) {
        otaCtrl.finishSuccess(
          verifiedVersion: result.after.split('|').first,
          bytesTransferred: result.bytesTransferred,
          avgBytesPerSec: result.averageBytesPerSecond,
          peakBytesPerSec: result.peakBytesPerSecond,
        );
        if (mounted) {
          setState(() {
            _statusMessage =
                'Device rebooted (${result.after}), but version differs from expected $version.';
          });
        }
      } else {
        otaCtrl.finishFailure(
          'Transfer & image acceptance completed, but post-reboot version could not be confirmed.',
        );
        if (mounted) {
          setState(() {
            _statusMessage =
                'Image accepted by gateway; reboot not yet confirmed. Check Device Health before retrying.';
          });
        }
      }
    } catch (e) {
      otaCtrl.finishFailure(e.toString());
      if (mounted) setState(() => _statusMessage = 'OTA stopped: $e');
    } finally {
      _secret.clear();
      bleNotifier.setEnabled(restoreBle);
    }
  }

  @override
  Widget build(BuildContext context) {
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final ota = ref.watch(otaSessionProvider);
    final r = telemetryState.reading;
    final v6 = r.v6Diagnostics;
    final busy = ota.isBusy;

    final installedVersion =
        _probeInfo?.version ?? r.firmwareVersion ?? 'Unknown';
    final latestVersion = _latestBucketVersion ?? 'Unavailable';
    final updateAvailable =
        _latestBucketVersion != null &&
        r.firmwareVersion != null &&
        _latestBucketVersion != r.firmwareVersion;
    final otaCapacityBytes =
        _progress?.otaCapacityBytes != null && _progress!.otaCapacityBytes > 0
        ? _progress!.otaCapacityBytes
        : (_probeInfo?.otaCapacityBytes ?? v6?.otaFreeSpaceBytes);

    final lastStatsBytes = ota.lastBytesTransferred ?? v6?.lastBleOtaBytes;
    final lastStatsAvg = ota.lastAvgBytesPerSec ?? v6?.lastBleOtaAvgBytesPerS;
    final lastStatsPeak =
        ota.lastPeakBytesPerSec ?? v6?.lastBleOtaPeakBytesPerS;

    final p = _progress;

    return PopScope(
      canPop: !busy,
      child: SettingsScaffold(
        title: 'Firmware & Device Management',
        subtitle:
            'Verified V6.2 BLE OTA protocol · SHA-256 + HMAC integrity checks',
        children: [
          // ─── Compact Device & Firmware Overview Card ────────────
          GlowCard(
            glowColor: updateAvailable ? AppColors.solar : AppColors.primary,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.system_update_rounded,
                        color: AppColors.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'ESP32 Smart Solar Gateway',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            'Installed: v$installedVersion · Latest bucket: ${latestVersion == 'Unavailable' ? 'None' : 'v$latestVersion'}',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color:
                            (updateAvailable
                                    ? AppColors.solar
                                    : AppColors.success)
                                .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        updateAvailable ? 'Update Ready' : 'Current',
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: updateAvailable
                              ? AppColors.solar
                              : AppColors.success,
                        ),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 22),
                _MetaLine(
                  'OTA Partition Capacity',
                  otaCapacityBytes != null
                      ? _fmtBytes(otaCapacityBytes)
                      : 'Tap Probe BLE to inspect',
                ),
                _MetaLine(
                  'Bluetooth Link',
                  telemetryState.isUsingBle
                      ? 'Connected (Live BLE)'
                      : (telemetryState.bluetoothEnabled
                            ? telemetryState.systemHealth.ble.status.name
                            : 'On-demand for OTA'),
                ),
                _MetaLine(
                  'Available Methods',
                  'Local Hotspot Web OTA (192.168.4.1) · Bluetooth LE OTA (V6.2+)',
                ),
                if (ota.lastSuccessAt != null)
                  _MetaLine(
                    'Last Verified Update',
                    '${DateFormat('dd MMM h:mm a').format(ota.lastSuccessAt!)} · v${ota.verifiedInstalledVersion ?? '?'}',
                  ),
                if (lastStatsBytes != null && lastStatsBytes > 0)
                  _MetaLine(
                    'Previous Transfer Stats',
                    '${_fmtBytes(lastStatsBytes)} · Avg ${_fmtSpeed(lastStatsAvg)} · Peak ${_fmtSpeed(lastStatsPeak)}',
                  ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    onPressed: busy || _probingBle ? null : _probeBleGateway,
                    icon: _probingBle
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(
                            Icons.bluetooth_searching_rounded,
                            size: 16,
                          ),
                    label: Text(_probingBle ? 'Probing...' : 'Probe BLE Info'),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ─── Local ESP32 Hotspot Web OTA & Diagnostics ──────────
          GlowCard(
            glowColor: AppColors.teal,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: AppColors.teal.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.wifi_tethering_rounded,
                        color: AppColors.teal,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Local Web OTA & Specs',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            'Direct ESP32 hotspot · works even with router isolation',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(height: 20),
                _MetaLine(
                  'ESP32 Hotspot SSID',
                  v6?.localApSsid ?? _defaultLocalApSsid,
                ),
                _MetaLine('Web OTA & Diagnostics URL', _localWebOtaUrl),
                _MetaLine(
                  'Hotspot Status',
                  v6?.localApActive == null
                      ? 'Available on V6.3 firmware'
                      : (v6!.localApActive!
                            ? 'Active (${v6.localApClients ?? 0} client${(v6.localApClients ?? 0) == 1 ? '' : 's'})'
                            : 'Off'),
                ),
                if (v6?.offlineFsReady != null)
                  _MetaLine(
                    'Offline Flash Queue',
                    v6!.offlineFsReady!
                        ? '${v6.offlinePendingCount ?? 0} queued · ${_fmtBytes(v6.offlineFsUsedBytes)} / ${_fmtBytes(v6.offlineFsTotalBytes)}'
                        : 'Unavailable',
                  ),
                if (v6?.offlineLastFlushCode != null &&
                    v6!.offlineLastFlushCode != 0)
                  _MetaLine(
                    'Last Queue Sync HTTP',
                    '${v6.offlineLastFlushCode}',
                  ),
                const SizedBox(height: 8),
                Text(
                  '1. Connect phone Wi-Fi to "${v6?.localApSsid ?? _defaultLocalApSsid}" (password: your OTA password).\n'
                  '2. Open $_localWebOtaUrl to view full live specs, sensor faults, offline queue, and flash .bin firmware (user: admin).',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _openLocalWebOta,
                      icon: const Icon(Icons.open_in_browser_rounded, size: 17),
                      label: const Text('Open 192.168.4.1'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _copyText(
                        v6?.localApSsid ?? _defaultLocalApSsid,
                        'Hotspot SSID',
                      ),
                      icon: const Icon(Icons.wifi_rounded, size: 16),
                      label: const Text('Copy SSID'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () =>
                          _copyText(_localWebOtaUrl, 'Local Web OTA URL'),
                      icon: const Icon(Icons.copy_rounded, size: 16),
                      label: const Text('Copy URL'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ─── Firmware Selection & Verified Installation ────────
          FlatCard(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'FIRMWARE IMAGE & CRYPTO VERIFICATION',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.2,
                    color: AppColors.textMuted,
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy || _loadingCloud ? null : _pickLocal,
                        icon: const Icon(Icons.folder_open_rounded, size: 16),
                        label: const Text('Local .bin'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: busy || _loadingCloud
                            ? null
                            : _pickFromSupabase,
                        icon: _loadingCloud
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.cloud_download_rounded,
                                size: 16,
                              ),
                        label: Text(
                          _latestBucketFirmwareName != null
                              ? 'Supabase Storage'
                              : 'Cloud Bucket',
                        ),
                      ),
                    ),
                  ],
                ),
                if (_image != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.secondarySurface,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.memory_rounded,
                          size: 18,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '$_file · ${_fmtBytes(_image!.length)}',
                            style: GoogleFonts.jetBrainsMono(
                              fontSize: 11.5,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: _version,
                  enabled: !busy,
                  decoration: const InputDecoration(
                    labelText: 'Expected Target Version (e.g. 6.2.0)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _secret,
                  enabled: !busy,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText:
                        'Private BLE OTA Key (64 hex chars · never saved)',
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: busy || _loadingCloud || _image == null
                            ? null
                            : _install,
                        icon: const Icon(
                          Icons.security_update_good_rounded,
                          size: 18,
                        ),
                        label: Text(
                          busy
                              ? 'Update in Progress...'
                              : 'Install via Bluetooth',
                        ),
                      ),
                    ),
                    if (busy) ...[
                      const SizedBox(width: 8),
                      OutlinedButton(
                        onPressed: () {
                          HapticFeedback.mediumImpact();
                          _updater.cancel();
                          setState(() => _statusMessage = 'Cancelling OTA...');
                        },
                        child: const Text('Cancel'),
                      ),
                    ],
                  ],
                ),
                const SizedBox(height: 14),

                // ─── Live Progress, Speed, Peak, ETA & Reboot Verification ──
                if (p != null) ...[
                  LinearProgressIndicator(
                    value: p.fraction.clamp(0.0, 1.0),
                    minHeight: 8,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        '${(p.fraction * 100).toStringAsFixed(1)}%',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: AppColors.primary,
                        ),
                      ),
                      Text(
                        '${_fmtBytes(p.bytes)} / ${_fmtBytes(p.total)}',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 11.5,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _MetaLine('Current Speed', _fmtSpeed(p.bytesPerSecond)),
                  _MetaLine(
                    'Average Speed',
                    _fmtSpeed(p.averageBytesPerSecond),
                  ),
                  _MetaLine('Peak Speed', _fmtSpeed(p.peakBytesPerSecond)),
                  _MetaLine(
                    'Estimated Remaining',
                    _fmtEta(p.estimatedRemaining),
                  ),
                ],
                Container(
                  margin: const EdgeInsets.only(top: 6),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.secondarySurface,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    _statusMessage,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ),
                if (_lastResult != null) ...[
                  const SizedBox(height: 10),
                  _MetaLine(
                    'Transfer Stage',
                    'Complete (${_fmtBytes(_lastResult!.bytesTransferred)})',
                  ),
                  _MetaLine(
                    'Reboot & Boot-ID Check',
                    _lastResult!.bootVerified
                        ? 'Confirmed rebooted'
                        : 'Pending / Unverified',
                  ),
                  _MetaLine(
                    'Final Verified Version',
                    _lastResult!.expectedVersionMatched
                        ? 'Matched (${_lastResult!.after})'
                        : (_lastResult!.after.isEmpty
                              ? 'Awaiting reconnection'
                              : _lastResult!.after),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaLine extends StatelessWidget {
  final String label;
  final String value;
  const _MetaLine(this.label, this.value);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 5,
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: AppColors.textMuted,
              ),
            ),
          ),
          Expanded(
            flex: 6,
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
