import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/alert_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/home_ble_service.dart';
import '../../data/services/mqtt_service.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/alert_engine.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/settings_scaffold.dart';

class SystemHealthScreen extends ConsumerWidget {
  const SystemHealthScreen({super.key});

  String _formatUptime(int? seconds) {
    if (seconds == null) return 'Not reported by firmware';
    final d = Duration(seconds: seconds);
    if (d.inDays > 0) return '${d.inDays}d ${d.inHours % 24}h ${d.inMinutes % 60}m';
    if (d.inHours > 0) return '${d.inHours}h ${d.inMinutes % 60}m';
    return '${d.inMinutes}m ${d.inSeconds % 60}s';
  }

  String _freshnessLabel(FreshnessStatus s) {
    switch (s) {
      case FreshnessStatus.live:
        return 'Live';
      case FreshnessStatus.delayed:
        return 'Delayed';
      case FreshnessStatus.stale:
        return 'Stale (Cached)';
      case FreshnessStatus.offline:
        return 'Offline';
      case FreshnessStatus.unavailable:
        return 'Unavailable';
    }
  }

  Color _freshnessColor(FreshnessStatus s) {
    switch (s) {
      case FreshnessStatus.live:
        return AppColors.success;
      case FreshnessStatus.delayed:
        return AppColors.warning;
      case FreshnessStatus.stale:
        return AppColors.warning;
      case FreshnessStatus.offline:
        return AppColors.error;
      case FreshnessStatus.unavailable:
        return AppColors.textMuted;
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final alertsState = ref.watch(alertMonitorStateProvider);
    final health = telemetryState.systemHealth;
    final r = telemetryState.reading;

    final scoreColor = health.overallScore >= 80
        ? AppColors.success
        : health.overallScore >= 55
            ? AppColors.warning
            : AppColors.error;

    return SettingsScaffold(
      title: 'System Health',
      subtitle: 'Hardware sensors, transports & intelligent fault history',
      children: [
        // ─── Overall Health Score & ESP32 Telemetry ──────────────
        GlowCard(
          glowColor: scoreColor,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 58,
                    height: 58,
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
                          fontSize: 21,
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
                        Text(
                          health.overallScore >= 80
                              ? 'System Healthy'
                              : health.overallScore >= 55
                                  ? 'Attention Recommended'
                                  : 'Degraded / Offline',
                          style: GoogleFonts.inter(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Row(
                          children: [
                            Container(
                              width: 7,
                              height: 7,
                              decoration: BoxDecoration(
                                color: _freshnessColor(health.freshness),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'ESP32 Gateway · ${_freshnessLabel(health.freshness)}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              _kv(
                'ESP32 Last Seen',
                health.esp32LastSeen != null
                    ? DateFormat('MMM d, h:mm:ss a')
                        .format(health.esp32LastSeen!.toLocal())
                    : 'Not yet observed',
              ),
              _div(),
              _kv(
                'Firmware Version',
                r.firmwareVersion ?? 'Not reported by firmware',
              ),
              _div(),
              _kv('ESP32 Uptime', _formatUptime(r.uptimeSeconds)),
              _div(),
              _kv(
                'Free Heap Memory',
                r.freeHeapBytes != null
                    ? '${(r.freeHeapBytes! / 1024).toStringAsFixed(1)} KB'
                    : 'Not reported by firmware',
              ),
              _div(),
              _kv(
                'Wi-Fi RSSI',
                r.wifiRssi != 0 ? '${r.wifiRssi} dBm' : 'Unavailable',
              ),
              _div(),
              _kv(
                'Telemetry Interval',
                health.avgDeliveryIntervalSec != null
                    ? '${health.avgDeliveryIntervalSec!.toStringAsFixed(1)} s avg'
                    : 'Measuring...',
              ),
              _div(),
              _kv(
                'Today Missing Data',
                health.missingTelemetryPct != null
                    ? '${health.missingTelemetryPct!.toStringAsFixed(1)}%'
                    : 'No window samples',
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── Transport Status Cards ──────────────────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(Icons.hub_rounded, 'CONNECTIVITY TRANSPORTS'),
              const SizedBox(height: 14),
              _TransportTile(
                title: 'MQTT Live Stream',
                status: _mqttStatusLabel(health.mqtt.status),
                color: health.mqtt.isHealthy
                    ? AppColors.success
                    : health.mqtt.status == MqttLinkStatus.unconfigured
                        ? AppColors.textMuted
                        : AppColors.warning,
                detail: health.mqtt.status == MqttLinkStatus.unconfigured
                    ? 'Configure credentials in Settings → Device Tools or deploy mqtt-token Edge Function'
                    : 'Host: ${health.mqtt.brokerHost ?? '-'} · Messages: ${health.mqtt.messageCount} · Reconnects: ${health.mqtt.reconnectCount} · Dropped: ${health.mqtt.malformedCount + health.mqtt.duplicateCount}',
                trailing: IconButton(
                  tooltip: 'Reconnect MQTT',
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    ref.read(supabaseServiceProvider.notifier).reconnectMqtt();
                  },
                  icon: Icon(Icons.refresh_rounded,
                      size: 19, color: AppColors.primary),
                ),
              ),
              _div(),
              _TransportTile(
                title: 'Supabase Cloud Sync',
                status: health.supabase.isHealthy
                    ? 'Healthy'
                    : health.supabase.consecutiveFailures > 0
                        ? 'Degraded (${health.supabase.consecutiveFailures} fails)'
                        : 'Idle',
                color: health.supabase.isHealthy
                    ? AppColors.success
                    : AppColors.warning,
                detail: health.supabase.lastSuccessAt != null
                    ? 'Last sync: ${DateFormat('h:mm:ss a').format(health.supabase.lastSuccessAt!.toLocal())}'
                        '${health.supabase.lastLatencyMs != null ? ' · ${health.supabase.lastLatencyMs} ms' : ''}'
                    : 'Waiting for first cloud response',
              ),
              _div(),
              _TransportTile(
                title: 'Bluetooth LE Backup',
                status: _bleStatusLabel(health.ble.status),
                color: health.ble.status == BleLinkStatus.connected
                    ? AppColors.teal
                    : health.ble.status == BleLinkStatus.disabled
                        ? AppColors.textMuted
                        : AppColors.warning,
                detail: health.ble.message ??
                    'Packets decoded: ${health.ble.packetsDecoded} · Dropped: ${health.ble.packetsDropped}',
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── Independent Sensor Diagnostics ──────────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(Icons.sensors_rounded, 'SENSOR DIAGNOSTICS'),
              const SizedBox(height: 12),
              for (var i = 0; i < health.sensors.length; i++) ...[
                _SensorDiagRow(sensor: health.sensors[i]),
                if (i < health.sensors.length - 1) _div(),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── Active Alerts ───────────────────────────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _header(
                Icons.notifications_active_rounded,
                'ACTIVE ALERTS (${alertsState.activeAlerts.length})',
              ),
              const SizedBox(height: 12),
              if (alertsState.activeAlerts.isEmpty)
                Text(
                  'No active hardware, electrical, or connectivity faults detected.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppColors.textSecondary,
                  ),
                )
              else
                for (final a in alertsState.activeAlerts) ...[
                  _AlertCardTile(alert: a),
                  const SizedBox(height: 10),
                ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── Alert History ───────────────────────────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _header(
                      Icons.history_rounded,
                      'ALERT HISTORY (${alertsState.history.length})',
                    ),
                  ),
                  if (alertsState.history.isNotEmpty)
                    TextButton(
                      onPressed: () => ref
                          .read(alertMonitorStateProvider.notifier)
                          .clearHistory(),
                      child: const Text('Clear'),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              if (alertsState.history.isEmpty)
                Text(
                  'Alert events and automatic recoveries will appear here.',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppColors.textMuted,
                  ),
                )
              else
                for (final a in alertsState.history.take(20)) ...[
                  _AlertCardTile(alert: a, compact: true),
                  const SizedBox(height: 8),
                ],
            ],
          ),
        ),
      ],
    );
  }

  String _mqttStatusLabel(MqttLinkStatus s) {
    switch (s) {
      case MqttLinkStatus.unconfigured:
        return 'Not Configured';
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
      case BleLinkStatus.disconnected:
        return 'Disconnected';
    }
  }

  Widget _header(IconData icon, String title) {
    return Row(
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
        Text(
          title,
          style: GoogleFonts.inter(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 1.0,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _kv(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 12.5,
            color: AppColors.textSecondary,
          ),
        ),
        Text(
          value,
          style: GoogleFonts.jetBrainsMono(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _div() => Divider(color: AppColors.borderLight, height: 16);
}

class _TransportTile extends StatelessWidget {
  final String title;
  final String status;
  final Color color;
  final String detail;
  final Widget? trailing;

  const _TransportTile({
    required this.title,
    required this.status,
    required this.color,
    required this.detail,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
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
              const SizedBox(height: 4),
              Text(
                detail,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                  height: 1.35,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _SensorDiagRow extends StatelessWidget {
  final SensorDiagnostic sensor;
  const _SensorDiagRow({required this.sensor});

  @override
  Widget build(BuildContext context) {
    final Color color;
    final String statusText;
    switch (sensor.status) {
      case SensorHealthStatus.healthy:
        color = AppColors.success;
        statusText = 'Healthy';
        break;
      case SensorHealthStatus.degraded:
        color = AppColors.warning;
        statusText = 'Check';
        break;
      case SensorHealthStatus.unavailable:
        color = AppColors.error;
        statusText = 'Unavailable';
        break;
      case SensorHealthStatus.unverified:
        color = AppColors.textMuted;
        statusText = 'Unverified';
        break;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          margin: const EdgeInsets.only(top: 4),
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    sensor.name,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  Text(
                    statusText,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                ],
              ),
              Text(
                '${sensor.hardware} · ${sensor.detail}',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
      ],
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
        break;
      case AlertSeverity.warning:
        color = AppColors.warning;
        break;
      case AlertSeverity.info:
        color = AppColors.teal;
        break;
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
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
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
