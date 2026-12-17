import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:google_fonts/google_fonts.dart';

import '../../../data/providers/battery_config_provider.dart';
import '../../../data/providers/telemetry_provider.dart';
import '../../../data/services/mqtt_service.dart';
import '../../../data/services/supabase_service.dart';
import '../../../domain/models/solar_telemetry.dart';
import '../../themes/app_theme.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/settings_scaffold.dart';
import 'ble_firmware_screen.dart';

/// Advanced, technical device settings gathered off the main hub:
/// diagnostics, data refresh rate, sensor calibration and OTA firmware.
class DeviceToolsScreen extends ConsumerWidget {
  const DeviceToolsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return SettingsScaffold(
      title: 'Device Tools',
      subtitle: 'Diagnostics, calibration and Bluetooth firmware updates',
      children: [
        FlatCard(
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: Icon(Icons.system_update, color: AppColors.primary),
            title: Text(
              'Bluetooth firmware updater',
              style: GoogleFonts.inter(
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
              ),
            ),
            subtitle: Text(
              'Install V6+ application binary and view device health',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
            trailing: Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
            ),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const BleFirmwareScreen()),
            ),
          ),
        ),
        const SizedBox(height: 16),
        const _DiagnosticsCard(),
        const SizedBox(height: 16),
        const _AcSourceThresholdCard(),
        const SizedBox(height: 16),
        const _IntegrationGapCard(),
        const SizedBox(height: 16),
        const _MqttCredentialsCard(),
        const SizedBox(height: 16),
        const _RefreshRateCard(),
        const SizedBox(height: 16),
        const _CalibrationCard(),
      ],
    );
  }
}

Widget _sectionHeader(IconData icon, String title) {
  return Row(
    children: [
      Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: AppColors.primary, size: 16),
      ),
      const SizedBox(width: 10),
      Text(
        title,
        style: TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: AppColors.textPrimary,
          letterSpacing: 0.5,
        ),
      ),
    ],
  );
}

// ─── Diagnostics ────────────────────────────────────────────

class _DiagnosticsCard extends ConsumerWidget {
  const _DiagnosticsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetryAsync = ref.watch(supabaseServiceProvider);
    final isLive = ref.watch(isLiveProvider);

    return FlatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(Icons.monitor_heart_outlined, 'DEVICE DIAGNOSTICS'),
          const SizedBox(height: 20),
          telemetryAsync.when(
            data: (telemetry) {
              final rssi = isLive ? telemetry.wifiRssi : 0;
              final signalQuality = rssi == 0
                  ? (isLive ? 'No Signal' : 'Module Standby')
                  : rssi > -50
                  ? 'Excellent'
                  : rssi > -60
                  ? 'Good'
                  : rssi > -70
                  ? 'Fair'
                  : rssi > -80
                  ? 'Weak'
                  : 'Very Weak';
              final signalColor = rssi == 0
                  ? (isLive ? AppColors.textMuted : AppColors.error)
                  : rssi > -60
                  ? AppColors.success
                  : rssi > -75
                  ? AppColors.warning
                  : AppColors.error;

              return Column(
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: AppColors.secondarySurface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: AppColors.border),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: signalColor.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            rssi == 0
                                ? Icons.wifi_off_rounded
                                : rssi < -80
                                ? Icons.wifi_1_bar_rounded
                                : rssi < -60
                                ? Icons.wifi_2_bar_rounded
                                : Icons.wifi_rounded,
                            color: signalColor,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'WiFi Signal',
                                style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              Text(
                                signalQuality,
                                style: TextStyle(
                                  color: signalColor,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Text(
                          rssi == 0 ? '--' : '$rssi dBm',
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            color: signalColor,
                            fontSize: 15,
                          ),
                        ),
                      ],
                    ),
                  ),
                  if (rssi != 0) ...[
                    const SizedBox(height: 12),
                    Row(
                      children: List.generate(5, (i) {
                        final threshold = -90 + (i * 10);
                        final isActive = rssi > threshold;
                        return Expanded(
                          child: Container(
                            height: 4,
                            margin: const EdgeInsets.symmetric(horizontal: 2),
                            decoration: BoxDecoration(
                              color: isActive ? signalColor : AppColors.border,
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                        );
                      }),
                    ),
                  ],
                ],
              );
            },
            loading: () => Center(
              child: CircularProgressIndicator(
                color: AppColors.primary,
                strokeWidth: 2,
              ),
            ),
            error: (_, __) => Text(
              'Unable to load diagnostics.',
              style: TextStyle(color: AppColors.error),
            ),
          ),
        ],
      ),
    );
  }
}

// ─── AC Source Detection (Inverter vs KSEB Grid) ────────────

class _AcSourceThresholdCard extends ConsumerWidget {
  const _AcSourceThresholdCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final threshold = ref.watch(gridVoltageThresholdProvider);
    final telemetry = ref.watch(effectiveTelemetryProvider).reading;
    final acMode = telemetry.acSourceMode(threshold);

    final String liveStatus;
    final Color statusColor;
    switch (acMode) {
      case AcSourceMode.ksebGrid:
        liveStatus =
            '${telemetry.gridVoltage.toStringAsFixed(1)} V → KSEB Grid';
        statusColor = AppColors.grid;
        break;
      case AcSourceMode.inverter:
        liveStatus =
            '${telemetry.gridVoltage.toStringAsFixed(1)} V → Inverter Out';
        statusColor = AppColors.teal;
        break;
      case AcSourceMode.off:
        liveStatus = 'AC Off (0 V)';
        statusColor = AppColors.textMuted;
        break;
    }

    return FlatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(
            Icons.electrical_services_rounded,
            'KSEB VS INVERTER CUTOFF',
          ),
          const SizedBox(height: 12),
          Text(
            'Your PZEM-004T sits on the inverter output. Readings below this voltage are classified as Inverter (Solar/Battery); readings at or above count as KSEB Grid.',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: AppColors.secondarySurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Live classification',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
                Text(
                  liveStatus,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: statusColor,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Threshold Voltage',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  '${threshold.toStringAsFixed(0)} V',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ],
          ),
          Slider(
            value: threshold.clamp(215.0, 245.0),
            min: 215,
            max: 245,
            divisions: 30,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              ref.read(gridVoltageThresholdProvider.notifier).setThreshold(v);
            },
          ),
          Row(
            children: [225.0, 228.0, 230.0, 235.0].map((preset) {
              final selected = (threshold - preset).abs() < 0.5;
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ref
                          .read(gridVoltageThresholdProvider.notifier)
                          .setThreshold(preset);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: selected
                            ? AppColors.primary.withValues(alpha: 0.16)
                            : AppColors.secondarySurface,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: selected
                              ? AppColors.primary.withValues(alpha: 0.45)
                              : AppColors.border,
                        ),
                      ),
                      child: Center(
                        child: Text(
                          '${preset.toStringAsFixed(0)}V',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: selected
                                ? AppColors.primary
                                : AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

// ─── Energy Integration Max Gap ──────────────────────────────

class _IntegrationGapCard extends ConsumerWidget {
  const _IntegrationGapCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config =
        ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
    final gapSec = config.maxIntegrationGapSeconds;

    return FlatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(Icons.timeline_rounded, 'ENERGY INTEGRATION MAX GAP'),
          const SizedBox(height: 10),
          Text(
            'Telemetry gaps longer than this threshold are excluded from trapezoidal kWh integration and recorded as missing duration.',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Max Gap Cutoff',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textPrimary,
                ),
              ),
              Text(
                '${gapSec}s',
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          Slider(
            value: gapSec.toDouble().clamp(15.0, 120.0),
            min: 15,
            max: 120,
            divisions: 21,
            onChanged: (v) {
              HapticFeedback.selectionClick();
              ref
                  .read(batteryConfigProvider.notifier)
                  .setMaxIntegrationGapSeconds(v.round());
            },
          ),
        ],
      ),
    );
  }
}

// ─── Per-Device MQTT Credentials ────────────────────────────

class _MqttCredentialsCard extends ConsumerStatefulWidget {
  const _MqttCredentialsCard();

  @override
  ConsumerState<_MqttCredentialsCard> createState() =>
      _MqttCredentialsCardState();
}

class _MqttCredentialsCardState extends ConsumerState<_MqttCredentialsCard> {
  final _hostCtrl = TextEditingController();
  final _portCtrl = TextEditingController(text: '8883');
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _topicCtrl = TextEditingController(text: 'keravolt/live');
  bool _hasSavedPass = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final s = await MqttCredentialRepository.loadMaskedSummary();
    if (!mounted) return;
    _hostCtrl.text = s.host;
    _portCtrl.text = s.port.toString();
    _userCtrl.text = s.username;
    _topicCtrl.text = s.topic;
    setState(() {
      _hasSavedPass = s.hasPassword;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _hostCtrl.dispose();
    _portCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _topicCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final host = _hostCtrl.text.trim();
    final port = int.tryParse(_portCtrl.text.trim()) ?? 8883;
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    if (host.isEmpty || user.isEmpty || pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Enter broker host, username, and password'),
        ),
      );
      return;
    }
    await MqttCredentialRepository.saveLocalCredentials(
      host: host,
      port: port,
      username: user,
      password: pass,
      topic: _topicCtrl.text.trim(),
    );
    _passCtrl.clear();
    if (!mounted) return;
    setState(() => _hasSavedPass = true);
    await ref.read(supabaseServiceProvider.notifier).reconnectMqtt();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('MQTT credentials saved & reconnecting')),
    );
  }

  Future<void> _clear() async {
    await MqttCredentialRepository.clearLocalCredentials();
    _hostCtrl.clear();
    _userCtrl.clear();
    _passCtrl.clear();
    _portCtrl.text = '8883';
    _topicCtrl.text = 'keravolt/live';
    if (!mounted) return;
    setState(() => _hasSavedPass = false);
    await ref.read(supabaseServiceProvider.notifier).reconnectMqtt();
  }

  @override
  Widget build(BuildContext context) {
    final mqtt = ref.watch(mqttHealthProvider);

    return FlatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(Icons.security_rounded, 'MQTT TLS CREDENTIALS'),
          const SizedBox(height: 10),
          Text(
            'Scoped credentials are fetched from the `mqtt-token` Edge Function when deployed, or stored per-device here without hardcoding secrets in the app.',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: AppColors.secondarySurface,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppColors.border),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'Status: ${mqtt.status.name}',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: mqtt.isHealthy
                        ? AppColors.success
                        : AppColors.textSecondary,
                  ),
                ),
                Text(
                  mqtt.credentialOrigin ??
                      (_hasSavedPass ? 'Saved locally' : 'None'),
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 11,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          if (mqtt.lastError != null && !mqtt.isHealthy) ...[
            const SizedBox(height: 8),
            Text(
              mqtt.lastError!,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: AppColors.warning,
              ),
            ),
          ],
          if (!_loading) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _hostCtrl,
              decoration: const InputDecoration(
                labelText: 'TLS Broker Host',
                hintText: 'broker.hivemq.cloud',
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _userCtrl,
                    decoration: const InputDecoration(labelText: 'Username'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _portCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Port'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _passCtrl,
              obscureText: true,
              decoration: InputDecoration(
                labelText: _hasSavedPass
                    ? 'Password (saved — enter to replace)'
                    : 'Password',
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _topicCtrl,
              decoration: const InputDecoration(labelText: 'Telemetry Topic'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: ElevatedButton(
                    onPressed: _save,
                    child: const Text('Save & Connect'),
                  ),
                ),
                if (_hasSavedPass) ...[
                  const SizedBox(width: 8),
                  OutlinedButton(onPressed: _clear, child: const Text('Clear')),
                ],
              ],
            ),
          ],
        ],
      ),
    );
  }
}

// ─── Data refresh rate ──────────────────────────────────────

class _RefreshRateCard extends ConsumerWidget {
  const _RefreshRateCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentRate = ref.watch(dataRefreshRateProvider);

    return FlatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(Icons.update_rounded, 'DATA REFRESH RATE'),
          const SizedBox(height: 20),
          ...DataRefreshRate.values.map((rate) {
            final isSelected = currentRate == rate;
            return GestureDetector(
              onTap: () {
                HapticFeedback.selectionClick();
                ref.read(dataRefreshRateProvider.notifier).setRate(rate);
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? AppColors.primary.withValues(alpha: 0.15)
                      : AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isSelected
                        ? AppColors.primary.withValues(alpha: 0.4)
                        : AppColors.border,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      rate == DataRefreshRate.live
                          ? Icons.speed_rounded
                          : rate == DataRefreshRate.standard
                          ? Icons.sync_rounded
                          : Icons.eco_rounded,
                      color: isSelected
                          ? AppColors.primary
                          : AppColors.textMuted,
                      size: 20,
                    ),
                    const SizedBox(width: 12),
                    Text(
                      rate.label,
                      style: TextStyle(
                        color: isSelected
                            ? AppColors.primary
                            : AppColors.textPrimary,
                        fontWeight: isSelected
                            ? FontWeight.w600
                            : FontWeight.w500,
                        fontSize: 14,
                      ),
                    ),
                    const Spacer(),
                    if (isSelected)
                      Icon(
                        Icons.check_circle_rounded,
                        color: AppColors.primary,
                        size: 20,
                      ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }
}

// ─── Advanced calibration ───────────────────────────────────

class _CalibrationCard extends ConsumerStatefulWidget {
  const _CalibrationCard();

  @override
  ConsumerState<_CalibrationCard> createState() => _CalibrationCardState();
}

class _CalibrationCardState extends ConsumerState<_CalibrationCard> {
  final _solarCtrl = TextEditingController();
  final _batteryCtrl = TextEditingController();
  final _offsetCtrl = TextEditingController();
  final _divisorCtrl = TextEditingController();
  bool _initialized = false;
  bool _isSaving = false;

  @override
  void dispose() {
    _solarCtrl.dispose();
    _batteryCtrl.dispose();
    _offsetCtrl.dispose();
    _divisorCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final solar = double.tryParse(_solarCtrl.text);
    final battery = double.tryParse(_batteryCtrl.text);
    final offset = double.tryParse(_offsetCtrl.text);
    final divisor = double.tryParse(_divisorCtrl.text);

    if (solar == null || battery == null || offset == null || divisor == null) {
      _toast('Please enter valid numbers', error: true);
      return;
    }
    if (divisor == 0) {
      _toast('Divisor cannot be zero', error: true);
      return;
    }

    setState(() => _isSaving = true);
    try {
      await ref
          .read(supabaseServiceProvider.notifier)
          .updateDeviceMultipliers(
            solarMultiplier: solar,
            batteryMultiplier: battery,
            currentOffset: offset,
            currentDivisor: divisor,
          );
      ref.invalidate(deviceConfigProvider);
      _toast('Calibration saved successfully');
    } catch (e) {
      _toast('Failed to save: $e', error: true);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  void _toast(String msg, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg),
        backgroundColor: error ? AppColors.error : AppColors.success,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final configAsync = ref.watch(deviceConfigProvider);

    return FlatCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionHeader(Icons.tune_rounded, 'ADVANCED CALIBRATION'),
          const SizedBox(height: 12),
          Text(
            'Only modify if you are calibrating sensor readings against a multimeter.',
            style: TextStyle(
              fontSize: 12,
              color: AppColors.textSecondary,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          configAsync.when(
            data: (config) {
              if (config == null) {
                return Text(
                  'No device configuration found.',
                  style: TextStyle(color: AppColors.textMuted, fontSize: 13),
                );
              }
              if (!_initialized) {
                _solarCtrl.text = config.solarVoltageMultiplier.toStringAsFixed(
                  4,
                );
                _batteryCtrl.text = config.batteryVoltageMultiplier
                    .toStringAsFixed(4);
                _offsetCtrl.text = config.currentSensorOffset.toStringAsFixed(
                  4,
                );
                _divisorCtrl.text = config.currentSensorDivisor.toStringAsFixed(
                  4,
                );
                _initialized = true;
              }
              return Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  children: [
                    _inputRow('Solar V Multiplier', _solarCtrl),
                    const SizedBox(height: 12),
                    _inputRow('Battery V Multiplier', _batteryCtrl),
                    const SizedBox(height: 12),
                    _inputRow('Current Offset (V)', _offsetCtrl),
                    const SizedBox(height: 12),
                    _inputRow('Current Divisor (V/A)', _divisorCtrl),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: _isSaving ? null : _save,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          foregroundColor: AppColors.textOnPrimary,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                          ),
                          padding: const EdgeInsets.symmetric(vertical: 12),
                        ),
                        child: _isSaving
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              )
                            : const Text(
                                'Save Calibration',
                                style: TextStyle(fontWeight: FontWeight.w600),
                              ),
                      ),
                    ),
                  ],
                ),
              );
            },
            loading: () => Center(
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: AppColors.primary,
                  strokeWidth: 2,
                ),
              ),
            ),
            error: (_, __) => Text(
              'Unable to load device config',
              style: TextStyle(color: AppColors.error, fontSize: 13),
            ),
          ),
        ],
      ),
    );
  }

  Widget _inputRow(String label, TextEditingController controller) {
    return Row(
      children: [
        Expanded(
          flex: 3,
          child: Text(
            label,
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          flex: 2,
          child: Container(
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.background,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppColors.border),
            ),
            child: TextField(
              controller: controller,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
              decoration: const InputDecoration(
                contentPadding: EdgeInsets.zero,
                border: InputBorder.none,
              ),
            ),
          ),
        ),
      ],
    );
  }
}
