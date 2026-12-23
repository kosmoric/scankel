import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../models/document_model.dart';

/// Renders non-destructive vector strokes (pen & highlighter) and placed
/// transparent PNG signatures onto a full-resolution [img.Image].
class AnnotationBaker {
  AnnotationBaker._();

  static img.Image bake({
    required img.Image baseImage,
    required PageAnnotations annotations,
    required Map<String, Uint8List> signaturePngBytes,
  }) {
    if (annotations.isEmpty) return baseImage;

    final out = img.Image.from(baseImage);
    final w = out.width;
    final h = out.height;
    final shortEdge = math.min(w, h).toDouble();

    // 1. Render highlighter strokes first (multiply-like translucent blend so text stays legible).
    for (final stroke in annotations.strokes) {
      if (stroke.tool != AnnotationTool.highlighter || stroke.points.isEmpty) {
        continue;
      }
      _drawStroke(out, stroke, w, h, shortEdge, isHighlighter: true);
    }

    // 2. Render pen strokes above highlighter.
    for (final stroke in annotations.strokes) {
      if (stroke.tool != AnnotationTool.pen || stroke.points.isEmpty) {
        continue;
      }
      _drawStroke(out, stroke, w, h, shortEdge, isHighlighter: false);
    }

    // 3. Composite saved transparent PNG signatures.
    for (final sig in annotations.signatures) {
      final pngBytes = signaturePngBytes[sig.signatureId];
      if (pngBytes == null || pngBytes.isEmpty) continue;
      final sigImg = img.decodePng(pngBytes);
      if (sigImg == null) continue;

      final targetW = math.max(12, (sig.widthRatio * w).round());
      final targetH = math.max(
        8,
        (targetW * (sigImg.height / math.max(1, sigImg.width))).round(),
      );
      var resized = img.copyResize(
        sigImg,
        width: targetW,
        height: targetH,
        interpolation: img.Interpolation.linear,
      );

      if (sig.rotation.abs() > 0.005) {
        resized = img.copyRotate(
          resized,
          angle: sig.rotation * 180.0 / math.pi,
        );
      }

      final dstX = (sig.centerX * w - resized.width / 2.0).round();
      final dstY = (sig.centerY * h - resized.height / 2.0).round();

      _alphaComposite(out, resized, dstX, dstY);
    }

    return out;
  }

  static void _drawStroke(
    img.Image canvas,
    StrokeAnnotation stroke,
    int w,
    int h,
    double shortEdge, {
    required bool isHighlighter,
  }) {
    final a = ((stroke.colorValue >> 24) & 0xFF);
    final r = ((stroke.colorValue >> 16) & 0xFF);
    final g = ((stroke.colorValue >> 8) & 0xFF);
    final b = (stroke.colorValue & 0xFF);
    final alphaFrac = isHighlighter ? 0.36 : (a / 255.0).clamp(0.1, 1.0);
    final radius = math.max(1.0, stroke.strokeWidthRatio * shortEdge * 0.5);

    // Track visited pixels per highlighter stroke so overlapping circles don't double-darken.
    final visited = isHighlighter ? Uint8List(w * h) : null;

    if (stroke.points.length == 1) {
      final p = stroke.points.first;
      _blendDisc(canvas, p.x * w, p.y * h, radius, r, g, b, alphaFrac,
          isHighlighter, visited);
      return;
    }

    for (int i = 0; i < stroke.points.length - 1; i++) {
      final p0 = stroke.points[i];
      final p1 = stroke.points[i + 1];
      final x0 = p0.x * w;
      final y0 = p0.y * h;
      final x1 = p1.x * w;
      final y1 = p1.y * h;
      final dist = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
      final steps = math.max(1, (dist / math.max(0.8, radius * 0.35)).ceil());
      for (int s = 0; s <= steps; s++) {
        final t = s / steps;
        _blendDisc(
          canvas,
          x0 + (x1 - x0) * t,
          y0 + (y1 - y0) * t,
          radius,
          r,
          g,
          b,
          alphaFrac,
          isHighlighter,
          visited,
        );
      }
    }
  }

  static void _blendDisc(
    img.Image canvas,
    double cx,
    double cy,
    double radius,
    int r,
    int g,
    int b,
    double alpha,
    bool isHighlighter,
    Uint8List? visited,
  ) {
    final w = canvas.width;
    final h = canvas.height;
    final xMin = math.max(0, (cx - radius).floor());
    final xMax = math.min(w - 1, (cx + radius).ceil());
    final yMin = math.max(0, (cy - radius).floor());
    final yMax = math.min(h - 1, (cy + radius).ceil());
    final r2 = radius * radius;

    for (int y = yMin; y <= yMax; y++) {
      final dy = y - cy;
      for (int x = xMin; x <= xMax; x++) {
        final dx = x - cx;
        if (dx * dx + dy * dy > r2) continue;
        if (visited != null) {
          final idx = y * w + x;
          if (visited[idx] == 1) continue;
          visited[idx] = 1;
        }
        final dst = canvas.getPixel(x, y);
        int nr, ng, nb;
        if (isHighlighter) {
          // Multiply blend preserves crisp black text underneath highlight!
          final mr = (dst.r * r) / 255.0;
          final mg = (dst.g * g) / 255.0;
          final mb = (dst.b * b) / 255.0;
          nr = (dst.r * (1 - alpha) + mr * alpha).round().clamp(0, 255);
          ng = (dst.g * (1 - alpha) + mg * alpha).round().clamp(0, 255);
          nb = (dst.b * (1 - alpha) + mb * alpha).round().clamp(0, 255);
        } else {
          nr = (dst.r * (1 - alpha) + r * alpha).round().clamp(0, 255);
          ng = (dst.g * (1 - alpha) + g * alpha).round().clamp(0, 255);
          nb = (dst.b * (1 - alpha) + b * alpha).round().clamp(0, 255);
        }
        canvas.setPixelRgb(x, y, nr, ng, nb);
      }
    }
  }

  static void _alphaComposite(
    img.Image dst,
    img.Image src,
    int offsetX,
    int offsetY,
  ) {
    for (int sy = 0; sy < src.height; sy++) {
      final dy = offsetY + sy;
      if (dy < 0 || dy >= dst.height) continue;
      for (int sx = 0; sx < src.width; sx++) {
        final dx = offsetX + sx;
        if (dx < 0 || dx >= dst.width) continue;
        final sp = src.getPixel(sx, sy);
        final sa = sp.a / 255.0;
        if (sa <= 0.01) continue;
        final dp = dst.getPixel(dx, dy);
        final nr = (dp.r * (1 - sa) + sp.r * sa).round().clamp(0, 255);
        final ng = (dp.g * (1 - sa) + sp.g * sa).round().clamp(0, 255);
        final nb = (dp.b * (1 - sa) + sp.b * sa).round().clamp(0, 255);
        dst.setPixelRgb(dx, dy, nr, ng, nb);
      }
    }
  }
}
