import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../core/models/document_model.dart';

/// Interactive 4-corner perspective crop overlay with a 2.5x zoom magnifier loupe.
/// Works seamlessly with both touch (Android) and mouse (Windows / Linux).
class CropOverlay extends StatefulWidget {
  final ui.Image image;
  final QuadPoints quad;
  final ValueChanged<QuadPoints> onChanged;

  const CropOverlay({
    super.key,
    required this.image,
    required this.quad,
    required this.onChanged,
  });

  @override
  State<CropOverlay> createState() => _CropOverlayState();
}

class _CropOverlayState extends State<CropOverlay> {
  int? _activeCorner; // 0..3
  int? _activeEdge; // 0..3 (edge i connects corner i and (i+1)%4)
  Offset? _lastNormDrag;

  Rect _computeImageRect(Size boxSize) {
    final imgW = widget.image.width.toDouble();
    final imgH = widget.image.height.toDouble();
    final pad = 22.0;
    final availW = math.max(1.0, boxSize.width - pad * 2);
    final availH = math.max(1.0, boxSize.height - pad * 2);
    final scale = math.min(availW / imgW, availH / imgH);
    final drawW = imgW * scale;
    final drawH = imgH * scale;
    return Rect.fromLTWH(
      (boxSize.width - drawW) / 2,
      (boxSize.height - drawH) / 2,
      drawW,
      drawH,
    );
  }

  Offset _toCanvas(PointF p, Rect r) =>
      Offset(r.left + p.x * r.width, r.top + p.y * r.height);

  PointF _toNorm(Offset o, Rect r) => PointF(
        ((o.dx - r.left) / r.width).clamp(0.0, 1.0),
        ((o.dy - r.top) / r.height).clamp(0.0, 1.0),
      );

  double _pointToSegmentDistance(Offset p, Offset a, Offset b) {
    final ab = b - a;
    final len2 = ab.dx * ab.dx + ab.dy * ab.dy;
    if (len2 < 1e-4) return (p - a).distance;
    final t = (((p.dx - a.dx) * ab.dx + (p.dy - a.dy) * ab.dy) / len2)
        .clamp(0.0, 1.0);
    final proj = Offset(a.dx + ab.dx * t, a.dy + ab.dy * t);
    return (p - proj).distance;
  }

  void _handlePanStart(DragStartDetails details, Rect imgRect) {
    final pos = details.localPosition;
    final pts = widget.quad.asList().map((p) => _toCanvas(p, imgRect)).toList();

    // 1. Prefer corner handle within generous hit radius.
    int? bestCorner;
    double bestDist = 42.0;
    for (int i = 0; i < 4; i++) {
      final d = (pos - pts[i]).distance;
      if (d < bestDist) {
        bestDist = d;
        bestCorner = i;
      }
    }
    if (bestCorner != null) {
      setState(() {
        _activeCorner = bestCorner;
        _activeEdge = null;
        _lastNormDrag = null;
      });
      return;
    }

    // 2. Otherwise allow dragging an entire edge midpoint.
    int? bestEdge;
    double bestEdgeDist = 26.0;
    for (int i = 0; i < 4; i++) {
      final d = _pointToSegmentDistance(pos, pts[i], pts[(i + 1) % 4]);
      if (d < bestEdgeDist) {
        bestEdgeDist = d;
        bestEdge = i;
      }
    }
    if (bestEdge != null) {
      final n = _toNorm(pos, imgRect);
      setState(() {
        _activeEdge = bestEdge;
        _activeCorner = null;
        _lastNormDrag = Offset(n.x, n.y);
      });
    }
  }

  void _handlePanUpdate(DragUpdateDetails details, Rect imgRect) {
    if (_activeCorner != null) {
      final norm = _toNorm(details.localPosition, imgRect);
      widget.onChanged(widget.quad.withCorner(_activeCorner!, norm));
      return;
    }

    if (_activeEdge != null && _lastNormDrag != null) {
      final curr = _toNorm(details.localPosition, imgRect);
      final dx = curr.x - _lastNormDrag!.dx;
      final dy = curr.y - _lastNormDrag!.dy;
      _lastNormDrag = Offset(curr.x, curr.y);

      final i1 = _activeEdge!;
      final i2 = (_activeEdge! + 1) % 4;
      final pts = widget.quad.asList();
      final p1 = PointF(pts[i1].x + dx, pts[i1].y + dy).clamped();
      final p2 = PointF(pts[i2].x + dx, pts[i2].y + dy).clamped();
      widget.onChanged(widget.quad.withCorner(i1, p1).withCorner(i2, p2));
    }
  }

  void _handlePanEnd(DragEndDetails _) {
    setState(() {
      _activeCorner = null;
      _activeEdge = null;
      _lastNormDrag = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final imgRect = _computeImageRect(size);

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _handlePanStart(d, imgRect),
          onPanUpdate: (d) => _handlePanUpdate(d, imgRect),
          onPanEnd: _handlePanEnd,
          onPanCancel: () => setState(() {
            _activeCorner = null;
            _activeEdge = null;
            _lastNormDrag = null;
          }),
          child: CustomPaint(
            size: size,
            painter: _CropOverlayPainter(
              image: widget.image,
              imageRect: imgRect,
              quad: widget.quad,
              activeCorner: _activeCorner,
            ),
          ),
        );
      },
    );
  }
}

class _CropOverlayPainter extends CustomPainter {
  final ui.Image image;
  final Rect imageRect;
  final QuadPoints quad;
  final int? activeCorner;

  _CropOverlayPainter({
    required this.image,
    required this.imageRect,
    required this.quad,
    required this.activeCorner,
  });

  Offset _toCanvas(PointF p) =>
      Offset(imageRect.left + p.x * imageRect.width, imageRect.top + p.y * imageRect.height);

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Draw full source image.
    final srcRect = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas.drawImageRect(
      image,
      srcRect,
      imageRect,
      Paint()..filterQuality = FilterQuality.medium,
    );

    final pts = quad.asList().map(_toCanvas).toList();
    final quadPath = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    // 2. Dim area outside the selected quad using even-odd fill.
    final dimPath = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(imageRect)
      ..addPath(quadPath, Offset.zero);
    canvas.drawPath(dimPath, Paint()..color = Colors.black.withAlpha(140));

    // 3. Draw crisp rule-of-thirds grid inside selected quad.
    canvas.save();
    canvas.clipPath(quadPath);
    final gridPaint = Paint()
      ..color = Colors.white.withAlpha(70)
      ..strokeWidth = 0.8;
    for (int i = 1; i <= 2; i++) {
      final t = i / 3.0;
      canvas.drawLine(
        Offset.lerp(pts[0], pts[1], t)!,
        Offset.lerp(pts[3], pts[2], t)!,
        gridPaint,
      );
      canvas.drawLine(
        Offset.lerp(pts[0], pts[3], t)!,
        Offset.lerp(pts[1], pts[2], t)!,
        gridPaint,
      );
    }
    canvas.restore();

    // 4. Draw quad border.
    canvas.drawPath(
      quadPath,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );

    // 5. Draw oriented edge midpoint pill-bar handles (thumb-friendly CamScanner style).
    for (int i = 0; i < 4; i++) {
      final a = pts[i];
      final b = pts[(i + 1) % 4];
      final mid = Offset.lerp(a, b, 0.5)!;
      final angle = math.atan2(b.dy - a.dy, b.dx - a.dx);
      canvas.save();
      canvas.translate(mid.dx, mid.dy);
      canvas.rotate(angle);
      final pill = RRect.fromRectAndRadius(
        const Rect.fromLTWH(-18, -4.5, 36, 9),
        const Radius.circular(5),
      );
      canvas.drawRRect(pill, Paint()..color = Colors.white);
      canvas.drawRRect(
        pill,
        Paint()
          ..color = Colors.black87
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );
      canvas.restore();
    }

    // 6. Draw corner handles.
    for (int i = 0; i < 4; i++) {
      final isActive = activeCorner == i;
      final r = isActive ? 13.0 : 10.5;
      canvas.drawCircle(pts[i], r, Paint()..color = Colors.white);
      canvas.drawCircle(
        pts[i],
        r,
        Paint()
          ..color = Colors.black
          ..style = PaintingStyle.stroke
          ..strokeWidth = isActive ? 2.6 : 1.8,
      );
      canvas.drawCircle(pts[i], 3.2, Paint()..color = Colors.black);
    }

    // 7. Draw 2.5x circular zoom magnifier loupe when dragging a corner.
    if (activeCorner != null) {
      final cornerNorm = quad.asList()[activeCorner!];
      final cornerCanvas = pts[activeCorner!];
      _drawMagnifier(canvas, size, cornerNorm, cornerCanvas);
    }
  }

  void _drawMagnifier(
    Canvas canvas,
    Size size,
    PointF norm,
    Offset cornerCanvas,
  ) {
    const double loupeRadius = 56.0;
    const double zoom = 2.5;

    // Place magnifier in the opposite top corner so the user's finger/cursor never obscures it.
    final centerX = cornerCanvas.dx < size.width * 0.5
        ? size.width - loupeRadius - 18
        : loupeRadius + 18;
    const centerY = loupeRadius + 18;
    final loupeCenter = Offset(centerX, centerY);

    final srcW = image.width / (zoom * 2.2);
    final srcH = srcW;
    final focusX = norm.x * image.width;
    final focusY = norm.y * image.height;
    final srcRect = Rect.fromCenter(
      center: Offset(focusX, focusY),
      width: srcW,
      height: srcH,
    );
    final dstRect = Rect.fromCircle(center: loupeCenter, radius: loupeRadius);

    canvas.save();
    canvas.drawCircle(
      loupeCenter,
      loupeRadius + 2,
      Paint()
        ..color = Colors.black.withAlpha(180)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
    );
    canvas.clipPath(Path()..addOval(dstRect));
    canvas.drawRect(dstRect, Paint()..color = Colors.black);
    canvas.drawImageRect(
      image,
      srcRect,
      dstRect,
      Paint()..filterQuality = FilterQuality.low,
    );

    // Crosshair reticle inside magnifier
    final crossPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 1.4;
    canvas.drawLine(
      Offset(loupeCenter.dx - 16, loupeCenter.dy),
      Offset(loupeCenter.dx + 16, loupeCenter.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(loupeCenter.dx, loupeCenter.dy - 16),
      Offset(loupeCenter.dx, loupeCenter.dy + 16),
      crossPaint,
    );
    canvas.drawCircle(loupeCenter, 3.0, Paint()..color = Colors.black);
    canvas.drawCircle(
      loupeCenter,
      3.0,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.restore();

    canvas.drawCircle(
      loupeCenter,
      loupeRadius,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.5,
    );
  }

  @override
  bool shouldRepaint(_CropOverlayPainter old) =>
      old.image != image ||
      old.quad != quad ||
      old.activeCorner != activeCorner ||
      old.imageRect != imageRect;
}
