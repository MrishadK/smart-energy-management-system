import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';

import '../../data/providers/alert_provider.dart';
import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/insights_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/home_ble_service.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/alert_engine.dart';
import '../themes/app_theme.dart';
import '../themes/app_tokens.dart';
import '../widgets/energy_flow_card.dart';
import '../widgets/glass_card.dart';
import '../widgets/liquid_battery_box.dart';
import 'analytics_screen.dart';
import 'battery_screen.dart';
import 'home_control_screen.dart';
import 'home_insights_screen.dart';
import 'settings/settings_hub_screen.dart';
import 'solar_performance_screen.dart';
import 'system_health_screen.dart';

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen>
    with WidgetsBindingObserver {
  int _index = 0;
  late final Timer _clock;
  final _visited = <int>{0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _clock = Timer.periodic(const Duration(seconds: 5), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final inFg = state == AppLifecycleState.resumed;
    ref.read(supabaseServiceProvider.notifier).setAppForeground(inFg);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _clock.cancel();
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
    ref.watch(alertMonitorProvider);
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final alertsState = ref.watch(alertMonitorStateProvider);
    final reading = telemetryState.reading;

    final pages = <Widget>[
      _HomeOverview(
        state: telemetryState,
        alertsState: alertsState,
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
        onOpenHealth: () {
          HapticFeedback.selectionClick();
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => const SystemHealthScreen()),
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
        badgeColor =
            telemetryState.isUsingBle ? AppColors.teal : AppColors.success;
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

    final activeAlertCount = alertsState.activeAlerts.length;
    final hasCritical = alertsState.activeAlerts
        .any((a) => a.severity == AlertSeverity.critical);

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
          IconButton(
            tooltip: 'System Health & Alerts',
            onPressed: () {
              HapticFeedback.selectionClick();
              Navigator.of(context).push(
                MaterialPageRoute(builder: (_) => const SystemHealthScreen()),
              );
            },
            icon: Stack(
              clipBehavior: Clip.none,
              children: [
                Icon(
                  Icons.health_and_safety_outlined,
                  color: activeAlertCount > 0
                      ? (hasCritical ? AppColors.error : AppColors.warning)
                      : AppColors.textSecondary,
                  size: 22,
                ),
                if (activeAlertCount > 0)
                  Positioned(
                    right: -3,
                    top: -3,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: hasCritical ? AppColors.error : AppColors.warning,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.surface, width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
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
                    Icon(Icons.bluetooth_connected_rounded,
                        size: 13, color: badgeColor)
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
  final AlertsViewState alertsState;
  final VoidCallback onToggleBluetooth;
  final VoidCallback onOpenControl;
  final VoidCallback onOpenAnalytics;
  final VoidCallback onOpenBattery;
  final VoidCallback onOpenSolarPerformance;
  final VoidCallback onOpenHealth;

  const _HomeOverview({
    required this.state,
    required this.alertsState,
    required this.onToggleBluetooth,
    required this.onOpenControl,
    required this.onOpenAnalytics,
    required this.onOpenBattery,
    required this.onOpenSolarPerformance,
    required this.onOpenHealth,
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
    final solarReport = state.solarReport;
    final runtime = state.runtimePrediction;

    final savedAt = service.lastStoredAt ?? r.createdAt;
    final isLogging = service.historyError == null &&
        savedAt != null &&
        DateTime.now().difference(savedAt).inSeconds < 90;

    final solarAvailable = r.solarValid == true;
    final solarW = r.displaySolarPower;
    final solarV = r.displaySolarVoltage;
    final solarI = r.displaySolarCurrent;
    final utilization = (solarW / battConfig.ratedSolarWp).clamp(0.0, 1.0);

    final topAlert = alertsState.activeAlerts.isNotEmpty
        ? alertsState.activeAlerts.first
        : null;

    return RefreshIndicator(
      color: AppColors.primary,
      backgroundColor: AppColors.surface,
      onRefresh: () async {
        HapticFeedback.mediumImpact();
        ref.invalidate(analyticsSummaryProvider(AnalyticsPeriod.day));
        ref.invalidate(deviceConfigProvider);
        ref.invalidate(telemetryHistoryProvider);
        await ref.read(supabaseServiceProvider.notifier).refreshReading();
      },
      child: ListView(
        key: const PageStorageKey('home_overview'),
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
        children: [
          _SyncStatusStrip(
            state: state,
            isLogging: isLogging,
            savedAt: savedAt,
            wifiRssi: r.wifiRssi,
            onTapHealth: onOpenHealth,
          ),
          if (topAlert != null) ...[
            const SizedBox(height: 10),
            _ActiveAlertBanner(
              alert: topAlert,
              extraCount: alertsState.activeAlerts.length - 1,
              onTap: onOpenHealth,
            ),
          ],
          const SizedBox(height: 14),

          // ─── Hero 1: Fluid Wavy Battery Box Card ───────────────
          GlowCard(
            glowColor: !hasBattery
                ? AppColors.batteryStandby
                : soc > 0.55
                    ? AppColors.batteryCharge
                    : soc > 0.25
                        ? AppColors.batteryDischarge
                        : AppColors.batteryCritical,
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.battery_charging_full_rounded,
                        color: AppColors.primary,
                        size: 16,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Text(
                                'BATTERY BANK',
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.4,
                                  color: AppColors.textMuted,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Tooltip(
                                message:
                                    'State of Charge is estimated from temperature- and load-compensated lead-acid resting voltage lookup (${socEst.summaryLabel}).',
                                child: Icon(
                                  Icons.info_outline_rounded,
                                  size: 13,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                          Text(
                            '${battConfig.displayLabel} · ${socEst.summaryLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    GestureDetector(
                      onTap: onOpenBattery,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.secondarySurface,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Details',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 15,
                              color: AppColors.textMuted,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                LiquidBatteryBox(
                  soc: soc,
                  voltage: socEst.rawVoltage ?? r.batteryVoltage,
                  current: r.batteryCurrent,
                  power: r.batteryPower,
                  trend: state.batteryTrend,
                  hasData: hasBattery,
                  isEstimated: true,
                  isStale: socEst.isStale,
                  showShuntCurrent: r.hasBatteryCurrentSensor,
                  statusLabel: _flowLabel(state.batteryFlow),
                  height: 185,
                  onTap: onOpenBattery,
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    _BatteryStatPill(
                      label: 'Measured V',
                      value: hasBattery
                          ? '${(socEst.rawVoltage ?? r.batteryVoltage).toStringAsFixed(2)} V'
                          : 'Unavailable',
                    ),
                    const SizedBox(width: 8),
                    _BatteryStatPill(
                      label: 'Est. SoC',
                      value: hasBattery
                          ? '${(soc * 100).round()}% · ${socEst.confidence.name.toUpperCase()}'
                          : 'Unavailable',
                    ),
                    const SizedBox(width: 8),
                    _BatteryStatPill(
                      label: r.hasBatteryCurrentSensor ? 'Shunt A' : 'Est. Backup',
                      value: r.hasBatteryCurrentSensor
                          ? '${r.batteryCurrent.toStringAsFixed(1)} A'
                          : runtime.isCalculable
                              ? (runtime.expectedHours!.isInfinite
                                  ? 'Solar Covered'
                                  : '~${runtime.expectedHours!.toStringAsFixed(1)} h')
                              : 'Standby',
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // ─── Live Solar & AC Output Bento Row ──────────────────
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: onOpenSolarPerformance,
                  child: _SensorCard(
                    icon: Icons.wb_sunny_rounded,
                    accent: solarAvailable
                        ? (solarReport.isWarning
                            ? AppColors.warning
                            : AppColors.solar)
                        : AppColors.textMuted,
                    title: 'Solar Input ›',
                    status: !solarAvailable
                        ? 'Unavailable'
                        : solarW > 1
                            ? 'Measured'
                            : 'Idle',
                    value: solarAvailable
                        ? '${solarW.toStringAsFixed(1)} W'
                        : 'Unavailable',
                    subtext: solarAvailable
                        ? '${solarV.toStringAsFixed(1)} V · ${solarI.toStringAsFixed(2)} A'
                        : 'PV sensor offline',
                    progress: solarAvailable ? utilization : 0.0,
                    progressLabel: solarAvailable
                        ? '${(utilization * 100).round()}% of ${battConfig.ratedSolarWp.round()}Wp'
                        : 'Waiting for PV packet',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SensorCard(
                  icon: acMode == AcSourceMode.inverter
                      ? Icons.bolt_rounded
                      : Icons.electrical_services_rounded,
                  accent: r.gridValid != true
                      ? AppColors.textMuted
                      : acMode == AcSourceMode.ksebGrid
                          ? AppColors.grid
                          : acMode == AcSourceMode.inverter
                              ? AppColors.teal
                              : AppColors.textMuted,
                  title: acMode == AcSourceMode.ksebGrid
                      ? 'KSEB Grid'
                      : acMode == AcSourceMode.inverter
                          ? 'Inverter Out'
                          : 'AC Output',
                  status: r.gridValid != true
                      ? 'Unavailable'
                      : acMode == AcSourceMode.ksebGrid
                          ? 'KSEB Mains'
                          : acMode == AcSourceMode.inverter
                              ? 'Inverter'
                              : 'AC Off',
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
                          ? '${r.gridVoltage.toStringAsFixed(0)} V · ${r.gridApparentPowerVa.toStringAsFixed(0)} VA'
                          : '0 V AC · Standby',
                  progress: acMode != AcSourceMode.off && r.hasValidAcActivePower
                      ? (r.gridPower / 1350.0).clamp(0.0, 1.0)
                      : 0.0,
                  progressLabel: acMode == AcSourceMode.ksebGrid
                      ? '${r.gridFrequency.toStringAsFixed(1)} Hz · ≥${ksebThreshold.toStringAsFixed(0)}V'
                      : acMode == AcSourceMode.inverter
                          ? '${r.gridFrequency.toStringAsFixed(1)} Hz · Solar/Batt'
                          : 'PZEM-004T idle',
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // ─── Live Energy Flow Diagram ──────────────────────────
          EnergyFlowCard(
            telemetry: r,
            batteryTrend: state.batteryTrend,
            soc: soc,
            ksebThreshold: ksebThreshold,
          ),
          const SizedBox(height: 14),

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
                          Icon(Icons.bolt_rounded,
                              color: AppColors.primary, size: 17),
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
                            color: (r.relayStatus == true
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
                        color: (state.bluetoothEnabled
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

class _ActiveAlertBanner extends StatelessWidget {
  final SystemAlert alert;
  final int extraCount;
  final VoidCallback onTap;

  const _ActiveAlertBanner({
    required this.alert,
    required this.extraCount,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final color = alert.severity == AlertSeverity.critical
        ? AppColors.error
        : alert.severity == AlertSeverity.warning
            ? AppColors.warning
            : AppColors.teal;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: color, size: 19),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    extraCount > 0
                        ? '${alert.title} (+$extraCount more)'
                        : alert.title,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: color,
                    ),
                  ),
                  Text(
                    alert.explanation,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      color: AppColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: color, size: 18),
          ],
        ),
      ),
    );
  }
}

class _SyncStatusStrip extends StatelessWidget {
  final EffectiveTelemetryState state;
  final bool isLogging;
  final DateTime? savedAt;
  final int wifiRssi;
  final VoidCallback onTapHealth;

  const _SyncStatusStrip({
    required this.state,
    required this.isLogging,
    required this.savedAt,
    required this.wifiRssi,
    required this.onTapHealth,
  });

  @override
  Widget build(BuildContext context) {
    final timeStr = savedAt != null
        ? DateFormat('h:mm:ss a').format(savedAt!.toLocal())
        : null;

    return GestureDetector(
      onTap: onTapHealth,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(
          children: [
            Icon(
              isLogging ? Icons.cloud_done_outlined : Icons.sync_rounded,
              size: 15,
              color: isLogging ? AppColors.success : AppColors.textSecondary,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                state.freshness == FreshnessStatus.live
                    ? (isLogging
                        ? 'Live telemetry · Cloud synced'
                        : 'Live stream active')
                    : timeStr != null
                        ? 'Last sample $timeStr · Health ${state.systemHealth.overallScore}/100'
                        : 'Connecting to Keravolt gateway...',
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ),
            if (wifiRssi != 0 && state.cloudLive) ...[
              const SizedBox(width: 8),
              Icon(Icons.wifi_rounded, size: 13, color: AppColors.textMuted),
              const SizedBox(width: 4),
              Text(
                '$wifiRssi dBm',
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textMuted,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _BatteryStatPill extends StatelessWidget {
  final String label;
  final String value;
  const _BatteryStatPill({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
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
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppColors.textMuted,
              ),
            ),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: GoogleFonts.jetBrainsMono(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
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
          Text(
            subtext,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.jetBrainsMono(
              fontSize: 11,
              color: AppColors.textMuted,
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
