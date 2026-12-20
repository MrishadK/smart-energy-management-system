import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/tariff_provider.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/services/kseb_tariff_engine.dart';
import '../themes/app_theme.dart';
import '../widgets/glass_card.dart';
import '../widgets/hero_banner_card.dart';
import '../widgets/settings_scaffold.dart';

class ElectricityBillScreen extends ConsumerStatefulWidget {
  const ElectricityBillScreen({super.key});

  @override
  ConsumerState<ElectricityBillScreen> createState() =>
      _ElectricityBillScreenState();
}

class _ElectricityBillScreenState extends ConsumerState<ElectricityBillScreen> {
  bool _useManualReadingsInCalculator = false;
  bool _showTariffEditor = false;

  String _fmtDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    return h > 0 ? '${h}h ${m}m' : '${m}m';
  }

  Future<void> _editMeterReadings(
    BuildContext context,
    TariffSettingsState settings,
  ) async {
    final nlPrev = TextEditingController(
      text: settings.nlPrevReading.toStringAsFixed(0),
    );
    final nlCurr = TextEditingController(
      text: settings.nlCurrReading.toStringAsFixed(0),
    );
    final opPrev = TextEditingController(
      text: settings.opPrevReading.toStringAsFixed(0),
    );
    final opCurr = TextEditingController(
      text: settings.opCurrReading.toStringAsFixed(0),
    );
    final pkPrev = TextEditingController(
      text: settings.pkPrevReading.toStringAsFixed(0),
    );
    final pkCurr = TextEditingController(
      text: settings.pkCurrReading.toStringAsFixed(0),
    );
    final mult = TextEditingController(
      text: settings.meterMultiplier.toStringAsFixed(1),
    );
    final fuel = TextEditingController(
      text: settings.schedule.fuelSurchargePerKwhRs.toStringAsFixed(2),
    );
    final rent = TextEditingController(
      text: settings.schedule.meterRentMonthlyRs.toStringAsFixed(0),
    );
    final adj = TextEditingController(
      text: settings.manualAdjustmentKwh.toStringAsFixed(1),
    );
    final lateFee = TextEditingController(
      text: settings.latePaymentInterestRs.toStringAsFixed(0),
    );
    var rollover = settings.meterRolloverEnabled;
    String? errText;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setModal) => Padding(
          padding: EdgeInsets.fromLTRB(
            18,
            18,
            18,
            MediaQuery.of(ctx).viewInsets.bottom + 24,
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Manual KSEB ToD Meter',
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    TextButton(
                      onPressed: () {
                        setModal(() {
                          nlPrev.text = '6973';
                          nlCurr.text = '7227';
                          opPrev.text = '7118';
                          opCurr.text = '7282';
                          pkPrev.text = '3285';
                          pkCurr.text = '3370';
                          mult.text = '1.0';
                          fuel.text = '0.04';
                          rent.text = '6';
                          adj.text = '0.0';
                          lateFee.text = '12';
                          rollover = false;
                          errText = null;
                        });
                      },
                      child: const Text('Load Nov Preset'),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _ZoneInputsRow(
                  label: 'Normal (NL 06–18h)',
                  prev: nlPrev,
                  curr: nlCurr,
                ),
                const SizedBox(height: 8),
                _ZoneInputsRow(
                  label: 'Off-Peak (OP 22–06h)',
                  prev: opPrev,
                  curr: opCurr,
                ),
                const SizedBox(height: 8),
                _ZoneInputsRow(
                  label: 'Peak (PK 18–22h)',
                  prev: pkPrev,
                  curr: pkCurr,
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: _NumField(controller: mult, label: 'Meter Factor'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _NumField(controller: fuel, label: 'Fuel ₹/kWh'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _NumField(controller: rent, label: 'Rent ₹/mo'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _NumField(controller: adj, label: 'Adjust kWh'),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _NumField(
                        controller: lateFee,
                        label: 'Late Int. ₹',
                      ),
                    ),
                  ],
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    'Meter replaced or register rollover',
                    style: GoogleFonts.inter(fontSize: 12.5),
                  ),
                  value: rollover,
                  onChanged: (v) => setModal(() => rollover = v),
                ),
                if (errText != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Text(
                      errText!,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppColors.error,
                      ),
                    ),
                  ),
                FilledButton(
                  onPressed: () async {
                    final nP = double.tryParse(nlPrev.text.trim()) ?? -1;
                    final nC = double.tryParse(nlCurr.text.trim()) ?? -1;
                    final oP = double.tryParse(opPrev.text.trim()) ?? -1;
                    final oC = double.tryParse(opCurr.text.trim()) ?? -1;
                    final pP = double.tryParse(pkPrev.text.trim()) ?? -1;
                    final pC = double.tryParse(pkCurr.text.trim()) ?? -1;
                    final mf = double.tryParse(mult.text.trim()) ?? 1.0;
                    final fs = (double.tryParse(fuel.text.trim()) ?? 0.0).clamp(
                      0.0,
                      5.0,
                    );
                    final mr = (double.tryParse(rent.text.trim()) ?? 6.0).clamp(
                      0.0,
                      200.0,
                    );
                    final ad = double.tryParse(adj.text.trim()) ?? 0.0;
                    final lf = (double.tryParse(lateFee.text.trim()) ?? 0.0)
                        .clamp(0.0, 50000.0);

                    final candidate = settings.copyWith(
                      schedule: settings.schedule.copyWith(
                        fuelSurchargePerKwhRs: fs,
                        meterRentMonthlyRs: mr,
                      ),
                      meterMultiplier: mf,
                      nlPrevReading: nP,
                      nlCurrReading: nC,
                      opPrevReading: oP,
                      opCurrReading: oC,
                      pkPrevReading: pP,
                      pkCurrReading: pC,
                      meterRolloverEnabled: rollover,
                      manualAdjustmentKwh: ad,
                      latePaymentInterestRs: lf,
                    );
                    final eval = candidate.evaluateManualMeter();
                    if (!eval.allValid) {
                      setModal(() => errText = eval.errors.join('\n'));
                      return;
                    }
                    await ref
                        .read(tariffSettingsProvider.notifier)
                        .save(candidate);
                    if (mounted) {
                      setState(() => _useManualReadingsInCalculator = true);
                    }
                    if (ctx.mounted) Navigator.of(ctx).pop();
                  },
                  child: const Text('Apply Meter Readings & Calculate'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _editTariffSchedule(
    BuildContext context,
    TariffSettingsState settings,
  ) async {
    final s = settings.schedule;
    final dutyCtrl = TextEditingController(
      text: (s.electricityDutyFraction * 100).toStringAsFixed(1),
    );
    final fuelCtrl = TextEditingController(
      text: s.fuelSurchargePerKwhRs.toStringAsFixed(3),
    );
    final rentCtrl = TextEditingController(
      text: s.meterRentMonthlyRs.toStringAsFixed(1),
    );
    final nlMultCtrl = TextEditingController(
      text: (s.nlMultiplier * 100).toStringAsFixed(0),
    );
    final pkMultCtrl = TextEditingController(
      text: (s.pkMultiplier * 100).toStringAsFixed(0),
    );
    final opMultCtrl = TextEditingController(
      text: (s.opMultiplier * 100).toStringAsFixed(0),
    );

    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text(
          'Configure KSEB LT-I Tariff Parameters',
          style: GoogleFonts.inter(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _NumField(controller: dutyCtrl, label: 'Electricity Duty (%)'),
              const SizedBox(height: 8),
              _NumField(controller: fuelCtrl, label: 'Fuel Surcharge (₹/kWh)'),
              const SizedBox(height: 8),
              _NumField(controller: rentCtrl, label: 'Meter Rent (₹/month)'),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: _NumField(controller: nlMultCtrl, label: 'NL %'),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _NumField(controller: opMultCtrl, label: 'OP %'),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: _NumField(controller: pkMultCtrl, label: 'PK %'),
                  ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () async {
              await ref
                  .read(tariffSettingsProvider.notifier)
                  .save(
                    settings.copyWith(
                      schedule: KsebTariffSchedule.ksercDec2024(),
                    ),
                  );
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Reset Official KSERC'),
          ),
          FilledButton(
            onPressed: () async {
              final dutyPct = (double.tryParse(dutyCtrl.text) ?? 10.0).clamp(
                0.0,
                50.0,
              );
              final fuelRs = (double.tryParse(fuelCtrl.text) ?? 0.0).clamp(
                0.0,
                10.0,
              );
              final rentRs = (double.tryParse(rentCtrl.text) ?? 6.0).clamp(
                0.0,
                500.0,
              );
              final nlP = (double.tryParse(nlMultCtrl.text) ?? 90.0).clamp(
                10.0,
                300.0,
              );
              final opP = (double.tryParse(opMultCtrl.text) ?? 100.0).clamp(
                10.0,
                300.0,
              );
              final pkP = (double.tryParse(pkMultCtrl.text) ?? 125.0).clamp(
                10.0,
                300.0,
              );

              await ref
                  .read(tariffSettingsProvider.notifier)
                  .save(
                    settings.copyWith(
                      schedule: settings.schedule.copyWith(
                        electricityDutyFraction: dutyPct / 100.0,
                        fuelSurchargePerKwhRs: fuelRs,
                        meterRentMonthlyRs: rentRs,
                        nlMultiplier: nlP / 100.0,
                        opMultiplier: opP / 100.0,
                        pkMultiplier: pkP / 100.0,
                      ),
                    ),
                  );
              if (ctx.mounted) Navigator.of(ctx).pop();
            },
            child: const Text('Save Schedule'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(tariffSettingsProvider);
    final cycleAsync = ref.watch(cycleTelemetryConsumptionProvider);
    final settings = settingsAsync.value ?? TariffSettingsState.defaults();
    final cycle = cycleAsync.value;

    final nowUtc = DateTime.now().toUtc();
    final todStatus = KsebTodPeriod.statusAt(nowUtc);
    final manualEval = settings.evaluateManualMeter();

    // Separate Today's ToD energy (IST) vs Cycle-to-Date ToD energy vs Inverter Output
    final bool useDirectGrid =
        settings.pzemCircuitRole == PzemCircuitRole.gridInput;
    final double activeCycleNl = _useManualReadingsInCalculator
        ? manualEval.nlKwh
        : (useDirectGrid ? (cycle?.acNlKwh ?? 0.0) : (cycle?.ksebNlKwh ?? 0.0));
    final double activeCycleOp = _useManualReadingsInCalculator
        ? manualEval.opKwh
        : (useDirectGrid ? (cycle?.acOpKwh ?? 0.0) : (cycle?.ksebOpKwh ?? 0.0));
    final double activeCyclePk = _useManualReadingsInCalculator
        ? manualEval.pkKwh
        : (useDirectGrid ? (cycle?.acPkKwh ?? 0.0) : (cycle?.ksebPkKwh ?? 0.0));

    final double todayNl = useDirectGrid
        ? (cycle?.todayAcNlKwh ?? 0.0)
        : (cycle?.todayKsebNlKwh ?? 0.0);
    final double todayOp = useDirectGrid
        ? (cycle?.todayAcOpKwh ?? 0.0)
        : (cycle?.todayKsebOpKwh ?? 0.0);
    final double todayPk = useDirectGrid
        ? (cycle?.todayAcPkKwh ?? 0.0)
        : (cycle?.todayKsebPkKwh ?? 0.0);

    final prevBill = settings.latestPreviousBill;
    final totalElapsedDays = cycle != null && cycle.totalDays > 0
        ? cycle.totalDays
        : DateTime.now()
              .toUtc()
              .add(KsebTodPeriod.istOffset)
              .difference(settings.cycleStartDate)
              .inDays
              .clamp(1, 120);

    final evaluation = KsebTariffEngine.evaluateCycleBilling(
      cycle: settings.billingCycle,
      phase: settings.connectionPhase,
      schedule: settings.schedule,
      measuredCycleNlUnits: activeCycleNl,
      measuredCycleOpUnits: activeCycleOp,
      measuredCyclePkUnits: activeCyclePk,
      todayNlUnits: todayNl,
      todayOpUnits: todayOp,
      todayPkUnits: todayPk,
      totalElapsedCycleDays: totalElapsedDays,
      validObservedDays: cycle?.validTodDays ?? 0,
      observedDayEquivalents: cycle?.observedDayEquivalents ?? 0.0,
      missingOrLegacyDays:
          (cycle?.missingDays ?? 0) + (cycle?.legacySummaryDays ?? 0),
      usingManualMeter: _useManualReadingsInCalculator,
      previousBill: prevBill,
      additionalChargesRs: settings.additionalChargesRs,
      arrearsRs: settings.arrearsRs,
      latePaymentInterestRs: settings.latePaymentInterestRs,
    );

    final todayCost = evaluation.todayCost;
    final cycleFullOrProj = evaluation.fullCycleCalculation;
    final projectedCalc = evaluation.projectedFinalBill;
    final cycleTotalUnits = activeCycleNl + activeCycleOp + activeCyclePk;

    final peakPct = cycleTotalUnits > 0
        ? (activeCyclePk / cycleTotalUnits) * 100.0
        : 0.0;
    final shiftSavings = KsebTariffEngine.calculateShiftSavings(
      nlUnits: activeCycleNl,
      opUnits: activeCycleOp,
      pkUnits: activeCyclePk,
      shiftKwh: (activeCyclePk * 0.5).clamp(0.0, 20.0),
      schedule: settings.schedule,
      cycle: settings.billingCycle,
      phase: settings.connectionPhase,
    );
    final cycleTotalDays = settings.billingCycle.nominalDays;
    final remainingDays = (cycleTotalDays - totalElapsedDays).clamp(
      0,
      cycleTotalDays,
    );

    final mostExpensivePeriod =
        todayCost.pkEnergyChargeRs >= todayCost.nlEnergyChargeRs &&
            todayCost.pkEnergyChargeRs >= todayCost.opEnergyChargeRs
        ? 'Peak (18:00–22:00 IST)'
        : (todayCost.nlEnergyChargeRs >= todayCost.opEnergyChargeRs
              ? 'Normal (06:00–18:00 IST)'
              : 'Off-Peak (22:00–06:00 IST)');

    return SettingsScaffold(
      title: 'KSEB Electricity & ToD Tariff',
      subtitle:
          'Domestic LT-I · ${settings.connectionPhase.label} · ${settings.sanctionedLoadKw.toStringAsFixed(0)} kW · ${settings.billingCycle.label}',
      children: [
        HeroBannerCard(
          heroTag: 'hero_grid_card',
          assetPath: 'assets/images/grid_hero.jpg',
          eyebrow: 'KSEB Domestic LT-I · ToD Metering',
          title: '${todStatus.period.code} · ${todStatus.period.label}',
          subtitle:
              '${settings.connectionPhase.label} · ${settings.sanctionedLoadKw.toStringAsFixed(0)} kW · Next in ${_fmtDuration(todStatus.remaining)}',
          badgeText: '${(todStatus.period.defaultMultiplier * 100).round()}%',
          accentColor: todStatus.period == KsebTodPeriod.peak
              ? AppColors.warning
              : todStatus.period == KsebTodPeriod.normal
              ? AppColors.success
              : AppColors.teal,
        ),
        const SizedBox(height: 12),

        // ─── Active Time-of-Day Tariff Banner ──────────────────
        GlowCard(
          glowColor: todStatus.period == KsebTodPeriod.peak
              ? AppColors.warning
              : todStatus.period == KsebTodPeriod.normal
              ? AppColors.success
              : AppColors.teal,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'ACTIVE KSEB TOD PERIOD (IST)',
                      style: GoogleFonts.inter(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.2,
                        color: AppColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${todStatus.period.code} · ${todStatus.period.label}',
                      style: GoogleFonts.inter(
                        fontSize: 17,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Multiplier ${(todStatus.period.defaultMultiplier * 100).round()}% · Next: ${todStatus.nextPeriod.label} in ${_fmtDuration(todStatus.remaining)}',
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
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.border),
                ),
                child: Text(
                  todayCost.rulingBaseRateRs != null
                      ? '₹${(todayCost.rulingBaseRateRs! * (todayCost.isTodApplied ? todStatus.period.defaultMultiplier : 1.0)).toStringAsFixed(2)}/u'
                      : 'Telescopic',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: AppColors.primary,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Source Mode Toggle & Measurement Limitation Note ─────
        FlatCard(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 16,
                    color: AppColors.warning,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Monitored Circuit & Measurement Boundary',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                settings.pzemCircuitRole.limitationNote,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppColors.textSecondary,
                  height: 1.35,
                ),
              ),
              const SizedBox(height: 10),
              DropdownButtonFormField<PzemCircuitRole>(
                initialValue: settings.pzemCircuitRole,
                decoration: const InputDecoration(
                  labelText: 'PZEM-004T Monitored Circuit',
                  isDense: true,
                ),
                items: [
                  for (final role in PzemCircuitRole.values)
                    DropdownMenuItem(value: role, child: Text(role.label)),
                ],
                onChanged: (v) {
                  if (v == null) return;
                  ref
                      .read(tariffSettingsProvider.notifier)
                      .save(settings.copyWith(pzemCircuitRole: v));
                },
              ),
              const SizedBox(height: 10),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Telemetry Est.'),
                    icon: Icon(Icons.sensors_rounded, size: 16),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Manual KSEB Meter'),
                    icon: Icon(Icons.electric_meter_rounded, size: 16),
                  ),
                ],
                selected: {_useManualReadingsInCalculator},
                onSelectionChanged: (s) {
                  HapticFeedback.selectionClick();
                  setState(() => _useManualReadingsInCalculator = s.first);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── 1. TODAY'S RUNNING COST (Strictly Separated from Bimonthly Fixed Charges) ─
        FlatCard(
          padding: const EdgeInsets.all(16),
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
                          'TODAY\'S RUNNING ENERGY COST',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: AppColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${todayCost.slabLabel} · ${todayCost.slabSourceLabel}',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        '₹${todayCost.variableTotalRs.toStringAsFixed(2)}',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: AppColors.solar,
                        ),
                      ),
                      Text(
                        '${todayCost.totalUnits.toStringAsFixed(2)} kWh grid est.',
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 10.5,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: _ZonePill(
                      title: 'NL (06–18h)',
                      units: '${todayCost.nlUnits.toStringAsFixed(2)} u',
                      cost: '₹${todayCost.nlEnergyChargeRs.toStringAsFixed(2)}',
                      color: AppColors.success,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ZonePill(
                      title: 'OP (22–06h)',
                      units: '${todayCost.opUnits.toStringAsFixed(2)} u',
                      cost: '₹${todayCost.opEnergyChargeRs.toStringAsFixed(2)}',
                      color: AppColors.teal,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ZonePill(
                      title: 'PK (18–22h)',
                      units: '${todayCost.pkUnits.toStringAsFixed(2)} u',
                      cost: '₹${todayCost.pkEnergyChargeRs.toStringAsFixed(2)}',
                      color: AppColors.warning,
                    ),
                  ),
                ],
              ),
              const Divider(height: 20),
              _BillLine(
                'Energy + Duty (${(settings.schedule.electricityDutyFraction * 100).round()}%) + Fuel',
                '₹${todayCost.energyChargeRs.toStringAsFixed(2)} + ₹${todayCost.electricityDutyRs.toStringAsFixed(2)} + ₹${todayCost.fuelSurchargeRs.toStringAsFixed(2)}',
              ),
              _BillLine(
                'Daily Fixed + Rent Share (1/${settings.billingCycle.nominalDays}th cycle)',
                '+₹${(todayCost.proratedDailyFixedChargeRs + todayCost.proratedDailyMeterRentRs).toStringAsFixed(2)}/day (total ₹${todayCost.totalWithProratedFixedRs.toStringAsFixed(2)})',
              ),
              if (cycle != null &&
                  !useDirectGrid &&
                  cycle.todayInverterKwh > 0.01)
                _BillLine(
                  'Measured Inverter Output Today (<${ref.watch(gridVoltageThresholdProvider).round()}V)',
                  '${cycle.todayInverterKwh.toStringAsFixed(2)} kWh (excl. from KSEB)',
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── 2. CURRENT BILLING-CYCLE BILL / COST-TO-DATE ─────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _useManualReadingsInCalculator
                              ? 'AUTHORITATIVE KSEB METER BILL'
                              : 'BILLING CYCLE ACCRUED COST (TELEMETRY EST.)',
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 1.1,
                            color: AppColors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          cycleFullOrProj?.slabLabel ??
                              '${todayCost.slabLabel} (${todayCost.slabSourceLabel})',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '₹${(_useManualReadingsInCalculator ? (cycleFullOrProj?.finalBillAmountRs ?? 0) : evaluation.cycleToDateTotalRs).toStringAsFixed(0)}',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: AppColors.primary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _ZonePill(
                      title: 'NL (06–18h)',
                      units: '${activeCycleNl.toStringAsFixed(1)} u',
                      cost: cycleFullOrProj != null
                          ? '₹${cycleFullOrProj.nlEnergyChargeRs.toStringAsFixed(2)}'
                          : '₹${(activeCycleNl * todayCost.nlEffectiveRateRs).toStringAsFixed(2)}',
                      color: AppColors.success,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ZonePill(
                      title: 'OP (22–06h)',
                      units: '${activeCycleOp.toStringAsFixed(1)} u',
                      cost: cycleFullOrProj != null
                          ? '₹${cycleFullOrProj.opEnergyChargeRs.toStringAsFixed(2)}'
                          : '₹${(activeCycleOp * todayCost.opEffectiveRateRs).toStringAsFixed(2)}',
                      color: AppColors.teal,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ZonePill(
                      title: 'PK (18–22h)',
                      units: '${activeCyclePk.toStringAsFixed(1)} u',
                      cost: cycleFullOrProj != null
                          ? '₹${cycleFullOrProj.pkEnergyChargeRs.toStringAsFixed(2)}'
                          : '₹${(activeCyclePk * todayCost.pkEffectiveRateRs).toStringAsFixed(2)}',
                      color: AppColors.warning,
                    ),
                  ),
                ],
              ),
              const Divider(height: 22),
              if (_useManualReadingsInCalculator &&
                  cycleFullOrProj != null) ...[
                _BillLine(
                  'Total Consumption (${cycleFullOrProj.monthlyAverageUnits.toStringAsFixed(1)} u/mo avg)',
                  '${cycleFullOrProj.totalUnits.toStringAsFixed(1)} kWh',
                ),
                _BillLine(
                  'Energy Charge',
                  '₹${cycleFullOrProj.energyChargeRs.toStringAsFixed(2)}',
                ),
                _BillLine(
                  'Electricity Duty (${(settings.schedule.electricityDutyFraction * 100).round()}%)',
                  '₹${cycleFullOrProj.electricityDutyRs.toStringAsFixed(2)}',
                ),
                _BillLine(
                  'Fuel Surcharge (₹${settings.schedule.fuelSurchargePerKwhRs.toStringAsFixed(2)}/u)',
                  '₹${cycleFullOrProj.fuelSurchargeRs.toStringAsFixed(2)}',
                ),
                _BillLine(
                  'Fixed Charge (${settings.connectionPhase.label})',
                  '₹${cycleFullOrProj.fixedChargeRs.toStringAsFixed(2)}',
                ),
                _BillLine(
                  'Meter Rent',
                  '₹${cycleFullOrProj.meterRentRs.toStringAsFixed(2)}',
                ),
                _BillLine(
                  'Round Off',
                  '${cycleFullOrProj.roundOffRs >= 0 ? '+' : ''}₹${cycleFullOrProj.roundOffRs.toStringAsFixed(2)}',
                ),
                if (cycleFullOrProj.latePaymentInterestRs > 0)
                  _BillLine(
                    'Total incl. Late Payment Interest',
                    '₹${cycleFullOrProj.totalPayableIncludingInterestRs.toStringAsFixed(0)}',
                    highlight: true,
                  ),
              ] else ...[
                _BillLine(
                  'Measured Cycle Grid Energy (${cycle?.validTodDays ?? 0} of ${cycle?.totalDays ?? totalElapsedDays}d observed)',
                  '${cycleTotalUnits.toStringAsFixed(2)} kWh',
                ),
                _BillLine(
                  'Accrued Variable Energy + Duty + Fuel',
                  '₹${evaluation.cycleAccruedEnergyAndTaxesRs.toStringAsFixed(2)}',
                ),
                _BillLine(
                  'Prorated Fixed Charge + Rent ($totalElapsedDays/${settings.billingCycle.nominalDays} days)',
                  '₹${evaluation.cycleProratedFixedAndRentRs.toStringAsFixed(2)}',
                ),
                _BillLine(
                  'Measured Cycle Inverter Output (Excl.)',
                  '${(cycle?.inverterTotalKwh ?? 0.0).toStringAsFixed(2)} kWh',
                ),
              ],
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _editMeterReadings(context, settings),
                    icon: const Icon(Icons.edit_rounded, size: 16),
                    label: const Text('Enter Meter Readings'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _editTariffSchedule(context, settings),
                    icon: const Icon(Icons.tune_rounded, size: 16),
                    label: const Text('Tariff Rates'),
                  ),
                  if (_useManualReadingsInCalculator &&
                      manualEval.allValid &&
                      cycleFullOrProj != null)
                    TextButton.icon(
                      onPressed: () async {
                        final rec = KsebBillRecord(
                          id: 'bill_${DateTime.now().millisecondsSinceEpoch}',
                          periodStart: settings.cycleStartDate,
                          periodEnd: DateTime.now(),
                          nlUnits: manualEval.nlKwh,
                          opUnits: manualEval.opKwh,
                          pkUnits: manualEval.pkKwh,
                          nlPrev: settings.nlPrevReading,
                          nlCurr: settings.nlCurrReading,
                          opPrev: settings.opPrevReading,
                          opCurr: settings.opCurrReading,
                          pkPrev: settings.pkPrevReading,
                          pkCurr: settings.pkCurrReading,
                          totalAmountRs: cycleFullOrProj.finalBillAmountRs,
                          latePaymentInterestRs: settings.latePaymentInterestRs,
                        );
                        await ref
                            .read(tariffSettingsProvider.notifier)
                            .addBillRecord(rec);
                      },
                      icon: const Icon(Icons.save_alt_rounded, size: 16),
                      label: const Text('Save Bill'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── 3. PROJECTED FINAL CYCLE BILL & CONSUMPTION INTELLIGENCE ─
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'PROJECTED FINAL BILL & INSIGHTS',
                style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.2,
                  color: AppColors.textMuted,
                ),
              ),
              const SizedBox(height: 10),
              if (evaluation.projectionStatus ==
                  CycleProjectionStatus.insufficientData) ...[
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppColors.warning.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: AppColors.warning.withValues(alpha: 0.35),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Insufficient Data for Reliable Cycle Projection',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.warning,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        evaluation.insufficientDataReason!,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: AppColors.textSecondary,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
              ] else if (projectedCalc != null &&
                  !_useManualReadingsInCalculator) ...[
                _BillLine(
                  'Projected Final Cycle Bill ($remainingDays d left)',
                  '₹${projectedCalc.finalBillAmountRs.toStringAsFixed(0)} (${projectedCalc.totalUnits.toStringAsFixed(0)} u · ${projectedCalc.slabLabel})',
                  highlight: true,
                ),
              ],
              _BillLine(
                'Peak-hour Share (PK / Total)',
                '${peakPct.toStringAsFixed(1)}% (${activeCyclePk.toStringAsFixed(1)} kWh)',
              ),
              _BillLine('Most Expensive Period', mostExpensivePeriod),
              _BillLine(
                'Observed Daily Average Usage',
                evaluation.observedDailyAvgKwh != null
                    ? '${evaluation.observedDailyAvgKwh!.toStringAsFixed(2)} kWh/day'
                    : 'Insufficient observed days',
              ),
              if (prevBill != null)
                _BillLine(
                  'Previous Reference Bill (${prevBill.totalUnits.toStringAsFixed(0)} u)',
                  '₹${prevBill.totalAmountRs.toStringAsFixed(0)} (avg ₹${(prevBill.totalAmountRs / settings.billingCycle.nominalDays).toStringAsFixed(0)}/day)',
                ),
              const Divider(height: 20),
              Text(
                'Shifting ${(activeCyclePk * 0.5).clamp(0.0, 20.0).toStringAsFixed(1)} kWh from Peak (18–22h) to Normal/Off-Peak saves ~₹${shiftSavings.toNormalRs.toStringAsFixed(2)} (to Normal) or ~₹${shiftSavings.toOffPeakRs.toStringAsFixed(2)} (to Off-Peak) under your current slab.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: AppColors.textSecondary,
                  height: 1.4,
                ),
              ),
              if (projectedCalc != null &&
                  projectedCalc.cliffProximity.isNotEmpty) ...[
                const SizedBox(height: 10),
                for (final cliff in projectedCalc.cliffProximity.take(1))
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.warning.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: AppColors.warning.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.trending_up_rounded,
                          size: 16,
                          color: AppColors.warning,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            cliff.remainingKwh <= 45
                                ? 'Slab Cliff Warning: ${cliff.remainingKwh.toStringAsFixed(1)} kWh away from ${cliff.targetBandLabel} (+₹${cliff.estimatedJumpRs.toStringAsFixed(0)} cycle impact).'
                                : 'Next band threshold: ${cliff.targetBandLabel} (${cliff.remainingKwh.toStringAsFixed(0)} kWh headroom).',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: AppColors.textPrimary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // ─── Historical Bill Records ─────────────────────────────
        FlatCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'RECORDED KSEB BILL HISTORY',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: AppColors.textMuted,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  InkWell(
                    onTap: () =>
                        setState(() => _showTariffEditor = !_showTariffEditor),
                    child: Text(
                      _showTariffEditor ? 'Hide Schedule' : 'View Slabs',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                ],
              ),
              if (_showTariffEditor) ...[
                const SizedBox(height: 10),
                Text(
                  settings.schedule.name,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Telescopic ≤250 u/mo: ₹3.35 / ₹4.25 / ₹5.35 / ₹7.20 / ₹8.50. Non-telescopic >250 u/mo: ₹6.75 (251–300), ₹7.60 (301–350), ₹7.95 (351–400), ₹8.25 (401–500), ₹9.20 (>500).',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
                const Divider(height: 16),
              ],
              const SizedBox(height: 8),
              for (final b in settings.billHistory)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.secondarySurface,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${DateFormat('dd MMM yyyy').format(b.periodStart)} – ${DateFormat('dd MMM yyyy').format(b.periodEnd)}',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              Text(
                                'NL ${b.nlUnits.round()} · OP ${b.opUnits.round()} · PK ${b.pkUnits.round()} (${b.totalUnits.round()} kWh)',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                              '₹${b.totalAmountRs.toStringAsFixed(0)}',
                              style: GoogleFonts.jetBrainsMono(
                                fontSize: 15,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary,
                              ),
                            ),
                            if (b.latePaymentInterestRs != null &&
                                b.latePaymentInterestRs! > 0)
                              Text(
                                '₹${(b.totalAmountRs + b.latePaymentInterestRs!).toStringAsFixed(0)} w/ int.',
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  color: AppColors.textMuted,
                                ),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ZoneInputsRow extends StatelessWidget {
  final String label;
  final TextEditingController prev;
  final TextEditingController curr;

  const _ZoneInputsRow({
    required this.label,
    required this.prev,
    required this.curr,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          flex: 4,
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 3,
          child: _NumField(controller: prev, label: 'Prev'),
        ),
        const SizedBox(width: 6),
        Expanded(
          flex: 3,
          child: _NumField(controller: curr, label: 'Curr'),
        ),
      ],
    );
  }
}

class _NumField extends StatelessWidget {
  final TextEditingController controller;
  final String label;

  const _NumField({required this.controller, required this.label});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: GoogleFonts.jetBrainsMono(fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 10,
          vertical: 10,
        ),
      ),
    );
  }
}

class _ZonePill extends StatelessWidget {
  final String title;
  final String units;
  final String cost;
  final Color color;

  const _ZonePill({
    required this.title,
    required this.units,
    required this.cost,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: AppColors.secondarySurface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            units,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: AppColors.textPrimary,
            ),
          ),
          Text(
            cost,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 11,
              color: AppColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

class _BillLine extends StatelessWidget {
  final String label;
  final String value;
  final bool highlight;

  const _BillLine(this.label, this.value, {this.highlight = false});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: highlight ? 13 : 12,
                fontWeight: highlight ? FontWeight.w700 : FontWeight.w500,
                color: highlight
                    ? AppColors.textPrimary
                    : AppColors.textSecondary,
              ),
            ),
          ),
          Text(
            value,
            style: GoogleFonts.jetBrainsMono(
              fontSize: highlight ? 14 : 12.5,
              fontWeight: highlight ? FontWeight.w800 : FontWeight.w600,
              color: highlight ? AppColors.primary : AppColors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}
