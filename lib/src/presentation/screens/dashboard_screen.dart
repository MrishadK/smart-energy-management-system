import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../data/providers/battery_config_provider.dart';
import '../../data/providers/insights_provider.dart';
import '../../data/providers/telemetry_provider.dart';
import '../../data/services/home_ble_service.dart';
import '../../data/services/native_live_notification_bridge.dart';
import '../../data/services/notification_service.dart';
import '../../data/services/sun_tracking_service.dart';
import '../../data/services/supabase_service.dart';
import '../../domain/models/solar_telemetry.dart';
import '../../domain/services/kseb_tariff_engine.dart';
import '../../domain/services/solar_analyzer.dart';
import '../themes/app_theme.dart';
import '../themes/app_tokens.dart';
import '../widgets/ambient_sky_header.dart';
import '../widgets/changelog_sheet.dart';
import '../widgets/energy_flow_card.dart';
import '../widgets/floating_glass_nav.dart';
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
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ChangelogSheet.showIfUpdated(context);
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final inFg = state == AppLifecycleState.resumed;
    ref.read(supabaseServiceProvider.notifier).setAppForeground(inFg);
    if (inFg) {
      NativeLiveNotificationBridge.recoverRotatedSessionIfNeeded();
    }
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
    // Keep the alert & live ongoing notification monitor active from app launch.
    ref.watch(alertMonitorProvider);
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final reading = telemetryState.reading;

    final pages = <Widget>[
      _HomeOverview(
        state: telemetryState,
        onToggleBluetooth: () {
          HapticFeedback.selectionClick();
          final enabled = ref.read(bleEnabledProvider);
          final bleStatus = ref.read(bleHealthProvider).status;
          final shouldRetry =
              enabled &&
              (telemetryState.bluetoothError ||
                  bleStatus == BleLinkStatus.backoffWaiting ||
                  bleStatus == BleLinkStatus.permissionDenied ||
                  bleStatus == BleLinkStatus.disconnected);
          if (shouldRetry) {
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

    return PopScope(
      canPop: _index == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _index != 0) {
          _switchTab(0);
        }
      },
      child: Scaffold(
        extendBody: true,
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
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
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
                        pulsing:
                            telemetryState.freshness == FreshnessStatus.live,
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
                _visited.contains(i)
                    ? HeroMode(enabled: i == _index, child: pages[i])
                    : const SizedBox.shrink(),
            ],
          ),
        ),
        bottomNavigationBar: FloatingGlassNav(
          selectedIndex: _index,
          onSelected: _switchTab,
          items: const [
            FloatingNavItem(
              icon: Icons.dashboard_outlined,
              selectedIcon: Icons.dashboard_rounded,
              label: 'Overview',
            ),
            FloatingNavItem(
              icon: Icons.show_chart_rounded,
              selectedIcon: Icons.area_chart_rounded,
              label: 'Graphs',
            ),
            FloatingNavItem(
              icon: Icons.tune_outlined,
              selectedIcon: Icons.tune_rounded,
              label: 'Control',
            ),
            FloatingNavItem(
              icon: Icons.insights_outlined,
              selectedIcon: Icons.insights_rounded,
              label: 'Insights',
            ),
            FloatingNavItem(
              icon: Icons.settings_outlined,
              selectedIcon: Icons.settings_rounded,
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
    final acEval = r.evaluateAcSource(ksebThreshold, service.recentBuffer);
    final acAssessment = acEval.assessment;
    final acPresent =
        r.gridValid == true && r.gridAvailable && r.gridVoltage > 5.0;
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
        padding: EdgeInsets.fromLTRB(
          16,
          10,
          16,
          MediaQuery.of(context).padding.bottom + 104,
        ),
        children: [
          // ─── Tier 1: Ambient Weather & Sky-Reactive Header ─────
          AmbientSkyHeader(
            sun: state.sunState,
            state: state,
            isLogging: isLogging,
            savedAt: savedAt,
            wifiRssi: r.wifiRssi,
            onToggleBluetooth: onToggleBluetooth,
          ),
          const SizedBox(height: 12),

          // ─── Tier 2: Photorealistic Isometric Home Scene ───────
          RepaintBoundary(
            child: EnergyFlowCard(
              telemetry: r,
              batteryTrend: state.batteryTrend,
              soc: soc,
              ksebThreshold: ksebThreshold,
              recentHistory: service.recentBuffer,
              onTapSolar: onOpenSolarPerformance,
              onTapBattery: onOpenBattery,
              onTapGrid: onOpenTariff,
              onTapHome: onOpenControl,
            ),
          ),
          const SizedBox(height: 12),

          // ─── Tier 3: 2-Column Visual Artwork Metric Tiles ──────
          Row(
            children: [
              Expanded(
                child: _VisualOverviewTile(
                  heroTag: 'hero_solar_card',
                  assetPath: 'assets/images/solar_hero.jpg',
                  accent: !solarAvailable || noSunlight
                      ? AppColors.textMuted
                      : (solarReport.isWarning
                            ? AppColors.warning
                            : AppColors.solar),
                  eyebrow: state.sunState.isNight
                      ? 'NIGHT · 0 W EXP.'
                      : 'SOLAR INPUT',
                  value: state.sunState.isNight
                      ? (solarAvailable && solarCurrentAvailable
                            ? '${solarW.toStringAsFixed(0)} W'
                            : '0 W')
                      : (!solarAvailable || !solarCurrentAvailable
                            ? 'Unavail.'
                            : noSunlight
                            ? 'No Sun'
                            : '${solarW.toStringAsFixed(0)} W'),
                  subtext: !solarAvailable
                      ? 'PV V unavailable'
                      : (!solarCurrentAvailable
                            ? '${solarV.toStringAsFixed(1)} V · I unavail.'
                            : '${solarV.toStringAsFixed(1)} V · ${solarI.toStringAsFixed(2)} A'),
                  progress:
                      !state.sunState.isNight &&
                          solarAvailable &&
                          solarCurrentAvailable &&
                          !noSunlight
                      ? utilization
                      : 0.0,
                  onTap: onOpenSolarPerformance,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _VisualOverviewTile(
                  heroTag: 'hero_grid_card',
                  assetPath: 'assets/images/grid_hero.jpg',
                  accent: r.gridValid != true
                      ? AppColors.textMuted
                      : acAssessment == AcSourceAssessment.ksebLikely
                      ? AppColors.grid
                      : acAssessment == AcSourceAssessment.inverterLikely
                      ? AppColors.teal
                      : AppColors.warning,
                  eyebrow: r.gridValid != true
                      ? 'PZEM OFFLINE'
                      : acAssessment.label.toUpperCase(),
                  value: r.gridValid != true
                      ? 'Unavail.'
                      : !acPresent
                      ? '0 W'
                      : r.hasValidAcActivePower
                      ? '${r.gridPower.toStringAsFixed(0)} W'
                      : 'W Unavail.',
                  subtext: acPresent
                      ? '${r.gridVoltage.toStringAsFixed(0)} V · ${r.gridCurrent.toStringAsFixed(2)} A · ${r.gridApparentPowerVa.toStringAsFixed(0)} VA'
                      : '0 V · 0.00 A · Standby',
                  progress: acPresent && r.hasValidAcActivePower
                      ? (r.gridPower / 1350.0).clamp(0.0, 1.0)
                      : 0.0,
                  onTap: onOpenTariff,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // ─── Dynamic Liquid Battery Bank Bar (with Hero link) ──
          Hero(
            tag: 'hero_battery_card',
            child: Material(
              type: MaterialType.transparency,
              child: RepaintBoundary(
                child: CompactBatteryBankCard(
                  soc: hasBattery ? soc : null,
                  voltage: hasBattery
                      ? (socEst.rawVoltage ?? r.batteryVoltage)
                      : null,
                  currentAmps: r.hasBatteryCurrentSensor
                      ? r.batteryCurrent
                      : null,
                  hasShuntCurrent: r.hasBatteryCurrentSensor,
                  trend: state.batteryTrend,
                  isEstimated: true,
                  isStale: socEst.isStale,
                  statusLabel: _flowLabel(state.batteryFlow),
                  bankLabel: battConfig.displayLabel,
                  onTap: onOpenBattery,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // ─── Compact Active Tariff & Relay Row ─────────────────
          Row(
            children: [
              Expanded(
                child: GestureDetector(
                  onTap: onOpenTariff,
                  child: FlatCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    borderRadius: 16,
                    child: Row(
                      children: [
                        Icon(
                          Icons.receipt_long_rounded,
                          size: 16,
                          color: todStatus.period == KsebTodPeriod.peak
                              ? AppColors.warning
                              : AppColors.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${todStatus.period.code} · ${(todStatus.period.defaultMultiplier * 100).round()}% Tariff',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              Text(
                                'Next ${todStatus.nextPeriod.code} in ${todStatus.remaining.inHours}h ${todStatus.remaining.inMinutes.remainder(60)}m',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: GestureDetector(
                  onTap: onOpenControl,
                  child: FlatCard(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 11,
                    ),
                    borderRadius: 16,
                    child: Row(
                      children: [
                        Icon(
                          r.relayStatus == true
                              ? Icons.power_rounded
                              : Icons.power_off_rounded,
                          size: 16,
                          color: r.relayStatus == true
                              ? AppColors.primary
                              : AppColors.textMuted,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                r.relayStatus == null
                                    ? 'Grid Relay'
                                    : (r.relayStatus!
                                          ? 'Relay ON'
                                          : 'Relay OFF'),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textPrimary,
                                ),
                              ),
                              Text(
                                r.autoMode == true
                                    ? 'Auto mode'
                                    : 'Manual · Tap to control',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 10,
                                  color: AppColors.textMuted,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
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
                          const Spacer(),
                          Text(
                            'View Graphs ›',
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
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

/// Compact dimmed-photo metric tile with smooth Hero transition to its detail screen.
class _VisualOverviewTile extends StatelessWidget {
  final Object heroTag;
  final String assetPath;
  final Color accent;
  final String eyebrow;
  final String value;
  final String subtext;
  final double progress;
  final VoidCallback onTap;

  const _VisualOverviewTile({
    required this.heroTag,
    required this.assetPath,
    required this.accent,
    required this.eyebrow,
    required this.value,
    required this.subtext,
    required this.progress,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Hero(
        tag: heroTag,
        child: Material(
          type: MaterialType.transparency,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Container(
              height: 116,
              decoration: BoxDecoration(
                color: const Color(0xFF131317),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: accent.withValues(alpha: 0.24)),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Image.asset(
                    assetPath,
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                    cacheWidth: 640,
                    filterQuality: FilterQuality.low,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.centerLeft,
                        end: Alignment.centerRight,
                        colors: [
                          const Color(0xFF0E0E12).withValues(alpha: 0.94),
                          const Color(0xFF0E0E12).withValues(alpha: 0.72),
                          const Color(0xFF0E0E12).withValues(alpha: 0.30),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(13, 12, 12, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                eyebrow,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.9,
                                  color: accent,
                                ),
                              ),
                            ),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 15,
                              color: Colors.white.withValues(alpha: 0.45),
                            ),
                          ],
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              value,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.jetBrainsMono(
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              subtext,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 10,
                                color: Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                          ],
                        ),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: progress.clamp(0.0, 1.0),
                            minHeight: 3,
                            backgroundColor: Colors.white.withValues(
                              alpha: 0.12,
                            ),
                            valueColor: AlwaysStoppedAnimation<Color>(accent),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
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
