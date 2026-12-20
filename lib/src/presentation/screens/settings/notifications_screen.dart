import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../../data/services/notification_service.dart';
import '../../themes/app_theme.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/settings_scaffold.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(alertSettingsProvider);
    final notifier = ref.read(alertSettingsProvider.notifier);

    return SettingsScaffold(
      title: 'Notifications',
      subtitle: 'Choose which alerts you receive',
      children: [
        FlatCard(
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              _AlertTile(
                icon: Icons.sensors_rounded,
                color: AppColors.primary,
                title: 'Live telemetry status',
                subtitle:
                    'Background service updates AC load & solar every 5 s even after closing the app',
                value: settings.liveNotification,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  notifier.setLiveNotification(v);
                },
              ),
              _divider(),
              _AlertTile(
                icon: Icons.battery_alert_rounded,
                color: AppColors.error,
                title: 'Battery alerts',
                subtitle: 'When the battery gets low or critically low',
                value: settings.battery,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  notifier.setBattery(v);
                },
              ),
              _divider(),
              _AlertTile(
                icon: Icons.wifi_off_rounded,
                color: AppColors.warning,
                title: 'Device offline',
                subtitle:
                    'Off by default · Alert when gateway stops sending live data',
                value: settings.offline,
                onChanged: (v) {
                  HapticFeedback.selectionClick();
                  notifier.setOffline(v);
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: AppColors.secondarySurface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: AppColors.border),
          ),
          child: Row(
            children: [
              Icon(
                Icons.info_outline_rounded,
                color: AppColors.textMuted,
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Live telemetry uses a lightweight Android foreground service so it keeps updating even when closed from Recent Apps. '
                  'On aggressive battery-saver phones (Xiaomi/OnePlus/Vivo/Realme), set Battery to Unrestricted if it stops overnight.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textSecondary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _divider() =>
      Divider(color: AppColors.borderLight, height: 1, indent: 56);
}

class _AlertTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  const _AlertTile({
    required this.icon,
    required this.color,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppColors.textMuted,
                    height: 1.3,
                  ),
                ),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
