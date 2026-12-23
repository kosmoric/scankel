import 'dart:math' as math;
import 'package:flutter/material.dart';

/// All solid filled duotone vector icons across Scankel's Home Quick Tools
/// and categorized Tools hub. Built with pure Flutter `CustomPainter` paths
/// (zero external SVG bloat, crisp at every DPI).
enum ToolIconKind {
  smartScan,
  pdfTools,
  importImages,
  importFiles,
  idCard,
  extractText,
  signature,
  allTools,
  idPhotoMaker,
  bookMode,
  slidesMode,
  whiteboardMode,
  timestampTool,
  batchScan,
  manualCamera,
  toWord,
  toExcel,
  toPpt,
  pdfToImages,
  pdfToLongImage,
  addWatermark,
  smartErase,
  eraseMarks,
  restorePhoto,
  mergeFiles,
  extractPdfPages,
  reorderPages,
  lockPdf,
  compressPdf,
  countCam,
  printTool,
  scanCode,
}

/// Borderless soft-matte circular badge matching the reference scanner aesthetic.
class ToolIconCircle extends StatelessWidget {
  final ToolIconKind kind;
  final double circleSize;
  final double iconSize;

  const ToolIconCircle({
    super.key,
    required this.kind,
    this.circleSize = 54,
    this.iconSize = 27,
  });

  static Color accentOf(ToolIconKind kind, {bool isDark = true}) => switch (kind) {
        ToolIconKind.smartScan => isDark ? const Color(0xFFE4E4E7) : const Color(0xFF18181B),
        ToolIconKind.batchScan => isDark ? const Color(0xFFE4E4E7) : const Color(0xFF18181B),
        ToolIconKind.manualCamera => isDark ? const Color(0xFFD4D4D8) : const Color(0xFF27272A),
        ToolIconKind.scanCode => const Color(0xFF2FB9A8),
        ToolIconKind.pdfTools => const Color(0xFFEE5A44),
        ToolIconKind.toPpt => const Color(0xFFE06647),
        ToolIconKind.slidesMode => const Color(0xFFE06647),
        ToolIconKind.restorePhoto => const Color(0xFFDF7A62),
        ToolIconKind.importImages => const Color(0xFF4A8AF4),
        ToolIconKind.importFiles => const Color(0xFF4D89F2),
        ToolIconKind.idPhotoMaker => const Color(0xFF547EF5),
        ToolIconKind.timestampTool => const Color(0xFF4A8AF4),
        ToolIconKind.toWord => const Color(0xFF4A78F0),
        ToolIconKind.eraseMarks => const Color(0xFF5284F2),
        ToolIconKind.addWatermark => const Color(0xFF5C82EB),
        ToolIconKind.extractPdfPages => const Color(0xFF547EF5),
        ToolIconKind.reorderPages => const Color(0xFF4D89F2),
        ToolIconKind.compressPdf => const Color(0xFF6B6CE5),
        ToolIconKind.toExcel => const Color(0xFF2EB26A),
        ToolIconKind.lockPdf => const Color(0xFF34A853),
        ToolIconKind.signature => isDark ? const Color(0xFFE4E4E7) : const Color(0xFF18181B),
        ToolIconKind.allTools => isDark ? const Color(0xFFE4E4E7) : const Color(0xFF18181B),
        ToolIconKind.idCard => const Color(0xFF2FB9A8),
        ToolIconKind.extractText => const Color(0xFF2FB9A8),
        ToolIconKind.bookMode => const Color(0xFF34A8A8),
        ToolIconKind.whiteboardMode => const Color(0xFF38A3C7),
        ToolIconKind.pdfToImages => const Color(0xFF2FB9A8),
        ToolIconKind.pdfToLongImage => const Color(0xFF38A3C7),
        ToolIconKind.smartErase => const Color(0xFF2FB9A8),
        ToolIconKind.mergeFiles => const Color(0xFF38A3C7),
        ToolIconKind.countCam => const Color(0xFF38A3C7),
        ToolIconKind.printTool => const Color(0xFF2FB9A8),
      };

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final accent = accentOf(kind, isDark: isDark);
    return Container(
      width: circleSize,
      height: circleSize,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E1E22) : accent.withAlpha(24),
        shape: BoxShape.circle,
        border: Border.all(
          color: isDark ? const Color(0xFF2D2D33) : accent.withAlpha(42),
          width: 0.9,
        ),
      ),
      child: Center(
        child: ToolIcon(kind: kind, size: iconSize),
      ),
    );
  }
}

/// Renders a single crisp solid filled duotone vector icon.
class ToolIcon extends StatelessWidget {
  final ToolIconKind kind;
  final double size;
  final Color? colorOverride;

  const ToolIcon({
    super.key,
    required this.kind,
    this.size = 26,
    this.colorOverride,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _ToolIconPainter(
          kind: kind,
          primary: colorOverride ?? ToolIconCircle.accentOf(kind, isDark: isDark),
        ),
      ),
    );
  }
}

class _ToolIconPainter extends CustomPainter {
  final ToolIconKind kind;
  final Color primary;

  const _ToolIconPainter({required this.kind, required this.primary});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final white = Paint()
      ..color = Colors.white
      ..isAntiAlias = true;
    final whiteStroke = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;
    final fill = Paint()
      ..color = primary
      ..isAntiAlias = true;
    final stroke = Paint()
      ..color = primary
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..isAntiAlias = true;

    switch (kind) {
      case ToolIconKind.smartScan:
        stroke.strokeWidth = w * 0.105;
        final c = w * 0.24;
        final m = w * 0.10;
        // Bold 4 corner brackets
        final br = Path()
          ..moveTo(m, m + c)..lineTo(m, m + w * 0.06)..quadraticBezierTo(m, m, m + w * 0.06, m)..lineTo(m + c, m)
          ..moveTo(w - m - c, m)..lineTo(w - m - w * 0.06, m)..quadraticBezierTo(w - m, m, w - m, m + w * 0.06)..lineTo(w - m, m + c)
          ..moveTo(m, h - m - c)..lineTo(m, h - m - w * 0.06)..quadraticBezierTo(m, h - m, m + w * 0.06, h - m)..lineTo(m + c, h - m)
          ..moveTo(w - m - c, h - m)..lineTo(w - m - w * 0.06, h - m)..quadraticBezierTo(w - m, h - m, w - m, h - m - w * 0.06)..lineTo(w - m, h - m - c);
        canvas.drawPath(br, stroke);
        // 3 horizontal solid scan bars inside
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.25, h * 0.30, w * 0.50, h * 0.095), Radius.circular(h * 0.05)), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.17, h * 0.455, w * 0.66, h * 0.10), Radius.circular(h * 0.05)), Paint()..color = const Color(0xFFFFFFFF));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.25, h * 0.615, w * 0.50, h * 0.095), Radius.circular(h * 0.05)), fill);
        break;

      case ToolIconKind.pdfTools:
        // Folded-corner solid PDF sheet with crisp white loop ribbon
        final sheet = Path()
          ..moveTo(w * 0.22, h * 0.08)
          ..lineTo(w * 0.62, h * 0.08)
          ..lineTo(w * 0.84, h * 0.30)
          ..lineTo(w * 0.84, h * 0.84)
          ..quadraticBezierTo(w * 0.84, h * 0.92, w * 0.76, h * 0.92)
          ..lineTo(w * 0.22, h * 0.92)
          ..quadraticBezierTo(w * 0.14, h * 0.92, w * 0.14, h * 0.84)
          ..lineTo(w * 0.14, h * 0.16)
          ..quadraticBezierTo(w * 0.14, h * 0.08, w * 0.22, h * 0.08)
          ..close();
        canvas.drawPath(sheet, fill);
        // Subtle light folded ear
        final fold = Path()
          ..moveTo(w * 0.62, h * 0.08)
          ..lineTo(w * 0.62, h * 0.25)
          ..quadraticBezierTo(w * 0.62, h * 0.30, w * 0.67, h * 0.30)
          ..lineTo(w * 0.84, h * 0.30)
          ..close();
        canvas.drawPath(fold, Paint()..color = Colors.white.withAlpha(110));
        // Classic white triangle loop curve inside PDF badge
        whiteStroke.strokeWidth = w * 0.085;
        final tri = Path()
          ..moveTo(w * 0.50, h * 0.36)
          ..quadraticBezierTo(w * 0.44, h * 0.62, w * 0.31, h * 0.74)
          ..quadraticBezierTo(w * 0.50, h * 0.63, w * 0.69, h * 0.70)
          ..quadraticBezierTo(w * 0.54, h * 0.58, w * 0.50, h * 0.36);
        canvas.drawPath(tri, whiteStroke);
        break;

      case ToolIconKind.importImages:
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.14, w * 0.84, h * 0.72), Radius.circular(w * 0.14)),
          fill,
        );
        // Sun dot
        canvas.drawCircle(Offset(w * 0.33, h * 0.36), w * 0.08, white);
        // Crisp mountain silhouette
        final mt = Path()
          ..moveTo(w * 0.19, h * 0.74)
          ..lineTo(w * 0.40, h * 0.51)
          ..lineTo(w * 0.54, h * 0.64)
          ..lineTo(w * 0.67, h * 0.44)
          ..lineTo(w * 0.83, h * 0.74)
          ..close();
        canvas.drawPath(mt, white);
        break;

      case ToolIconKind.importFiles:
        // Solid rounded folder silhouette + white curved import arrow
        final folder = Path()
          ..moveTo(w * 0.10, h * 0.24)
          ..quadraticBezierTo(w * 0.10, h * 0.15, w * 0.20, h * 0.15)
          ..lineTo(w * 0.40, h * 0.15)
          ..lineTo(w * 0.50, h * 0.26)
          ..lineTo(w * 0.82, h * 0.26)
          ..quadraticBezierTo(w * 0.92, h * 0.26, w * 0.92, h * 0.36)
          ..lineTo(w * 0.92, h * 0.78)
          ..quadraticBezierTo(w * 0.92, h * 0.86, w * 0.82, h * 0.86)
          ..lineTo(w * 0.20, h * 0.86)
          ..quadraticBezierTo(w * 0.10, h * 0.86, w * 0.10, h * 0.78)
          ..close();
        canvas.drawPath(folder, fill);
        // White left-turn import arrow inside
        final arrow = Path()
          ..moveTo(w * 0.30, h * 0.56)
          ..lineTo(w * 0.46, h * 0.42)
          ..lineTo(w * 0.46, h * 0.50)
          ..lineTo(w * 0.64, h * 0.50)
          ..quadraticBezierTo(w * 0.71, h * 0.50, w * 0.71, h * 0.59)
          ..lineTo(w * 0.71, h * 0.68)
          ..lineTo(w * 0.61, h * 0.68)
          ..lineTo(w * 0.61, h * 0.61)
          ..lineTo(w * 0.46, h * 0.61)
          ..lineTo(w * 0.46, h * 0.69)
          ..close();
        canvas.drawPath(arrow, white);
        break;

      case ToolIconKind.idCard:
        // Horizontal solid ID card matching real card shape
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.06, h * 0.20, w * 0.88, h * 0.60), Radius.circular(w * 0.13)),
          fill,
        );
        // Photo square + simple white bars
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.18, h * 0.34, w * 0.25, h * 0.30), Radius.circular(w * 0.05)), white);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.52, h * 0.35, w * 0.30, h * 0.07), Radius.circular(w * 0.035)), white);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.52, h * 0.48, w * 0.24, h * 0.07), Radius.circular(w * 0.035)), white);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.52, h * 0.61, w * 0.30, h * 0.06), Radius.circular(w * 0.03)), Paint()..color = Colors.white.withAlpha(200));
        break;

      case ToolIconKind.extractText:
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.12, h * 0.12, w * 0.76, h * 0.76), Radius.circular(w * 0.16)),
          fill,
        );
        // Bold crisp white T cutout
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.27, h * 0.27, w * 0.46, h * 0.125), Radius.circular(w * 0.04)), white);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.43, h * 0.27, w * 0.14, h * 0.47), Radius.circular(w * 0.04)), white);
        break;

      case ToolIconKind.signature:
        // Crisp angled solid stylus/pen nib + white signature flourish
        canvas.save();
        canvas.translate(w * 0.56, h * 0.38);
        canvas.rotate(math.pi * 0.22);
        final nib = Path()
          ..moveTo(0, h * 0.28)
          ..lineTo(-w * 0.13, -h * 0.02)
          ..lineTo(-w * 0.10, -h * 0.30)
          ..quadraticBezierTo(0, -h * 0.38, w * 0.10, -h * 0.30)
          ..lineTo(w * 0.13, -h * 0.02)
          ..close();
        canvas.drawPath(nib, fill);
        canvas.drawLine(Offset(0, h * 0.02), Offset(0, h * 0.26), whiteStroke..strokeWidth = w * 0.045);
        canvas.drawCircle(Offset(0, h * 0.00), w * 0.042, white);
        canvas.restore();
        whiteStroke.strokeWidth = w * 0.08;
        final wave = Path()
          ..moveTo(w * 0.14, h * 0.80)
          ..quadraticBezierTo(w * 0.30, h * 0.66, w * 0.42, h * 0.78)
          ..quadraticBezierTo(w * 0.54, h * 0.88, w * 0.86, h * 0.76);
        canvas.drawPath(wave, whiteStroke);
        break;

      case ToolIconKind.allTools:
        // 3 solid rounded squares + 1 rotated 45° diamond in top-right (signature look!)
        final sq = w * 0.32;
        final r = Radius.circular(w * 0.075);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.13, h * 0.15, sq, sq), r), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.13, h * 0.54, sq, sq), r), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.53, h * 0.54, sq, sq), r), fill);
        canvas.save();
        canvas.translate(w * 0.69, h * 0.31);
        canvas.rotate(math.pi / 4);
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: sq * 0.90, height: sq * 0.90), Radius.circular(w * 0.065)),
          Paint()..color = const Color(0xFFA1A1AA),
        );
        canvas.restore();
        break;

      case ToolIconKind.idPhotoMaker:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.12, h * 0.10, w * 0.76, h * 0.80), Radius.circular(w * 0.15)), fill);
        canvas.drawCircle(Offset(w * 0.50, h * 0.38), w * 0.145, white);
        final shoulders = Path()
          ..moveTo(w * 0.24, h * 0.82)
          ..quadraticBezierTo(w * 0.24, h * 0.56, w * 0.50, h * 0.56)
          ..quadraticBezierTo(w * 0.76, h * 0.56, w * 0.76, h * 0.82)
          ..close();
        canvas.drawPath(shoulders, white);
        break;

      case ToolIconKind.bookMode:
        final left = Path()
          ..moveTo(w * 0.08, h * 0.22)
          ..quadraticBezierTo(w * 0.32, h * 0.18, w * 0.47, h * 0.27)
          ..lineTo(w * 0.47, h * 0.82)
          ..quadraticBezierTo(w * 0.32, h * 0.73, w * 0.08, h * 0.77)
          ..close();
        final right = Path()
          ..moveTo(w * 0.92, h * 0.22)
          ..quadraticBezierTo(w * 0.68, h * 0.18, w * 0.53, h * 0.27)
          ..lineTo(w * 0.53, h * 0.82)
          ..quadraticBezierTo(w * 0.68, h * 0.73, w * 0.92, h * 0.77)
          ..close();
        canvas.drawPath(left, fill);
        canvas.drawPath(right, fill);
        for (final yy in [0.40, 0.52, 0.64]) {
          canvas.drawLine(Offset(w * 0.17, h * yy), Offset(w * 0.38, h * (yy + 0.02)), whiteStroke..strokeWidth = w * 0.06);
          canvas.drawLine(Offset(w * 0.62, h * (yy + 0.02)), Offset(w * 0.83, h * yy), whiteStroke..strokeWidth = w * 0.06);
        }
        break;

      case ToolIconKind.slidesMode:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.16, w * 0.80, h * 0.56), Radius.circular(w * 0.10)), fill);
        canvas.drawLine(Offset(w * 0.50, h * 0.72), Offset(w * 0.34, h * 0.88), stroke..strokeWidth = w * 0.09);
        canvas.drawLine(Offset(w * 0.50, h * 0.72), Offset(w * 0.66, h * 0.88), stroke..strokeWidth = w * 0.09);
        canvas.drawLine(Offset(w * 0.06, h * 0.16), Offset(w * 0.94, h * 0.16), stroke..strokeWidth = w * 0.09);
        final play = Path()
          ..moveTo(w * 0.42, h * 0.31)
          ..lineTo(w * 0.64, h * 0.44)
          ..lineTo(w * 0.42, h * 0.57)
          ..close();
        canvas.drawPath(play, white);
        break;

      case ToolIconKind.whiteboardMode:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.16, w * 0.80, h * 0.54), Radius.circular(w * 0.09)), fill);
        canvas.drawLine(Offset(w * 0.36, h * 0.70), Offset(w * 0.28, h * 0.88), stroke..strokeWidth = w * 0.085);
        canvas.drawLine(Offset(w * 0.64, h * 0.70), Offset(w * 0.72, h * 0.88), stroke..strokeWidth = w * 0.085);
        final chart = Path()
          ..moveTo(w * 0.24, h * 0.54)
          ..lineTo(w * 0.40, h * 0.38)
          ..lineTo(w * 0.55, h * 0.48)
          ..lineTo(w * 0.76, h * 0.30);
        canvas.drawPath(chart, whiteStroke..strokeWidth = w * 0.08);
        break;

      case ToolIconKind.timestampTool:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.16, w * 0.72, h * 0.60), Radius.circular(w * 0.12)), fill);
        canvas.drawCircle(Offset(w * 0.28, h * 0.35), w * 0.065, white);
        final mt = Path()
          ..moveTo(w * 0.17, h * 0.66)
          ..lineTo(w * 0.34, h * 0.48)
          ..lineTo(w * 0.50, h * 0.66)
          ..close();
        canvas.drawPath(mt, white);
        canvas.drawCircle(Offset(w * 0.68, h * 0.68), w * 0.25, Paint()..color = const Color(0xFF212126));
        canvas.drawCircle(Offset(w * 0.68, h * 0.68), w * 0.20, fill);
        canvas.drawLine(Offset(w * 0.68, h * 0.58), Offset(w * 0.68, h * 0.69), whiteStroke..strokeWidth = w * 0.065);
        canvas.drawLine(Offset(w * 0.68, h * 0.69), Offset(w * 0.76, h * 0.73), whiteStroke..strokeWidth = w * 0.065);
        break;

      case ToolIconKind.batchScan:
        stroke.strokeWidth = w * 0.10;
        final c = w * 0.22;
        final m = w * 0.10;
        final frame = Path()
          ..moveTo(m, m + c)..lineTo(m, m)..lineTo(m + c, m)
          ..moveTo(w - m - c, m)..lineTo(w - m, m)..lineTo(w - m, m + c)
          ..moveTo(m, h - m - c)..lineTo(m, h - m)..lineTo(m + c, h - m)
          ..moveTo(w - m - c, h - m)..lineTo(w - m, h - m)..lineTo(w - m, h - m - c);
        canvas.drawPath(frame, stroke);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.25, h * 0.25, w * 0.44, h * 0.44), Radius.circular(w * 0.08)), Paint()..color = const Color(0xFF71717A));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.31, h * 0.31, w * 0.44, h * 0.44), Radius.circular(w * 0.08)), fill);
        canvas.drawLine(Offset(w * 0.42, h * 0.53), Offset(w * 0.64, h * 0.53), whiteStroke..strokeWidth = w * 0.07);
        canvas.drawLine(Offset(w * 0.53, h * 0.42), Offset(w * 0.53, h * 0.64), whiteStroke..strokeWidth = w * 0.07);
        break;

      case ToolIconKind.manualCamera:
        final bump = RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.33, h * 0.16, w * 0.34, h * 0.16), Radius.circular(w * 0.06));
        canvas.drawRRect(bump, fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.08, h * 0.26, w * 0.84, h * 0.56), Radius.circular(w * 0.14)), fill);
        canvas.drawCircle(Offset(w * 0.50, h * 0.54), w * 0.17, white);
        canvas.drawCircle(Offset(w * 0.50, h * 0.54), w * 0.095, fill);
        break;

      case ToolIconKind.toWord:
        _paintLetterBadge(canvas, w, h, fill, 'W');
        break;

      case ToolIconKind.toExcel:
        _paintLetterBadge(canvas, w, h, fill, 'X');
        break;

      case ToolIconKind.toPpt:
        _paintLetterBadge(canvas, w, h, fill, 'P');
        break;

      case ToolIconKind.pdfToImages:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.22, h * 0.10, w * 0.68, h * 0.60), Radius.circular(w * 0.12)), Paint()..color = primary.withAlpha(155));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.24, w * 0.72, h * 0.62), Radius.circular(w * 0.12)), fill);
        canvas.drawCircle(Offset(w * 0.30, h * 0.43), w * 0.07, white);
        final mt = Path()
          ..moveTo(w * 0.18, h * 0.75)
          ..lineTo(w * 0.38, h * 0.55)
          ..lineTo(w * 0.52, h * 0.67)
          ..lineTo(w * 0.62, h * 0.53)
          ..lineTo(w * 0.74, h * 0.75)
          ..close();
        canvas.drawPath(mt, white);
        break;

      case ToolIconKind.pdfToLongImage:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.24, h * 0.06, w * 0.52, h * 0.88), Radius.circular(w * 0.11)), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.33, h * 0.18, w * 0.34, h * 0.24), Radius.circular(w * 0.05)), white);
        canvas.drawLine(Offset(w * 0.34, h * 0.54), Offset(w * 0.66, h * 0.54), whiteStroke..strokeWidth = w * 0.065);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.33, h * 0.64, w * 0.34, h * 0.20), Radius.circular(w * 0.05)), Paint()..color = Colors.white.withAlpha(220));
        break;

      case ToolIconKind.addWatermark:
        canvas.drawCircle(Offset(w * 0.50, h * 0.28), w * 0.145, fill);
        final body = Path()
          ..moveTo(w * 0.42, h * 0.35)
          ..lineTo(w * 0.58, h * 0.35)
          ..lineTo(w * 0.64, h * 0.58)
          ..lineTo(w * 0.80, h * 0.66)
          ..lineTo(w * 0.80, h * 0.74)
          ..lineTo(w * 0.20, h * 0.74)
          ..lineTo(w * 0.20, h * 0.66)
          ..lineTo(w * 0.36, h * 0.58)
          ..close();
        canvas.drawPath(body, fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.16, h * 0.80, w * 0.68, h * 0.095), Radius.circular(w * 0.045)), fill);
        break;

      case ToolIconKind.smartErase:
        canvas.save();
        canvas.translate(w * 0.50, h * 0.50);
        canvas.rotate(-math.pi / 4);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-w * 0.34, -h * 0.19, w * 0.68, h * 0.38), Radius.circular(w * 0.09)), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(-w * 0.34, -h * 0.19, w * 0.30, h * 0.38), Radius.circular(w * 0.09)), Paint()..color = Colors.white.withAlpha(115));
        canvas.restore();
        canvas.drawLine(Offset(w * 0.36, h * 0.82), Offset(w * 0.84, h * 0.82), stroke..strokeWidth = w * 0.085);
        break;

      case ToolIconKind.eraseMarks:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.14, w * 0.80, h * 0.72), Radius.circular(w * 0.12)), fill);
        canvas.drawLine(Offset(w * 0.26, h * 0.40), Offset(w * 0.74, h * 0.40), whiteStroke..strokeWidth = w * 0.075);
        canvas.drawLine(Offset(w * 0.26, h * 0.58), Offset(w * 0.64, h * 0.58), whiteStroke..strokeWidth = w * 0.075);
        canvas.drawLine(Offset(w * 0.18, h * 0.78), Offset(w * 0.82, h * 0.22), whiteStroke..strokeWidth = w * 0.09);
        break;

      case ToolIconKind.restorePhoto:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.14, w * 0.40, h * 0.72), Radius.circular(w * 0.10)), Paint()..color = primary.withAlpha(145));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.50, h * 0.14, w * 0.40, h * 0.72), Radius.circular(w * 0.10)), fill);
        canvas.drawLine(Offset(w * 0.50, h * 0.08), Offset(w * 0.50, h * 0.92), whiteStroke..strokeWidth = w * 0.07);
        canvas.drawCircle(Offset(w * 0.34, h * 0.42), w * 0.085, white);
        canvas.drawCircle(Offset(w * 0.68, h * 0.42), w * 0.085, white);
        break;

      case ToolIconKind.mergeFiles:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.10, w * 0.80, h * 0.80), Radius.circular(w * 0.14)), fill);
        // 4 inward-pointing arrows
        whiteStroke.strokeWidth = w * 0.075;
        final ap = Path()
          ..moveTo(w * 0.50, h * 0.22)..lineTo(w * 0.50, h * 0.42)
          ..moveTo(w * 0.40, h * 0.33)..lineTo(w * 0.50, h * 0.42)..lineTo(w * 0.60, h * 0.33)
          ..moveTo(w * 0.50, h * 0.78)..lineTo(w * 0.50, h * 0.58)
          ..moveTo(w * 0.40, h * 0.67)..lineTo(w * 0.50, h * 0.58)..lineTo(w * 0.60, h * 0.67)
          ..moveTo(w * 0.22, h * 0.50)..lineTo(w * 0.38, h * 0.50)
          ..moveTo(w * 0.78, h * 0.50)..lineTo(w * 0.62, h * 0.50);
        canvas.drawPath(ap, whiteStroke);
        break;

      case ToolIconKind.extractPdfPages:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.16, h * 0.10, w * 0.56, h * 0.68), Radius.circular(w * 0.10)), Paint()..color = primary.withAlpha(140));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.28, h * 0.22, w * 0.56, h * 0.68), Radius.circular(w * 0.10)), fill);
        canvas.drawLine(Offset(w * 0.42, h * 0.44), Offset(w * 0.70, h * 0.44), whiteStroke..strokeWidth = w * 0.075);
        canvas.drawLine(Offset(w * 0.42, h * 0.62), Offset(w * 0.64, h * 0.62), whiteStroke..strokeWidth = w * 0.075);
        break;

      case ToolIconKind.reorderPages:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.12, h * 0.12, w * 0.76, h * 0.76), Radius.circular(w * 0.14)), fill);
        whiteStroke.strokeWidth = w * 0.08;
        final swap = Path()
          ..moveTo(w * 0.38, h * 0.70)..lineTo(w * 0.38, h * 0.30)..lineTo(w * 0.26, h * 0.42)
          ..moveTo(w * 0.62, h * 0.30)..lineTo(w * 0.62, h * 0.70)..lineTo(w * 0.74, h * 0.58);
        canvas.drawPath(swap, whiteStroke);
        break;

      case ToolIconKind.lockPdf:
        stroke.strokeWidth = w * 0.11;
        canvas.drawArc(Rect.fromLTWH(w * 0.28, h * 0.12, w * 0.44, h * 0.44), math.pi, math.pi, false, stroke);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.16, h * 0.40, w * 0.68, h * 0.48), Radius.circular(w * 0.12)), fill);
        canvas.drawCircle(Offset(w * 0.50, h * 0.60), w * 0.08, white);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.455, h * 0.62, w * 0.09, h * 0.15), Radius.circular(w * 0.04)), white);
        break;

      case ToolIconKind.compressPdf:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.16, h * 0.10, w * 0.68, h * 0.80), Radius.circular(w * 0.14)), fill);
        whiteStroke.strokeWidth = w * 0.08;
        final arrows = Path()
          ..moveTo(w * 0.50, h * 0.22)..lineTo(w * 0.50, h * 0.40)
          ..moveTo(w * 0.38, h * 0.32)..lineTo(w * 0.50, h * 0.41)..lineTo(w * 0.62, h * 0.32)
          ..moveTo(w * 0.50, h * 0.78)..lineTo(w * 0.50, h * 0.60)
          ..moveTo(w * 0.38, h * 0.68)..lineTo(w * 0.50, h * 0.59)..lineTo(w * 0.62, h * 0.68)
          ..moveTo(w * 0.28, h * 0.50)..lineTo(w * 0.72, h * 0.50);
        canvas.drawPath(arrows, whiteStroke);
        break;

      case ToolIconKind.countCam:
        // Three solid rounded badges with crisp 1 / 2 / 3 labels
        void drawBadge(double cx, double cy, String t) {
          final r = w * 0.20;
          canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy), width: r * 2, height: r * 1.9), Radius.circular(w * 0.08)), fill);
          final tp = TextPainter(
            text: TextSpan(
              text: t,
              style: TextStyle(
                color: Colors.white,
                fontSize: w * 0.23,
                fontWeight: FontWeight.w800,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
          tp.paint(canvas, Offset(cx - tp.width / 2, cy - tp.height / 2));
        }
        drawBadge(w * 0.50, h * 0.29, '1');
        drawBadge(w * 0.28, h * 0.68, '2');
        drawBadge(w * 0.72, h * 0.68, '3');
        break;

      case ToolIconKind.printTool:
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.26, h * 0.12, w * 0.48, h * 0.24), Radius.circular(w * 0.06)), Paint()..color = primary.withAlpha(185));
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.32, w * 0.80, h * 0.38), Radius.circular(w * 0.11)), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.26, h * 0.58, w * 0.48, h * 0.30), Radius.circular(w * 0.06)), white);
        canvas.drawLine(Offset(w * 0.36, h * 0.70), Offset(w * 0.64, h * 0.70), stroke..strokeWidth = w * 0.06);
        canvas.drawCircle(Offset(w * 0.74, h * 0.44), w * 0.045, white);
        break;

      case ToolIconKind.scanCode:
        stroke.strokeWidth = w * 0.10;
        final c = w * 0.22;
        final m = w * 0.10;
        final frame = Path()
          ..moveTo(m, m + c)..lineTo(m, m)..lineTo(m + c, m)
          ..moveTo(w - m - c, m)..lineTo(w - m, m)..lineTo(w - m, m + c)
          ..moveTo(m, h - m - c)..lineTo(m, h - m)..lineTo(m + c, h - m)
          ..moveTo(w - m - c, h - m)..lineTo(w - m, h - m)..lineTo(w - m, h - m - c);
        canvas.drawPath(frame, stroke);
        final r = Radius.circular(w * 0.04);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.26, h * 0.26, w * 0.20, h * 0.20), r), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.54, h * 0.26, w * 0.20, h * 0.20), r), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.26, h * 0.54, w * 0.20, h * 0.20), r), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.54, h * 0.54, w * 0.09, h * 0.09), r), fill);
        canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.65, h * 0.65, w * 0.09, h * 0.09), r), fill);
        break;
    }
  }

  void _paintLetterBadge(Canvas canvas, double w, double h, Paint fill, String letter) {
    // Background rounded doc card + darker overlapping badge with crisp letter
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.24, h * 0.10, w * 0.64, h * 0.80), Radius.circular(w * 0.11)),
      Paint()..color = primary.withAlpha(140),
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.10, h * 0.26, w * 0.56, h * 0.50), Radius.circular(w * 0.10)),
      fill,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: letter,
        style: TextStyle(
          color: Colors.white,
          fontSize: w * 0.34,
          fontWeight: FontWeight.w800,
          height: 1.0,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(w * 0.38 - tp.width / 2, h * 0.51 - tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _ToolIconPainter oldDelegate) =>
      oldDelegate.kind != kind || oldDelegate.primary != primary;
}
