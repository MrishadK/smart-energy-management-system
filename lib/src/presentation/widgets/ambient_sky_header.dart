import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/telemetry_provider.dart';
import '../../data/services/home_ble_service.dart';
import '../../data/services/sun_tracking_service.dart';
import '../themes/app_theme.dart';

/// Time- and weather-reactive compact ambient header strip tailored to Nooradi,
/// showing cloud coverage, temperature, irradiance, sunrise/sunset, Wi-Fi RSSI,
/// cloud logging health, and quick BLE toggle.
class AmbientSkyHeader extends StatelessWidget {
  final SunTrackingState sun;
  final EffectiveTelemetryState state;
  final bool isLogging;
  final DateTime? savedAt;
  final int wifiRssi;
  final VoidCallback onToggleBluetooth;

  const AmbientSkyHeader({
    super.key,
    required this.sun,
    required this.state,
    required this.isLogging,
    required this.savedAt,
    required this.wifiRssi,
    required this.onToggleBluetooth,
  });

  bool get _isRainOrStorm {
    final code = sun.weatherCode;
    final lbl = sun.weatherLabel.toLowerCase();
    return (code != null && code >= 51) ||
        lbl.contains('rain') ||
        lbl.contains('drizzle') ||
        lbl.contains('storm') ||
        lbl.contains('shower');
  }

  List<Color> _skyGradient() {
    final el = sun.astro.elevationDeg;
    final cloudy = _isRainOrStorm || (sun.cloudCoverPct ?? 0) >= 65;
    if (el <= 0) {
      return [
        const Color(0xFF0E141D),
        const Color(0xFF13131A),
        AppColors.surface,
      ];
    }
    if (cloudy) {
      return [
        const Color(0xFF171E24),
        const Color(0xFF181A1F),
        AppColors.surface,
      ];
    }
    if (el < 16) {
      return [
        const Color(0xFF281A10),
        const Color(0xFF1A1616),
        AppColors.surface,
      ];
    }
    return [
      const Color(0xFF1F1B10),
      const Color(0xFF161918),
      AppColors.surface,
    ];
  }

  IconData _weatherIcon() {
    if (sun.isNight) return Icons.nights_stay_rounded;
    if (_isRainOrStorm) return Icons.grain_rounded;
    if ((sun.cloudCoverPct ?? 0) >= 55 ||
        sun.weatherLabel.toLowerCase().contains('overcast') ||
        sun.weatherLabel.toLowerCase().contains('cloud')) {
      return Icons.cloud_rounded;
    }
    if (sun.astro.elevationDeg < 14) return Icons.wb_twilight_rounded;
    return Icons.wb_sunny_rounded;
  }

  Color _accent() {
    if (sun.isNight) return AppColors.teal;
    if (_isRainOrStorm || (sun.cloudCoverPct ?? 0) >= 75) {
      return AppColors.platinum;
    }
    return AppColors.solar;
  }

  String _fmtShortTime(DateTime? dt) =>
      dt == null ? '--:--' : DateFormat('h:mm a').format(dt);

  @override
  Widget build(BuildContext context) {
    final accent = _accent();
    final timeStr = DateFormat('h:mm a').format(DateTime.now());
    final tempStr = sun.temperatureC != null
        ? '${sun.temperatureC!.round()}°C'
        : '--°C';
    final rssiText = wifiRssi != 0 ? '$wifiRssi dBm' : 'RSSI --';
    final cloudPct = sun.cloudCoverPct;
    final ghi = sun.shortwaveRadiationWm2;

    final bleHealth = state.systemHealth.ble;
    final String bleLabel;
    final IconData bleIcon;
    final Color bleColor;
    if (state.isUsingBle) {
      bleLabel = 'Live';
      bleIcon = Icons.bluetooth_connected_rounded;
      bleColor = AppColors.teal;
    } else if (!state.bluetoothEnabled) {
      bleLabel = 'BLE';
      bleIcon = Icons.bluetooth_rounded;
      bleColor = AppColors.textMuted;
    } else {
      switch (bleHealth.status) {
        case BleLinkStatus.adapterOff:
          bleLabel = 'Off';
          bleIcon = Icons.bluetooth_disabled_rounded;
          bleColor = AppColors.warning;
        case BleLinkStatus.permissionDenied:
          bleLabel = 'Perm';
          bleIcon = Icons.bluetooth_disabled_rounded;
          bleColor = AppColors.error;
        case BleLinkStatus.connecting:
          bleLabel = 'Link';
          bleIcon = Icons.bluetooth_searching_rounded;
          bleColor = AppColors.primary;
        case BleLinkStatus.connected:
          bleLabel = 'Wait';
          bleIcon = Icons.bluetooth_connected_rounded;
          bleColor = AppColors.warning;
        case BleLinkStatus.backoffWaiting:
        case BleLinkStatus.disconnected:
          bleLabel = 'Retry';
          bleIcon = Icons.bluetooth_searching_rounded;
          bleColor = AppColors.warning;
        case BleLinkStatus.scanning:
        case BleLinkStatus.disabled:
          bleLabel = 'Scan';
          bleIcon = Icons.bluetooth_searching_rounded;
          bleColor = AppColors.primary;
      }
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(13, 10, 13, 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: _skyGradient(),
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.20)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(_weatherIcon(), color: accent, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${sun.weatherLabel} · $tempStr',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      '$timeStr · Nooradi · $rssiText',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        color: AppColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: onToggleBluetooth,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: state.bluetoothEnabled
                        ? bleColor.withValues(alpha: 0.16)
                        : AppColors.secondarySurface,
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: state.bluetoothEnabled
                          ? bleColor.withValues(alpha: 0.42)
                          : AppColors.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(bleIcon, size: 13, color: bleColor),
                      const SizedBox(width: 4),
                      Text(
                        bleLabel,
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: state.bluetoothEnabled
                              ? bleColor
                              : AppColors.textPrimary,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.22),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
            ),
            child: Row(
              children: [
                if (cloudPct != null) ...[
                  _MetaChip(
                    icon: Icons.cloud_outlined,
                    text: '$cloudPct% cloud',
                    color: AppColors.textSecondary,
                  ),
                  _dot(),
                ],
                if (!sun.isNight && ghi != null) ...[
                  _MetaChip(
                    icon: Icons.wb_sunny_outlined,
                    text: '${ghi.round()} W/m²',
                    color: AppColors.solar,
                  ),
                  _dot(),
                ] else if (sun.isNight) ...[
                  _MetaChip(
                    icon: Icons.nights_stay_outlined,
                    text: 'El ${sun.astro.elevationDeg.toStringAsFixed(0)}°',
                    color: AppColors.teal,
                  ),
                  _dot(),
                ],
                Expanded(
                  child: Text(
                    sun.isNight
                        ? 'Rise ${_fmtShortTime(sun.sunriseIst)}'
                        : '${_fmtShortTime(sun.sunriseIst)}–${_fmtShortTime(sun.sunsetIst)}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: AppColors.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: isLogging
                            ? AppColors.success
                            : AppColors.warning,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      isLogging ? 'Log OK' : 'Log Lag',
                      style: GoogleFonts.inter(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: isLogging
                            ? AppColors.success
                            : AppColors.warning,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          if (state.bluetoothEnabled &&
              !state.isUsingBle &&
              (bleHealth.message?.isNotEmpty ?? false)) ...[
            const SizedBox(height: 6),
            Row(
              children: [
                Icon(bleIcon, size: 11, color: bleColor),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    bleHealth.message!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 9.5,
                      color: bleColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _dot() => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 6),
    child: Text(
      '·',
      style: TextStyle(color: AppColors.textMuted, fontSize: 11),
    ),
  );
}

class _MetaChip extends StatelessWidget {
  final IconData icon;
  final String text;
  final Color color;

  const _MetaChip({
    required this.icon,
    required this.text,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 12, color: color),
        const SizedBox(width: 3),
        Text(
          text,
          style: GoogleFonts.inter(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimary.withValues(alpha: 0.85),
          ),
        ),
      ],
    );
  }
}
