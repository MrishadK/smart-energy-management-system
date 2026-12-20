import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/historical_analytics_provider.dart';
import '../../data/providers/solar_site_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/solar_analyzer.dart';
import '../../domain/services/solar_position.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/hero_banner_card.dart';
import '../widgets/power_gauge.dart';
import '../widgets/power_history_chart.dart';
import '../widgets/settings_scaffold.dart';

class SolarPerformanceScreen extends ConsumerStatefulWidget {
  const SolarPerformanceScreen({super.key});

  @override
  ConsumerState<SolarPerformanceScreen> createState() =>
      _SolarPerformanceScreenState();
}

class _SolarPerformanceScreenState
    extends ConsumerState<SolarPerformanceScreen> {
  bool _configExpanded = false;
  bool _mpptCompareExpanded = false;
  final TextEditingController _mpptYieldCtrl = TextEditingController();
  final TextEditingController _measuredYieldCtrl = TextEditingController();

  @override
  void dispose() {
    _mpptYieldCtrl.dispose();
    _measuredYieldCtrl.dispose();
    super.dispose();
  }

  String _fmtDuration(Duration d) {
    if (d <= Duration.zero) return '0m';
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    return h > 0 ? '${h}h ${m}m' : '${m}m';
  }

  String _fmtIstTime(DateTime? dt) {
    if (dt == null) return '--:--';
    return DateFormat('hh:mm a').format(dt);
  }

  @override
  Widget build(BuildContext context) {
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final config =
        ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
    final deviceConfig = ref.watch(deviceConfigProvider).value;
    final yesterdaySummary = ref.watch(yesterdaySolarSummaryProvider).value;
    final site = ref.watch(solarSiteProvider).value ?? const SolarSiteConfig();
    final todayBucketsAsync = ref.watch(historicalBucketsV2Provider);
    final report = telemetryState.solarReport;
    final sun = telemetryState.sunState;
    final r = telemetryState.reading;

    final Color statusColor;
    switch (report.condition) {
      case SolarCondition.normalProducing:
      case SolarCondition.mpptThrottledBatteryFull:
        statusColor = AppColors.success;
      case SolarCondition.nightStandby:
      case SolarCondition.noSunlight:
        statusColor = AppColors.textMuted;
      case SolarCondition.suspectedShadingOrCloud:
      case SolarCondition.sensorUnavailable:
        statusColor = AppColors.warning;
      case SolarCondition.possibleSensorFault:
        statusColor = AppColors.error;
    }

    return SettingsScaffold(
      title: 'Solar Performance',
      subtitle:
          '2×180 Wp series (${site.ratedCapacityWp.round()} Wp) · Ashapower NOVA-40 MPPT',
      children: [
        HeroBannerCard(
          heroTag: 'hero_solar_card',
          assetPath: 'assets/images/solar_hero.jpg',
          eyebrow: '${site.locationName} · Ashapower NOVA-40',
          title: report.isNighttime
              ? 'Nighttime · 0 W Expected'
              : (report.currentWatts != null
                    ? '${report.currentWatts!.toStringAsFixed(0)} W Live Array'
                    : 'Sensor Unavailable'),
          subtitle:
              '2×180 Wp Series (${site.ratedCapacityWp.round()} Wp) · El ${sun.astro.elevationDeg.toStringAsFixed(1)}°',
          badgeText: report.isNighttime ? 'NIGHT' : 'LIVE',
          accentColor: report.isNighttime ? AppColors.teal : AppColors.solar,
        ),
        const SizedBox(height: 12),

        // ─── Hero Generation Gauge + Astronomical Status ─────────
        GlowCard(
          glowColor: report.isNighttime ? AppColors.teal : AppColors.solar,
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        report.isNighttime
                            ? Icons.nights_stay_rounded
                            : Icons.wb_sunny_rounded,
                        size: 16,
                        color: report.isNighttime
                            ? AppColors.teal
                            : AppColors.solar,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'LIVE ARRAY OUTPUT',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.3,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                  Flexible(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: statusColor.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        report.headline,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: statusColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              PowerGauge(
                watts: report.currentWatts,
                maxWatts: report.ratedWatts,
                size: 200,
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: AppColors.border),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      report.detail,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppColors.textSecondary,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        _TagBadge(
                          label:
                              'Measured: ${report.currentWatts != null ? '${report.currentWatts!.toStringAsFixed(1)} W' : 'Unavailable'}',
                          color: report.currentWatts != null
                              ? AppColors.solar
                              : AppColors.warning,
                        ),
                        _TagBadge(
                          label:
                              'Expected: ${report.expectedClearSkyWatts.toStringAsFixed(0)} W${report.isNighttime ? ' (Night)' : ''}',
                          color: report.isNighttime
                              ? AppColors.textMuted
                              : AppColors.teal,
                        ),
                        _TagBadge(
                          label: 'Quality: ${report.measurementQuality.label}',
                          color: report.measurementQuality.isFault
                              ? AppColors.warning
                              : AppColors.success,
                        ),
                        if (report.performanceRatioPct != null &&
                            !report.isNighttime)
                          _TagBadge(
                            label:
                                'Ratio: ${report.performanceRatioPct!.round()}%',
                            color: AppColors.primary,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Astronomical & Weather Strip ────────────────────────
        FlatCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'ASTRONOMY (${site.locationName.toUpperCase()})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.0,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    'IST (UTC+05:30)',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 10,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _CompactMetric(
                      label: 'Elevation',
                      value: '${sun.astro.elevationDeg.toStringAsFixed(1)}°',
                      sub:
                          'Azimuth ${sun.astro.azimuthDeg.toStringAsFixed(0)}°',
                    ),
                  ),
                  Expanded(
                    child: _CompactMetric(
                      label: 'Sunrise / Sunset',
                      value: _fmtIstTime(sun.sunriseIst),
                      sub: 'Set ${_fmtIstTime(sun.sunsetIst)}',
                    ),
                  ),
                  Expanded(
                    child: _CompactMetric(
                      label: 'Daylight Left',
                      value: report.isNighttime
                          ? 'Nighttime'
                          : _fmtDuration(sun.remainingDaylight),
                      sub: 'Total ${_fmtDuration(sun.daylightDuration)}',
                    ),
                  ),
                ],
              ),
              const Divider(height: 18),
              Row(
                children: [
                  Expanded(
                    child: _CompactMetric(
                      label: 'Weather',
                      value: sun.weatherLabel,
                      sub: sun.temperatureC != null
                          ? '${sun.temperatureC!.toStringAsFixed(1)}°C · ${sun.cloudCoverPct ?? '--'}% cloud'
                          : 'Weather cache / offline',
                    ),
                  ),
                  Expanded(
                    child: _CompactMetric(
                      label: 'Irradiance',
                      value: sun.shortwaveRadiationWm2 != null
                          ? '${sun.shortwaveRadiationWm2!.toStringAsFixed(0)} W/m²'
                          : (report.isNighttime ? '0 W/m²' : '-- W/m²'),
                      sub: sun.usedForecastIrradiance
                          ? (site.hasVerifiedOrientation
                                ? 'POA tilted (${site.panelTiltDegrees!.round()}°)'
                                : 'GHI forecast')
                          : 'Astronomical fallback',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Key Solar KPIs ──────────────────────────────────────
        Row(
          children: [
            Expanded(
              child: _KpiBox(
                label: 'Daily Yield',
                value: '${report.dailyEnergyKwh.toStringAsFixed(2)} kWh',
                sub: report.vsYesterdayPercent != null
                    ? '${report.vsYesterdayPercent! >= 0 ? '+' : ''}${report.vsYesterdayPercent!.toStringAsFixed(0)}% vs yesterday'
                    : 'Trapezoidal integral',
                color: AppColors.solar,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiBox(
                label: 'Full-Sun Hours',
                value: '${report.equivalentFullSunHours.toStringAsFixed(2)} h',
                sub:
                    'Yield ÷ ${(report.ratedWatts / 1000).toStringAsFixed(2)} kWp',
                color: AppColors.primary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: _KpiBox(
                label: 'Daily Peak',
                value: '${report.dailyPeakWatts.toStringAsFixed(0)} W',
                sub:
                    '${((report.dailyPeakWatts / report.ratedWatts) * 100).round()}% of ${report.ratedWatts.round()} Wp',
                color: AppColors.solar,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _KpiBox(
                label: 'PV V / I (Measured)',
                value: !r.hasSolarVoltage
                    ? (report.isNighttime ? '0 V (Idle)' : 'Unavailable')
                    : '${r.displaySolarVoltage.toStringAsFixed(1)} V',
                sub: !r.hasSolarVoltage
                    ? 'Divider below threshold'
                    : (r.hasSolarCurrent
                          ? '${r.displaySolarCurrent.toStringAsFixed(2)} A · Vmp ~${config.solarVmp.round()}V'
                          : 'Current Unavailable · Vmp ~${config.solarVmp.round()}V'),
                color: AppColors.textPrimary,
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),

        // ─── Actual vs Predicted Production Graph ────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Actual vs Predicted Production (Today IST)',
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Measured array W (yellow) overlaid on modeled POA curve (teal). Missing intervals shown as gaps.',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 12),
              todayBucketsAsync.when(
                data: (buckets) {
                  final actualPts = buckets
                      .where((b) => b.solarAvgW != null)
                      .map(
                        (b) => TelemetryChartPoint(
                          value: b.solarAvgW!,
                          minValue: b.solarMinW,
                          maxValue: b.solarMaxW,
                          timestamp: b.timestampUtc,
                          detail:
                              'Peak ${b.solarMaxW?.toStringAsFixed(0) ?? '--'}W · ${b.solarKwh.toStringAsFixed(3)} kWh',
                        ),
                      )
                      .toList();
                  final predPts = sun.todayForecast
                      .map(
                        (f) => TelemetryChartPoint(
                          value: f.expectedWatts,
                          timestamp: f.instantUtc,
                          detail:
                              'El ${f.solarElevationDeg.toStringAsFixed(0)}° · POA ${f.poaWm2.toStringAsFixed(0)} W/m²',
                        ),
                      )
                      .toList();

                  return PowerHistoryChart(
                    height: 190,
                    points: actualPts.length >= 2 ? actualPts : predPts,
                    secondaryPoints: actualPts.length >= 2 ? predPts : null,
                    primaryLabel: actualPts.length >= 2
                        ? 'Measured (W)'
                        : 'Modeled Forecast (W)',
                    secondaryLabel: actualPts.length >= 2
                        ? 'Expected Model (W)'
                        : null,
                    unit: 'W',
                    lineColor: AppColors.solar,
                    secondaryColor: AppColors.teal,
                    minFloor: 0,
                    minSpan: 60,
                    maxContinuousGap: const Duration(minutes: 20),
                    enableZoom: true,
                  );
                },
                loading: () => const SizedBox(
                  height: 120,
                  child: Center(
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
                error: (_, __) => Text(
                  'Unable to load solar chart buckets.',
                  style: GoogleFonts.inter(color: AppColors.textMuted),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── PV Input vs Ashapower NOVA-40 MPPT Yield Basis ──────
        _MpptComparisonCard(
          todayKwh: report.dailyEnergyKwh,
          yesterdayKwh: yesterdaySummary?.solarKwh,
          currentDivisor: deviceConfig?.currentSensorDivisor ?? 0.033,
          currentOffsetV: deviceConfig?.currentSensorOffset ?? 1.250,
          liveNightAdcV:
              (!r.hasSolarCurrent || r.displaySolarPower < 1.0) &&
                  r.v6Diagnostics?.currentAdcV != null
              ? r.v6Diagnostics!.currentAdcV
              : null,
          expanded: _mpptCompareExpanded,
          onToggle: () =>
              setState(() => _mpptCompareExpanded = !_mpptCompareExpanded),
          measuredCtrl: _measuredYieldCtrl,
          mpptCtrl: _mpptYieldCtrl,
          onChanged: () => setState(() {}),
        ),
        const SizedBox(height: 14),

        // ─── Site, Orientation & Loss Configuration ──────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              InkWell(
                onTap: () => setState(() => _configExpanded = !_configExpanded),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'SITE & PANEL MODEL CONFIG',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.1,
                              color: AppColors.textMuted,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            site.hasVerifiedOrientation
                                ? 'Tilt ${site.panelTiltDegrees!.round()}° · Azimuth ${site.panelAzimuthDegrees!.round()}° · Loss ${(site.systemLossesFraction * 100).round()}%'
                                : 'Orientation unverified (using GHI) · Loss ${(site.systemLossesFraction * 100).round()}%',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Icon(
                      _configExpanded
                          ? Icons.expand_less_rounded
                          : Icons.expand_more_rounded,
                      color: AppColors.textMuted,
                    ),
                  ],
                ),
              ),
              if (_configExpanded) ...[
                const SizedBox(height: 14),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Specify panel tilt & azimuth',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  subtitle: Text(
                    site.hasVerifiedOrientation
                        ? 'Computing Plane-of-Array (POA) transposed irradiance'
                        : 'Unverified orientation: do not assume tilt/direction',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textMuted,
                    ),
                  ),
                  value: site.hasVerifiedOrientation,
                  onChanged: (enabled) {
                    if (enabled) {
                      ref
                          .read(solarSiteProvider.notifier)
                          .updateSite(
                            site.copyWith(
                              panelTiltDegrees: site.panelTiltDegrees ?? 12.0,
                              panelAzimuthDegrees:
                                  site.panelAzimuthDegrees ?? 180.0,
                            ),
                          );
                    } else {
                      ref
                          .read(solarSiteProvider.notifier)
                          .updateSite(
                            site.copyWith(clearTilt: true, clearAzimuth: true),
                          );
                    }
                  },
                ),
                if (site.hasVerifiedOrientation) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Panel Tilt (degrees)',
                        style: GoogleFonts.inter(fontSize: 12),
                      ),
                      Text(
                        '${site.panelTiltDegrees!.round()}°',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 12,
                          color: AppColors.solar,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: site.panelTiltDegrees!.clamp(0.0, 60.0),
                    min: 0,
                    max: 60,
                    divisions: 30,
                    onChanged: (v) => ref
                        .read(solarSiteProvider.notifier)
                        .updateSite(site.copyWith(panelTiltDegrees: v)),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Compass Azimuth (180°=South)',
                        style: GoogleFonts.inter(fontSize: 12),
                      ),
                      Text(
                        '${site.panelAzimuthDegrees!.round()}°',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 12,
                          color: AppColors.solar,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: site.panelAzimuthDegrees!.clamp(0.0, 360.0),
                    min: 0,
                    max: 360,
                    divisions: 36,
                    onChanged: (v) => ref
                        .read(solarSiteProvider.notifier)
                        .updateSite(site.copyWith(panelAzimuthDegrees: v)),
                  ),
                ],
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      'System Losses (NOVA-40 / wiring / dust)',
                      style: GoogleFonts.inter(fontSize: 12),
                    ),
                    Text(
                      '${(site.systemLossesFraction * 100).round()}%',
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 12,
                        color: AppColors.primary,
                      ),
                    ),
                  ],
                ),
                Slider(
                  value: site.systemLossesFraction.clamp(0.05, 0.35),
                  min: 0.05,
                  max: 0.35,
                  divisions: 30,
                  onChanged: (v) => ref
                      .read(solarSiteProvider.notifier)
                      .updateSite(site.copyWith(systemLossesFraction: v)),
                ),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      ref
                          .read(solarSiteProvider.notifier)
                          .resetToNooradiDefaults();
                    },
                    icon: const Icon(Icons.restart_alt_rounded, size: 16),
                    label: const Text('Reset to Nooradi (360 Wp)'),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _TagBadge extends StatelessWidget {
  final String label;
  final Color color;
  const _TagBadge({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: GoogleFonts.jetBrainsMono(
          fontSize: 10,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _CompactMetric extends StatelessWidget {
  final String label;
  final String value;
  final String sub;

  const _CompactMetric({
    required this.label,
    required this.value,
    required this.sub,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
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
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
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
    );
  }
}

class _KpiBox extends StatelessWidget {
  final String label;
  final String value;
  final String sub;
  final Color color;

  const _KpiBox({
    required this.label,
    required this.value,
    required this.sub,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return FlatCard(
      padding: const EdgeInsets.all(14),
      borderRadius: 16,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 19,
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 10.5,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pure helper computing estimated MPPT output and implied ACS712 gain adjustment
/// when the user compares raw ESP32 PV-input kWh against an Ashapower NOVA-40 display.
({
  double estMpptOutputKwh,
  double ratioVsPvInput,
  double ratioVsMpptEst,
  double suggestedDivisor,
  bool withinFirmwareRange,
})
calculateMpptCalibrationHint({
  required double measuredPvKwh,
  required double mpptDisplayedKwh,
  double currentDivisor = 0.033,
  double mpptEfficiency = 0.92,
}) {
  final estMppt = measuredPvKwh * mpptEfficiency;
  final rawRatio = measuredPvKwh > 0 ? mpptDisplayedKwh / measuredPvKwh : 1.0;
  final effRatio = estMppt > 0 ? mpptDisplayedKwh / estMppt : 1.0;
  final rawSuggested = effRatio > 0
      ? currentDivisor / effRatio
      : currentDivisor;
  final inRange = rawSuggested >= 0.025 && rawSuggested <= 0.045;
  return (
    estMpptOutputKwh: estMppt,
    ratioVsPvInput: rawRatio,
    ratioVsMpptEst: effRatio,
    suggestedDivisor: rawSuggested.clamp(0.025, 0.045),
    withinFirmwareRange: inRange,
  );
}

class _MpptComparisonCard extends StatelessWidget {
  final double todayKwh;
  final double? yesterdayKwh;
  final double currentDivisor;
  final double currentOffsetV;
  final double? liveNightAdcV;
  final bool expanded;
  final VoidCallback onToggle;
  final TextEditingController measuredCtrl;
  final TextEditingController mpptCtrl;
  final VoidCallback onChanged;

  const _MpptComparisonCard({
    required this.todayKwh,
    required this.yesterdayKwh,
    required this.currentDivisor,
    required this.currentOffsetV,
    required this.liveNightAdcV,
    required this.expanded,
    required this.onToggle,
    required this.measuredCtrl,
    required this.mpptCtrl,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final defaultRef = (yesterdayKwh != null && yesterdayKwh! > 0.05)
        ? yesterdayKwh!
        : todayKwh;
    final refMeasured = double.tryParse(measuredCtrl.text.trim()) ?? defaultRef;
    final enteredMppt = double.tryParse(mpptCtrl.text.trim());
    final estOutputToday = todayKwh * 0.92;
    final estOutputYest = yesterdayKwh != null ? yesterdayKwh! * 0.92 : null;
    final hasCompare =
        enteredMppt != null && enteredMppt > 0 && refMeasured > 0.05;
    final hint = hasCompare
        ? calculateMpptCalibrationHint(
            measuredPvKwh: refMeasured,
            mpptDisplayedKwh: enteredMppt,
            currentDivisor: currentDivisor,
          )
        : null;

    return FlatCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            onTap: onToggle,
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'PV INPUT vs NOVA-40 MPPT OUTPUT',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.0,
                          color: AppColors.textMuted,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Today: ${todayKwh.toStringAsFixed(2)} kWh PV → ~${estOutputToday.toStringAsFixed(2)} kWh est. MPPT',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Icon(
                  expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: AppColors.textMuted,
                ),
              ],
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: 12),
            Text(
              'Raw ESP32 energy integrates PV input (V × ACS712 I) without altering sensor values. Ashapower NOVA-40 displays battery-side yield after ~6–10% MPPT conversion & cable loss.',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: AppColors.textSecondary,
                height: 1.4,
              ),
            ),
            if (yesterdayKwh != null) ...[
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  'Yesterday PV: ${yesterdayKwh!.toStringAsFixed(2)} kWh · Est. MPPT (~92%): ${estOutputYest!.toStringAsFixed(2)} kWh',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 11,
                    color: AppColors.solar,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: measuredCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => onChanged(),
                    decoration: InputDecoration(
                      labelText: 'App PV kWh',
                      hintText: defaultRef.toStringAsFixed(2),
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: mpptCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    onChanged: (_) => onChanged(),
                    decoration: const InputDecoration(
                      labelText: 'NOVA-40 kWh',
                      hintText: 'e.g. 0.45',
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            if (hint != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.28),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'MPPT / PV Ratio: ${(hint.ratioVsPvInput * 100).toStringAsFixed(0)}% (vs 92% est.: ${(hint.ratioVsMpptEst * 100).toStringAsFixed(0)}%)',
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Current ACS712 divisor: ${currentDivisor.toStringAsFixed(4)} V/A\n'
                      'Suggested divisor: ${hint.suggestedDivisor.toStringAsFixed(4)} V/A'
                      '${hint.withinFirmwareRange ? '' : ' (clamped to firmware 0.025–0.045 range)'}',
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
            if (liveNightAdcV != null) ...[
              const SizedBox(height: 8),
              Text(
                'Zero-current ACS712 check: live ADC ${liveNightAdcV!.toStringAsFixed(3)} V vs config offset ${currentOffsetV.toStringAsFixed(3)} V.',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}
