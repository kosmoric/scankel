import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../models/document_model.dart';

/// Result of automatic document boundary detection.
class EdgeDetectionResult {
  final QuadPoints quad;

  /// Detection confidence in [0.0, 1.0]. Values >= 0.52 indicate a strong,
  /// orientation-aligned 4-sided document contour.
  final double confidence;

  /// True only when a high-confidence document quad passed all geometric,
  /// border-exclusion, and perimeter-alignment checks.
  final bool foundDocument;

  const EdgeDetectionResult({
    required this.quad,
    required this.confidence,
    required this.foundDocument,
  });

  static const EdgeDetectionResult none = EdgeDetectionResult(
    quad: QuadPoints.defaultInset,
    confidence: 0.0,
    foundDocument: false,
  );
}

class _Pt {
  final double x;
  final double y;
  const _Pt(this.x, this.y);
}

class _HoughLine {
  final double theta; // radians in [0, pi)
  final double rho; // signed perpendicular distance from image center
  final double votes;
  const _HoughLine(this.theta, this.rho, this.votes);
}

/// Multi-channel pure-Dart document edge detector designed for real-world scenes
/// including colored documents on light or textured backgrounds (e.g., carpets,
/// wood grain, desks).
///
/// Pipeline:
/// 1. Downscale to <=360px long side (RGB or YUV420 chroma channels).
/// 2. Texture suppression: 3x3 per-channel median filter + Gaussian smoothing
///    to erase fabric weave / carpet grain while keeping crisp book/page edges.
/// 3. Multi-channel Sobel gradients (dominant channel max-gradient magnitude +
///    gradient vector `(gx, gy)` so color contrast works even at equal luminance).
/// 4. Canny-style Non-Maximum Suppression (NMS) + adaptive hysteresis thresholding
///    + 1px morphological closing to bridge small breaks.
/// 5. Dual candidate extraction (NO global Otsu, NO global convex hull):
///    - Strategy A: Individual connected-component outer contour + approxPolyDP
///    - Strategy B: Gradient-orientation-weighted Hough line peak intersections
/// 6. Strict geometric & perimeter scoring:
///    - Reject border-hugging quads (<=2% or >=98% on any side)
///    - Reject area outside [10%, 85%]
///    - Reject non-convex quads or corner angles outside [60 deg, 120 deg]
///    - Require strong normal-aligned gradient along ALL 4 perimeter segments
///    - Return `foundDocument: false` instead of wrapping background clutter
class EdgeDetector {
  EdgeDetector._();

  static const int _maxStillDim = 340;
  static const int _maxLiveDim = 216;
  static const double _borderMargin = 0.02;
  static const double _minArea = 0.10;
  static const double _maxArea = 0.85;
  static const double _minAngleDeg = 60.0;
  static const double _maxAngleDeg = 120.0;
  static const double _minConfidence = 0.52;

  /// Detects a document quadrilateral from an encoded image buffer (JPG/PNG/WebP).
  static EdgeDetectionResult detectFromBytes(Uint8List bytes) {
    final decoded = img.decodeImage(bytes);
    if (decoded == null) return EdgeDetectionResult.none;
    return detectFromImage(decoded);
  }

  /// Detects a document quadrilateral from a decoded [img.Image].
  static EdgeDetectionResult detectFromImage(img.Image source) {
    final origW = source.width;
    final origH = source.height;
    if (origW < 40 || origH < 40) return EdgeDetectionResult.none;

    final maxSide = math.max(origW, origH);
    final scale = maxSide > _maxStillDim ? _maxStillDim / maxSide : 1.0;
    final w = math.max(40, (origW * scale).round());
    final h = math.max(40, (origH * scale).round());
    final work = scale < 1.0
        ? img.copyResize(source,
            width: w, height: h, interpolation: img.Interpolation.linear)
        : source;

    final n = w * h;
    final r = Float32List(n);
    final g = Float32List(n);
    final b = Float32List(n);

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = work.getPixel(x, y);
        final i = y * w + x;
        r[i] = p.r.toDouble();
        g[i] = p.g.toDouble();
        b[i] = p.b.toDouble();
      }
    }

    return _detectFromThreeChannels(r, g, b, w, h);
  }

  /// Detects a document quadrilateral from Android CameraX YUV420 planes using
  /// luminance (Y) AND chroma (U, V) converted to RGB so colored books on
  /// similar-brightness carpets produce sharp multi-channel edges.
  static EdgeDetectionResult detectFromYuv420({
    required Uint8List yBytes,
    required Uint8List uBytes,
    required Uint8List vBytes,
    required int width,
    required int height,
    required int yRowStride,
    required int uvRowStride,
    required int uvPixelStride,
    int rotationQuarterTurns = 0,
  }) {
    final maxSide = math.max(width, height);
    final step = math.max(1, (maxSide / _maxLiveDim).ceil());
    final sw = width ~/ step;
    final sh = height ~/ step;
    if (sw < 40 || sh < 40) return EdgeDetectionResult.none;

    final turns = ((rotationQuarterTurns % 4) + 4) % 4;
    final outW = (turns == 1 || turns == 3) ? sh : sw;
    final outH = (turns == 1 || turns == 3) ? sw : sh;
    final n = outW * outH;
    final cR = Float32List(n);
    final cG = Float32List(n);
    final cB = Float32List(n);

    for (int sy = 0; sy < sh; sy++) {
      final srcY = sy * step;
      final yOff = srcY * yRowStride;
      final uvY = srcY >> 1;
      final uvOff = uvY * uvRowStride;

      for (int sx = 0; sx < sw; sx++) {
        final srcX = sx * step;
        final yi = yOff + srcX;
        final uvi = uvOff + (srcX >> 1) * uvPixelStride;

        final yVal = yi < yBytes.length ? yBytes[yi].toDouble() : 0.0;
        final uVal = (uvi < uBytes.length ? uBytes[uvi].toDouble() : 128.0) - 128.0;
        final vVal = (uvi < vBytes.length ? vBytes[uvi].toDouble() : 128.0) - 128.0;

        // BT.601 YUV -> RGB (boost chroma slightly to emphasize color boundaries).
        final rr = (yVal + 1.402 * vVal).clamp(0.0, 255.0);
        final gg = (yVal - 0.344136 * uVal - 0.714136 * vVal).clamp(0.0, 255.0);
        final bb = (yVal + 1.772 * uVal).clamp(0.0, 255.0);

        int dx, dy;
        switch (turns) {
          case 1: // 90 deg CW
            dx = sh - 1 - sy;
            dy = sx;
            break;
          case 2: // 180 deg
            dx = sw - 1 - sx;
            dy = sh - 1 - sy;
            break;
          case 3: // 270 deg CW
            dx = sy;
            dy = sw - 1 - sx;
            break;
          default:
            dx = sx;
            dy = sy;
        }
        final oi = dy * outW + dx;
        cR[oi] = rr;
        cG[oi] = gg;
        cB[oi] = bb;
      }
    }

    return _detectFromThreeChannels(cR, cG, cB, outW, outH);
  }

  /// Backward-compatible grayscale-only detector (delegates to 3-channel pipeline).
  static EdgeDetectionResult detectFromLumaPlane({
    required Uint8List yBytes,
    required int width,
    required int height,
    required int rowStride,
    int rotationQuarterTurns = 0,
  }) {
    final dummyUv = Uint8List(math.max(1, (width ~/ 2) * (height ~/ 2)))
      ..fillRange(0, math.max(1, (width ~/ 2) * (height ~/ 2)), 128);
    return detectFromYuv420(
      yBytes: yBytes,
      uBytes: dummyUv,
      vBytes: dummyUv,
      width: width,
      height: height,
      yRowStride: rowStride,
      uvRowStride: math.max(1, width ~/ 2),
      uvPixelStride: 1,
      rotationQuarterTurns: rotationQuarterTurns,
    );
  }

  /// Exponential Moving Average (EMA) smoothing between previous and newly detected quads.
  static QuadPoints smoothQuad(
    QuadPoints previous,
    QuadPoints current, {
    double alpha = 0.35,
  }) {
    PointF lerp(PointF a, PointF b) => PointF(
          a.x * (1.0 - alpha) + b.x * alpha,
          a.y * (1.0 - alpha) + b.y * alpha,
        ).clamped();
    return QuadPoints(
      topLeft: lerp(previous.topLeft, current.topLeft),
      topRight: lerp(previous.topRight, current.topRight),
      bottomRight: lerp(previous.bottomRight, current.bottomRight),
      bottomLeft: lerp(previous.bottomLeft, current.bottomLeft),
    );
  }

  /// Maximum Euclidean corner distance between two normalized quads.
  static double maxCornerDistance(QuadPoints a, QuadPoints b) {
    final la = a.asList();
    final lb = b.asList();
    double maxD = 0.0;
    for (int i = 0; i < 4; i++) {
      final dx = la[i].x - lb[i].x;
      final dy = la[i].y - lb[i].y;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d > maxD) maxD = d;
    }
    return maxD;
  }

  /// Checks whether two detected quads are spatially stable (for auto-capture).
  static bool isQuadStable(
    QuadPoints a,
    QuadPoints b, {
    double maxCornerDelta = 0.032,
  }) {
    return maxCornerDistance(a, b) <= maxCornerDelta;
  }

  /// Maps a normalized `[0..1]` quad coordinate from an upright camera image of
  /// aspect ratio [imageAspectRatio] (`width / height`) into a container of size
  /// [viewportSize] rendered with `BoxFit.cover`.
  static PointF mapPointToCoverViewport(
    PointF point,
    double imageAspectRatio,
    SizeLike viewportSize,
  ) {
    final vw = viewportSize.width;
    final vh = viewportSize.height;
    final viewAspect = vw / vh;

    double drawW, drawH;
    if (imageAspectRatio > viewAspect) {
      // Image is wider than viewport: fills height, crops left/right.
      drawH = vh;
      drawW = vh * imageAspectRatio;
    } else {
      // Image is taller than viewport: fills width, crops top/bottom.
      drawW = vw;
      drawH = vw / imageAspectRatio;
    }

    final offX = (vw - drawW) * 0.5;
    final offY = (vh - drawH) * 0.5;
    return PointF(offX + point.x * drawW, offY + point.y * drawH);
  }

  // ---- Core 3-channel detection pipeline ----

  static EdgeDetectionResult _detectFromThreeChannels(
    Float32List ch0,
    Float32List ch1,
    Float32List ch2,
    int w,
    int h,
  ) {
    // 1. Suppress fine background textures (carpet weave, fabric grain, paper print)
    //    with edge-preserving 3x3 median + Gaussian smoothing per channel.
    final s0 = _smoothChannel(ch0, w, h);
    final s1 = _smoothChannel(ch1, w, h);
    final s2 = _smoothChannel(ch2, w, h);

    // 2. Multi-channel Sobel: take max-magnitude channel gradient & direction per pixel.
    final n = w * h;
    final mag = Float32List(n);
    final gx = Float32List(n);
    final gy = Float32List(n);

    double maxMag = 0.0;
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        final idx = y * w + x;
        double bestM = -1.0;
        double bestGx = 0.0;
        double bestGy = 0.0;

        for (final ch in [s0, s1, s2]) {
          final tl = ch[(y - 1) * w + (x - 1)];
          final tc = ch[(y - 1) * w + x];
          final tr = ch[(y - 1) * w + (x + 1)];
          final ml = ch[y * w + (x - 1)];
          final mr = ch[y * w + (x + 1)];
          final bl = ch[(y + 1) * w + (x - 1)];
          final bc = ch[(y + 1) * w + x];
          final br = ch[(y + 1) * w + (x + 1)];
          final cx = -tl + tr - 2.0 * ml + 2.0 * mr - bl + br;
          final cy = -tl - 2.0 * tc - tr + bl + 2.0 * bc + br;
          final m = math.sqrt(cx * cx + cy * cy);
          if (m > bestM) {
            bestM = m;
            bestGx = cx;
            bestGy = cy;
          }
        }

        mag[idx] = bestM;
        gx[idx] = bestGx;
        gy[idx] = bestGy;
        if (bestM > maxMag) maxMag = bestM;
      }
    }

    if (maxMag < 28.0) return EdgeDetectionResult.none;

    // 3. Canny-style Non-Maximum Suppression -> thin 1px ridge edges.
    final nms = _nonMaxSuppression(mag, gx, gy, w, h);

    // 4. Adaptive hysteresis thresholds from NMS edge magnitude distribution.
    final thresholds = _computeHysteresisThresholds(nms, maxMag);
    final edges = _hysteresisThreshold(nms, w, h, thresholds.$1, thresholds.$2);

    // Bridge 1-2px edge gaps via light morphological close and clean isolated noise pixels.
    final closed = _morphClose3x3(edges, w, h);

    // Collect candidates from two independent strategies.
    EdgeDetectionResult best = EdgeDetectionResult.none;

    // Strategy A: Gradient-orientation-weighted Hough line intersection.
    // Robust against textured carpets, wood grain, shadows, and broken edge loops!
    final houghCandidate = _detectByOrientedHough(nms, gx, gy, mag, maxMag, w, h);
    if (houghCandidate != null && houghCandidate.confidence > best.confidence) {
      best = houghCandidate;
    }

    // Strategy B: Individual connected-component outer contour + approxPolyDP.
    final contourCandidate =
        _detectByComponentContours(closed, gx, gy, mag, maxMag, w, h);
    if (contourCandidate != null &&
        contourCandidate.confidence > best.confidence) {
      best = contourCandidate;
    }

    if (!best.foundDocument || best.confidence < _minConfidence) {
      return EdgeDetectionResult.none;
    }
    return best;
  }

  /// 3x3 median filter (suppresses carpet/grain speckle without blurring straight edges)
  /// followed by 2 light 3x3 Gaussian passes (suppresses mid-frequency weave).
  static Float32List _smoothChannel(Float32List src, int w, int h) {
    final med = _median3x3(src, w, h);
    final g1 = _gaussian3x3(med, w, h);
    return _gaussian3x3(g1, w, h);
  }

  static Float32List _median3x3(Float32List src, int w, int h) {
    final dst = Float32List(w * h);
    final win = Float32List(9);
    for (int y = 0; y < h; y++) {
      final ym = y > 0 ? y - 1 : 0;
      final yp = y < h - 1 ? y + 1 : h - 1;
      for (int x = 0; x < w; x++) {
        final xm = x > 0 ? x - 1 : 0;
        final xp = x < w - 1 ? x + 1 : w - 1;
        win[0] = src[ym * w + xm];
        win[1] = src[ym * w + x];
        win[2] = src[ym * w + xp];
        win[3] = src[y * w + xm];
        win[4] = src[y * w + x];
        win[5] = src[y * w + xp];
        win[6] = src[yp * w + xm];
        win[7] = src[yp * w + x];
        win[8] = src[yp * w + xp];
        // Insertion sort 9 elements (faster than Dart List.sort for small fixed arrays).
        for (int i = 1; i < 9; i++) {
          final key = win[i];
          int j = i - 1;
          while (j >= 0 && win[j] > key) {
            win[j + 1] = win[j];
            j--;
          }
          win[j + 1] = key;
        }
        dst[y * w + x] = win[4];
      }
    }
    return dst;
  }

  static Float32List _gaussian3x3(Float32List src, int w, int h) {
    final dst = Float32List(w * h);
    for (int y = 0; y < h; y++) {
      final ym = y > 0 ? y - 1 : 0;
      final yp = y < h - 1 ? y + 1 : h - 1;
      for (int x = 0; x < w; x++) {
        final xm = x > 0 ? x - 1 : 0;
        final xp = x < w - 1 ? x + 1 : w - 1;
        dst[y * w + x] = (src[ym * w + xm] +
                2.0 * src[ym * w + x] +
                src[ym * w + xp] +
                2.0 * src[y * w + xm] +
                4.0 * src[y * w + x] +
                2.0 * src[y * w + xp] +
                src[yp * w + xm] +
                2.0 * src[yp * w + x] +
                src[yp * w + xp]) *
            (1.0 / 16.0);
      }
    }
    return dst;
  }

  static Float32List _nonMaxSuppression(
    Float32List mag,
    Float32List gx,
    Float32List gy,
    int w,
    int h,
  ) {
    final out = Float32List(w * h);
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        final idx = y * w + x;
        final m = mag[idx];
        if (m < 1e-3) continue;

        final angle = math.atan2(gy[idx], gx[idx]) * 180.0 / math.pi;
        final a = angle < 0 ? angle + 180.0 : angle;

        double m1, m2;
        if (a < 22.5 || a >= 157.5) {
          m1 = mag[idx - 1];
          m2 = mag[idx + 1];
        } else if (a < 67.5) {
          m1 = mag[(y - 1) * w + (x + 1)];
          m2 = mag[(y + 1) * w + (x - 1)];
        } else if (a < 112.5) {
          m1 = mag[(y - 1) * w + x];
          m2 = mag[(y + 1) * w + x];
        } else {
          m1 = mag[(y - 1) * w + (x - 1)];
          m2 = mag[(y + 1) * w + (x + 1)];
        }

        if (m >= m1 && m >= m2) {
          out[idx] = m;
        }
      }
    }
    return out;
  }

  static (double, double) _computeHysteresisThresholds(
    Float32List nms,
    double maxMag,
  ) {
    const numBins = 128;
    final hist = Int32List(numBins);
    int nonZero = 0;
    for (int i = 0; i < nms.length; i++) {
      final v = nms[i];
      if (v <= 8.0) continue;
      final b = ((v / maxMag) * (numBins - 1)).round().clamp(0, numBins - 1);
      hist[b]++;
      nonZero++;
    }
    if (nonZero < 40) return (maxMag * 0.25, maxMag * 0.12);

    // Use 82nd percentile of significant ridge pixels as high threshold.
    final target = (nonZero * 0.82).round();
    int acc = 0;
    double high = maxMag * 0.22;
    for (int b = 0; b < numBins; b++) {
      acc += hist[b];
      if (acc >= target) {
        high = (b / (numBins - 1)) * maxMag;
        break;
      }
    }
    high = high.clamp(math.max(22.0, maxMag * 0.14), maxMag * 0.55);
    final low = math.max(12.0, high * 0.42);
    return (high, low);
  }

  static Uint8List _hysteresisThreshold(
    Float32List nms,
    int w,
    int h,
    double high,
    double low,
  ) {
    final n = w * h;
    final out = Uint8List(n);
    final queue = Int32List(n);
    int tail = 0;

    for (int y = 2; y < h - 2; y++) {
      for (int x = 2; x < w - 2; x++) {
        final idx = y * w + x;
        if (nms[idx] >= high) {
          out[idx] = 1;
          queue[tail++] = idx;
        }
      }
    }

    int head = 0;
    while (head < tail) {
      final idx = queue[head++];
      final cx = idx % w;
      final cy = idx ~/ w;
      for (int dy = -1; dy <= 1; dy++) {
        final ny = cy + dy;
        if (ny < 2 || ny >= h - 2) continue;
        for (int dx = -1; dx <= 1; dx++) {
          if (dx == 0 && dy == 0) continue;
          final nx = cx + dx;
          if (nx < 2 || nx >= w - 2) continue;
          final ni = ny * w + nx;
          if (out[ni] == 0 && nms[ni] >= low) {
            out[ni] = 1;
            queue[tail++] = ni;
          }
        }
      }
    }
    return out;
  }

  static Uint8List _morphClose3x3(Uint8List src, int w, int h) {
    final dil = Uint8List(w * h);
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        final idx = y * w + x;
        if (src[idx] == 1) {
          dil[idx] = 1;
          continue;
        }
        if (src[idx - 1] == 1 ||
            src[idx + 1] == 1 ||
            src[idx - w] == 1 ||
            src[idx + w] == 1) {
          dil[idx] = 1;
        }
      }
    }
    final ero = Uint8List(w * h);
    for (int y = 1; y < h - 1; y++) {
      for (int x = 1; x < w - 1; x++) {
        final idx = y * w + x;
        if (dil[idx] == 1 &&
            dil[idx - 1] == 1 &&
            dil[idx + 1] == 1 &&
            dil[idx - w] == 1 &&
            dil[idx + w] == 1) {
          ero[idx] = 1;
        }
      }
    }
    return ero;
  }

  // ---- Strategy A: Gradient-orientation-weighted Hough line intersections ----

  static EdgeDetectionResult? _detectByOrientedHough(
    Float32List nms,
    Float32List gx,
    Float32List gy,
    Float32List mag,
    double maxMag,
    int w,
    int h,
  ) {
    const int thetaBins = 90; // 2-degree resolution across [0, 180)
    const double rhoStep = 2.0;
    final halfDiag = math.sqrt((w * w + h * h).toDouble()) * 0.5;
    final rhoBins = ((halfDiag * 2.0) / rhoStep).ceil() + 2;
    final accum = Float32List(thetaBins * rhoBins);

    final cosLut = Float64List(thetaBins);
    final sinLut = Float64List(thetaBins);
    for (int t = 0; t < thetaBins; t++) {
      final rad = t * (math.pi / thetaBins);
      cosLut[t] = math.cos(rad);
      sinLut[t] = math.sin(rad);
    }

    final cx = w * 0.5;
    final cy = h * 0.5;
    final voteMin = math.max(18.0, maxMag * 0.16);
    final marginX = (w * _borderMargin).ceil() + 1;
    final marginY = (h * _borderMargin).ceil() + 1;

    for (int y = marginY; y < h - marginY; y++) {
      for (int x = marginX; x < w - marginX; x++) {
        final idx = y * w + x;
        final m = nms[idx];
        if (m < voteMin) continue;

        // Only vote along theta bins matching the pixel's gradient normal (+-6 deg).
        double gradAngle = math.atan2(gy[idx], gx[idx]);
        if (gradAngle < 0) gradAngle += math.pi;
        if (gradAngle >= math.pi) gradAngle -= math.pi;

        final centerBin =
            (gradAngle * (thetaBins / math.pi)).round() % thetaBins;
        final weight = math.min(1.0, m / (maxMag * 0.45));
        final px = x - cx;
        final py = y - cy;

        for (int dt = -3; dt <= 3; dt++) {
          final tb = (centerBin + dt + thetaBins) % thetaBins;
          final rho = px * cosLut[tb] + py * sinLut[tb];
          final rb = ((rho + halfDiag) / rhoStep).round();
          if (rb >= 0 && rb < rhoBins) {
            accum[tb * rhoBins + rb] += weight * (dt == 0 ? 1.0 : 0.65);
          }
        }
      }
    }

    // Non-max suppression in (theta, rho) accumulator to keep top 14 dominant lines.
    final lines = <_HoughLine>[];
    final minVotes = math.min(w, h) * 0.14;
    for (int t = 0; t < thetaBins; t++) {
      for (int r = 2; r < rhoBins - 2; r++) {
        final v = accum[t * rhoBins + r];
        if (v < minVotes) continue;

        bool isPeak = true;
        for (int dt = -3; dt <= 3 && isPeak; dt++) {
          final nt = (t + dt + thetaBins) % thetaBins;
          for (int dr = -5; dr <= 5; dr++) {
            if (dt == 0 && dr == 0) continue;
            final nr = r + dr;
            if (nr < 0 || nr >= rhoBins) continue;
            if (accum[nt * rhoBins + nr] > v) {
              isPeak = false;
              break;
            }
          }
        }
        if (isPeak) {
          final theta = t * (math.pi / thetaBins);
          final rho = r * rhoStep - halfDiag;
          lines.add(_HoughLine(theta, rho, v));
        }
      }
    }

    if (lines.length < 4) return null;
    lines.sort((a, b) => b.votes.compareTo(a.votes));
    final top = lines.length > 14 ? lines.sublist(0, 14) : lines;

    // Try all roughly-rectangular 4-line combinations (two pairs of near-parallel lines
    // roughly perpendicular to each other).
    EdgeDetectionResult? best;
    for (int i = 0; i < top.length; i++) {
      for (int j = i + 1; j < top.length; j++) {
        if (_angleDiffDeg(top[i].theta, top[j].theta) > 22.0) continue;
        if ((top[i].rho - top[j].rho).abs() < math.min(w, h) * 0.20) continue;

        final refAngle = top[i].theta;
        for (int k = 0; k < top.length; k++) {
          if (k == i || k == j) continue;
          final perpDiff = _angleDiffDeg(refAngle, top[k].theta);
          if ((perpDiff - 90.0).abs() > 26.0) continue;

          for (int l = k + 1; l < top.length; l++) {
            if (l == i || l == j) continue;
            if (_angleDiffDeg(top[k].theta, top[l].theta) > 22.0) continue;
            if ((top[k].rho - top[l].rho).abs() < math.min(w, h) * 0.20) {
              continue;
            }

            final p1 = _intersectLines(top[i], top[k], cx, cy);
            final p2 = _intersectLines(top[i], top[l], cx, cy);
            final p3 = _intersectLines(top[j], top[l], cx, cy);
            final p4 = _intersectLines(top[j], top[k], cx, cy);
            if (p1 == null || p2 == null || p3 == null || p4 == null) continue;

            final normPts = [p1, p2, p3, p4]
                .map((p) => _Pt(p.x / (w - 1), p.y / (h - 1)))
                .toList();
            final cand = _scoreCandidate(normPts, gx, gy, mag, maxMag, w, h);
            if (cand != null &&
                (best == null || cand.confidence > best.confidence)) {
              best = cand;
            }
          }
        }
      }
    }
    return best;
  }

  static double _angleDiffDeg(double a, double b) {
    final diff = (a - b).abs() % math.pi;
    final minDiff = math.min(diff, math.pi - diff);
    return minDiff * 180.0 / math.pi;
  }

  static _Pt? _intersectLines(
    _HoughLine l1,
    _HoughLine l2,
    double cx,
    double cy,
  ) {
    final c1 = math.cos(l1.theta), s1 = math.sin(l1.theta);
    final c2 = math.cos(l2.theta), s2 = math.sin(l2.theta);
    final det = c1 * s2 - c2 * s1;
    if (det.abs() < 0.2) return null;
    final x = (l1.rho * s2 - l2.rho * s1) / det + cx;
    final y = (c1 * l2.rho - c2 * l1.rho) / det + cy;
    return _Pt(x, y);
  }

  // ---- Strategy B: Individual Connected-Component Contour + approxPolyDP ----

  static EdgeDetectionResult? _detectByComponentContours(
    Uint8List edges,
    Float32List gx,
    Float32List gy,
    Float32List mag,
    double maxMag,
    int w,
    int h,
  ) {
    final n = w * h;
    final visited = Uint8List(n);
    final queue = Int32List(n);
    final minCompPixels = math.max(30, (math.min(w, h) * 0.45).round());

    EdgeDetectionResult? best;

    for (int sy = 2; sy < h - 2; sy++) {
      for (int sx = 2; sx < w - 2; sx++) {
        final start = sy * w + sx;
        if (edges[start] == 0 || visited[start] == 1) continue;

        int head = 0, tail = 0;
        queue[tail++] = start;
        visited[start] = 1;
        int minX = sx, maxX = sx, minY = sy, maxY = sy;

        while (head < tail) {
          final idx = queue[head++];
          final x = idx % w;
          final y = idx ~/ w;
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;

          for (int dy = -1; dy <= 1; dy++) {
            final ny = y + dy;
            if (ny < 2 || ny >= h - 2) continue;
            for (int dx = -1; dx <= 1; dx++) {
              if (dx == 0 && dy == 0) continue;
              final nx = x + dx;
              if (nx < 2 || nx >= w - 2) continue;
              final ni = ny * w + nx;
              if (edges[ni] == 1 && visited[ni] == 0) {
                visited[ni] = 1;
                queue[tail++] = ni;
              }
            }
          }
        }

        if (tail < minCompPixels) continue;
        final bw = maxX - minX + 1;
        final bh = maxY - minY + 1;
        if (bw < w * 0.18 || bh < h * 0.18) continue;

        final compPts = List<_Pt>.generate(
          tail,
          (i) => _Pt((queue[i] % w).toDouble(), (queue[i] ~/ w).toDouble()),
        );

        // Compute hull ONLY for this single connected component, then run approxPolyDP!
        final hull = _convexHull(compPts);
        if (hull.length < 4) continue;

        final perimeter = _closedPerimeter(hull);
        List<_Pt>? approx;
        for (final epsFrac in const [0.02, 0.03, 0.04, 0.055, 0.075]) {
          final poly = _approxClosedPolyDP(hull, perimeter * epsFrac);
          if (poly.length == 4) {
            approx = poly;
            break;
          }
        }
        approx ??= _reducePolygonToQuad(hull);
        if (approx.length != 4) continue;

        final normPts =
            approx.map((p) => _Pt(p.x / (w - 1), p.y / (h - 1))).toList();
        final cand = _scoreCandidate(normPts, gx, gy, mag, maxMag, w, h);
        if (cand != null &&
            (best == null || cand.confidence > best.confidence)) {
          best = cand;
        }
      }
    }

    return best;
  }

  static double _closedPerimeter(List<_Pt> poly) {
    double sum = 0.0;
    for (int i = 0; i < poly.length; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final dx = b.x - a.x;
      final dy = b.y - a.y;
      sum += math.sqrt(dx * dx + dy * dy);
    }
    return sum;
  }

  /// Ramer-Douglas-Peucker simplification for a closed convex contour.
  static List<_Pt> _approxClosedPolyDP(List<_Pt> closed, double epsilon) {
    if (closed.length <= 4) return closed;
    // Split closed loop at the two most distant vertices.
    int a = 0, b = 1;
    double bestDist2 = -1;
    for (int i = 0; i < closed.length; i++) {
      for (int j = i + 1; j < closed.length; j++) {
        final dx = closed[i].x - closed[j].x;
        final dy = closed[i].y - closed[j].y;
        final d2 = dx * dx + dy * dy;
        if (d2 > bestDist2) {
          bestDist2 = d2;
          a = i;
          b = j;
        }
      }
    }
    final chain1 = closed.sublist(a, b + 1);
    final chain2 = [...closed.sublist(b), ...closed.sublist(0, a + 1)];
    final r1 = _rdpOpen(chain1, epsilon);
    final r2 = _rdpOpen(chain2, epsilon);
    return [...r1.sublist(0, r1.length - 1), ...r2.sublist(0, r2.length - 1)];
  }

  static List<_Pt> _rdpOpen(List<_Pt> pts, double epsilon) {
    if (pts.length <= 2) return pts;
    double maxDist = 0.0;
    int maxIdx = 0;
    final start = pts.first;
    final end = pts.last;
    for (int i = 1; i < pts.length - 1; i++) {
      final d = _perpDistance(pts[i], start, end);
      if (d > maxDist) {
        maxDist = d;
        maxIdx = i;
      }
    }
    if (maxDist > epsilon) {
      final left = _rdpOpen(pts.sublist(0, maxIdx + 1), epsilon);
      final right = _rdpOpen(pts.sublist(maxIdx), epsilon);
      return [...left.sublist(0, left.length - 1), ...right];
    }
    return [start, end];
  }

  static double _perpDistance(_Pt p, _Pt a, _Pt b) {
    final dx = b.x - a.x;
    final dy = b.y - a.y;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 1e-6) {
      return math.sqrt((p.x - a.x) * (p.x - a.x) + (p.y - a.y) * (p.y - a.y));
    }
    return ((p.x - a.x) * dy - (p.y - a.y) * dx).abs() / len;
  }

  static List<_Pt> _convexHull(List<_Pt> input) {
    final pts = List<_Pt>.from(input)
      ..sort((a, b) {
        final c = a.x.compareTo(b.x);
        return c != 0 ? c : a.y.compareTo(b.y);
      });
    double cross(_Pt o, _Pt a, _Pt b) =>
        (a.x - o.x) * (b.y - o.y) - (a.y - o.y) * (b.x - o.x);

    final lower = <_Pt>[];
    for (final p in pts) {
      while (lower.length >= 2 &&
          cross(lower[lower.length - 2], lower.last, p) <= 0) {
        lower.removeLast();
      }
      lower.add(p);
    }
    final upper = <_Pt>[];
    for (int i = pts.length - 1; i >= 0; i--) {
      final p = pts[i];
      while (upper.length >= 2 &&
          cross(upper[upper.length - 2], upper.last, p) <= 0) {
        upper.removeLast();
      }
      upper.add(p);
    }
    lower.removeLast();
    upper.removeLast();
    return [...lower, ...upper];
  }

  static List<_Pt> _reducePolygonToQuad(List<_Pt> hull) {
    final poly = List<_Pt>.from(hull);
    while (poly.length > 4) {
      int removeIdx = 0;
      double minArea = double.infinity;
      final n = poly.length;
      for (int i = 0; i < n; i++) {
        final prev = poly[(i - 1 + n) % n];
        final curr = poly[i];
        final next = poly[(i + 1) % n];
        final triArea = ((curr.x - prev.x) * (next.y - prev.y) -
                    (curr.y - prev.y) * (next.x - prev.x))
                .abs() *
            0.5;
        if (triArea < minArea) {
          minArea = triArea;
          removeIdx = i;
        }
      }
      poly.removeAt(removeIdx);
    }
    return poly;
  }

  // ---- Strict Geometry + Normal-Aligned Perimeter Scoring ----

  static EdgeDetectionResult? _scoreCandidate(
    List<_Pt> rawNormPts,
    Float32List gx,
    Float32List gy,
    Float32List mag,
    double maxMag,
    int w,
    int h,
  ) {
    // Reject out-of-frame or border-hugging quads (<= 2% or >= 98% on any side!).
    for (final p in rawNormPts) {
      if (p.x <= _borderMargin ||
          p.x >= 1.0 - _borderMargin ||
          p.y <= _borderMargin ||
          p.y >= 1.0 - _borderMargin) {
        return null;
      }
    }

    final quad = _orderQuad(rawNormPts);
    if (quad == null) return null;

    final area = quad.area;
    if (area < _minArea || area > _maxArea) return null;

    if (!_isStrictlyConvexWithValidAngles(quad)) return null;

    // Score orientation-aligned gradient support along all 4 sides individually.
    final pts = quad.asList();
    const samples = 28;
    final sideScores = List<double>.filled(4, 0.0);
    final normThreshold = math.max(18.0, maxMag * 0.22);

    for (int e = 0; e < 4; e++) {
      final a = pts[e];
      final b = pts[(e + 1) % 4];
      final edx = (b.x - a.x) * (w - 1);
      final edy = (b.y - a.y) * (h - 1);
      final elen = math.sqrt(edx * edx + edy * edy);
      if (elen < 10.0) return null;
      // Unit normal perpendicular to this edge segment.
      final nx = -edy / elen;
      final ny = edx / elen;

      int hits = 0;
      double strengthSum = 0.0;
      for (int s = 1; s < samples; s++) {
        final t = s / samples;
        final sx = ((a.x + (b.x - a.x) * t) * (w - 1)).round();
        final sy = ((a.y + (b.y - a.y) * t) * (h - 1)).round();

        double bestAligned = 0.0;
        for (int dy = -2; dy <= 2; dy++) {
          final yy = sy + dy;
          if (yy < 1 || yy >= h - 1) continue;
          for (int dx = -2; dx <= 2; dx++) {
            final xx = sx + dx;
            if (xx < 1 || xx >= w - 1) continue;
            final idx = yy * w + xx;
            final m = mag[idx];
            if (m < normThreshold * 0.5) continue;
            // Dot product with edge normal rejects crossing carpet lines!
            final align = ((gx[idx] * nx + gy[idx] * ny).abs()) / m;
            if (align > 0.72) {
              final alignedStrength = m * align;
              if (alignedStrength > bestAligned) bestAligned = alignedStrength;
            }
          }
        }
        if (bestAligned >= normThreshold) {
          hits++;
          strengthSum += math.min(1.0, bestAligned / (maxMag * 0.42));
        }
      }
      final hitFrac = hits / (samples - 1);
      final avgStr = hits > 0 ? strengthSum / (samples - 1) : 0.0;
      sideScores[e] = (hitFrac * 0.72 + avgStr * 0.28).clamp(0.0, 1.0);
    }

    final minSide = sideScores.reduce(math.min);
    final meanSide = sideScores.reduce((a, b) => a + b) / 4.0;

    // Require ALL 4 edges to have real normal-aligned evidence (kills 3-sided carpet boxes!).
    if (minSide < 0.34 || meanSide < 0.50) return null;

    final angleScore = _rectangularityScore(quad);
    final areaScore = ((area - _minArea) / (_maxArea - _minArea)).clamp(0.0, 1.0);
    final confidence =
        (meanSide * 0.50 + minSide * 0.25 + angleScore * 0.15 + areaScore * 0.10)
            .clamp(0.0, 1.0);

    return EdgeDetectionResult(
      quad: quad,
      confidence: confidence,
      foundDocument: confidence >= _minConfidence,
    );
  }

  static QuadPoints? _orderQuad(List<_Pt> pts) {
    if (pts.length != 4) return null;
    double cx = 0, cy = 0;
    for (final p in pts) {
      cx += p.x;
      cy += p.y;
    }
    cx /= 4;
    cy /= 4;

    final sorted = List<_Pt>.from(pts)
      ..sort((a, b) => math
          .atan2(a.y - cy, a.x - cx)
          .compareTo(math.atan2(b.y - cy, b.x - cx)));

    int tlIdx = 0;
    double minSum = double.infinity;
    for (int i = 0; i < 4; i++) {
      final s = sorted[i].x + sorted[i].y;
      if (s < minSum) {
        minSum = s;
        tlIdx = i;
      }
    }

    return QuadPoints(
      topLeft: PointF(sorted[tlIdx].x, sorted[tlIdx].y),
      topRight: PointF(sorted[(tlIdx + 1) % 4].x, sorted[(tlIdx + 1) % 4].y),
      bottomRight: PointF(sorted[(tlIdx + 2) % 4].x, sorted[(tlIdx + 2) % 4].y),
      bottomLeft: PointF(sorted[(tlIdx + 3) % 4].x, sorted[(tlIdx + 3) % 4].y),
    );
  }

  static bool _isStrictlyConvexWithValidAngles(QuadPoints q) {
    final pts = q.asList();
    double? sign;
    for (int i = 0; i < 4; i++) {
      final prev = pts[(i + 3) % 4];
      final curr = pts[i];
      final next = pts[(i + 1) % 4];

      final v1x = prev.x - curr.x;
      final v1y = prev.y - curr.y;
      final v2x = next.x - curr.x;
      final v2y = next.y - curr.y;
      final len1 = math.sqrt(v1x * v1x + v1y * v1y);
      final len2 = math.sqrt(v2x * v2x + v2y * v2y);
      if (len1 < 0.12 || len2 < 0.12) return false;

      final cross = v1x * v2y - v1y * v2x;
      if (cross.abs() < 1e-4) return false;
      if (sign == null) {
        sign = cross;
      } else if (cross * sign <= 0) {
        return false; // concave
      }

      final cosAngle = ((v1x * v2x + v1y * v2y) / (len1 * len2)).clamp(-1.0, 1.0);
      final deg = math.acos(cosAngle) * 180.0 / math.pi;
      if (deg < _minAngleDeg || deg > _maxAngleDeg) return false;
    }
    return true;
  }

  static double _rectangularityScore(QuadPoints q) {
    final pts = q.asList();
    double errorSum = 0.0;
    for (int i = 0; i < 4; i++) {
      final prev = pts[(i + 3) % 4];
      final curr = pts[i];
      final next = pts[(i + 1) % 4];
      final v1x = prev.x - curr.x;
      final v1y = prev.y - curr.y;
      final v2x = next.x - curr.x;
      final v2y = next.y - curr.y;
      final len1 = math.sqrt(v1x * v1x + v1y * v1y);
      final len2 = math.sqrt(v2x * v2x + v2y * v2y);
      if (len1 < 1e-4 || len2 < 1e-4) return 0.0;
      final cosAngle = ((v1x * v2x + v1y * v2y) / (len1 * len2)).clamp(-1.0, 1.0);
      errorSum += cosAngle.abs();
    }
    return (1.0 - errorSum / 2.0).clamp(0.0, 1.0);
  }
}

/// Minimal pure-Dart size struct so [EdgeDetector.mapPointToCoverViewport]
/// works in headless tests without depending on `dart:ui`.
class SizeLike {
  final double width;
  final double height;
  const SizeLike(this.width, this.height);
}
