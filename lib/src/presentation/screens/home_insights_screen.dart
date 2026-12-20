import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/battery_estimator.dart';
import '../../domain/services/kseb_tariff_engine.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import 'electricity_bill_screen.dart';

class HourForecast {
  final double? solar, grid, inverterAc;
  final int solarDays, gridDays;
  final DateTime start;
  const HourForecast(
    this.solar,
    this.grid,
    this.solarDays,
    this.gridDays,
    this.start, {
    this.inverterAc,
  });
}

/// Forecast next local hour using at least three adequately sampled matching
/// hours from previous days. Equal weight per day, not per sample.
/// Splits PZEM-004T AC readings using [gridVoltageThresholdProvider].
final homeForecastProvider = FutureProvider.autoDispose<HourForecast>((
  ref,
) async {
  final now = DateTime.now().toUtc().add(const Duration(hours: 5, minutes: 30));
  final hour = DateTime.utc(
    now.year,
    now.month,
    now.day,
    now.hour,
  ).add(const Duration(hours: 1));
  final target = hour.subtract(const Duration(hours: 5, minutes: 30));
  final device = await ref.watch(activeDeviceIdProvider.future);
  final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
  if (device == null) return HourForecast(null, null, 0, 0, target);
  final solarDays = <double>[],
      gridDays = <double>[],
      inverterDays = <double>[];
  for (var day = 1; day <= 7; day++) {
    final start = target.subtract(Duration(days: day));
    final end = start.add(const Duration(hours: 1));
    final minutes = <int, List<Map<String, dynamic>>>{};
    for (var offset = 0; offset < 10000; offset += 1000) {
      final rows = await Supabase.instance.client
          .from('telemetry_data')
          .select(
            'id,created_at,solar_power,solar_voltage,solar_current,grid_power,grid_voltage,grid_current',
          )
          .eq('device_id', device)
          .gte('created_at', start.toIso8601String())
          .lt('created_at', end.toIso8601String())
          .order('created_at', ascending: true)
          .order('id', ascending: true)
          .range(offset, offset + 999);
      for (final row in rows) {
        final time = DateTime.tryParse(row['created_at'].toString());
        if (time == null) continue;
        final minute = time.difference(start).inMinutes;
        if (minute >= 0 && minute < 60) {
          (minutes[minute] ??= <Map<String, dynamic>>[]).add(row);
        }
      }
      if (rows.length < 1000) break;
    }
    final solarMinutes = <double>[],
        gridMinutes = <double>[],
        inverterMinutes = <double>[];
    for (final rows in minutes.values) {
      final s = <double>[], g = <double>[], inv = <double>[];
      for (final row in rows) {
        final sp = row['solar_power'],
            gp = row['grid_power'],
            gv = row['grid_voltage'];
        if (sp is num &&
            sp >= 0 &&
            sp <= 450 &&
            row['solar_voltage'] is num &&
            row['solar_current'] is num) {
          s.add(sp.toDouble());
        }
        if (gp is num && gp >= 0 && gv is num && row['grid_current'] is num) {
          final isKseb = gv >= ksebThreshold;
          final isInv = gv > 5.0 && gv < ksebThreshold;
          g.add(isKseb ? gp.toDouble() : 0.0);
          inv.add(isInv ? gp.toDouble() : 0.0);
        }
      }
      if (s.isNotEmpty) solarMinutes.add(s.reduce((a, b) => a + b) / s.length);
      if (g.isNotEmpty) gridMinutes.add(g.reduce((a, b) => a + b) / g.length);
      if (inv.isNotEmpty) {
        inverterMinutes.add(inv.reduce((a, b) => a + b) / inv.length);
      }
    }
    if (solarMinutes.length >= 45) {
      solarDays.add(solarMinutes.reduce((a, b) => a + b) / solarMinutes.length);
    }
    if (gridMinutes.length >= 45) {
      gridDays.add(gridMinutes.reduce((a, b) => a + b) / gridMinutes.length);
    }
    if (inverterMinutes.length >= 45) {
      inverterDays.add(
        inverterMinutes.reduce((a, b) => a + b) / inverterMinutes.length,
      );
    }
  }
  double? avg(List<double> v) =>
      v.length < 3 ? null : v.reduce((a, b) => a + b) / v.length;
  return HourForecast(
    avg(solarDays),
    avg(gridDays),
    solarDays.length,
    gridDays.length,
    target,
    inverterAc: avg(inverterDays),
  );
});

class HomeInsightsScreen extends ConsumerStatefulWidget {
  const HomeInsightsScreen({super.key, required this.reading});
  final SolarTelemetry? reading;

  @override
  ConsumerState<HomeInsightsScreen> createState() => _HomeInsightsScreenState();
}

class _HomeInsightsScreenState extends ConsumerState<HomeInsightsScreen> {
  double _load = 150, _hours = 2, _reserve = 50;
  bool _includeLiveSolar = false;

  @override
  Widget build(BuildContext context) {
    final forecast = ref.watch(homeForecastProvider);
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final config =
        ref.watch(batteryConfigProvider).value ?? const BatteryConfig();

    final r = widget.reading;
    final solar = r?.isFresh == true && r?.solarValid == true
        ? r!.displaySolarPower
        : null;

    final livePrediction = BatteryEstimator.predictRuntime(
      socEstimate: telemetryState.socEstimate,
      config: config,
      acLoadWatts: _load,
      solarPowerWatts: (_includeLiveSolar && solar != null) ? solar : 0.0,
      customReserveSoc: _reserve / 100.0,
    );

    final requiredKwh = _load * _hours / 1000.0;
    final usableKwh = livePrediction.isCalculable
        ? livePrediction.usableEnergyKwh
        : ((12.0 * config.capacityAh / 1000.0) *
              (1 - _reserve / 100.0) *
              config.inverterEfficiency);
    final expectedHours =
        livePrediction.expectedHours ??
        (usableKwh * 1000.0 / math.max(1.0, _load));
    final fitsBudget = expectedHours.isInfinite || expectedHours >= _hours;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).padding.bottom + 104,
      ),
      children: [
        Text(
          'Energy Insights',
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Hourly forecast & Peukert-compensated backup runtime planner',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(
            color: AppColors.textMuted,
            fontSize: 13,
          ),
        ),
        const SizedBox(height: 14),
        GestureDetector(
          onTap: () {
            HapticFeedback.selectionClick();
            Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const ElectricityBillScreen()),
            );
          },
          child: FlatCard(
            padding: const EdgeInsets.all(14),
            child: Builder(
              builder: (context) {
                final tod = KsebTodPeriod.statusAt(DateTime.now().toUtc());
                return Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(9),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.receipt_long_rounded,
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
                            'KSEB Bill & ToD Tariff Analytics',
                            style: GoogleFonts.inter(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            'Active: ${tod.period.code} (${tod.period.label}) · Manual NL/OP/PK meter & savings',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.chevron_right_rounded,
                      color: AppColors.textMuted,
                    ),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 18),

        // ─── Next-Hour Forecast Card ──────────────────────────
        GlowCard(
          glowColor: AppColors.solar,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppColors.solar.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      Icons.schedule_rounded,
                      color: AppColors.solar,
                      size: 16,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'NEXT-HOUR FORECAST',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.3,
                            color: AppColors.textMuted,
                          ),
                        ),
                        Text(
                          'Rolling 7-day same-hour average',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      HapticFeedback.selectionClick();
                      ref.invalidate(homeForecastProvider);
                    },
                    icon: Icon(
                      Icons.refresh_rounded,
                      color: AppColors.textSecondary,
                      size: 20,
                    ),
                    tooltip: 'Refresh forecast',
                  ),
                ],
              ),
              const SizedBox(height: 14),
              forecast.when(
                loading: () => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          color: AppColors.solar,
                          backgroundColor: AppColors.secondarySurface,
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        'Analyzing matching hours from the last 7 days...',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
                error: (_, __) => Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppColors.secondarySurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: AppColors.border),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.cloud_off_rounded,
                        color: AppColors.textMuted,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Could not query forecast history right now. Tap refresh to retry.',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                data: (f) {
                  final istHour = f.start
                      .add(const Duration(hours: 5, minutes: 30))
                      .hour;
                  final windowLabel =
                      '${istHour.toString().padLeft(2, '0')}:00 – ${((istHour + 1) % 24).toString().padLeft(2, '0')}:00 IST';

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.secondarySurface,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Text(
                          'Target window · $windowLabel',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _ForecastTile(
                              icon: Icons.wb_sunny_rounded,
                              color: AppColors.solar,
                              label: 'Expected Solar',
                              value: f.solar == null
                                  ? 'Learning'
                                  : '${f.solar!.toStringAsFixed(0)} W',
                              sublabel: f.solar == null
                                  ? '${f.solarDays}/3 valid days'
                                  : 'From ${f.solarDays} days',
                              progress: f.solar == null
                                  ? (f.solarDays / 3).clamp(0.0, 1.0)
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: _ForecastTile(
                              icon: Icons.electrical_services_rounded,
                              color: AppColors.grid,
                              label: 'Expected KSEB Grid',
                              value: f.grid == null
                                  ? 'Learning'
                                  : '${f.grid!.toStringAsFixed(0)} W',
                              sublabel: f.grid == null
                                  ? '${f.gridDays}/3 valid days'
                                  : (f.inverterAc != null && f.inverterAc! > 5
                                        ? 'Inverter ~${f.inverterAc!.toStringAsFixed(0)} W'
                                        : 'From ${f.gridDays} days'),
                              progress: f.grid == null
                                  ? (f.gridDays / 3).clamp(0.0, 1.0)
                                  : null,
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // ─── Peukert Load & Backup Planner ────────────────────
        FlatCard(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(
                      Icons.calculate_rounded,
                      color: AppColors.primary,
                      size: 16,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'PEUKERT RUNTIME PLANNER',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.3,
                            color: AppColors.textMuted,
                          ),
                        ),
                        Text(
                          '${config.displayLabel} · Current est. SoC ${telemetryState.socEstimate.isAvailable ? '${(telemetryState.socEstimate.soc! * 100).round()}%' : 'Unavailable'}',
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
              const SizedBox(height: 16),

              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: (fitsBudget ? AppColors.primary : AppColors.warning)
                        .withValues(alpha: 0.4),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Estimated Backup Runtime',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textMuted,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              !telemetryState.socEstimate.isAvailable
                                  ? 'Unavailable'
                                  : expectedHours.isInfinite
                                  ? 'Solar Covered'
                                  : '~${expectedHours.toStringAsFixed(1)} hrs',
                              style: GoogleFonts.jetBrainsMono(
                                fontSize: 26,
                                fontWeight: FontWeight.w800,
                                color: fitsBudget
                                    ? AppColors.primary
                                    : AppColors.warning,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color:
                                (fitsBudget
                                        ? AppColors.primary
                                        : AppColors.warning)
                                    .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            'Conf: ${livePrediction.confidence.name.toUpperCase()}',
                            style: GoogleFonts.inter(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: fitsBudget
                                  ? AppColors.primary
                                  : AppColors.warning,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (livePrediction.bestCaseHours != null &&
                        livePrediction.worstCaseHours != null &&
                        !expectedHours.isInfinite) ...[
                      const SizedBox(height: 6),
                      Text(
                        'Best–Worst range: ${livePrediction.worstCaseHours!.toStringAsFixed(1)} – ${livePrediction.bestCaseHours!.toStringAsFixed(1)} hrs · Net draw: ${livePrediction.netDischargeWatts.toStringAsFixed(0)} W',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 11,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(5),
                      child: LinearProgressIndicator(
                        value: usableKwh > 0
                            ? (requiredKwh / usableKwh).clamp(0.0, 1.0)
                            : 1.0,
                        minHeight: 7,
                        backgroundColor: AppColors.background,
                        valueColor: AlwaysStoppedAnimation<Color>(
                          fitsBudget ? AppColors.primary : AppColors.warning,
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Need ${requiredKwh.toStringAsFixed(2)} kWh',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Usable ${usableKwh.toStringAsFixed(2)} kWh',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Include live solar contribution',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                subtitle: Text(
                  solar != null
                      ? 'Current PV: ${solar.toStringAsFixed(0)} W'
                      : 'Solar sensor offline or night',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppColors.textMuted,
                  ),
                ),
                value: _includeLiveSolar,
                onChanged: (v) => setState(() => _includeLiveSolar = v),
              ),
              const SizedBox(height: 8),

              _SliderRow(
                label: 'Planned AC Load',
                valueText: '${_load.round()} W',
                value: _load,
                min: 25,
                max: 1200,
                divisions: 47,
                onChanged: (v) => setState(() => _load = v),
              ),
              const SizedBox(height: 10),
              _SliderRow(
                label: 'Target Duration',
                valueText: '${_hours.toStringAsFixed(1)} h',
                value: _hours,
                min: 0.5,
                max: 8,
                divisions: 15,
                onChanged: (v) => setState(() => _hours = v),
              ),
              const SizedBox(height: 10),
              _SliderRow(
                label: 'Battery Reserve Floor',
                valueText: '${_reserve.round()}%',
                value: _reserve,
                min: 30,
                max: 80,
                divisions: 10,
                onChanged: (v) => setState(() => _reserve = v),
              ),

              const SizedBox(height: 10),
              Text(
                livePrediction.explanation,
                style: GoogleFonts.inter(
                  fontSize: 11,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ForecastTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String label;
  final String value;
  final String sublabel;
  final double? progress;

  const _ForecastTile({
    required this.icon,
    required this.color,
    required this.label,
    required this.value,
    required this.sublabel,
    this.progress,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.secondarySurface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, color: color, size: 16),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            value,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            sublabel,
            style: GoogleFonts.inter(fontSize: 11, color: AppColors.textMuted),
          ),
          if (progress != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 4,
                backgroundColor: AppColors.background,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  final String label;
  final String valueText;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.label,
    required this.valueText,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: AppColors.textSecondary,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.secondarySurface,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.border),
              ),
              child: Text(
                valueText,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.primary,
                ),
              ),
            ),
          ],
        ),
        Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
