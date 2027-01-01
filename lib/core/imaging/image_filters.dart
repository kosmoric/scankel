import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../models/filter_params.dart';

/// Pure-Dart on-device document enhancement filters with O(W*H) integral-image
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

  /// Computes a summed-area table (integral image) of luminance values directly
  /// from flat RGB byte buffer `rgb` (`width * height * 3`).
  static Float64List _buildLumaIntegralFromRgb(
    Uint8List rgb,
    int w,
    int h,
    Uint8List? outGray,
  ) {
    final stride = w + 1;
    final integral = Float64List((w + 1) * (h + 1));

    int pIdx = 0;
    int gIdx = 0;
    for (int y = 0; y < h; y++) {
      double rowSum = 0;
      final rowBase = (y + 1) * stride;
      final prevBase = y * stride;
      for (int x = 0; x < w; x++) {
        final luma = 0.2126 * rgb[pIdx] +
            0.7152 * rgb[pIdx + 1] +
            0.0722 * rgb[pIdx + 2];
        pIdx += 3;
        if (outGray != null) {
          outGray[gIdx++] = luma.round().clamp(0, 255);
        }
        rowSum += luma;
        integral[rowBase + x + 1] = integral[prevBase + x + 1] + rowSum;
      }
    }
    return integral;
  }

  static img.Image _rgbBytesToImage(Uint8List rgb, int w, int h) =>
      img.Image.fromBytes(
        width: w,
        height: h,
        bytes: rgb.buffer,
        numChannels: 3,
        order: img.ChannelOrder.rgb,
      );

  static Uint8List _imageToRgbBytes(img.Image src) {
    if (src.numChannels == 3) {
      return src.getBytes(order: img.ChannelOrder.rgb);
    }
    final w = src.width;
    final h = src.height;
    final out = Uint8List(w * h * 3);
    int o = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        out[o++] = p.r.toInt();
        out[o++] = p.g.toInt();
        out[o++] = p.b.toInt();
      }
    }
    return out;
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

  static double _sampleBilinear(
    Float32List grid,
    int gw,
    int gh,
    double u,
    double v,
  ) {
    final fx = (u * (gw - 1)).clamp(0.0, (gw - 1).toDouble());
    final fy = (v * (gh - 1)).clamp(0.0, (gh - 1).toDouble());
    final x0 = fx.floor();
    final y0 = fy.floor();
    final x1 = x0 + 1 < gw ? x0 + 1 : gw - 1;
    final y1 = y0 + 1 < gh ? y0 + 1 : gh - 1;
    final tx = fx - x0;
    final ty = fy - y0;
    final row0 = y0 * gw;
    final row1 = y1 * gw;
    final top = grid[row0 + x0] + (grid[row0 + x1] - grid[row0 + x0]) * tx;
    final bot = grid[row1 + x0] + (grid[row1 + x1] - grid[row1 + x0]) * tx;
    return top + (bot - top) * ty;
  }

  /// Magic Color (Enhance): per-channel morphological paper-color estimation
  /// (separable dilation + box blur) with a text-preserving luminance curve
  /// that keeps thin printed/handwritten ink dark and crisp on spotless white.
  static img.Image _applyMagicColor(img.Image src) {
    final w = src.width;
    final h = src.height;
    final rgb = _imageToRgbBytes(src);

    final maxSide = math.max(w, h).toDouble();
    final scale = math.min(1.0, 240.0 / maxSide);
    final gw = math.max(24, (w * scale).round());
    final gh = math.max(24, (h * scale).round());
    final nG = gw * gh;

    final sr = Float32List(nG);
    final sg = Float32List(nG);
    final sb = Float32List(nG);
    final cellW = w / gw;
    final cellH = h / gh;
    for (int gy = 0; gy < gh; gy++) {
      final y = ((gy + 0.5) * cellH).floor().clamp(0, h - 1);
      final row = y * w * 3;
      final gRow = gy * gw;
      for (int gx = 0; gx < gw; gx++) {
        final x = ((gx + 0.5) * cellW).floor().clamp(0, w - 1);
        final i = row + x * 3;
        sr[gRow + gx] = rgb[i].toDouble();
        sg[gRow + gx] = rgb[i + 1].toDouble();
        sb[gRow + gx] = rgb[i + 2].toDouble();
      }
    }

    final dilR = math.max(4, (math.max(gw, gh) * 0.025).round());
    final tmpR = Float32List(nG);
    final tmpG = Float32List(nG);
    final tmpB = Float32List(nG);
    for (int y = 0; y < gh; y++) {
      final row = y * gw;
      for (int x = 0; x < gw; x++) {
        double mr = 0, mg = 0, mb = 0;
        final x0 = math.max(0, x - dilR);
        final x1 = math.min(gw - 1, x + dilR);
        for (int xx = x0; xx <= x1; xx++) {
          final i = row + xx;
          if (sr[i] > mr) mr = sr[i];
          if (sg[i] > mg) mg = sg[i];
          if (sb[i] > mb) mb = sb[i];
        }
        tmpR[row + x] = mr;
        tmpG[row + x] = mg;
        tmpB[row + x] = mb;
      }
    }
    final dR = Float32List(nG);
    final dG = Float32List(nG);
    final dB = Float32List(nG);
    for (int y = 0; y < gh; y++) {
      final y0 = math.max(0, y - dilR);
      final y1 = math.min(gh - 1, y + dilR);
      final row = y * gw;
      for (int x = 0; x < gw; x++) {
        double mr = 0, mg = 0, mb = 0;
        for (int yy = y0; yy <= y1; yy++) {
          final i = yy * gw + x;
          if (tmpR[i] > mr) mr = tmpR[i];
          if (tmpG[i] > mg) mg = tmpG[i];
          if (tmpB[i] > mb) mb = tmpB[i];
        }
        dR[row + x] = mr;
        dG[row + x] = mg;
        dB[row + x] = mb;
      }
    }

    final blurR = math.max(3, dilR);
    for (int pass = 0; pass < 2; pass++) {
      for (int y = 0; y < gh; y++) {
        final row = y * gw;
        for (int x = 0; x < gw; x++) {
          final x0 = math.max(0, x - blurR);
          final x1 = math.min(gw - 1, x + blurR);
          final cnt = (x1 - x0 + 1).toDouble();
          double ar = 0, ag = 0, ab = 0;
          for (int xx = x0; xx <= x1; xx++) {
            final i = row + xx;
            ar += dR[i];
            ag += dG[i];
            ab += dB[i];
          }
          tmpR[row + x] = ar / cnt;
          tmpG[row + x] = ag / cnt;
          tmpB[row + x] = ab / cnt;
        }
      }
      for (int y = 0; y < gh; y++) {
        final y0 = math.max(0, y - blurR);
        final y1 = math.min(gh - 1, y + blurR);
        final cnt = (y1 - y0 + 1).toDouble();
        final row = y * gw;
        for (int x = 0; x < gw; x++) {
          double ar = 0, ag = 0, ab = 0;
          for (int yy = y0; yy <= y1; yy++) {
            final i = yy * gw + x;
            ar += tmpR[i];
            ag += tmpG[i];
            ab += tmpB[i];
          }
          dR[row + x] = ar / cnt;
          dG[row + x] = ag / cnt;
          dB[row + x] = ab / cnt;
        }
      }
    }

    final bgLuma = Float32List(nG);
    for (int i = 0; i < nG; i++) {
      bgLuma[i] = 0.299 * dR[i] + 0.587 * dG[i] + 0.114 * dB[i];
    }
    bgLuma.sort();
    final paperRef = math.max(65.0, bgLuma[(nG * 0.88).floor().clamp(0, nG - 1)]);

    final invW = w > 1 ? 1.0 / (w - 1) : 0.0;
    final invH = h > 1 ? 1.0 / (h - 1) : 0.0;
    final normR = Float32List(w * h);
    final normG = Float32List(w * h);
    final normB = Float32List(w * h);
    int pIdx = 0;
    int idx = 0;
    for (int y = 0; y < h; y++) {
      final v = y * invH;
      for (int x = 0; x < w; x++) {
        final u = x * invW;
        final bgR = math.max(35.0, _sampleBilinear(dR, gw, gh, u, v));
        final bgG = math.max(35.0, _sampleBilinear(dG, gw, gh, u, v));
        final bgB = math.max(35.0, _sampleBilinear(dB, gw, gh, u, v));
        final localL = 0.299 * bgR + 0.587 * bgG + 0.114 * bgB;
        final darkMask = ((localL / paperRef - 0.35) / 0.35).clamp(0.25, 1.0);
        final effR = math.max(35.0, paperRef * (1.0 - darkMask) + bgR * darkMask);
        final effG = math.max(35.0, paperRef * (1.0 - darkMask) + bgG * darkMask);
        final effB = math.max(35.0, paperRef * (1.0 - darkMask) + bgB * darkMask);

        normR[pIdx] = (rgb[idx] / effR).clamp(0.0, 1.2);
        normG[pIdx] = (rgb[idx + 1] / effG).clamp(0.0, 1.2);
        normB[pIdx] = (rgb[idx + 2] / effB).clamp(0.0, 1.2);
        pIdx++;
        idx += 3;
      }
    }

    // 2. Smooth, halo-free local white-paper calibration (~80px 85th-percentile proxy).
    final wpScale = math.min(1.0, 80.0 / maxSide);
    final wgW = math.max(10, (w * wpScale).round());
    final wgH = math.max(10, (h * wpScale).round());
    final wpN = wgW * wgH;
    final wpGrid = Float32List(wpN);
    final samples = Float32List(25);
    final wcW = w / wgW;
    final wcH = h / wgH;
    for (int gy = 0; gy < wgH; gy++) {
      final y0 = (gy * wcH).floor().clamp(0, h - 1);
      final y1 = math.min(h, math.max(y0 + 1, ((gy + 1) * wcH).floor()));
      final sy = math.max(1, (y1 - y0) ~/ 5);
      for (int gx = 0; gx < wgW; gx++) {
        final x0 = (gx * wcW).floor().clamp(0, w - 1);
        final x1 = math.min(w, math.max(x0 + 1, ((gx + 1) * wcW).floor()));
        final sx = math.max(1, (x1 - x0) ~/ 5);
        int cnt = 0;
        for (int y = y0; y < y1 && cnt < 25; y += sy) {
          final row = y * w;
          for (int x = x0; x < x1 && cnt < 25; x += sx) {
            final i = row + x;
            samples[cnt++] = 0.299 * normR[i] + 0.587 * normG[i] + 0.114 * normB[i];
          }
        }
        if (cnt > 0) {
          final sub = samples.sublist(0, cnt)..sort();
          wpGrid[gy * wgW + gx] =
              sub[((cnt - 1) * 0.85).round().clamp(0, cnt - 1)].clamp(0.35, 1.15);
        } else {
          wpGrid[gy * wgW + gx] = 1.0;
        }
      }
    }
    final wpSorted = Float32List.fromList(wpGrid)..sort();
    final wpGlobal = math.max(0.60, wpSorted[(wpN * 0.82).floor().clamp(0, wpN - 1)]);

    // Clamp non-paper cells (dark photos / colored headers) toward wpGlobal BEFORE blurring.
    for (int i = 0; i < wpN; i++) {
      if (wpGrid[i] < wpGlobal * 0.76) {
        wpGrid[i] = wpGlobal * 0.88 + wpGrid[i] * 0.12;
      }
    }

    final wpTmp = Float32List(wpN);
    for (int pass = 0; pass < 3; pass++) {
      for (int y = 0; y < wgH; y++) {
        final row = y * wgW;
        for (int x = 0; x < wgW; x++) {
          double sum = 0;
          for (int k = -2; k <= 2; k++) {
            sum += wpGrid[row + (x + k).clamp(0, wgW - 1)];
          }
          wpTmp[row + x] = sum / 5.0;
        }
      }
      for (int y = 0; y < wgH; y++) {
        for (int x = 0; x < wgW; x++) {
          double sum = 0;
          for (int k = -2; k <= 2; k++) {
            sum += wpTmp[(y + k).clamp(0, wgH - 1) * wgW + x];
          }
          wpGrid[y * wgW + x] = sum / 5.0;
        }
      }
    }

    // 3. Gentle anti-alias-preserving dual-curve tone mapping:
    //    - Neutral text & paper: blackPt=0.14, whiteSnap=0.89, gamma=1.38
    //    - Colored graphics/headers: blackPt=0.06, whitePt=0.98, gamma=1.08, sat=1.08
    final neutralLut = Float32List(512);
    final colorLut = Float32List(512);
    for (int i = 0; i < 512; i++) {
      final lum = (i / 511.0) * 1.2;
      if (lum >= 0.89) {
        neutralLut[i] = 1.0;
      } else {
        final t = ((lum - 0.14) / (0.89 - 0.14)).clamp(0.0, 1.0);
        neutralLut[i] = math.pow(t, 1.38).toDouble().clamp(0.0, 1.0);
      }
      final ct = ((lum - 0.06) / (0.98 - 0.06)).clamp(0.0, 1.0);
      colorLut[i] = math.pow(ct, 1.08).toDouble().clamp(0.0, 1.0);
    }

    final outRgb = Uint8List(w * h * 3);
    pIdx = 0;
    idx = 0;
    for (int y = 0; y < h; y++) {
      final v = y * invH;
      for (int x = 0; x < w; x++) {
        final u = x * invW;
        final lw = _sampleBilinear(wpGrid, wgW, wgH, u, v);
        final effW = math.max(wpGlobal * 0.78, wpGlobal * 0.25 + lw * 0.75);

        final r0 = normR[pIdx];
        final g0 = normG[pIdx];
        final b0 = normB[pIdx];
        pIdx++;
        final rawMax = r0 > g0 ? (r0 > b0 ? r0 : b0) : (g0 > b0 ? g0 : b0);
        final rawMin = r0 < g0 ? (r0 < b0 ? r0 : b0) : (g0 < b0 ? g0 : b0);
        final rawChroma = rawMax - rawMin;
        final cw = ((rawChroma - 0.07) / 0.11).clamp(0.0, 1.0);

        final whiteDiv =
            effW * (1.0 - cw * 0.45) + math.max(0.88, wpGlobal) * (cw * 0.45);
        final nr = (r0 / whiteDiv).clamp(0.0, 1.2);
        final ng = (g0 / whiteDiv).clamp(0.0, 1.2);
        final nb = (b0 / whiteDiv).clamp(0.0, 1.2);

        final lum = 0.299 * nr + 0.587 * ng + 0.114 * nb;
        final maxC = nr > ng ? (nr > nb ? nr : nb) : (ng > nb ? ng : nb);
        final minC = nr < ng ? (nr < nb ? nr : nb) : (ng < nb ? ng : nb);
        final chroma = maxC - minC;
        final li = ((lum / 1.2) * 511.0).toInt().clamp(0, 511);

        final nLum = neutralLut[li];
        final nSc = lum > 0.005 ? nLum / lum : 1.0;
        var nR = (nr * nSc).clamp(0.0, 1.0);
        var nG = (ng * nSc).clamp(0.0, 1.0);
        var nB = (nb * nSc).clamp(0.0, 1.0);
        if (lum > 0.84 && chroma < 0.08) {
          final desat = (((lum - 0.84) / 0.06).clamp(0.0, 1.0) *
                  ((0.08 - chroma) / 0.08).clamp(0.0, 1.0))
              .clamp(0.0, 1.0);
          nR = nR * (1.0 - desat) + nLum * desat;
          nG = nG * (1.0 - desat) + nLum * desat;
          nB = nB * (1.0 - desat) + nLum * desat;
        }

        double rOut = nR;
        double gOut = nG;
        double bOut = nB;
        if (cw > 0.001) {
          final cLum = colorLut[li];
          final cSc = lum > 0.005 ? cLum / lum : 1.0;
          final crRaw = (nr * cSc).clamp(0.0, 1.0);
          final cgRaw = (ng * cSc).clamp(0.0, 1.0);
          final cbRaw = (nb * cSc).clamp(0.0, 1.0);
          final cm = 0.299 * crRaw + 0.587 * cgRaw + 0.114 * cbRaw;
          final cR = (cm + (crRaw - cm) * 1.08).clamp(0.0, 1.0);
          final cG = (cm + (cgRaw - cm) * 1.08).clamp(0.0, 1.0);
          final cB = (cm + (cbRaw - cm) * 1.08).clamp(0.0, 1.0);
          rOut = nR * (1.0 - cw) + cR * cw;
          gOut = nG * (1.0 - cw) + cG * cw;
          bOut = nB * (1.0 - cw) + cB * cw;
        }

        outRgb[idx] = (rOut * 255.0).round().clamp(0, 255);
        outRgb[idx + 1] = (gOut * 255.0).round().clamp(0, 255);
        outRgb[idx + 2] = (bOut * 255.0).round().clamp(0, 255);
        idx += 3;
      }
    }

    // 4. Subtle separable 5-tap Gaussian ([1, 4, 6, 4, 1] / 16) thresholded unsharp mask.
    final sharp = _applyUnsharpMask5x5Rgb(outRgb, w, h, amount: 0.42, threshold: 6);
    return _rgbBytesToImage(sharp, w, h);
  }

  static Uint8List _applyUnsharpMask5x5Rgb(
    Uint8List rgb,
    int w,
    int h, {
    required double amount,
    required int threshold,
  }) {
    final n = w * h;
    final tmpR = Float32List(n);
    final tmpG = Float32List(n);
    final tmpB = Float32List(n);
    final rowBytes = w * 3;

    for (int y = 0; y < h; y++) {
      final rOff = y * rowBytes;
      final gRow = y * w;
      for (int x = 0; x < w; x++) {
        final i0 = rOff + (x - 2).clamp(0, w - 1) * 3;
        final i1 = rOff + (x - 1).clamp(0, w - 1) * 3;
        final i2 = rOff + x * 3;
        final i3 = rOff + (x + 1).clamp(0, w - 1) * 3;
        final i4 = rOff + (x + 2).clamp(0, w - 1) * 3;
        final gi = gRow + x;
        tmpR[gi] = (rgb[i0] + rgb[i1] * 4 + rgb[i2] * 6 + rgb[i3] * 4 + rgb[i4]) * 0.0625;
        tmpG[gi] = (rgb[i0 + 1] + rgb[i1 + 1] * 4 + rgb[i2 + 1] * 6 + rgb[i3 + 1] * 4 + rgb[i4 + 1]) * 0.0625;
        tmpB[gi] = (rgb[i0 + 2] + rgb[i1 + 2] * 4 + rgb[i2 + 2] * 6 + rgb[i3 + 2] * 4 + rgb[i4 + 2]) * 0.0625;
      }
    }

    final out = Uint8List(n * 3);
    for (int y = 0; y < h; y++) {
      final r0 = (y - 2).clamp(0, h - 1) * w;
      final r1 = (y - 1).clamp(0, h - 1) * w;
      final r2 = y * w;
      final r3 = (y + 1).clamp(0, h - 1) * w;
      final r4 = (y + 2).clamp(0, h - 1) * w;
      for (int x = 0; x < w; x++) {
        final gi = r2 + x;
        final ci = gi * 3;
        final cR = rgb[ci];
        final cG = rgb[ci + 1];
        final cB = rgb[ci + 2];
        final bR = (tmpR[r0 + x] + tmpR[r1 + x] * 4 + tmpR[gi] * 6 + tmpR[r3 + x] * 4 + tmpR[r4 + x]) * 0.0625;
        final bG = (tmpG[r0 + x] + tmpG[r1 + x] * 4 + tmpG[gi] * 6 + tmpG[r3 + x] * 4 + tmpG[r4 + x]) * 0.0625;
        final bB = (tmpB[r0 + x] + tmpB[r1 + x] * 4 + tmpB[gi] * 6 + tmpB[r3 + x] * 4 + tmpB[r4 + x]) * 0.0625;
        final dR = cR - bR;
        final dG = cG - bG;
        final dB = cB - bB;
        out[ci] = dR.abs() < threshold ? cR : (cR + dR * amount).round().clamp(0, 255);
        out[ci + 1] = dG.abs() < threshold ? cG : (cG + dG * amount).round().clamp(0, 255);
        out[ci + 2] = dB.abs() < threshold ? cB : (cB + dB * amount).round().clamp(0, 255);
      }
    }
    return out;
  }

  /// Crisp Black & White: Bradley-Roth integral-image adaptive thresholding
  /// operating on flat byte buffers for speed.
  static img.Image _applyCrispBlackAndWhite(img.Image src) {
    final w = src.width;
    final h = src.height;
    final rgb = _imageToRgbBytes(src);
    final radius = math.max(10, math.max(w, h) ~/ 30);
    final gray = Uint8List(w * h);
    final integral = _buildLumaIntegralFromRgb(rgb, w, h, gray);
    final outRgb = Uint8List(w * h * 3);

    int gIdx = 0;
    int oIdx = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final v = gray[gIdx++].toDouble();
        final mean = _boxMean(integral, w, h, x, y, radius);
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
        outRgb[oIdx] = c;
        outRgb[oIdx + 1] = c;
        outRgb[oIdx + 2] = c;
        oIdx += 3;
      }
    }
    return _rgbBytesToImage(outRgb, w, h);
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
    final rgb = _imageToRgbBytes(src);
    final radius = math.max(18, math.max(w, h) ~/ 12);
    final integral = _buildLumaIntegralFromRgb(rgb, w, h, null);

    double maxLocalBg = 220.0;
    final step = math.max(1, math.min(w, h) ~/ 30);
    for (int y = 0; y < h; y += step) {
      for (int x = 0; x < w; x += step) {
        final m = _boxMean(integral, w, h, x, y, radius);
        if (m > maxLocalBg) maxLocalBg = m;
      }
    }
    final target = math.min(252.0, math.max(230.0, maxLocalBg));

    final outRgb = Uint8List(w * h * 3);
    int idx = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final bg = math.max(38.0, _boxMean(integral, w, h, x, y, radius));
        final gain = (target / bg).clamp(0.92, 2.25);
        final r = (rgb[idx] * gain).round();
        final g = (rgb[idx + 1] * gain).round();
        final b = (rgb[idx + 2] * gain).round();
        outRgb[idx] = r < 0 ? 0 : (r > 255 ? 255 : r);
        outRgb[idx + 1] = g < 0 ? 0 : (g > 255 ? 255 : g);
        outRgb[idx + 2] = b < 0 ? 0 : (b > 255 ? 255 : b);
        idx += 3;
      }
    }
    return _rgbBytesToImage(outRgb, w, h);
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

  static Uint8List _applyUnsharpMaskRgb(
    Uint8List rgb,
    int w,
    int h, {
    required double amount,
  }) {
    final out = Uint8List(w * h * 3);
    final rowBytes = w * 3;
    for (int y = 0; y < h; y++) {
      final ymOff = (y > 0 ? y - 1 : 0) * rowBytes;
      final ycOff = y * rowBytes;
      final ypOff = (y < h - 1 ? y + 1 : h - 1) * rowBytes;
      for (int x = 0; x < w; x++) {
        final xm3 = (x > 0 ? x - 1 : 0) * 3;
        final xc3 = x * 3;
        final xp3 = (x < w - 1 ? x + 1 : w - 1) * 3;

        final ci = ycOff + xc3;
        final ti = ymOff + xc3;
        final bi = ypOff + xc3;
        final li = ycOff + xm3;
        final ri = ycOff + xp3;

        final cR = rgb[ci];
        final cG = rgb[ci + 1];
        final cB = rgb[ci + 2];

        final blurR = (cR * 4 + rgb[ti] + rgb[bi] + rgb[li] + rgb[ri]) * 0.125;
        final blurG = (cG * 4 + rgb[ti + 1] + rgb[bi + 1] + rgb[li + 1] + rgb[ri + 1]) * 0.125;
        final blurB = (cB * 4 + rgb[ti + 2] + rgb[bi + 2] + rgb[li + 2] + rgb[ri + 2]) * 0.125;

        final oR = (cR + (cR - blurR) * amount).round();
        final oG = (cG + (cG - blurG) * amount).round();
        final oB = (cB + (cB - blurB) * amount).round();
        out[ci] = oR < 0 ? 0 : (oR > 255 ? 255 : oR);
        out[ci + 1] = oG < 0 ? 0 : (oG > 255 ? 255 : oG);
        out[ci + 2] = oB < 0 ? 0 : (oB > 255 ? 255 : oB);
      }
    }
    return out;
  }

  static img.Image _applyUnsharpMask(img.Image src, {required double amount}) {
    final rgb = _imageToRgbBytes(src);
    final out = _applyUnsharpMaskRgb(rgb, src.width, src.height, amount: amount);
    return _rgbBytesToImage(out, src.width, src.height);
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
