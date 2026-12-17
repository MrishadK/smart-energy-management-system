import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../themes/app_theme.dart';
import '../../widgets/glass_card.dart';
import '../../widgets/settings_scaffold.dart';

class AboutScreen extends StatelessWidget {
  const AboutScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return SettingsScaffold(
      title: 'About',
      subtitle: 'App & platform information',
      children: [
        Container(
          padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 20),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppColors.border),
            boxShadow: AppColors.cardShadow,
          ),
          child: Column(
            children: [
              RichText(
                text: TextSpan(
                  style: GoogleFonts.inter(
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.0,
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
              const SizedBox(height: 6),
              Text(
                'Solar Energy Monitor',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: AppColors.textMuted,
                  letterSpacing: 1.0,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        FlatCard(
          child: Column(
            children: [
              _row('App Version', 'v1.6.0'),
              _divider(),
              _row('Platform', 'Keravolt IoT'),
              _divider(),
              _row('Backend', 'Supabase Realtime + MQTT'),
              _divider(),
              _row('Device Target', 'ESP32 MPPT Gateway'),
              _divider(),
              _row('Provisioning', 'Bluetooth LE + Wi-Fi'),
            ],
          ),
        ),
      ],
    );
  }

  Widget _divider() => Divider(color: AppColors.border, height: 20);

  Widget _row(String label, String value) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
        ),
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w500,
            color: AppColors.textPrimary,
            fontSize: 13,
          ),
        ),
      ],
    );
  }
}
