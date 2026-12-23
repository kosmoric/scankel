import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../models/filter_params.dart';

/// Pure-Dart offline document enhancement filters with O(W*H) integral-image
/// illumination correction, adaptive thresholding, sharpening, and rotation.
class ImageFilters {
  ImageFilters._();

  /// Applies rotation, enhancement filter, and manual sliders to [source].
  static img.Image apply(img.Image source, FilterParams params) {
    var result = img.Image.from(source);

    // 1. Apply 90-degree clockwise rotations first.
    final turns = ((params.quarterTurns % 4) + 4) % 4;
    if (turns != 0) {
      result = img.copyRotate(result, angle: turns * 90);
    }

    // 2. Apply selected preset document filter.
    switch (params.filter) {
      case DocumentFilter.original:
        break;
      case DocumentFilter.magicColor:
        result = _applyMagicColor(result);
        break;
      case DocumentFilter.crispBw:
        result = _applyCrispBlackAndWhite(result);
        break;
      case DocumentFilter.grayscale:
        result = _applyGrayscaleAutoLevels(result);
        break;
      case DocumentFilter.shadowRemoval:
        result = _applyShadowRemoval(result);
        break;
    }

    // 3. Apply manual Brightness (-100..+100) and Contrast (-100..+100).
    if (params.brightness.abs() > 0.01 || params.contrast.abs() > 0.01) {
      result = _applyBrightnessContrast(
        result,
        brightness: params.brightness,
        contrast: params.contrast,
      );
    }

    // 4. Apply manual Sharpness (0..100) via unsharp mask.
    if (params.sharpness > 0.5) {
      result = _applyUnsharpMask(result, amount: params.sharpness / 100.0 * 1.6);
    }

    return result;
  }

  /// Computes a summed-area table (integral image) of luminance values.
  static Float64List _buildLumaIntegral(img.Image src, Uint8List? outGray) {
    final w = src.width;
    final h = src.height;
    final stride = w + 1;
    final integral = Float64List((w + 1) * (h + 1));

    for (int y = 0; y < h; y++) {
      double rowSum = 0;
      for (int x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        final luma = 0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b;
        if (outGray != null) {
          outGray[y * w + x] = luma.round().clamp(0, 255);
        }
        rowSum += luma;
        integral[(y + 1) * stride + (x + 1)] = integral[y * stride + (x + 1)] + rowSum;
      }
    }
    return integral;
  }

  static double _boxMean(
    Float64List integral,
    int w,
    int h,
    int x,
    int y,
    int radius,
  ) {
    final x0 = math.max(0, x - radius);
    final y0 = math.max(0, y - radius);
    final x1 = math.min(w - 1, x + radius);
    final y1 = math.min(h - 1, y + radius);
    final stride = w + 1;
    final count = (x1 - x0 + 1) * (y1 - y0 + 1);
    final sum = integral[(y1 + 1) * stride + (x1 + 1)] -
        integral[y0 * stride + (x1 + 1)] -
        integral[(y1 + 1) * stride + x0] +
        integral[y0 * stride + x0];
    return sum / count;
  }

  /// Magic Color: flattens uneven lighting via local background division,
  /// pushes paper near white while preserving vibrant ink & stamps, and sharpens slightly.
  static img.Image _applyMagicColor(img.Image src) {
    final w = src.width;
    final h = src.height;
    final radius = math.max(12, math.max(w, h) ~/ 18);
    final integral = _buildLumaIntegral(src, null);
    final out = img.Image(width: w, height: h, numChannels: 3);

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        final bg = math.max(45.0, _boxMean(integral, w, h, x, y, radius));
        // Normalize against local paper illumination, aiming bright regions around ~248.
        final gain = (248.0 / bg).clamp(0.85, 2.45);

        double r = p.r * gain;
        double g = p.g * gain;
        double b = p.b * gain;

        // Soft paper-white snap & dark-ink deepening curve.
        final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        final mappedLuma = _magicToneCurve(luma);
        if (luma > 1.0) {
          final lScale = mappedLuma / luma;
          r *= lScale;
          g *= lScale;
          b *= lScale;
        }

        // Gentle saturation boost so colored signatures/stamps remain crisp.
        const sat = 1.22;
        final m = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        r = m + (r - m) * sat;
        g = m + (g - m) * sat;
        b = m + (b - m) * sat;

        out.setPixelRgb(
          x,
          y,
          r.round().clamp(0, 255),
          g.round().clamp(0, 255),
          b.round().clamp(0, 255),
        );
      }
    }
    return _applyUnsharpMask(out, amount: 0.45);
  }

  static double _magicToneCurve(double v) {
    final t = (v / 255.0).clamp(0.0, 1.0);
    // Lift bright paper pixels cleanly above 0.80 to white, deepen dark ink below 0.55.
    if (t >= 0.83) return 255.0;
    if (t <= 0.14) return t * 0.55 * 255.0;
    final norm = (t - 0.14) / (0.83 - 0.14);
    final curved = norm * norm * (3.0 - 2.0 * norm); // smoothstep
    return (0.077 + curved * 0.923) * 255.0;
  }

  /// Crisp Black & White: Bradley-Roth integral-image adaptive thresholding
  /// with soft anti-aliased edge transition so text looks crisp, not jagged.
  static img.Image _applyCrispBlackAndWhite(img.Image src) {
    final w = src.width;
    final h = src.height;
    final radius = math.max(10, math.max(w, h) ~/ 30);
    final gray = Uint8List(w * h);
    final integral = _buildLumaIntegral(src, gray);
    final out = img.Image(width: w, height: h, numChannels: 3);

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final v = gray[y * w + x].toDouble();
        final mean = _boxMean(integral, w, h, x, y, radius);
        // Relative threshold with slight floor so flat white areas don't pick up noise.
        final thr = mean * 0.87 - 4.0;
        final diff = v - thr;
        int c;
        if (diff >= 10.0) {
          c = 255;
        } else if (diff <= -8.0) {
          c = 0;
        } else {
          c = (((diff + 8.0) / 18.0) * 255.0).round().clamp(0, 255);
        }
        out.setPixelRgb(x, y, c, c, c);
      }
    }
    return out;
  }

  /// Rec. 709 grayscale with 1%–99% histogram auto-levels contrast stretch.
  static img.Image _applyGrayscaleAutoLevels(img.Image src) {
    final w = src.width;
    final h = src.height;
    final gray = Uint8List(w * h);
    final hist = Int32List(256);

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        final v = (0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b).round().clamp(0, 255);
        gray[y * w + x] = v;
        hist[v]++;
      }
    }

    final total = w * h;
    int low = 0;
    int high = 255;
    int acc = 0;
    for (int i = 0; i < 256; i++) {
      acc += hist[i];
      if (acc >= total * 0.01) {
        low = i;
        break;
      }
    }
    acc = 0;
    for (int i = 255; i >= 0; i--) {
      acc += hist[i];
      if (acc >= total * 0.01) {
        high = i;
        break;
      }
    }
    final range = math.max(1, high - low);

    final out = img.Image(width: w, height: h, numChannels: 3);
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final v = (((gray[y * w + x] - low) * 255.0) / range).round().clamp(0, 255);
        out.setPixelRgb(x, y, v, v, v);
      }
    }
    return out;
  }

  /// Shadow Removal: estimates smooth local illumination envelope and divides
  /// it out while keeping natural paper tone and colors intact.
  static img.Image _applyShadowRemoval(img.Image src) {
    final w = src.width;
    final h = src.height;
    final radius = math.max(18, math.max(w, h) ~/ 12);
    final integral = _buildLumaIntegral(src, null);
    final out = img.Image(width: w, height: h, numChannels: 3);

    // Find 95th-percentile local illumination as target white level.
    double maxLocalBg = 220.0;
    final step = math.max(1, math.min(w, h) ~/ 30);
    for (int y = 0; y < h; y += step) {
      for (int x = 0; x < w; x += step) {
        final m = _boxMean(integral, w, h, x, y, radius);
        if (m > maxLocalBg) maxLocalBg = m;
      }
    }
    final target = math.min(252.0, math.max(230.0, maxLocalBg));

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        final bg = math.max(38.0, _boxMean(integral, w, h, x, y, radius));
        // Gentle gain factor to prevent amplifying dark ink patches into gray noise.
        final gain = (target / bg).clamp(0.92, 2.25);
        final r = (p.r * gain).round().clamp(0, 255);
        final g = (p.g * gain).round().clamp(0, 255);
        final b = (p.b * gain).round().clamp(0, 255);
        out.setPixelRgb(x, y, r, g, b);
      }
    }
    return out;
  }

  static img.Image _applyBrightnessContrast(
    img.Image src, {
    required double brightness,
    required double contrast,
  }) {
    final bShift = brightness * 1.25;
    final cFactor = math.pow((contrast + 100.0) / 100.0, 1.35).toDouble();
    final out = img.Image(width: src.width, height: src.height, numChannels: 3);

    for (int y = 0; y < src.height; y++) {
      for (int x = 0; x < src.width; x++) {
        final p = src.getPixel(x, y);
        final r = (((p.r - 128.0) * cFactor + 128.0) + bShift).round().clamp(0, 255);
        final g = (((p.g - 128.0) * cFactor + 128.0) + bShift).round().clamp(0, 255);
        final b = (((p.b - 128.0) * cFactor + 128.0) + bShift).round().clamp(0, 255);
        out.setPixelRgb(x, y, r, g, b);
      }
    }
    return out;
  }

  static img.Image _applyUnsharpMask(img.Image src, {required double amount}) {
    final w = src.width;
    final h = src.height;
    final out = img.Image(width: w, height: h, numChannels: 3);

    for (int y = 0; y < h; y++) {
      final ym = y > 0 ? y - 1 : 0;
      final yp = y < h - 1 ? y + 1 : h - 1;
      for (int x = 0; x < w; x++) {
        final xm = x > 0 ? x - 1 : 0;
        final xp = x < w - 1 ? x + 1 : w - 1;

        final c = src.getPixel(x, y);
        final t = src.getPixel(x, ym);
        final bo = src.getPixel(x, yp);
        final l = src.getPixel(xm, y);
        final r = src.getPixel(xp, y);

        final blurR = (c.r * 4 + t.r + bo.r + l.r + r.r) / 8.0;
        final blurG = (c.g * 4 + t.g + bo.g + l.g + r.g) / 8.0;
        final blurB = (c.b * 4 + t.b + bo.b + l.b + r.b) / 8.0;

        out.setPixelRgb(
          x,
          y,
          (c.r + (c.r - blurR) * amount).round().clamp(0, 255),
          (c.g + (c.g - blurG) * amount).round().clamp(0, 255),
          (c.b + (c.b - blurB) * amount).round().clamp(0, 255),
        );
      }
    }
    return out;
  }

  /// Removes white/light-gray paper background from an imported signature photo,
  /// returning a crisp RGBA transparent PNG image trimmed to ink bounds.
  static img.Image extractTransparentSignature(img.Image src) {
    final w = src.width;
    final h = src.height;
    final out = img.Image(width: w, height: h, numChannels: 4);

    int minX = w, minY = h, maxX = 0, maxY = 0;
    bool hasInk = false;

    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        final alpha = p.a;
        final luma = 0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b;

        if (alpha < 16) {
          out.setPixelRgba(x, y, 0, 0, 0, 0);
          continue;
        }
        // If already transparent PNG with meaningful alpha, preserve directly.
        if (alpha < 240) {
          out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), alpha.toInt());
          if (alpha > 24) {
            hasInk = true;
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
          }
          continue;
        }

        // Convert bright paper background into transparency.
        if (luma > 215) {
          out.setPixelRgba(x, y, 0, 0, 0, 0);
        } else if (luma > 165) {
          final a = (((215 - luma) / 50.0) * 255.0).round().clamp(0, 255);
          out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), a);
          if (a > 24) {
            hasInk = true;
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
          }
        } else {
          out.setPixelRgba(x, y, p.r.toInt(), p.g.toInt(), p.b.toInt(), 255);
          hasInk = true;
          if (x < minX) minX = x;
          if (y < minY) minY = y;
          if (x > maxX) maxX = x;
          if (y > maxY) maxY = y;
        }
      }
    }

    if (!hasInk || maxX <= minX || maxY <= minY) return out;
    const pad = 8;
    final cx = math.max(0, minX - pad);
    final cy = math.max(0, minY - pad);
    final cw = math.min(w - cx, (maxX - minX + 1) + pad * 2);
    final ch = math.min(h - cy, (maxY - minY + 1) + pad * 2);
    return img.copyCrop(out, x: cx, y: cy, width: cw, height: ch);
  }
}
