import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_tokens.dart';

/// Theme mode provider (supporting light, dark, and system default).
class ThemeNotifier extends Notifier<ThemeMode> {
  static const _key = 'theme_mode';

  @override
  ThemeMode build() {
    _loadTheme();
    return ThemeMode.dark;
  }

  Future<void> _loadTheme() async {
    final prefs = await SharedPreferences.getInstance();
    final index = prefs.getInt(_key);
    if (index != null && index >= 0 && index < ThemeMode.values.length) {
      state = ThemeMode.values[index];
    }
  }

  Future<void> setMode(ThemeMode mode) async {
    state = mode;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_key, mode.index);
  }
}

final themeProvider = NotifierProvider<ThemeNotifier, ThemeMode>(() {
  return ThemeNotifier();
});

/// App color palette — precision obsidian dark gray hardware aesthetic with Keravolt emerald accents.
class AppColors {
  AppColors._();

  static bool isDark = true;

  // ── Surfaces (pure neutral obsidian / graphite gray — zero blue or purple) ──
  static Color get background =>
      isDark ? const Color(0xFF0C0C0E) : const Color(0xFFF4F4F6);
  static Color get surface =>
      isDark ? const Color(0xFF131316) : const Color(0xFFFFFFFF);
  static Color get cardBackground =>
      isDark ? const Color(0xFF18181D) : const Color(0xFFFFFFFF);
  static Color get secondarySurface =>
      isDark ? const Color(0xFF212127) : const Color(0xFFECECEF);
  static Color get elevatedSurface =>
      isDark ? const Color(0xFF2A2A32) : const Color(0xFFFFFFFF);
  static Color get scrim =>
      isDark ? const Color(0xCC000000) : const Color(0x6618181B);

  // ── Brand: Keravolt solar emerald ──
  static Color get keravoltGreen =>
      isDark ? const Color(0xFF10B981) : const Color(0xFF12B76A);
  static Color get keravoltGreenDim =>
      isDark ? const Color(0xFF059669) : const Color(0xFF0B9857);
  static Color get keravoltGreenDeep =>
      isDark ? const Color(0xFF047857) : const Color(0xFF087443);
  static Color get keravoltGreenSoft =>
      isDark ? const Color(0xFF112A22) : const Color(0xFFE7F8EF);

  static Color get primary =>
      isDark ? const Color(0xFF10B981) : keravoltGreenDim;
  static Color get primaryDim =>
      isDark ? const Color(0xFF059669) : keravoltGreenDeep;
  static Color get accent => isDark ? const Color(0xFF34D399) : keravoltGreen;
  static Color get primaryGlow => primary.withValues(alpha: 0.16);
  static Color get primarySoft =>
      isDark ? const Color(0xFF112A22) : keravoltGreenSoft;

  // ── Semantic status ──
  static Color get success =>
      isDark ? const Color(0xFF10B981) : const Color(0xFF12B76A);
  static Color get successSoft =>
      isDark ? const Color(0xFF112A22) : const Color(0xFFE7F8EF);
  static Color get warning =>
      isDark ? const Color(0xFFF59E0B) : const Color(0xFFD97706);
  static Color get warningSoft =>
      isDark ? const Color(0xFF2B2110) : const Color(0xFFFEF3E2);
  static Color get error =>
      isDark ? const Color(0xFFEF4444) : const Color(0xFFDC2626);
  static Color get errorSoft =>
      isDark ? const Color(0xFF2D1618) : const Color(0xFFFDECEC);
  static Color get info =>
      isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488);
  static Color get infoSoft =>
      isDark ? const Color(0xFF122826) : const Color(0xFFE6FAF7);

  // ── Battery state colors ──
  static Color get batteryCharge =>
      isDark ? const Color(0xFF10B981) : const Color(0xFF16A34A);
  static Color get batteryDischarge =>
      isDark ? const Color(0xFFF59E0B) : const Color(0xFFD97706);
  static Color get batteryStandby =>
      isDark ? const Color(0xFFA1A1AA) : const Color(0xFF71717A);
  static Color get batteryCritical =>
      isDark ? const Color(0xFFEF4444) : const Color(0xFFDC2626);

  // ── Energy accents (amber, copper, silver, teal — zero blue/purple) ──
  static Color get solar =>
      isDark ? const Color(0xFFF59E0B) : const Color(0xFFD97706);
  static Color get solarSoft =>
      isDark ? const Color(0xFF2B2110) : const Color(0xFFFEF4E1);
  static Color get grid =>
      isDark ? const Color(0xFFF97316) : const Color(0xFFEA580C);
  static Color get gridSoft =>
      isDark ? const Color(0xFF2E1B12) : const Color(0xFFFFEDE5);
  static Color get platinum =>
      isDark ? const Color(0xFFD4D4D8) : const Color(0xFF52525B);
  static Color get teal =>
      isDark ? const Color(0xFF2DD4BF) : const Color(0xFF0D9488);

  // ── Text (Neutral Zinc Gray) ──
  static Color get textPrimary =>
      isDark ? const Color(0xFFF4F4F6) : const Color(0xFF18181B);
  static Color get textSecondary =>
      isDark ? const Color(0xFFA1A1AA) : const Color(0xFF52525B);
  static Color get textMuted =>
      isDark ? const Color(0xFF71717A) : const Color(0xFF71717A);
  static Color get textOnPrimary =>
      isDark ? const Color(0xFF09090B) : const Color(0xFFFFFFFF);

  // ── Borders & shadows ──
  static Color get border =>
      isDark ? const Color(0xFF2C2C33) : const Color(0xFFE4E4E7);
  static Color get borderLight =>
      isDark ? const Color(0xFF222228) : const Color(0xFFF0F0F3);
  static Color get shadow =>
      isDark ? const Color(0x4D000000) : const Color(0x0D000000);
  static Color get strongShadow =>
      isDark ? const Color(0x88000000) : const Color(0x18000000);

  /// Soft card shadow used everywhere for consistent elevation.
  static List<BoxShadow> get cardShadow => [
    BoxShadow(color: shadow, blurRadius: 20, offset: const Offset(0, 6)),
  ];

  static List<BoxShadow> get elevatedShadow => [
    BoxShadow(color: strongShadow, blurRadius: 32, offset: const Offset(0, 12)),
  ];

  static LinearGradient get primaryGradient => LinearGradient(
    colors: [primary, accent],
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
  );
  static LinearGradient get cardGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: isDark
        ? [const Color(0xFF1A1A20), const Color(0xFF141418)]
        : [const Color(0xFFFFFFFF), const Color(0xFFFAFAFC)],
  );
  static LinearGradient get surfaceGradient =>
      LinearGradient(colors: [surface, surface]);

  /// Premium brushed dark graphite gradient for hero cards
  static LinearGradient get heroGradient => LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: isDark
        ? [const Color(0xFF1F1F26), const Color(0xFF141418)]
        : [const Color(0xFFFFFFFF), const Color(0xFFF4F4F7)],
  );
}

/// App theme configuration.
class AppTheme {
  static ThemeData get dark => _build(true);
  static ThemeData get light => _build(false);

  static ThemeData _build(bool dark) {
    final bgColor = dark ? const Color(0xFF0C0C0E) : const Color(0xFFF4F4F6);
    final surfaceColor = dark
        ? const Color(0xFF131316)
        : const Color(0xFFFFFFFF);
    final cardColor = dark ? const Color(0xFF18181D) : const Color(0xFFFFFFFF);
    final textPrimaryColor = dark
        ? const Color(0xFFF4F4F6)
        : const Color(0xFF18181B);
    final textSecondaryColor = dark
        ? const Color(0xFFA1A1AA)
        : const Color(0xFF52525B);
    final textMutedColor = const Color(0xFF71717A);
    final primaryColor = dark
        ? const Color(0xFF10B981)
        : const Color(0xFF0B9857);
    final primaryDimColor = dark
        ? const Color(0xFF059669)
        : const Color(0xFF087443);
    final primarySoftColor = dark
        ? const Color(0xFF112A22)
        : const Color(0xFFE7F8EF);
    final secondarySurfaceColor = dark
        ? const Color(0xFF212127)
        : const Color(0xFFECECEF);
    final borderLightColor = dark
        ? const Color(0xFF222228)
        : const Color(0xFFF0F0F3);
    final borderColor = dark
        ? const Color(0xFF2C2C33)
        : const Color(0xFFE4E4E7);
    final errorColor = dark ? const Color(0xFFEF4444) : const Color(0xFFDC2626);

    final baseText = GoogleFonts.interTextTheme().apply(
      bodyColor: textPrimaryColor,
      displayColor: textPrimaryColor,
    );

    return ThemeData(
      useMaterial3: true,
      brightness: dark ? Brightness.dark : Brightness.light,
      scaffoldBackgroundColor: bgColor,
      splashColor: primaryColor.withValues(alpha: 0.08),
      highlightColor: primaryColor.withValues(alpha: 0.04),
      colorScheme: ColorScheme(
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: primaryColor,
        onPrimary: dark ? const Color(0xFF09090B) : const Color(0xFFFFFFFF),
        primaryContainer: primarySoftColor,
        onPrimaryContainer: dark
            ? const Color(0xFF34D399)
            : const Color(0xFF087443),
        secondary: dark ? const Color(0xFF34D399) : const Color(0xFF12B76A),
        onSecondary: dark ? const Color(0xFF09090B) : const Color(0xFFFFFFFF),
        surface: surfaceColor,
        onSurface: textPrimaryColor,
        surfaceContainerHighest: secondarySurfaceColor,
        error: errorColor,
        onError: Colors.white,
        outline: borderColor,
      ),
      cardTheme: CardThemeData(
        color: cardColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.rLg,
          side: BorderSide(color: borderColor),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: AppRadius.rLg,
          side: BorderSide(color: borderColor),
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: surfaceColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        height: 68,
        indicatorColor: primaryColor.withValues(alpha: 0.16),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return IconThemeData(color: primaryColor, size: 22);
          }
          return IconThemeData(color: textMutedColor, size: 22);
        }),
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: textPrimaryColor,
            );
          }
          return GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w500,
            color: textMutedColor,
          );
        }),
      ),
      sliderTheme: SliderThemeData(
        activeTrackColor: primaryColor,
        inactiveTrackColor: secondarySurfaceColor,
        thumbColor: primaryColor,
        overlayColor: primaryColor.withValues(alpha: 0.14),
        trackHeight: 5,
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: bgColor,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        centerTitle: false,
        systemOverlayStyle: dark
            ? SystemUiOverlayStyle.light
            : SystemUiOverlayStyle.dark,
        titleTextStyle: GoogleFonts.inter(
          color: textPrimaryColor,
          fontSize: 20,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.5,
        ),
        iconTheme: IconThemeData(color: textPrimaryColor),
      ),
      textTheme: TextTheme(
        displayLarge: baseText.displayLarge!.copyWith(
          fontSize: 34,
          fontWeight: FontWeight.w800,
          letterSpacing: -1.0,
        ),
        displayMedium: baseText.displayMedium!.copyWith(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.6,
        ),
        displaySmall: baseText.displaySmall!.copyWith(
          fontSize: 24,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
        ),
        headlineMedium: baseText.headlineMedium!.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.4,
        ),
        headlineSmall: baseText.headlineSmall!.copyWith(
          fontSize: 18,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.3,
        ),
        titleLarge: baseText.titleLarge!.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w600,
        ),
        titleMedium: baseText.titleMedium!.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        bodyLarge: baseText.bodyLarge!.copyWith(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: textSecondaryColor,
        ),
        bodyMedium: baseText.bodyMedium!.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w500,
          color: textSecondaryColor,
        ),
        bodySmall: baseText.bodySmall!.copyWith(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: textMutedColor,
        ),
        labelLarge: baseText.labelLarge!.copyWith(
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
        labelSmall: baseText.labelSmall!.copyWith(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.8,
          color: textMutedColor,
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: dark
              ? const Color(0xFF09090B)
              : const Color(0xFFFFFFFF),
          disabledBackgroundColor: secondarySurfaceColor,
          disabledForegroundColor: textMutedColor,
          elevation: 0,
          minimumSize: const Size(64, AppSizes.buttonHeight),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md,
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
          shape: const RoundedRectangleBorder(borderRadius: AppRadius.rMd),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: primaryColor,
          foregroundColor: dark
              ? const Color(0xFF09090B)
              : const Color(0xFFFFFFFF),
          disabledBackgroundColor: secondarySurfaceColor,
          disabledForegroundColor: textMutedColor,
          elevation: 0,
          minimumSize: const Size(64, AppSizes.buttonHeight),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md,
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
          ),
          shape: const RoundedRectangleBorder(borderRadius: AppRadius.rMd),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: primaryDimColor,
          minimumSize: const Size(64, AppSizes.buttonHeight),
          side: BorderSide(color: borderColor, width: 1.5),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpacing.xl,
            vertical: AppSpacing.md,
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
          shape: const RoundedRectangleBorder(borderRadius: AppRadius.rMd),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: primaryDimColor,
          textStyle: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: secondarySurfaceColor,
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppSpacing.md,
          vertical: AppSpacing.md,
        ),
        hintStyle: GoogleFonts.inter(
          color: textMutedColor,
          fontSize: 15,
          fontWeight: FontWeight.w500,
        ),
        border: const OutlineInputBorder(
          borderRadius: AppRadius.rMd,
          borderSide: BorderSide.none,
        ),
        enabledBorder: const OutlineInputBorder(
          borderRadius: AppRadius.rMd,
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppRadius.rMd,
          borderSide: BorderSide(color: primaryColor, width: 1.8),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: AppRadius.rMd,
          borderSide: BorderSide(color: errorColor, width: 1.4),
        ),
        focusedErrorBorder: OutlineInputBorder(
          borderRadius: AppRadius.rMd,
          borderSide: BorderSide(color: errorColor, width: 1.8),
        ),
        errorStyle: GoogleFonts.inter(
          color: errorColor,
          fontSize: 12,
          fontWeight: FontWeight.w500,
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: dark
            ? const Color(0xFF27272E)
            : const Color(0xFF18181B),
        contentTextStyle: GoogleFonts.inter(
          color: Colors.white,
          fontSize: 14,
          fontWeight: FontWeight.w500,
        ),
        shape: const RoundedRectangleBorder(borderRadius: AppRadius.rMd),
      ),
      dividerTheme: DividerThemeData(
        color: borderLightColor,
        thickness: 1,
        space: 1,
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? Colors.white
              : textMutedColor,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? primaryColor
              : secondarySurfaceColor,
        ),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
    );
  }
}

/// Responsive text scaling helper.
extension ResponsiveText on BuildContext {
  double get responsiveTextScale =>
      (MediaQuery.of(this).size.width / 375).clamp(0.85, 1.15);
}
