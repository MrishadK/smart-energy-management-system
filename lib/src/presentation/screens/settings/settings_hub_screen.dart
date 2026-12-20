import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../data/providers/alert_provider.dart';
import '../../../data/providers/telemetry_provider.dart';
import '../../../data/services/auth_service.dart';
import '../../themes/app_theme.dart';
import '../login_screen.dart';
import '../electricity_bill_screen.dart';
import '../solar_performance_screen.dart';
import '../system_health_screen.dart';
import 'account_screen.dart';

import 'notifications_screen.dart';
import 'device_tools_screen.dart';
import 'about_screen.dart';

/// Tab-4 root. Replaces the old monolithic "System" screen with a clean,
/// navigable hub — Account / Devices / Sharing / Notifications / Device tools /
/// About — plus a sign-out action.
class SettingsHubScreen extends ConsumerWidget {
  const SettingsHubScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeProvider);
    final user = ref.watch(currentUserProvider);
    final telemetryState = ref.watch(effectiveTelemetryProvider);
    final alertsState = ref.watch(alertMonitorStateProvider);
    final isLive = telemetryState.isLive;

    return ListView(
      padding: EdgeInsets.fromLTRB(
        16,
        16,
        16,
        MediaQuery.of(context).padding.bottom + 104,
      ),
      children: [
        Text(
          'Settings',
          style: Theme.of(context).textTheme.displaySmall?.copyWith(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Home gateway, account and preferences',
          style: Theme.of(
            context,
          ).textTheme.bodyMedium?.copyWith(color: AppColors.textMuted),
        ),
        const SizedBox(height: 20),

        // Bespoke ESP32 Hardware Gateway Status Card
        ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Container(
            height: 112,
            decoration: BoxDecoration(
              color: const Color(0xFF0E0E12),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: isLive
                    ? AppColors.primary.withValues(alpha: 0.30)
                    : AppColors.border,
              ),
              boxShadow: AppColors.cardShadow,
            ),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.asset(
                  'assets/images/gateway_device.jpg',
                  fit: BoxFit.cover,
                  alignment: Alignment.centerRight,
                  cacheWidth: 960,
                  errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                ),
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                      colors: [
                        const Color(0xFF0C0C0E).withValues(alpha: 0.94),
                        const Color(0xFF0C0C0E).withValues(alpha: 0.70),
                        const Color(0xFF0C0C0E).withValues(alpha: 0.14),
                      ],
                      stops: const [0.0, 0.56, 1.0],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: isLive
                                  ? AppColors.success
                                  : AppColors.textMuted,
                              shape: BoxShape.circle,
                              boxShadow: isLive
                                  ? [
                                      BoxShadow(
                                        color: AppColors.success.withValues(
                                          alpha: 0.6,
                                        ),
                                        blurRadius: 8,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 7),
                          Text(
                            telemetryState.reading.firmwareVersion != null
                                ? 'FW v${telemetryState.reading.firmwareVersion} · 360 Wp'
                                : 'ESP32 V6.2 · 360 Wp',
                            style: GoogleFonts.jetBrainsMono(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                              color: AppColors.primary,
                            ),
                          ),
                        ],
                      ),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Home Gateway',
                            style: GoogleFonts.inter(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            telemetryState.isUsingBle
                                ? 'Bluetooth LE live stream'
                                : telemetryState.cloudLive
                                ? 'Cloud telemetry live'
                                : telemetryState.hasAnyReading
                                ? 'Standby · cached snapshot'
                                : 'Connecting to gateway',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              color: Colors.white.withValues(alpha: 0.72),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),

        _group([
          _NavTile(
            icon: Icons.person_outline_rounded,
            title: 'Account',
            subtitle: user?.email ?? 'Signed in',
            onTap: () => _push(context, const AccountScreen()),
          ),
          _NavTile(
            icon: Icons.notifications_outlined,
            title: 'Notifications',
            subtitle: 'Battery and offline alerts',
            onTap: () => _push(context, const NotificationsScreen()),
          ),
        ]),
        const SizedBox(height: 16),
        _group([
          _NavTile(
            icon: Icons.health_and_safety_outlined,
            title: 'System Health & Alerts',
            subtitle: alertsState.activeAlerts.isEmpty
                ? 'Score ${telemetryState.systemHealth.overallScore}/100 · All clear'
                : '${alertsState.activeAlerts.length} active alert(s) · Health ${telemetryState.systemHealth.overallScore}/100',
            onTap: () => _push(context, const SystemHealthScreen()),
          ),
          _NavTile(
            icon: Icons.wb_sunny_outlined,
            title: 'Solar Array Performance',
            subtitle: '360Wp MPPT harvest, irradiance & orientation model',
            onTap: () => _push(context, const SolarPerformanceScreen()),
          ),
          _NavTile(
            icon: Icons.receipt_long_outlined,
            title: 'KSEB Bill & ToD Tariff',
            subtitle:
                'Manual NL/OP/PK meter, dynamic slabs & load shift savings',
            onTap: () => _push(context, const ElectricityBillScreen()),
          ),
          _NavTile(
            icon: Icons.tune_rounded,
            title: 'Device Tools',
            subtitle: 'KSEB cutoff, MQTT TLS, refresh rate & calibration',
            onTap: () => _push(context, const DeviceToolsScreen()),
          ),
          _NavTile(
            icon: Icons.palette_outlined,
            title: 'Appearance',
            subtitle: _themeModeLabel(themeMode),
            onTap: () => _showThemeSelector(context, ref, themeMode),
          ),
          _NavTile(
            icon: Icons.info_outline_rounded,
            title: 'About',
            subtitle: 'App & platform information',
            onTap: () => _push(context, const AboutScreen()),
          ),
        ]),
        const SizedBox(height: 20),

        SizedBox(
          width: double.infinity,
          child: ElevatedButton.icon(
            onPressed: () async {
              HapticFeedback.mediumImpact();
              await AuthService.signOut();
              if (context.mounted) {
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(builder: (_) => const LoginScreen()),
                  (route) => false,
                );
              }
            },
            icon: const Icon(Icons.logout_rounded, size: 18),
            label: const Text(
              'Sign Out',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error.withValues(alpha: 0.1),
              foregroundColor: AppColors.error,
              elevation: 0,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
              padding: const EdgeInsets.symmetric(vertical: 16),
            ),
          ),
        ),
      ],
    );
  }

  String _themeModeLabel(ThemeMode mode) {
    switch (mode) {
      case ThemeMode.system:
        return 'System Default';
      case ThemeMode.light:
        return 'Light Mode';
      case ThemeMode.dark:
        return 'Dark Mode';
    }
  }

  void _showThemeSelector(
    BuildContext context,
    WidgetRef ref,
    ThemeMode currentMode,
  ) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Select Theme',
          style: TextStyle(
            fontWeight: FontWeight.w800,
            color: AppColors.textPrimary,
          ),
        ),
        content: RadioGroup<ThemeMode>(
          groupValue: currentMode,
          onChanged: (val) {
            if (val != null) {
              ref.read(themeProvider.notifier).setMode(val);
              Navigator.of(context).pop();
            }
          },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: ThemeMode.values.map((mode) {
              return RadioListTile<ThemeMode>(
                value: mode,
                activeColor: AppColors.primary,
                title: Text(
                  _themeModeLabel(mode),
                  style: TextStyle(color: AppColors.textPrimary),
                ),
              );
            }).toList(),
          ),
        ),
      ),
    );
  }

  void _push(BuildContext context, Widget screen) {
    HapticFeedback.selectionClick();
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => screen));
  }

  Widget _group(List<Widget> tiles) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardBackground.withValues(
          alpha: AppColors.isDark ? 0.65 : 1.0,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border),
        boxShadow: AppColors.cardShadow,
      ),
      child: Column(
        children: [
          for (int i = 0; i < tiles.length; i++) ...[
            tiles[i],
            if (i != tiles.length - 1)
              Divider(color: AppColors.borderLight, height: 1, indent: 56),
          ],
        ],
      ),
    );
  }
}

class _NavTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _NavTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: Row(
          children: [
            Container(
              width: 30,
              alignment: Alignment.center,
              child: Icon(icon, color: AppColors.primary, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: AppColors.textMuted,
              size: 22,
            ),
          ],
        ),
      ),
    );
  }
}
