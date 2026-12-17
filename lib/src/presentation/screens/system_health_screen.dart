import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/alert_provider.dart';
import '../../data/providers/historical_analytics_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/home_ble_service.dart';
import '../../data/services/mqtt_service.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/v6_diagnostics.dart';
import '../../domain/services/alert_engine.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/power_history_chart.dart';
import '../widgets/settings_scaffold.dart';

class SystemHealthScreen extends ConsumerStatefulWidget {
  const SystemHealthScreen({super.key});

  @override
  ConsumerState<SystemHealthScreen> createState() => _SystemHealthScreenState();
}

class _SystemHealthScreenState extends ConsumerState<SystemHealthScreen> {
  bool _expandAdvanced = false;
  int _reliabilityDays = 7;

  String _formatUptime(int? seconds) {
    if (seconds == null) return 'Unavailable';
    final d = Duration(seconds: seconds);
    if (d.inDays > 0) {
      return '${d.inDays}d ${d.inHours % 24}h ${d.inMinutes % 60}m';
    }
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
    return '${d.inMinutes}m ${d.inSeconds % 60}s';
  }

  String _fmtDuration(double sec) {
    if (sec <= 0) return '0s';
    final d = Duration(seconds: sec.round());
    if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h';
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
    if (d.inMinutes > 0) return '${d.inMinutes}m ${d.inSeconds % 60}s';
    return '${d.inSeconds}s';
  }

  String _fmtBytesKb(int? bytes) {
    if (bytes == null) return 'Unavailable';
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
    }
    return '${(bytes / 1024.0).toStringAsFixed(1)} KB';
  }

  Color _availabilityColor(DeviceAvailabilityState state) {
    switch (state) {
      case DeviceAvailabilityState.online:
        return AppColors.success;
      case DeviceAvailabilityState.bluetoothOnly:
      case DeviceAvailabilityState.firmwareUpdating:
        return AppColors.teal;
      case DeviceAvailabilityState.cloudDelayed:
      case DeviceAvailabilityState.sensorFailure:
      case DeviceAvailabilityState.wifiDisconnected:
      case DeviceAvailabilityState.internetUnavailable:
      case DeviceAvailabilityState.supabaseUnavailable:
        return AppColors.warning;
      case DeviceAvailabilityState.offline:
        return AppColors.error;
      case DeviceAvailabilityState.unknown:
        return AppColors.textMuted;
    }
  }

  String _mqttStatusLabel(MqttLinkStatus s, bool? fwEnabled) {
    if (fwEnabled == false) return 'Disabled in V6.2';
    switch (s) {
      case MqttLinkStatus.unconfigured:
        return 'Optional / Off';
      case MqttLinkStatus.disconnected:
        return 'Disconnected';
      case MqttLinkStatus.connecting:
        return 'Connecting';
      case MqttLinkStatus.connected:
        return 'Connected';
      case MqttLinkStatus.backoffWaiting:
        return 'Reconnecting';
      case MqttLinkStatus.pausedBackground:
        return 'Paused (BG)';
    }
  }

  String _bleStatusLabel(BleLinkStatus s) {
    switch (s) {
      case BleLinkStatus.disabled:
        return 'Disabled';
      case BleLinkStatus.disconnected:
        return 'Disconnected';
      case BleLinkStatus.adapterOff:
        return 'Bluetooth Off';
      case BleLinkStatus.permissionDenied:
        return 'Permission Required';
      case BleLinkStatus.scanning:
        return 'Scanning';
      case BleLinkStatus.connecting:
        return 'Connecting';
      case BleLinkStatus.connected:
        return 'Connected';
      case BleLinkStatus.backoffWaiting:
        return 'Reconnecting';
    }
  }

  Future<void> _exportReport({
    required BuildContext context,
    required SystemReliabilityReport report,
    required String format,
  }) async {
    final content = format == 'csv'
        ? report.toCsvString(homeGatewayId)
        : report.toRedactedJsonString(homeGatewayId);
    await Clipboard.setData(ClipboardData(text: content));
    String? savedPath;
    try {
      final ts = DateFormat('yyyyMMdd_HHmmss').format(DateTime.now());
      final file = File(
        '${Directory.systemTemp.path}${Platform.pathSeparator}keravolt_reliability_$ts.$format',
      );
      await file.writeAsString(content);
      savedPath = file.path;
    } catch (_) {}

    if (!context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          savedPath != null
              ? 'Copied secret-free ${format.toUpperCase()} report & saved to $savedPath'
              : 'Copied secret-free ${format.toUpperCase()} diagnostics report to clipboard',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final alertsState = ref.watch(alertMonitorStateProvider);
    final freshThresholdSec = ref.watch(cloudFreshnessThresholdProvider);
    final reliabilityAsync = ref.watch(
      systemReliabilityProvider(_reliabilityDays),
    );
    final todayDayAsync = ref.watch(selectedDayAnalyticsProvider);
    final health = telemetryState.systemHealth;
    final r = telemetryState.reading;
    final v6 = health.v6;

    final scoreColor = health.overallScore >= 80
        ? AppColors.success
        : health.overallScore >= 55
        ? AppColors.warning
        : AppColors.error;
    final availColor = _availabilityColor(health.availabilityState);

    return SettingsScaffold(
      title: 'System Health & Reliability',
      subtitle:
          'ESP32 V6.2 diagnostics, sensor health, thermal & outage history',
      children: [
        // ─── Primary Health Dashboard Card ──────────────────────
        GlowCard(
          glowColor: availColor,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: scoreColor.withValues(alpha: 0.14),
                      border: Border.all(
                        color: scoreColor.withValues(alpha: 0.45),
                        width: 2,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        '${health.overallScore}',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: scoreColor,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: availColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            health.availabilityState.label,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: availColor,
                            ),
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          health.availabilityReason,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Primary KPI Grid
              Row(
                children: [
                  Expanded(
                    child: _PrimaryStatBox(
                      label: 'Firmware',
                      value: r.firmwareVersion != null
                          ? 'v${r.firmwareVersion}'
                          : 'Unknown',
                      sub: v6?.bootId != null
                          ? 'Boot ${v6!.bootId}'
                          : 'Gateway',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PrimaryStatBox(
                      label: 'Uptime',
                      value: _formatUptime(v6?.uptimeS ?? r.uptimeSeconds),
                      sub: v6?.bootCount != null
                          ? 'Boots: ${v6!.bootCount}'
                          : 'MCU clock',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PrimaryStatBox(
                      label: 'Free Heap',
                      value: _fmtBytesKb(v6?.freeHeap ?? r.freeHeapBytes),
                      sub: v6?.minFreeHeap != null
                          ? 'Min ${_fmtBytesKb(v6!.minFreeHeap)}'
                          : 'RAM headroom',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _PrimaryStatBox(
                      label: 'Chip Temp (Est.)',
                      value: (v6?.hasValidChipTemperature ?? false)
                          ? '${v6!.chipTemperatureC!.toStringAsFixed(1)} °C'
                          : 'Unavailable',
                      sub:
                          v6?.chipTemperaturePeakC != null &&
                              v6!.chipTemperaturePeakC! > -20 &&
                              v6.chipTemperaturePeakC! < 125
                          ? 'Peak ${v6.chipTemperaturePeakC!.toStringAsFixed(1)} °C'
                          : 'Uncalibrated MCU',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PrimaryStatBox(
                      label: 'Wi-Fi Signal',
                      value: r.wifiRssi != 0
                          ? '${r.wifiRssi} dBm'
                          : 'Unavailable',
                      sub: v6?.wifiProfile != null
                          ? '${v6!.wifiProfile}${v6.wifiChannel != null ? ' · ch${v6.wifiChannel}' : ''}'
                          : 'Station RSSI',
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _PrimaryStatBox(
                      label: 'Last Seen',
                      value: health.esp32LastSeen != null
                          ? DateFormat(
                              'h:mm:ss a',
                            ).format(health.esp32LastSeen!.toLocal())
                          : '--:--',
                      sub: telemetryState.isUsingBle
                          ? 'Bluetooth'
                          : 'Cloud/Realtime',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Estimated Chip Temperature & Trend Card ───────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _header(
                    Icons.thermostat_rounded,
                    'ESP32 CHIP THERMAL (ESTIMATED)',
                  ),
                  if (v6?.hasValidChipTemperature ?? false)
                    Text(
                      '${v6!.chipTemperatureC!.toStringAsFixed(1)} °C',
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 13,
                        fontWeight: FontWeight.w800,
                        color: AppColors.solar,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Measured using the classic ESP32 internal silicon temperature register — uncalibrated estimate for relative MCU thermal trend only, NOT ambient air temperature.',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textMuted,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 10),
              if (health.chipTempHistory.length >= 2)
                PowerHistoryChart(
                  height: 125,
                  points: [
                    for (final pt in health.chipTempHistory)
                      TelemetryChartPoint(value: pt.tempC, timestamp: pt.at),
                  ],
                  unit: '°C',
                  lineColor: AppColors.solar,
                  minSpan: 10,
                )
              else if (todayDayAsync.value?.chipTempAvgC != null)
                Text(
                  'Today cloud stats: Avg ${todayDayAsync.value!.chipTempAvgC!.toStringAsFixed(1)}°C · '
                  'Min ${todayDayAsync.value!.chipTempMinC?.toStringAsFixed(1) ?? '--'}°C · '
                  'Peak ${todayDayAsync.value!.chipTempPeakC?.toStringAsFixed(1) ?? '--'}°C (estimate).',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppColors.textSecondary,
                  ),
                )
              else
                Text(
                  'Collecting chip temperature samples over Cloud/Bluetooth...',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Connectivity & Freshness Thresholds ───────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(Icons.hub_rounded, 'CLOUD, REALTIME, BLUETOOTH & MQTT'),
              const SizedBox(height: 12),
              _TransportTile(
                title: 'Supabase Realtime (Primary Cloud)',
                status: health.realtime.subscribed
                    ? (health.realtime.lastEventAt != null
                          ? 'Subscribed · Live'
                          : 'Subscribed')
                    : health.realtime.statusLabel,
                color: health.realtime.subscribed
                    ? AppColors.success
                    : AppColors.warning,
                detail:
                    'Last event: ${health.realtime.lastEventAt != null ? DateFormat('h:mm:ss a').format(health.realtime.lastEventAt!.toLocal()) : 'Awaiting INSERT'} · '
                    'Reconnects: ${health.realtime.reconnectCount} · REST latency: ${health.supabase.lastLatencyMs ?? '--'} ms',
              ),
              _div(),
              _TransportTile(
                title: 'Bluetooth LE Direct',
                status: _bleStatusLabel(health.ble.status),
                color: health.ble.status == BleLinkStatus.connected
                    ? AppColors.teal
                    : (health.ble.status == BleLinkStatus.disabled
                          ? AppColors.textMuted
                          : AppColors.warning),
                detail:
                    health.ble.message ??
                    'Packets decoded: ${health.ble.packetsDecoded} · Dropped: ${health.ble.packetsDropped}',
              ),
              _div(),
              _TransportTile(
                title: 'MQTT Broker (Optional in V6.2)',
                status: _mqttStatusLabel(health.mqtt.status, v6?.mqttEnabled),
                color: v6?.mqttEnabled == false
                    ? AppColors.textMuted
                    : (health.mqtt.isHealthy
                          ? AppColors.success
                          : AppColors.warning),
                detail: v6?.mqttEnabled == false
                    ? 'MQTT disabled on ESP32 V6.2 — device stays online via Supabase Realtime & BLE'
                    : 'Messages: ${health.mqtt.messageCount} · Reconnects: ${health.mqtt.reconnectCount}',
              ),
              const Divider(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Cloud Freshness Window (5s cadence)',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    '${freshThresholdSec}s',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
              Slider(
                value: freshThresholdSec.toDouble().clamp(8, 60),
                min: 8,
                max: 60,
                divisions: 26,
                onChanged: (v) => ref
                    .read(cloudFreshnessThresholdProvider.notifier)
                    .setSeconds(v.round()),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Per-Sensor Health with Expandable ADC & Calibration Details ─
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(
                Icons.sensors_rounded,
                'SENSOR HEALTH & FAULT DIAGNOSTICS',
              ),
              const SizedBox(height: 10),
              for (var i = 0; i < health.sensors.length; i++) ...[
                _ExpandableSensorRow(sensor: health.sensors[i]),
                if (i < health.sensors.length - 1) _div(),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Expandable Advanced V6.2 Device Diagnostics ─────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => setState(() => _expandAdvanced = !_expandAdvanced),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _header(
                      Icons.developer_board_rounded,
                      'ADVANCED ESP32 V6.2 DIAGNOSTICS',
                    ),
                    Icon(
                      _expandAdvanced
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ),
              if (_expandAdvanced) ...[
                const SizedBox(height: 12),
                _kv(
                  'Free / Min / Largest Block',
                  '${_fmtBytesKb(v6?.freeHeap ?? r.freeHeapBytes)} / ${_fmtBytesKb(v6?.minFreeHeap)} / ${_fmtBytesKb(v6?.largestFreeBlock)}',
                ),
                _kv(
                  'CPU / Reset Reason',
                  '${v6?.cpuMhz ?? '--'} MHz · ${v6?.resetReasonLabel ?? 'Unavailable'}',
                ),
                _kv(
                  'Boot Count / Boot ID / Seq',
                  '${v6?.bootCount ?? '--'} / ${v6?.bootId ?? '--'} / ${v6?.sequence ?? '--'}',
                ),
                _kv(
                  'Sampling Freq (Cur / Peak)',
                  '${v6?.sampleHz?.toStringAsFixed(2) ?? '--'} Hz / ${v6?.peakSampleHz?.toStringAsFixed(2) ?? '--'} Hz',
                ),
                _kv(
                  'Sampling Work (Cur / Peak)',
                  '${v6?.sampleWorkMs?.toStringAsFixed(0) ?? '--'} ms / ${v6?.samplePeakWorkMs?.toStringAsFixed(0) ?? '--'} ms',
                ),
                _kv(
                  'Wi-Fi SSID / Profile / Ch',
                  '${v6?.wifiSsid ?? 'Not reported by FW'} · ${v6?.wifiProfile ?? '--'} · ch ${v6?.wifiChannel ?? '--'}',
                ),
                _kv(
                  'Wi-Fi Disc / IP Lost / Recoveries',
                  '${v6?.wifiDisconnectCount ?? 0} (${v6?.wifiDisconnectReasonLabel ?? '--'}) · IP lost ${v6?.wifiLostIpCount ?? 0} · Switches ${v6?.wifiRecoverySwitches ?? 0}',
                ),
                _kv(
                  'HTTP Fails / GET / POST Codes',
                  '${v6?.httpFailures ?? 0} fails · GET ${v6?.httpGetCode ?? '--'} · POST ${v6?.httpPostCode ?? '--'}',
                ),
                _kv(
                  'Last POST / Max Gap / Payload Rate',
                  '${v6?.postDurationMs ?? '--'} ms · max gap ${v6?.cloudMaxUploadGapMs != null ? _fmtDuration(v6!.cloudMaxUploadGapMs! / 1000.0) : '--'} · burst ${v6?.postPeakPayloadBytesPerS != null ? '${(v6!.postPeakPayloadBytesPerS! / 1024).toStringAsFixed(1)} KB/s (HTTP payload)' : '--'}',
                ),
              ] else ...[
                const SizedBox(height: 6),
                Text(
                  'Tap to inspect MCU heap, CPU, reset reason, sampling jitter, Wi-Fi recovery counters, and HTTP transport telemetry.',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Historical System Reliability & Outage History ───────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _header(Icons.shield_outlined, 'SYSTEM RELIABILITY HISTORY'),
                  SegmentedButton<int>(
                    style: SegmentedButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                      textStyle: GoogleFonts.inter(fontSize: 10.5),
                    ),
                    segments: const [
                      ButtonSegment(value: 1, label: Text('24h')),
                      ButtonSegment(value: 7, label: Text('7d')),
                      ButtonSegment(value: 30, label: Text('30d')),
                    ],
                    selected: {_reliabilityDays},
                    onSelectionChanged: (s) =>
                        setState(() => _reliabilityDays = s.first),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              reliabilityAsync.when(
                data: (rel) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: _PrimaryStatBox(
                            label: 'Availability',
                            value: '${rel.availabilityPct.toStringAsFixed(1)}%',
                            sub: '${rel.totalSamples} packets',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _PrimaryStatBox(
                            label: 'Outages / Gap',
                            value: '${rel.outageCount}',
                            sub: 'Max ${_fmtDuration(rel.longestGapSeconds)}',
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _PrimaryStatBox(
                            label: 'Reboots',
                            value: '${rel.rebootCount}',
                            sub: 'MinRAM ${_fmtBytesKb(rel.minFreeHeap)}',
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    _kv(
                      'Peak Chip Temp (Period)',
                      rel.peakChipTempC != null
                          ? '${rel.peakChipTempC!.toStringAsFixed(1)} °C (est.)'
                          : 'Unavailable',
                    ),
                    _kv(
                      'Wi-Fi / HTTP Failure Deltas',
                      'Wi-Fi ${rel.wifiDisconnectsDelta} drops · HTTP ${rel.httpFailuresDelta} fails',
                    ),
                    _kv(
                      'Sensor Outages (Curr / Solar V / Batt)',
                      '${_fmtDuration(rel.currentUnavailableSeconds)} / ${_fmtDuration(rel.solarUnavailableSeconds)} / ${_fmtDuration(rel.batteryUnavailableSeconds)}',
                    ),
                    _kv(
                      'PZEM Availability',
                      '${rel.pzemAvailabilityPct.toStringAsFixed(1)}% (${_fmtDuration(rel.pzemUnavailableSeconds)} unavailable)',
                    ),
                    if (rel.events.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        'Recent Outages & Reboots (${math.min(rel.events.length, 6)} shown)',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final ev in rel.events.take(6))
                        Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.secondarySurface,
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  ev.cause == 'probable_reboot'
                                      ? Icons.restart_alt_rounded
                                      : ev.cause == 'network_or_cloud_gap'
                                      ? Icons.wifi_off_rounded
                                      : Icons.help_outline_rounded,
                                  size: 15,
                                  color: ev.cause == 'probable_reboot'
                                      ? AppColors.warning
                                      : AppColors.textMuted,
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    '${DateFormat('MMM d h:mm a').format(ev.endedAt.toLocal())} · ${ev.cause == 'probable_reboot'
                                        ? 'Probable Reboot (${V6Diagnostics.describeResetReason(ev.resetReason)})'
                                        : ev.cause == 'network_or_cloud_gap'
                                        ? 'Network / Cloud Gap'
                                        : 'Unknown cause'}',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                                ),
                                Text(
                                  _fmtDuration(ev.durationSeconds),
                                  style: GoogleFonts.jetBrainsMono(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _exportReport(
                              context: context,
                              report: rel,
                              format: 'json',
                            ),
                            icon: const Icon(
                              Icons.data_object_rounded,
                              size: 15,
                            ),
                            label: const Text('Export JSON'),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _exportReport(
                              context: context,
                              report: rel,
                              format: 'csv',
                            ),
                            icon: const Icon(
                              Icons.table_chart_outlined,
                              size: 15,
                            ),
                            label: const Text('Export CSV'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                loading: () => const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                error: (_, __) => Text(
                  'Unable to load system reliability history.',
                  style: GoogleFonts.inter(color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Active Alerts & Alert History (preserved!) ──────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(
                Icons.notifications_active_rounded,
                'ACTIVE ALERTS (${alertsState.activeAlerts.length})',
              ),
              const SizedBox(height: 10),
              if (alertsState.activeAlerts.isEmpty)
                Text(
                  'No active hardware, electrical, or connectivity faults detected.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                  ),
                )
              else
                for (final a in alertsState.activeAlerts) ...[
                  _AlertCardTile(alert: a),
                  const SizedBox(height: 8),
                ],
              if (alertsState.history.isNotEmpty) ...[
                const Divider(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'Recent Alert History (${alertsState.history.length})',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textMuted,
                      ),
                    ),
                    TextButton(
                      onPressed: () => ref
                          .read(alertMonitorStateProvider.notifier)
                          .clearHistory(),
                      child: const Text('Clear'),
                    ),
                  ],
                ),
                for (final a in alertsState.history.take(10)) ...[
                  _AlertCardTile(alert: a, compact: true),
                  const SizedBox(height: 6),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _header(IconData icon, String title) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: AppColors.primary.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, color: AppColors.primary, size: 15),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: Text(
          title,
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.1,
            color: AppColors.textMuted,
          ),
        ),
      ),
    ],
  );

  Widget _kv(String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 5,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              color: AppColors.textSecondary,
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

  Widget _div() => Divider(color: AppColors.borderLight, height: 14);
}

class _PrimaryStatBox extends StatelessWidget {
  final String label;
  final String value;
  final String sub;

  const _PrimaryStatBox({
    required this.label,
    required this.value,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.secondarySurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 10,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _TransportTile extends StatelessWidget {
  final String title;
  final String status;
  final Color color;
  final String detail;

  const _TransportTile({
    required this.title,
    required this.status,
    required this.color,
    required this.detail,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                title,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                status,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: color,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 3),
        Text(
          detail,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            color: AppColors.textSecondary,
            height: 1.35,
          ),
        ),
      ],
    );
  }
}

class _ExpandableSensorRow extends StatefulWidget {
  final SensorDiagnostic sensor;
  const _ExpandableSensorRow({required this.sensor});

  @override
  State<_ExpandableSensorRow> createState() => _ExpandableSensorRowState();
}

class _ExpandableSensorRowState extends State<_ExpandableSensorRow> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final s = widget.sensor;
    final Color statusColor;
    switch (s.status) {
      case SensorHealthStatus.healthy:
        statusColor = AppColors.success;
      case SensorHealthStatus.degraded:
        statusColor = AppColors.warning;
      case SensorHealthStatus.unavailable:
        statusColor = AppColors.error;
      case SensorHealthStatus.unverified:
        statusColor = AppColors.textMuted;
    }

    return InkWell(
      onTap: () => setState(() => _expanded = !_expanded),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.name,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimary,
                        ),
                      ),
                      Text(
                        '${s.hardware} · ${s.detail}',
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
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    s.quality.label,
                    style: GoogleFonts.inter(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: statusColor,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  size: 18,
                  color: AppColors.textMuted,
                ),
              ],
            ),
            if (s.faultTags.isNotEmpty) ...[
              const SizedBox(height: 5),
              Wrap(
                spacing: 6,
                runSpacing: 4,
                children: [
                  for (final tag in s.faultTags)
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.warning.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        tag,
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight: FontWeight.w600,
                          color: AppColors.warning,
                        ),
                      ),
                    ),
                ],
              ),
            ],
            if (_expanded) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (s.explanation != null)
                      Text(
                        s.explanation!,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    const SizedBox(height: 6),
                    Text(
                      'ADC V: ${s.rawAdcVoltage?.toStringAsFixed(3) ?? '--'} V · '
                      'Median: ${s.adcMedianMv?.toStringAsFixed(0) ?? '--'} mV · '
                      'Spread: ${s.adcSpreadMv?.toStringAsFixed(0) ?? '--'} mV\n'
                      'Invalid streak: ${s.invalidStreak ?? 0} · Total invalid: ${s.invalidCount ?? 0} · '
                      'Calib: ${s.calibrationValue?.toStringAsFixed(3) ?? '--'}\n'
                      'Last valid: ${s.lastValidAt != null ? DateFormat('MMM d h:mm:ss a').format(s.lastValidAt!.toLocal()) : 'Never'}',
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 10.5,
                        color: AppColors.textPrimary,
                        height: 1.45,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _AlertCardTile extends StatelessWidget {
  final SystemAlert alert;
  final bool compact;

  const _AlertCardTile({required this.alert, this.compact = false});

  @override
  Widget build(BuildContext context) {
    final Color color;
    switch (alert.severity) {
      case AlertSeverity.critical:
        color = AppColors.error;
      case AlertSeverity.warning:
        color = AppColors.warning;
      case AlertSeverity.info:
        color = AppColors.teal;
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.secondarySurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: alert.isActive
              ? color.withValues(alpha: 0.45)
              : AppColors.border,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  alert.severity.name.toUpperCase(),
                  style: GoogleFonts.inter(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: color,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  alert.title,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              Text(
                alert.isActive ? 'ACTIVE' : 'RESOLVED',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w700,
                  color: alert.isActive ? color : AppColors.success,
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            alert.explanation,
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppColors.textSecondary,
              height: 1.35,
            ),
          ),
          if (!compact) ...[
            const SizedBox(height: 6),
            Text(
              'Action: ${alert.recommendation}',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: AppColors.textPrimary,
                height: 1.35,
              ),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            alert.resolvedAt != null
                ? 'Triggered ${DateFormat('MMM d, h:mm a').format(alert.triggeredAt.toLocal())} · Resolved ${DateFormat('h:mm a').format(alert.resolvedAt!.toLocal())}'
                : 'Triggered ${DateFormat('MMM d, h:mm:ss a').format(alert.triggeredAt.toLocal())}',
            style: GoogleFonts.jetBrainsMono(
              fontSize: 10,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}
