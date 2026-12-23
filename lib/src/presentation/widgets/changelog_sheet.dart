import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../themes/app_theme.dart';

const String kCurrentAppChangelogVersion = '1.2.0+10';
const String _kLastSeenChangelogKey = 'last_seen_changelog_version';

class ChangelogEntry {
  final IconData icon;
  final Color color;
  final String title;
  final String description;

  const ChangelogEntry({
    required this.icon,
    required this.color,
    required this.title,
    required this.description,
  });
}

List<ChangelogEntry> get kReleaseChangelogEntries => [
  ChangelogEntry(
    icon: Icons.bolt_rounded,
    color: AppColors.solar,
    title: 'Smooth One-Way Energy Flow',
    description:
        'Overview power streams now animate with sleek unidirectional comet pulses instead of symmetric dots, eliminating back-and-forth jitter.',
  ),
  ChangelogEntry(
    icon: Icons.power_settings_new_rounded,
    color: AppColors.warning,
    title: 'Honest Relay Reporting & Wiring Hint',
    description:
        'Control now clearly shows "Reported by ESP32" instead of falsely claiming physical relay confirmation, with a GPIO 4 / BC547 polarity check note.',
  ),
  ChangelogEntry(
    icon: Icons.wifi_tethering_rounded,
    color: AppColors.teal,
    title: 'Local Hotspot Web OTA & Specs (192.168.4.1)',
    description:
        'Added a dedicated Local Web OTA card in Firmware & Device Management to connect to Keravolt-Gateway, open http://192.168.4.1, and bypass router isolation.',
  ),
  ChangelogEntry(
    icon: Icons.storage_rounded,
    color: AppColors.primary,
    title: 'V6.3 Offline Queue & Auto DB Cleanup',
    description:
        'Parses V6.3 LittleFS offline flash buffer and SoftAP diagnostics, supports MTU-sized BLE packets, and pairs with nightly Supabase archiving (217 MB -> 16 MB).',
  ),
  ChangelogEntry(
    icon: Icons.home_rounded,
    color: AppColors.batteryCharge,
    title: 'Isometric Home Scene & 90/120 Hz UI',
    description:
        'Retains the photorealistic Kerala home scene, floating glass nav, Back-to-Overview, ₹6.75 default INR savings, and ongoing silent live notification.',
  ),
];

/// Shows a one-time "What's New" modal bottom sheet the first time a user
/// opens the updated version of Keravolt.
class ChangelogSheet extends StatelessWidget {
  const ChangelogSheet({super.key});

  static Future<void> showIfUpdated(BuildContext context) async {
    // Skip automatic modal display during headless widget tests.
    if (WidgetsBinding.instance.runtimeType.toString() !=
        'WidgetsFlutterBinding') {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastSeen = prefs.getString(_kLastSeenChangelogKey);
      if (lastSeen == kCurrentAppChangelogVersion) return;
      if (!context.mounted) return;
      await show(context);
      await prefs.setString(
        _kLastSeenChangelogKey,
        kCurrentAppChangelogVersion,
      );
    } catch (_) {}
  }

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const ChangelogSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      minChildSize: 0.45,
      maxChildSize: 0.90,
      builder: (ctx, scrollCtrl) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.auto_awesome_rounded,
                      color: AppColors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'What\'s New in Keravolt',
                          style: GoogleFonts.inter(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: AppColors.textPrimary,
                          ),
                        ),
                        Text(
                          'Update v1.2.0 · Build 10',
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Expanded(
                child: ListView.separated(
                  controller: scrollCtrl,
                  itemCount: kReleaseChangelogEntries.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (_, idx) {
                    final item = kReleaseChangelogEntries[idx];
                    return Container(
                      padding: const EdgeInsets.all(13),
                      decoration: BoxDecoration(
                        color: AppColors.cardBackground,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.border),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: item.color.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(item.icon, color: item.color, size: 18),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  item.title,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppColors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  item.description,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: AppColors.textSecondary,
                                    height: 1.35,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(),
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const Text('Got It'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
