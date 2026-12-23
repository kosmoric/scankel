import 'package:flutter/material.dart';

/// Displays the official ArgonScanner brand logo generated from
/// `assets/icon/argonscanner_logo.png` (bundled as `argonscanner_256.png`).
class ArgonLogo extends StatelessWidget {
  final double size;
  final double? borderRadius;

  const ArgonLogo({
    super.key,
    this.size = 36,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    final radius = borderRadius ?? (size * 0.22);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: const Color(0xFF0B0A0C),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: isDark ? const Color(0xFF2A2A2D) : const Color(0xFFE4E4E7),
          width: 0.9,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.asset(
        'assets/icon/argonscanner_256.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
      ),
    );
  }
}
