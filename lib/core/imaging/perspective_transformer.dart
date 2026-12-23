import 'dart:math' as math;
import 'package:image/image.dart' as img;
import '../models/document_model.dart';

/// Exact 3x3 projective homography deskew / perspective warp in pure Dart.
class PerspectiveTransformer {
  PerspectiveTransformer._();

  /// Warps the quadrilateral region defined by normalized [quad] in [source]
  /// into an upright rectangular image using bilinear interpolation.
  ///
  /// If [quad] is already the full frame, returns a copy (or the source directly).
  static img.Image warpQuad(
    img.Image source,
    QuadPoints quad, {
    int maxOutputDim = 3200,
    double? forcedAspectRatio,
  }) {
    if (quad.isFullFrame) {
      return img.Image.from(source);
    }

    final sw = source.width;
    final sh = source.height;

    final sx0 = quad.topLeft.x * (sw - 1);
    final sy0 = quad.topLeft.y * (sh - 1);
    final sx1 = quad.topRight.x * (sw - 1);
    final sy1 = quad.topRight.y * (sh - 1);
    final sx2 = quad.bottomRight.x * (sw - 1);
    final sy2 = quad.bottomRight.y * (sh - 1);
    final sx3 = quad.bottomLeft.x * (sw - 1);
    final sy3 = quad.bottomLeft.y * (sh - 1);

    final topW = _dist(sx0, sy0, sx1, sy1);
    final botW = _dist(sx3, sy3, sx2, sy2);
    final leftH = _dist(sx0, sy0, sx3, sy3);
    final rightH = _dist(sx1, sy1, sx2, sy2);

    double outW = math.max(topW, botW);
    double outH = math.max(leftH, rightH);

    if (forcedAspectRatio != null && forcedAspectRatio > 0.1) {
      // Keep longer edge and enforce exact target ratio (width / height).
      if (outW >= outH) {
        outH = outW / forcedAspectRatio;
      } else {
        outW = outH * forcedAspectRatio;
      }
    }

    outW = math.max(64.0, outW);
    outH = math.max(64.0, outH);

    final maxSide = math.max(outW, outH);
    if (maxSide > maxOutputDim) {
      final s = maxOutputDim / maxSide;
      outW *= s;
      outH *= s;
    }

    final dw = outW.round().clamp(32, maxOutputDim);
    final dh = outH.round().clamp(32, maxOutputDim);

    // Solve homography mapping destination rectangle corners -> source quad corners.
    final dstPts = [
      [0.0, 0.0],
      [(dw - 1).toDouble(), 0.0],
      [(dw - 1).toDouble(), (dh - 1).toDouble()],
      [0.0, (dh - 1).toDouble()],
    ];
    final srcPts = [
      [sx0, sy0],
      [sx1, sy1],
      [sx2, sy2],
      [sx3, sy3],
    ];

    final hMat = computeHomography(dstPts, srcPts);
    if (hMat == null) {
      return img.Image.from(source);
    }

    final dst = img.Image(width: dw, height: dh, numChannels: 3);
    final h0 = hMat[0], h1 = hMat[1], h2 = hMat[2];
    final h3 = hMat[3], h4 = hMat[4], h5 = hMat[5];
    final h6 = hMat[6], h7 = hMat[7];

    for (int y = 0; y < dh; y++) {
      final rowX = h1 * y + h2;
      final rowY = h4 * y + h5;
      final rowW = h7 * y + 1.0;

      for (int x = 0; x < dw; x++) {
        final denom = h6 * x + rowW;
        if (denom.abs() < 1e-8) continue;

        final u = (h0 * x + rowX) / denom;
        final v = (h3 * x + rowY) / denom;

        // Bilinear sample clamped inside source bounds.
        final cu = u.clamp(0.0, (sw - 1).toDouble());
        final cv = v.clamp(0.0, (sh - 1).toDouble());
        final x0 = cu.floor();
        final y0 = cv.floor();
        final x1 = math.min(x0 + 1, sw - 1);
        final y1 = math.min(y0 + 1, sh - 1);
        final fx = cu - x0;
        final fy = cv - y0;

        final p00 = source.getPixel(x0, y0);
        final p10 = source.getPixel(x1, y0);
        final p01 = source.getPixel(x0, y1);
        final p11 = source.getPixel(x1, y1);

        final w00 = (1 - fx) * (1 - fy);
        final w10 = fx * (1 - fy);
        final w01 = (1 - fx) * fy;
        final w11 = fx * fy;

        final r = (p00.r * w00 + p10.r * w10 + p01.r * w01 + p11.r * w11).round().clamp(0, 255);
        final g = (p00.g * w00 + p10.g * w10 + p01.g * w01 + p11.g * w11).round().clamp(0, 255);
        final b = (p00.b * w00 + p10.b * w10 + p01.b * w01 + p11.b * w11).round().clamp(0, 255);

        dst.setPixelRgb(x, y, r, g, b);
      }
    }

    return dst;
  }

  /// Computes the 8 parameters of a normalized 3x3 homography matrix (`h[8] = 1.0`)
  /// mapping 4 source points to 4 destination points via Gaussian elimination with partial pivoting.
  static List<double>? computeHomography(
    List<List<double>> src,
    List<List<double>> dst,
  ) {
    final a = List.generate(8, (_) => List<double>.filled(9, 0.0));

    for (int i = 0; i < 4; i++) {
      final sx = src[i][0];
      final sy = src[i][1];
      final dx = dst[i][0];
      final dy = dst[i][1];

      final r1 = i * 2;
      a[r1][0] = sx;
      a[r1][1] = sy;
      a[r1][2] = 1.0;
      a[r1][6] = -dx * sx;
      a[r1][7] = -dx * sy;
      a[r1][8] = dx;

      final r2 = r1 + 1;
      a[r2][3] = sx;
      a[r2][4] = sy;
      a[r2][5] = 1.0;
      a[r2][6] = -dy * sx;
      a[r2][7] = -dy * sy;
      a[r2][8] = dy;
    }

    // Forward elimination with partial pivoting.
    for (int col = 0; col < 8; col++) {
      int pivotRow = col;
      double maxVal = a[col][col].abs();
      for (int row = col + 1; row < 8; row++) {
        final v = a[row][col].abs();
        if (v > maxVal) {
          maxVal = v;
          pivotRow = row;
        }
      }
      if (maxVal < 1e-10) return null;

      if (pivotRow != col) {
        final tmp = a[col];
        a[col] = a[pivotRow];
        a[pivotRow] = tmp;
      }

      final pivot = a[col][col];
      for (int j = col; j <= 8; j++) {
        a[col][j] /= pivot;
      }

      for (int row = 0; row < 8; row++) {
        if (row == col) continue;
        final factor = a[row][col];
        if (factor.abs() < 1e-12) continue;
        for (int j = col; j <= 8; j++) {
          a[row][j] -= factor * a[col][j];
        }
      }
    }

    return List<double>.generate(8, (i) => a[i][8]);
  }

  static double _dist(double x1, double y1, double x2, double y2) {
    final dx = x2 - x1;
    final dy = y2 - y1;
    return math.sqrt(dx * dx + dy * dy);
  }
}
