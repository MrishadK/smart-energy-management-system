import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/insights_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/home_ble_service.dart';
import '../../data/services/sun_tracking_service.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/kseb_tariff_engine.dart';
import '../../domain/services/solar_analyzer.dart';
import '../themes/app_theme.dart';
import '../themes/app_tokens.dart';
import '../widgets/energy_flow_card.dart';
import '../widgets/glass_card.dart';
import '../widgets/liquid_battery_box.dart';
import 'analytics_screen.dart';
import 'battery_screen.dart';
import 'electricity_bill_screen.dart';
import 'home_control_screen.dart';
import 'home_insights_screen.dart';
import 'settings/settings_hub_screen.dart';
import 'solar_performance_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with WidgetsBindingObserver {
  int _index = 0;
  final _visited = <int>{0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final inFg = state == AppLifecycleState.resumed;
    ref.read(supabaseServiceProvider.notifier).setAppForeground(inFg);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _switchTab(int index) {
    HapticFeedback.selectionClick();
    setState(() {
      _index = index;
      _visited.add(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final reading = telemetryState.reading;

    final pages = <Widget>[
      _HomeOverview(
        state: telemetryState,
        onToggleBluetooth: () {
          HapticFeedback.selectionClick();
          final enabled = ref.read(bleEnabledProvider);
          if (enabled && telemetryState.bluetoothError) {
            ref.invalidate(homeBleProvider);
          } else {
            ref.read(bleEnabledProvider.notifier).toggle();
          }
        },
        onOpenControl: () => _switchTab(2),
        onOpenAnalytics: () => _switchTab(1),
        onOpenBattery: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => const BatteryScreen(showBackHeader: true),
            ),
          );
        },
        onOpenSolarPerformance: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SolarPerformanceScreen()),
          );
        },
        onOpenTariff: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const ElectricityBillScreen()),
          );
        },
      ),
      const AnalyticsScreen(),
      HomeControlScreen(
        reading: reading,
        localReading: telemetryState.localReading,
        cloudLive: telemetryState.cloudLive,
      ),
      HomeInsightsScreen(reading: reading),
      const SettingsHubScreen(),
    ];

    final Color badgeColor;
    final String badgeLabel;
    switch (telemetryState.freshness) {
      case FreshnessStatus.live:
        badgeColor = telemetryState.isUsingBle
            ? AppColors.teal
            : AppColors.success;
        badgeLabel = telemetryState.isUsingBle
            ? 'Live · BLE'
            : reading.sourceTransport == 'mqtt'
            ? 'Live · MQTT'
            : 'Live · Cloud';
        break;
      case FreshnessStatus.delayed:
        badgeColor = AppColors.warning;
        badgeLabel = 'Delayed';
        break;
      case FreshnessStatus.stale:
        badgeColor = AppColors.warning;
        badgeLabel = 'Stale · Cached';
        break;
      case FreshnessStatus.offline:
        badgeColor = AppColors.error;
        badgeLabel = 'Offline';
        break;
      case FreshnessStatus.unavailable:
        badgeColor = AppColors.textMuted;
        badgeLabel = 'Syncing';
        break;
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 16,
        title: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.35),
                ),
              ),
              child: Icon(
                Icons.bolt_rounded,
                color: AppColors.primary,
                size: 18,
              ),
            ),
            const SizedBox(width: 10),
            RichText(
              text: TextSpan(
                style: GoogleFonts.inter(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
                children: [
                  TextSpan(
                    text: 'Kera',
                    style: TextStyle(color: AppColors.primary),
                  ),
                  TextSpan(
                    text: 'Volt',
                    style: TextStyle(color: AppColors.textPrimary),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: AppColors.secondarySurface,
                borderRadius: BorderRadius.circular(AppRadius.pill),
                border: Border.all(color: AppColors.border),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (telemetryState.isUsingBle)
                    Icon(
                      Icons.bluetooth_connected_rounded,
                      size: 13,
                      color: badgeColor,
                    )
                  else
                    StatusDot(
                      color: badgeColor,
                      size: 7,
                      pulsing: telemetryState.freshness == FreshnessStatus.live,
                    ),
                  const SizedBox(width: 6),
                  Text(
                    badgeLabel,
                    style: GoogleFonts.inter(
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
      ),
      body: SafeArea(
        top: false,
        bottom: false,
        child: IndexedStack(
          index: _index,
          children: [
            for (int i = 0; i < pages.length; i++)
              _visited.contains(i) ? pages[i] : const SizedBox.shrink(),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        decoration: BoxDecoration(
          border: Border(top: BorderSide(color: AppColors.border, width: 1)),
        ),
        child: NavigationBar(
          selectedIndex: _index,
          onDestinationSelected: _switchTab,
          destinations: const [
            NavigationDestination(
              icon: Icon(Icons.dashboard_outlined),
              selectedIcon: Icon(Icons.dashboard_rounded),
              label: 'Overview',
            ),
            NavigationDestination(
              icon: Icon(Icons.show_chart_rounded),
              selectedIcon: Icon(Icons.area_chart_rounded),
              label: 'Graphs',
            ),
            NavigationDestination(
              icon: Icon(Icons.tune_outlined),
              selectedIcon: Icon(Icons.tune_rounded),
              label: 'Control',
            ),
            NavigationDestination(
              icon: Icon(Icons.insights_outlined),
              selectedIcon: Icon(Icons.insights_rounded),
              label: 'Insights',
            ),
            NavigationDestination(
              icon: Icon(Icons.settings_outlined),
              selectedIcon: Icon(Icons.settings_rounded),
              label: 'Settings',
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeOverview extends ConsumerWidget {
  final EffectiveTelemetryState state;
  final VoidCallback onToggleBluetooth;
  final VoidCallback onOpenControl;
  final VoidCallback onOpenAnalytics;
  final VoidCallback onOpenBattery;
  final VoidCallback onOpenSolarPerformance;
  final VoidCallback onOpenTariff;

  const _HomeOverview({
    required this.state,
    required this.onToggleBluetooth,
    required this.onOpenControl,
    required this.onOpenAnalytics,
    required this.onOpenBattery,
    required this.onOpenSolarPerformance,
    required this.onOpenTariff,
  });

  String _flowLabel(BatteryFlowState f) {
    switch (f) {
      case BatteryFlowState.charging:
        return 'Charging';
      case BatteryFlowState.discharging:
        return 'Discharging';
      case BatteryFlowState.estimatedCharging:
        return 'Est. Charging';
      case BatteryFlowState.estimatedDischarging:
        return 'Est. Discharging';
      case BatteryFlowState.standby:
        return 'Standby';
      case BatteryFlowState.unknown:
        return 'Unknown';
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final r = state.reading;
    final battConfig =
        ref.watch(batteryConfigProvider).value ?? const BatteryConfig();
    final ksebThreshold = ref.watch(gridVoltageThresholdProvider);
    final todayAsync = ref.watch(analyticsSummaryProvider(AnalyticsPeriod.day));
    final insightsSettings = ref.watch(insightsSettingsProvider);
    final service = ref.read(supabaseServiceProvider.notifier);

    final socEst = state.socEstimate;
    final hasBattery = socEst.isAvailable;
    final soc = socEst.soc ?? 0.0;
    final acMode = r.acSourceMode(ksebThreshold);
    final acAssessment = r.assessAcSource(ksebThreshold);
    final v6 = r.v6Diagnostics;
    final solarReport = state.solarReport;
    final todStatus = KsebTodPeriod.statusAt(DateTime.now().toUtc());

    final savedAt = service.lastStoredAt ?? r.createdAt;
    final isLogging =
        service.historyError == null &&
        savedAt != null &&
        DateTime.now().difference(savedAt).inSeconds < 90;

    final solarAvailable = r.hasSolarVoltage;
    final solarCurrentAvailable = r.hasSolarCurrent;
    final noSunlight = SolarAnalyzer.isNoSunlight(
      telemetry: r,
      isNight: state.sunState.isNight,
    );
    final solarW = r.displaySolarPower;
    final solarV = r.displaySolarVoltage;
    final solarI = r.displaySolarCurrent;
    final utilization = (solarW / battConfig.ratedSolarWp).clamp(0.0, 1.0);

    final acSourceEvidence = v6?.acSourceReason != null
        ? '${v6!.acSourceReason!.replaceAll('_', ' ')}'
              '${v6.acSourceVoltageSdV != null ? ' · SD ${v6.acSourceVoltageSdV!.toStringAsFixed(2)}V' : ''}'
        : (acAssessment == AcSourceAssessment.off
              ? 'PZEM-004T idle'
              : '${r.gridFrequency.toStringAsFixed(1)} Hz · Inferred (unconfirmed)');

    return RefreshIndicator(
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      onRefresh: () async {
        HapticFeedback.mediumImpact();
        ref.invalidate(analyticsSummaryProvider(AnalyticsPeriod.day));
        ref.invalidate(deviceConfigProvider);
        ref.invalidate(telemetryHistoryProvider);
        await Future.wait([
          ref.read(supabaseServiceProvider.notifier).refreshReading(),
          ref.read(sunTrackingProvider.notifier).refreshWeather(),
        ]);
      },
      child: ListView(
        key: const PageStorageKey('home_overview'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          _WeatherTimeStrip(
            sun: state.sunState,
            state: state,
            isLogging: isLogging,
            savedAt: savedAt,
            wifiRssi: r.wifiRssi,
          ),
          const SizedBox(height: 12),

          // ─── Priority 1: Live Solar Generation & AC Load + Estimated Source ─
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: onOpenSolarPerformance,
                  child: _SensorCard(
                    icon: state.sunState.isNight
                        ? Icons.nights_stay_rounded
                        : (noSunlight
                              ? Icons.cloud_outlined
                              : Icons.wb_sunny_rounded),
                    accent: !solarAvailable || noSunlight
                        ? AppColors.textMuted
                        : (solarReport.isWarning
                              ? AppColors.warning
                              : AppColors.solar),
                    title: 'Solar Input ›',
                    status: state.sunState.isNight
                        ? 'Nighttime'
                        : (!solarAvailable
                              ? 'Unavailable'
                              : noSunlight
                              ? 'No Sunlight'
                              : !solarCurrentAvailable
                              ? 'V Only'
                              : solarW > 1
                              ? 'Producing'
                              : 'Idle'),
                    value: state.sunState.isNight
                        ? (solarAvailable && solarCurrentAvailable
                              ? '${solarW.toStringAsFixed(0)} W'
                              : '0 W')
                        : (!solarAvailable
                              ? 'Unavailable'
                              : !solarCurrentAvailable
                              ? 'Unavailable'
                              : noSunlight
                              ? 'No Sunlight'
                              : '${solarW.toStringAsFixed(1)} W'),
                    subtext: state.sunState.isNight
                        ? 'Nighttime · Expected 0 W'
                        : (!solarAvailable
                              ? 'PV voltage unavailable'
                              : !solarCurrentAvailable
                              ? '${solarV.toStringAsFixed(1)} V · Current unavail.'
                              : noSunlight
                              ? '${state.sunState.weatherLabel} · ${r.solarVoltage.toStringAsFixed(1)} V'
                              : '${solarV.toStringAsFixed(1)} V · ${solarI.toStringAsFixed(2)} A'),
                    progress:
                        !state.sunState.isNight &&
                            solarAvailable &&
                            solarCurrentAvailable &&
                            !noSunlight
                        ? utilization
                        : 0.0,
                    progressLabel: state.sunState.isNight
                        ? 'Sun below horizon (Nooradi)'
                        : (!solarAvailable
                              ? 'Waiting for PV sensor'
                              : noSunlight
                              ? 'Low irradiance'
                              : 'Exp ~${solarReport.expectedClearSkyWatts.toStringAsFixed(0)} W (${solarReport.solarElevationDeg.toStringAsFixed(0)}°)'),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SensorCard(
                  icon: acAssessment == AcSourceAssessment.inverterLikely
                      ? Icons.bolt_rounded
                      : Icons.electrical_services_rounded,
                  accent: r.gridValid != true
                      ? AppColors.textMuted
                      : acAssessment == AcSourceAssessment.ksebLikely
                      ? AppColors.grid
                      : acAssessment == AcSourceAssessment.inverterLikely
                      ? AppColors.teal
                      : AppColors.warning,
                  title: 'AC Load',
                  status: r.gridValid != true
                      ? 'Unavailable'
                      : acAssessment.label,
                  value: r.gridValid != true
                      ? 'Unavailable'
                      : acMode == AcSourceMode.off
                      ? '0 W'
                      : r.hasValidAcActivePower
                      ? '${r.gridPower.toStringAsFixed(0)} W'
                      : 'W Unavail.',
                  subtext: r.gridValid != true
                      ? 'PZEM-004T offline'
                      : acMode != AcSourceMode.off
                      ? '${r.gridVoltage.toStringAsFixed(0)} V · ${r.gridCurrent.toStringAsFixed(2)} A · ${r.gridApparentPowerVa.toStringAsFixed(0)} VA'
                      : '0 V · 0.00 A · Standby',
                  progress:
                      acMode != AcSourceMode.off && r.hasValidAcActivePower
                      ? (r.gridPower / 1350.0).clamp(0.0, 1.0)
                      : 0.0,
                  progressLabel: acSourceEvidence,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // ─── Priority 2: Compact Horizontal Battery Bank Card ──
          RepaintBoundary(
            child: CompactBatteryBankCard(
              soc: hasBattery ? soc : null,
              voltage: hasBattery
                  ? (socEst.rawVoltage ?? r.batteryVoltage)
                  : null,
              currentAmps: r.hasBatteryCurrentSensor ? r.batteryCurrent : null,
              hasShuntCurrent: r.hasBatteryCurrentSensor,
              trend: state.batteryTrend,
              isEstimated: true,
              isStale: socEst.isStale,
              statusLabel: _flowLabel(state.batteryFlow),
              bankLabel: battConfig.displayLabel,
              onTap: onOpenBattery,
            ),
          ),
          const SizedBox(height: 12),

          // ─── Priority 3: Active KSEB ToD Tariff & Bill Shortcut ─
          GestureDetector(
            onTap: onOpenTariff,
            child: FlatCard(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color:
                          (todStatus.period == KsebTodPeriod.peak
                                  ? AppColors.warning
                                  : AppColors.primary)
                              .withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.receipt_long_rounded,
                      size: 18,
                      color: todStatus.period == KsebTodPeriod.peak
                          ? AppColors.warning
                          : AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'KSEB ToD: ${todStatus.period.code} (${todStatus.period.label} · ${(todStatus.period.defaultMultiplier * 100).round()}%)',
                          style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Next: ${todStatus.nextPeriod.label} in ${todStatus.remaining.inHours}h ${todStatus.remaining.inMinutes.remainder(60)}m · Tap for bill analytics',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.chevron_right_rounded,
                    size: 18,
                    color: AppColors.textMuted,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // ─── Live Energy Flow Diagram ──────────────────────────
          RepaintBoundary(
            child: EnergyFlowCard(
              telemetry: r,
              batteryTrend: state.batteryTrend,
              soc: soc,
              ksebThreshold: ksebThreshold,
            ),
          ),
          const SizedBox(height: 12),

          // ─── Today's Energy Snapshot ───────────────────────────
          todayAsync.when(
            data: (summary) {
              final solarKwh = summary.totalProductionKwh;
              final ksebKwh = summary.ksebGridKwh;
              final inverterKwh = summary.inverterAcKwh;
              final saved = insightsSettings.solarSavings(solarKwh);
              final cur = insightsSettings.currencySymbol;

              return GestureDetector(
                onTap: onOpenAnalytics,
                child: FlatCard(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.bolt_rounded,
                            color: AppColors.primary,
                            size: 17,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'TODAY\'S ENERGY',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              letterSpacing: 1.3,
                              color: AppColors.textMuted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          if (summary.totalReadings > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: AppColors.secondarySurface,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${summary.coveragePercent.round()}% cov',
                                style: GoogleFonts.jetBrainsMono(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  color: AppColors.textSecondary,
                                ),
                              ),
                            ),
                          const Spacer(),
                          Text(
                            'Open Graphs ›',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _MiniKpi(
                              label: 'Solar Yield',
                              value: '${solarKwh.toStringAsFixed(2)} kWh',
                              color: AppColors.solar,
                            ),
                          ),
                          Expanded(
                            child: _MiniKpi(
                              label: 'KSEB Grid',
                              value: '${ksebKwh.toStringAsFixed(2)} kWh',
                              color: AppColors.grid,
                            ),
                          ),
                          Expanded(
                            child: _MiniKpi(
                              label: 'Inverter AC',
                              value: '${inverterKwh.toStringAsFixed(2)} kWh',
                              color: AppColors.teal,
                            ),
                          ),
                          Expanded(
                            child: _MiniKpi(
                              label: 'Est. Savings',
                              value: '$cur${saved.toStringAsFixed(1)}',
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
            loading: () => FlatCard(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.primary,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    'Integrating today\'s energy...',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            error: (_, __) => const SizedBox.shrink(),
          ),
          const SizedBox(height: 14),

          // ─── Quick Controls & Local Bluetooth Dock ──────────────
          FlatCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Column(
              children: [
                InkWell(
                  onTap: onOpenControl,
                  borderRadius: BorderRadius.circular(12),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color:
                                (r.relayStatus == true
                                        ? AppColors.primary
                                        : AppColors.textMuted)
                                    .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(11),
                          ),
                          child: Icon(
                            r.relayStatus == true
                                ? Icons.power_rounded
                                : Icons.power_off_rounded,
                            color: r.relayStatus == true
                                ? AppColors.primary
                                : AppColors.textSecondary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Grid Relay Control',
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              Text(
                                r.relayStatus == null
                                    ? 'Tap to manage relay & auto mode'
                                    : r.relayStatus!
                                    ? (r.autoMode == true
                                          ? 'Relay ON · Auto mode'
                                          : 'Relay ON · Manual mode')
                                    : (r.autoMode == true
                                          ? 'Relay OFF · Auto mode'
                                          : 'Relay OFF · Manual mode'),
                                style: GoogleFonts.inter(
                                  fontSize: 12,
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
                    ),
                  ),
                ),
                Divider(color: AppColors.borderLight, height: 18),
                Row(
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color:
                            (state.bluetoothEnabled
                                    ? AppColors.teal
                                    : AppColors.textMuted)
                                .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(11),
                      ),
                      child: Icon(
                        Icons.bluetooth_rounded,
                        color: state.bluetoothEnabled
                            ? AppColors.teal
                            : AppColors.textSecondary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Bluetooth Direct Link',
                            style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textPrimary,
                            ),
                          ),
                          Text(
                            !state.bluetoothEnabled
                                ? 'Local backup when Wi-Fi is away'
                                : state.systemHealth.ble.message ??
                                      (state.isUsingBle
                                          ? 'Connected · Live local stream'
                                          : 'Scanning / Auto-reconnect ready'),
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    OutlinedButton(
                      onPressed: onToggleBluetooth,
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(74, 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 8,
                        ),
                        side: BorderSide(
                          color: state.bluetoothEnabled
                              ? AppColors.teal.withValues(alpha: 0.45)
                              : AppColors.border,
                        ),
                        foregroundColor: state.bluetoothEnabled
                            ? AppColors.teal
                            : AppColors.textPrimary,
                      ),
                      child: Text(
                        !state.bluetoothEnabled ? 'Connect' : 'Stop',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _WeatherTimeStrip extends StatefulWidget {
  final SunTrackingState sun;
  final EffectiveTelemetryState state;
  final bool isLogging;
  final DateTime? savedAt;
  final int wifiRssi;

  const _WeatherTimeStrip({
    required this.sun,
    required this.state,
    required this.isLogging,
    required this.savedAt,
    required this.wifiRssi,
  });

  @override
  State<_WeatherTimeStrip> createState() => _WeatherTimeStripState();
}

class _WeatherTimeStripState extends State<_WeatherTimeStrip> {
  late Timer _clock;
  late DateTime _istNow;

  @override
  void initState() {
    super.initState();
    _istNow = currentNooradiIstTime();
    _clock = Timer.periodic(const Duration(seconds: 2), (_) {
      if (mounted) setState(() => _istNow = currentNooradiIstTime());
    });
  }

  @override
  void dispose() {
    _clock.cancel();
    super.dispose();
  }

  IconData _weatherIcon(SunTrackingState sun) {
    final code = sun.weatherCode ?? 0;
    if (code >= 95) return Icons.thunderstorm_rounded;
    if (code >= 51) return Icons.water_drop_rounded;
    if (code == 3 || (sun.cloudCoverPct ?? 0) >= 75) {
      return Icons.cloud_rounded;
    }
    if (code == 2 || (sun.cloudCoverPct ?? 0) >= 35) {
      return sun.isNight ? Icons.nights_stay_rounded : Icons.wb_cloudy_rounded;
    }
    return sun.isNight ? Icons.nights_stay_rounded : Icons.wb_sunny_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final sun = widget.sun;
    final istTimeStr = DateFormat('h:mm a').format(_istNow);
    final tempStr = sun.temperatureC != null
        ? '${sun.temperatureC!.toStringAsFixed(0)}°C'
        : null;
    final cloudStr = sun.cloudCoverPct != null
        ? '${sun.cloudCoverPct}% cloud'
        : null;
    final weatherSummary = [
      sun.weatherLabel,
      if (tempStr != null) tempStr,
      if (cloudStr != null) cloudStr,
    ].join(' · ');

    final syncTime = widget.savedAt != null
        ? DateFormat('h:mm:ss a').format(widget.savedAt!.toLocal())
        : null;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                _weatherIcon(sun),
                size: 16,
                color: sun.isNight ? AppColors.teal : AppColors.solar,
              ),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Nooradi, Malappuram · $istTimeStr IST',
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimary,
                  ),
                ),
              ),
              if (widget.wifiRssi != 0 && widget.state.cloudLive) ...[
                Icon(Icons.wifi_rounded, size: 12, color: AppColors.textMuted),
                const SizedBox(width: 4),
                Text(
                  '${widget.wifiRssi} dBm',
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Expanded(
                child: Text(
                  weatherSummary,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: AppColors.textSecondary,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                widget.isLogging
                    ? Icons.cloud_done_outlined
                    : Icons.sync_rounded,
                size: 12,
                color: widget.isLogging
                    ? AppColors.success
                    : AppColors.textMuted,
              ),
              const SizedBox(width: 4),
              Text(
                widget.state.freshness == FreshnessStatus.live
                    ? 'Synced'
                    : (syncTime ?? 'Syncing'),
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 10.5,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _SensorCard extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final String title;
  final String status;
  final String value;
  final String subtext;
  final double progress;
  final String progressLabel;

  const _SensorCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.status,
    required this.value,
    required this.subtext,
    required this.progress,
    required this.progressLabel,
  });

  @override
  Widget build(BuildContext context) {
    return FlatCard(
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, color: accent, size: 16),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.secondarySurface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  status,
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: AppColors.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 21,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              subtext,
              maxLines: 1,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 11,
                color: AppColors.textMuted,
              ),
            ),
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progress,
              minHeight: 5,
              backgroundColor: AppColors.secondarySurface,
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            progressLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 10,
              fontWeight: FontWeight.w600,
              color: AppColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

class _MiniKpi extends StatelessWidget {
  final String label;
  final String value;
  final Color color;
  const _MiniKpi({
    required this.label,
    required this.value,
    required this.color,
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
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: color,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
      ],
    );
  }
}
