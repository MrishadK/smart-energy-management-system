import 'package:flutter/material.dart';
import '../themes/app_theme.dart';

/// Premium flat card with subtle gradient and refined border
class FlatCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets? padding;
  final double borderRadius;
  final bool highlighted;

  const FlatCard({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = 20,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding ?? const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: AppColors.cardGradient,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: highlighted
              ? AppColors.primary.withValues(
                  alpha: AppColors.isDark ? 0.5 : 0.4,
                )
              : AppColors.border,
          width: highlighted ? 1.5 : 1.0,
        ),
        boxShadow: highlighted
            ? [
                BoxShadow(
                  color: AppColors.primary.withValues(
                    alpha: AppColors.isDark ? 0.10 : 0.06,
                  ),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ]
            : AppColors.cardShadow,
      ),
      child: child,
    );
  }
}

/// Card with a colored glow accent for hero/highlighted metrics
class GlowCard extends StatelessWidget {
  final Widget child;
  final EdgeInsets? padding;
  final double borderRadius;
  final Color? glowColor;

  const GlowCard({
    super.key,
    required this.child,
    this.padding,
    this.borderRadius = 22,
    this.glowColor,
  });

  @override
  Widget build(BuildContext context) {
    final Color activeGlowColor = glowColor ?? AppColors.primary;
    return Container(
      padding: padding ?? const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: AppColors.heroGradient,
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(
          color: activeGlowColor.withValues(
            alpha: AppColors.isDark ? 0.35 : 0.2,
          ),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: activeGlowColor.withValues(
              alpha: AppColors.isDark ? 0.15 : 0.08,
            ),
            blurRadius: 30,
            offset: const Offset(0, 10),
          ),
          ...AppColors.cardShadow,
        ],
      ),
      child: child,
    );
  }
}

/// Custom toggle switch with gradient track
class CustomToggleSwitch extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;

  const CustomToggleSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => onChanged(!value),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeInOut,
        width: 56,
        height: 30,
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          gradient: value
              ? LinearGradient(
                  colors: [AppColors.primary, AppColors.accent],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                )
              : null,
          color: value ? null : AppColors.secondarySurface,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: value ? Colors.transparent : AppColors.border,
            width: 1,
          ),
          boxShadow: value
              ? [
                  BoxShadow(
                    color: AppColors.primary.withValues(alpha: 0.25),
                    blurRadius: 10,
                    offset: const Offset(0, 3),
                  ),
                ]
              : [],
        ),
        child: AnimatedAlign(
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeInOut,
          alignment: value ? Alignment.centerRight : Alignment.centerLeft,
          child: Container(
            width: 24,
            height: 24,
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 4,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: value
                ? Icon(Icons.bolt, size: 14, color: AppColors.primary)
                : null,
          ),
        ),
      ),
    );
  }
}

/// A widget that smoothly animates number changes
class AnimatedNumberText extends StatefulWidget {
  final double value;
  final TextStyle? style;
  final String suffix;
  final int fractionDigits;

  const AnimatedNumberText(
    this.value, {
    super.key,
    this.style,
    this.suffix = '',
    this.fractionDigits = 1,
  });

  @override
  State<AnimatedNumberText> createState() => _AnimatedNumberTextState();
}

class _AnimatedNumberTextState extends State<AnimatedNumberText> {
  double _previousValue = 0;

  @override
  void initState() {
    super.initState();
    _previousValue = widget.value;
  }

  @override
  void didUpdateWidget(covariant AnimatedNumberText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value) {
      _previousValue = oldWidget.value;
    }
  }

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      duration: const Duration(milliseconds: 500),
      curve: Curves.easeOutCubic,
      tween: Tween<double>(begin: _previousValue, end: widget.value),
      builder: (context, val, child) {
        return Text(
          '${val.toStringAsFixed(widget.fractionDigits)}${widget.suffix}',
          style: widget.style,
        );
      },
    );
  }
}

/// Status indicator dot with optional pulsing animation
class StatusDot extends StatefulWidget {
  final Color color;
  final double size;
  final bool pulsing;

  const StatusDot({
    super.key,
    required this.color,
    this.size = 8,
    this.pulsing = false,
  });

  @override
  State<StatusDot> createState() => _StatusDotState();
}

class _StatusDotState extends State<StatusDot>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    );
    if (widget.pulsing) {
      _controller.repeat(reverse: true);
    }
  }

  @override
  void didUpdateWidget(covariant StatusDot oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pulsing && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!widget.pulsing && _controller.isAnimating) {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final opacity = widget.pulsing ? 0.4 + (_controller.value * 0.6) : 1.0;
        return Container(
          width: widget.size,
          height: widget.size,
          decoration: BoxDecoration(
            color: widget.color.withValues(alpha: opacity),
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: widget.color.withValues(alpha: 0.35 * opacity),
                blurRadius: widget.size * 1.5,
                spreadRadius: 1,
              ),
            ],
          ),
        );
      },
    );
  }
}
