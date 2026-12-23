import 'dart:math' as math;
import 'dart:typed_data';
import 'package:argon_scanner/core/imaging/edge_detector.dart';
import 'package:argon_scanner/core/models/document_model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  test('detects bright rectangular document on dark desk background', () {
    final canvas = img.Image(width: 400, height: 500);
    img.fill(canvas, color: img.ColorRgb8(38, 36, 34));
    img.fillRect(
      canvas,
      x1: 60,
      y1: 70,
      x2: 340,
      y2: 420,
      color: img.ColorRgb8(245, 245, 245),
    );
    for (int row = 110; row < 380; row += 22) {
      img.fillRect(
        canvas,
        x1: 90,
        y1: row,
        x2: 310,
        y2: row + 6,
        color: img.ColorRgb8(28, 28, 28),
      );
    }

    final result = EdgeDetector.detectFromImage(canvas);
    expect(result.foundDocument, isTrue);
    expect(result.confidence, greaterThan(0.52));
    expect((result.quad.topLeft.x - 0.15).abs(), lessThan(0.05));
    expect((result.quad.topLeft.y - 0.14).abs(), lessThan(0.05));
    expect((result.quad.bottomRight.x - 0.85).abs(), lessThan(0.05));
    expect((result.quad.bottomRight.y - 0.84).abs(), lessThan(0.05));
  });

  test('detects dark green book on light patterned carpet (real-world scene)', () {
    final rng = math.Random(42);
    final canvas = img.Image(width: 360, height: 480);

    // Light beige patterned carpet with repetitive weave + speckle noise
    for (int y = 0; y < canvas.height; y++) {
      for (int x = 0; x < canvas.width; x++) {
        final weave = ((x % 8 < 2) || (y % 8 < 2)) ? -16 : 8;
        final diamond = (((x + y) % 24 < 3) || ((x - y).abs() % 24 < 3)) ? -22 : 0;
        final grain = rng.nextInt(18) - 9;
        final r = (224 + weave + diamond + grain).clamp(0, 255);
        final g = (212 + weave + diamond + grain).clamp(0, 255);
        final b = (190 + weave + diamond + grain).clamp(0, 255);
        canvas.setPixelRgb(x, y, r, g, b);
      }
    }

    // Dark green book cover centered inside frame: [72..288] x [96..384]
    // Normalized expected corners: TL(0.20, 0.20), BR(0.80, 0.80)
    for (int y = 96; y <= 384; y++) {
      for (int x = 72; x <= 288; x++) {
        final shade = rng.nextInt(10) - 5;
        canvas.setPixelRgb(
          x,
          y,
          (42 + shade).clamp(0, 255),
          (108 + shade).clamp(0, 255),
          (62 + shade).clamp(0, 255),
        );
      }
    }
    // Simulated book title strip inside cover
    img.fillRect(
      canvas,
      x1: 110,
      y1: 165,
      x2: 250,
      y2: 205,
      color: img.ColorRgb8(230, 226, 210),
    );

    final result = EdgeDetector.detectFromImage(canvas);
    expect(result.foundDocument, isTrue);
    expect(result.confidence, greaterThan(0.52));
    expect((result.quad.topLeft.x - 0.20).abs(), lessThan(0.06));
    expect((result.quad.topLeft.y - 0.20).abs(), lessThan(0.06));
    expect((result.quad.bottomRight.x - 0.80).abs(), lessThan(0.06));
    expect((result.quad.bottomRight.y - 0.80).abs(), lessThan(0.06));
  });

  test('detects equal-luminance green book on neutral gray background via RGB channels', () {
    // Both book and background share near-identical luminance (~138),
    // differing only in chroma (green vs magenta-gray).
    final canvas = img.Image(width: 320, height: 400);
    img.fill(canvas, color: img.ColorRgb8(158, 128, 152)); // luma ~ 136
    img.fillRect(
      canvas,
      x1: 64,
      y1: 80,
      x2: 256,
      y2: 320,
      color: img.ColorRgb8(88, 165, 96), // luma ~ 143
    );

    final result = EdgeDetector.detectFromImage(canvas);
    expect(result.foundDocument, isTrue);
    expect((result.quad.topLeft.x - 0.20).abs(), lessThan(0.06));
    expect((result.quad.topLeft.y - 0.20).abs(), lessThan(0.06));
    expect((result.quad.bottomRight.x - 0.80).abs(), lessThan(0.06));
    expect((result.quad.bottomRight.y - 0.80).abs(), lessThan(0.06));
  });

  test('rejects patterned carpet with no document instead of hugging screen borders', () {
    final rng = math.Random(99);
    final canvas = img.Image(width: 300, height: 400);
    for (int y = 0; y < canvas.height; y++) {
      for (int x = 0; x < canvas.width; x++) {
        final weave = ((x % 10 < 2) || (y % 10 < 2)) ? -20 : 12;
        final grain = rng.nextInt(26) - 13;
        final v = (205 + weave + grain).clamp(0, 255);
        canvas.setPixelRgb(x, y, v, (v - 8).clamp(0, 255), (v - 18).clamp(0, 255));
      }
    }

    final result = EdgeDetector.detectFromImage(canvas);
    expect(result.foundDocument, isFalse);
  });

  test('detects colored book in YUV420 frame rotated 90 degrees CW', () {
    // Landscape sensor buffer: 320x240 -> upright portrait after 90° CW is 240x320.
    const w = 320;
    const h = 240;
    final y = Uint8List(w * h);
    final uvW = w ~/ 2;
    final uvH = h ~/ 2;
    final u = Uint8List(uvW * uvH);
    final v = Uint8List(uvW * uvH);

    // Light beige carpet (Y=205, U=118, V=134)
    y.fillRange(0, y.length, 205);
    u.fillRange(0, u.length, 118);
    v.fillRange(0, v.length, 134);

    // Dark green book centered inside sensor buffer: x=[64..256], y=[48..192]
    // Normalized sensor box is [0.2..0.8] x [0.2..0.8] (symmetric after 90° CW).
    for (int py = 48; py < 192; py++) {
      for (int px = 64; px < 256; px++) {
        y[py * w + px] = 92;
        final uvi = (py >> 1) * uvW + (px >> 1);
        u[uvi] = 108;
        v[uvi] = 96;
      }
    }

    final result = EdgeDetector.detectFromYuv420(
      yBytes: y,
      uBytes: u,
      vBytes: v,
      width: w,
      height: h,
      yRowStride: w,
      uvRowStride: uvW,
      uvPixelStride: 1,
      rotationQuarterTurns: 1,
    );
    expect(result.foundDocument, isTrue);
    expect((result.quad.topLeft.x - 0.20).abs(), lessThan(0.06));
    expect((result.quad.topLeft.y - 0.20).abs(), lessThan(0.06));
    expect((result.quad.bottomRight.x - 0.80).abs(), lessThan(0.06));
    expect((result.quad.bottomRight.y - 0.80).abs(), lessThan(0.06));
  });

  test('smoothQuad applies EMA blending and mapPointToCoverViewport aligns BoxFit.cover', () {
    const prev = QuadPoints(
      topLeft: PointF(0.10, 0.10),
      topRight: PointF(0.90, 0.10),
      bottomRight: PointF(0.90, 0.90),
      bottomLeft: PointF(0.10, 0.90),
    );
    const curr = QuadPoints(
      topLeft: PointF(0.20, 0.20),
      topRight: PointF(0.80, 0.20),
      bottomRight: PointF(0.80, 0.80),
      bottomLeft: PointF(0.20, 0.80),
    );
    final smoothed = EdgeDetector.smoothQuad(prev, curr, alpha: 0.4);
    expect(smoothed.topLeft.x, closeTo(0.14, 1e-5));
    expect(smoothed.bottomRight.y, closeTo(0.86, 1e-5));

    // Upright image 3:4 (0.75) inside narrower phone viewport 360x800 (0.45):
    // Image is wider than viewport -> fills height (800), drawW = 600, offX = -120.
    final center = EdgeDetector.mapPointToCoverViewport(
      const PointF(0.5, 0.5),
      0.75,
      const SizeLike(360, 800),
    );
    expect(center.x, closeTo(180.0, 1e-4));
    expect(center.y, closeTo(400.0, 1e-4));

    final leftQuarter = EdgeDetector.mapPointToCoverViewport(
      const PointF(0.2, 0.25),
      0.75,
      const SizeLike(360, 800),
    );
    // -120 + 0.2 * 600 = 0, 0 + 0.25 * 800 = 200
    expect(leftQuarter.x, closeTo(0.0, 1e-4));
    expect(leftQuarter.y, closeTo(200.0, 1e-4));
  });

  test('detects stability between near-identical quads', () {
    const a = QuadPoints(
      topLeft: PointF(0.10, 0.10),
      topRight: PointF(0.90, 0.12),
      bottomRight: PointF(0.88, 0.90),
      bottomLeft: PointF(0.11, 0.88),
    );
    const b = QuadPoints(
      topLeft: PointF(0.11, 0.11),
      topRight: PointF(0.90, 0.11),
      bottomRight: PointF(0.89, 0.90),
      bottomLeft: PointF(0.10, 0.89),
    );
    const moved = QuadPoints(
      topLeft: PointF(0.25, 0.15),
      topRight: PointF(0.90, 0.12),
      bottomRight: PointF(0.88, 0.90),
      bottomLeft: PointF(0.11, 0.88),
    );

    expect(EdgeDetector.isQuadStable(a, b), isTrue);
    expect(EdgeDetector.isQuadStable(a, moved), isFalse);
  });

  test('handles solid flat image gracefully with no false detection', () {
    final flat = img.Image(width: 200, height: 200);
    img.fill(flat, color: img.ColorRgb8(180, 180, 180));
    final result = EdgeDetector.detectFromImage(flat);
    expect(result.foundDocument, isFalse);
  });
}
