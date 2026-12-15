import 'package:flutter/material.dart';

/// ─────────────────────────────────────────────────────────────
/// Design tokens — the single source of truth for spacing, radii,
/// motion, and elevation. No magic numbers in the UI layer.
/// ─────────────────────────────────────────────────────────────

/// 4-point spacing scale.
class AppSpacing {
  AppSpacing._();
  static const double xxs = 4;
  static const double xs = 8;
  static const double sm = 12;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 24;
  static const double xxl = 32;
  static const double xxxl = 48;

  /// Standard horizontal page padding.
  static const EdgeInsets page = EdgeInsets.symmetric(horizontal: md);

  /// Gap widgets for readable column/row layouts.
  static const SizedBox gapXxs = SizedBox(height: xxs, width: xxs);
  static const SizedBox gapXs = SizedBox(height: xs, width: xs);
  static const SizedBox gapSm = SizedBox(height: sm, width: sm);
  static const SizedBox gapMd = SizedBox(height: md, width: md);
  static const SizedBox gapLg = SizedBox(height: lg, width: lg);
  static const SizedBox gapXl = SizedBox(height: xl, width: xl);
  static const SizedBox gapXxl = SizedBox(height: xxl, width: xxl);
}

/// Corner radius scale.
class AppRadius {
  AppRadius._();
  static const double sm = 10;
  static const double md = 16;
  static const double lg = 20;
  static const double xl = 28;
  static const double pill = 999;

  static const BorderRadius rSm = BorderRadius.all(Radius.circular(sm));
  static const BorderRadius rMd = BorderRadius.all(Radius.circular(md));
  static const BorderRadius rLg = BorderRadius.all(Radius.circular(lg));
  static const BorderRadius rXl = BorderRadius.all(Radius.circular(xl));
}

/// Motion durations & curves for consistent, calm animation.
class AppMotion {
  AppMotion._();
  static const Duration fast = Duration(milliseconds: 180);
  static const Duration medium = Duration(milliseconds: 320);
  static const Duration slow = Duration(milliseconds: 600);
  static const Duration gauge = Duration(milliseconds: 850);
  static const Duration data = Duration(milliseconds: 500);

  static const Curve standard = Curves.easeOutCubic;
  static const Curve emphasized = Curves.easeOutQuart;
  static const Curve gentle = Curves.easeInOut;
  static const Curve bounce = Curves.easeOutBack;
}

/// Minimum accessible touch target (Material / HIG guidance).
class AppSizes {
  AppSizes._();
  static const double minTouchTarget = 48;
  static const double buttonHeight = 54;
  static const double iconButton = 44;
  static const double cardMinHeight = 80;
}
