import 'dart:collection';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/painting.dart' as painting;
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../models/document_model.dart';
import '../models/filter_params.dart';
import 'image_filters.dart';
import 'native_fast_image.dart';
import 'perspective_transformer.dart';

/// Deterministic horizontal pixel bounds computed when splitting a 2-page book spread.
class BookSplitBounds {
  final int leftStart;
  final int leftWidth;
  final int rightStart;
  final int rightWidth;
  final int gutterPixels;

  const BookSplitBounds({
    required this.leftStart,
    required this.leftWidth,
    required this.rightStart,
    required this.rightWidth,
    required this.gutterPixels,
  });
}

/// Normalized 2D coordinate (`0.0..1.0`).
class NormPoint {
  final double x;
  final double y;
  const NormPoint(this.x, this.y);
}

enum TimestampCorner { bottomRight, bottomLeft, topRight, topLeft }

enum EraseBrushMode { whiteout, smartPatch }

class EraseStrokeInput {
  final List<double> xs;
  final List<double> ys;
  final double radiusRatio;
  final EraseBrushMode mode;

  const EraseStrokeInput({
    required this.xs,
    required this.ys,
    required this.radiusRatio,
    required this.mode,
  });
}

/// Pure-Dart offline image processing tools powering the expanded Tools hub:
/// Book Split, Timestamp, Custom Stamp/Watermark, Smart Erase, Auto Erase Marks,
/// Restore Photo, Count Objects, and ID Photo Maker + printable sheet PDF.
class AdvancedTools {
  AdvancedTools._();

  /// Computes deterministic left/right crop bounds for a book spread of [width] pixels,
  /// applying a symmetric center gutter trim ([gutterTrimRatio], default ~1.5% total)
  /// so the dark center binding spine doesn't bleed onto either split page.
  static BookSplitBounds computeBookSplitBounds({
    required int width,
    double splitRatio = 0.5,
    double gutterTrimRatio = 0.015,
  }) {
    if (width < 48) {
      final mid = math.max(1, width ~/ 2);
      return BookSplitBounds(
        leftStart: 0,
        leftWidth: mid,
        rightStart: mid,
        rightWidth: math.max(1, width - mid),
        gutterPixels: 0,
      );
    }
    final clampedRatio = splitRatio.clamp(0.25, 0.75);
    final clampedGutter = gutterTrimRatio.clamp(0.0, 0.08);
    final splitX = (width * clampedRatio).round().clamp(24, width - 24);
    final maxHalfGutter = math.max(0, math.min(splitX - 16, width - splitX - 16));
    final halfGutter =
        (width * clampedGutter * 0.5).round().clamp(0, maxHalfGutter);

    final leftW = math.max(16, splitX - halfGutter);
    final rightStart = math.min(width - 16, splitX + halfGutter);
    final rightW = math.max(16, width - rightStart);
    return BookSplitBounds(
      leftStart: 0,
      leftWidth: leftW,
      rightStart: rightStart,
      rightWidth: rightW,
      gutterPixels: rightStart - leftW,
    );
  }

  /// Splits a two-page book spread using native Android acceleration when available,
  /// falling back cleanly to pure-Dart [splitBookSpread] on Windows/Linux/tests.
  static Future<List<Uint8List>> splitBookSpreadAuto({
    required Uint8List rawBytes,
    double splitRatio = 0.5,
    double gutterTrimRatio = 0.015,
    bool rtlOrder = false,
    QuadPoints? outerQuad,
    QuadPoints? fallbackQuad,
    bool autoDetectQuad = true,
  }) async {
    final native = await NativeFastImage.splitBookSpread(
      bytes: rawBytes,
      splitRatio: splitRatio,
      gutterTrimRatio: gutterTrimRatio,
      rtlOrder: rtlOrder,
      autoDetectQuad: autoDetectQuad,
      quad: outerQuad,
      fallbackQuad: fallbackQuad,
    );
    if (native != null && native.length == 2) {
      return native;
    }
    return splitBookSpread(
      rawBytes: rawBytes,
      splitRatio: splitRatio,
      gutterTrimRatio: gutterTrimRatio,
      rtlOrder: rtlOrder,
      outerQuad: (outerQuad != null && !outerQuad.isFullFrame)
          ? outerQuad
          : fallbackQuad,
    );
  }

  /// Splits a two-page book spread horizontally around [splitRatio] with an optional
  /// outer spread perspective warp ([outerQuad]) and symmetric center gutter trim
  /// ([gutterTrimRatio], default 1.5%).
  /// Returns `[firstPage, secondPage]` in reading order (`[right, left]` if [rtlOrder]).
  static Future<List<Uint8List>> splitBookSpread({
    required Uint8List rawBytes,
    double splitRatio = 0.5,
    double gutterTrimRatio = 0.015,
    bool rtlOrder = false,
    QuadPoints? outerQuad,
    FilterParams? pageFilter,
  }) {
    final filterJson = pageFilter?.toJson();
    final quadList = (outerQuad != null && !outerQuad.isFullFrame)
        ? [
            outerQuad.topLeft.x,
            outerQuad.topLeft.y,
            outerQuad.topRight.x,
            outerQuad.topRight.y,
            outerQuad.bottomRight.x,
            outerQuad.bottomRight.y,
            outerQuad.bottomLeft.x,
            outerQuad.bottomLeft.y,
          ]
        : null;
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode book spread image.');
      }
      var upright = img.bakeOrientation(decoded);
      if (quadList != null) {
        final q = QuadPoints(
          topLeft: PointF(quadList[0], quadList[1]),
          topRight: PointF(quadList[2], quadList[3]),
          bottomRight: PointF(quadList[4], quadList[5]),
          bottomLeft: PointF(quadList[6], quadList[7]),
        );
        upright = PerspectiveTransformer.warpQuad(upright, q, maxOutputDim: 3200);
      }

      final bounds = computeBookSplitBounds(
        width: upright.width,
        splitRatio: splitRatio,
        gutterTrimRatio: gutterTrimRatio,
      );

      var left = img.copyCrop(
        upright,
        x: bounds.leftStart,
        y: 0,
        width: bounds.leftWidth,
        height: upright.height,
      );
      var right = img.copyCrop(
        upright,
        x: bounds.rightStart,
        y: 0,
        width: bounds.rightWidth,
        height: upright.height,
      );

      if (filterJson != null) {
        final fp = FilterParams.fromJson(filterJson);
        left = ImageFilters.apply(left, fp);
        right = ImageFilters.apply(right, fp);
      }

      final leftBytes = Uint8List.fromList(img.encodeJpg(left, quality: 92));
      final rightBytes = Uint8List.fromList(img.encodeJpg(right, quality: 92));
      return rtlOrder ? [rightBytes, leftBytes] : [leftBytes, rightBytes];
    });
  }

  static final RegExp _rtlPattern = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
  );

  static Future<({Uint8List rgba, int width, int height})?> _renderTextOverlayRgba({
    required String text,
    required double fontSize,
    required int textColorValue,
    double padX = 14,
    double padY = 8,
    int? bgColorValue,
    double bgAlpha = 0.0,
    double borderRadius = 0,
  }) async {
    try {
      final isRtl = _rtlPattern.hasMatch(text);
      final tp = painting.TextPainter(
        text: painting.TextSpan(
          text: text,
          style: painting.TextStyle(
            color: ui.Color(textColorValue | 0xFF000000),
            fontSize: fontSize,
            fontWeight: ui.FontWeight.w600,
            height: 1.25,
          ),
        ),
        textDirection: isRtl ? ui.TextDirection.rtl : ui.TextDirection.ltr,
        textAlign: ui.TextAlign.center,
      )..layout();

      final w = math.max(12, (tp.width + padX * 2).ceil());
      final h = math.max(12, (tp.height + padY * 2).ceil());
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);

      if (bgColorValue != null && bgAlpha > 0) {
        final aByte = (bgAlpha.clamp(0.0, 1.0) * 255).round();
        final bg = ui.Color((bgColorValue & 0x00FFFFFF) | (aByte << 24));
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
            ui.Radius.circular(borderRadius),
          ),
          ui.Paint()..color = bg,
        );
      }

      tp.paint(canvas, ui.Offset(padX, padY));
      final picture = recorder.endRecording();
      final uiImg = await picture.toImage(w, h);
      final byteData = await uiImg.toByteData(format: ui.ImageByteFormat.rawRgba);
      uiImg.dispose();
      if (byteData == null) return null;
      return (
        rgba: byteData.buffer.asUint8List(),
        width: w,
        height: h,
      );
    } catch (_) {
      return null;
    }
  }

  /// Bakes a local date/time label directly into a corner of an image.
  /// Renders via Flutter's `TextPainter` + HarfBuzz so Kurdish Sorani & Arabic RTL
  /// glyphs shape accurately (falling back to bitmap font if `dart:ui` is unavailable).
  static Future<Uint8List> bakeTimestamp({
    required Uint8List rawBytes,
    required String text,
    TimestampCorner corner = TimestampCorner.bottomRight,
    int textColorValue = 0xFFFFFFFF,
    bool darkPillBg = true,
    double scale = 1.0,
  }) async {
    int estMaxDim = 1200;
    try {
      final info = img.findDecoderForData(rawBytes)?.startDecode(rawBytes);
      if (info != null) estMaxDim = math.max(info.width, info.height);
    } catch (_) {}

    final baseFontSize = (estMaxDim >= 1200 ? 42.0 : 24.0) * scale;
    final padX = (baseFontSize * 0.45).clamp(8.0, 40.0);
    final padY = (baseFontSize * 0.25).clamp(6.0, 26.0);
    final overlay = text.trim().isNotEmpty
        ? await _renderTextOverlayRgba(
            text: text,
            fontSize: baseFontSize,
            textColorValue: textColorValue,
            padX: padX,
            padY: padY,
            bgColorValue: darkPillBg ? 0x09090B : null,
            bgAlpha: darkPillBg ? 0.68 : 0.0,
            borderRadius: (baseFontSize * 0.28).clamp(6.0, 18.0),
          )
        : null;

    final ovRgba = overlay?.rgba;
    final ovW = overlay?.width ?? 0;
    final ovH = overlay?.height ?? 0;

    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode image.');
      }
      final canvas = img.Image.from(img.bakeOrientation(decoded));
      final margin =
          (math.min(canvas.width, canvas.height) * 0.03).round().clamp(12, 48);

      if (ovRgba != null && ovW > 0 && ovH > 0) {
        var stampImg = img.Image.fromBytes(
          width: ovW,
          height: ovH,
          bytes: Uint8List.fromList(ovRgba).buffer,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );
        final maxW = math.max(40, canvas.width - margin * 2);
        if (stampImg.width > maxW) {
          stampImg = img.copyResize(
            stampImg,
            width: maxW,
            interpolation: img.Interpolation.linear,
          );
        }
        int px, py;
        switch (corner) {
          case TimestampCorner.topLeft:
            px = margin;
            py = margin;
            break;
          case TimestampCorner.topRight:
            px = canvas.width - margin - stampImg.width;
            py = margin;
            break;
          case TimestampCorner.bottomLeft:
            px = margin;
            py = canvas.height - margin - stampImg.height;
            break;
          case TimestampCorner.bottomRight:
            px = canvas.width - margin - stampImg.width;
            py = canvas.height - margin - stampImg.height;
            break;
        }
        _alphaCompositeScaled(canvas, stampImg, px, py, 1.0);
        return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
      }

      // Pure-Dart ASCII fallback when Flutter text shaping isn't available.
      final font = canvas.width >= 1200 ? img.arial48 : img.arial24;
      final fPadX = (font.size * 0.45 * scale).round().clamp(8, 36);
      final fPadY = (font.size * 0.25 * scale).round().clamp(6, 24);
      int textW = 0;
      for (final ch in text.codeUnits) {
        final g = font.characters[ch];
        textW += (g?.xAdvance ?? (font.size * 0.55).round());
      }
      final textH = font.lineHeight;
      final pillW = math.min(canvas.width - margin * 2, textW + fPadX * 2);
      final pillH = textH + fPadY * 2;
      int px, py;
      switch (corner) {
        case TimestampCorner.topLeft:
          px = margin;
          py = margin;
          break;
        case TimestampCorner.topRight:
          px = canvas.width - margin - pillW;
          py = margin;
          break;
        case TimestampCorner.bottomLeft:
          px = margin;
          py = canvas.height - margin - pillH;
          break;
        case TimestampCorner.bottomRight:
          px = canvas.width - margin - pillW;
          py = canvas.height - margin - pillH;
          break;
      }
      if (darkPillBg) {
        _alphaFillRect(canvas, px, py, px + pillW, py + pillH, 9, 9, 11, 0.65);
      }
      final r = (textColorValue >> 16) & 0xFF;
      final g = (textColorValue >> 8) & 0xFF;
      final b = textColorValue & 0xFF;
      img.drawString(
        canvas,
        text,
        font: font,
        x: px + fPadX,
        y: py + fPadY,
        color: img.ColorRgba8(r, g, b, 255),
      );
      return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    });
  }

  /// Bakes a user-requested custom stamp/watermark text onto a page image.
  /// Never invoked automatically — only when the user runs the Custom Stamp tool.
  /// Uses Flutter `TextPainter` + HarfBuzz for full Kurdish Sorani & Arabic RTL support.
  static Future<Uint8List> bakeCustomStamp({
    required Uint8List rawBytes,
    required String text,
    int colorValue = 0xFF18181B,
    double opacity = 0.25,
    double angleDeg = -30.0,
    double sizeScale = 1.0,
    bool tiled = true,
  }) async {
    final stampText = text.trim();
    final overlay = stampText.isNotEmpty
        ? await _renderTextOverlayRgba(
            text: stampText,
            fontSize: 64.0,
            textColorValue: colorValue,
            padX: 20,
            padY: 14,
          )
        : null;
    final ovRgba = overlay?.rgba;
    final ovW = overlay?.width ?? 0;
    final ovH = overlay?.height ?? 0;

    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode image.');
      }
      final canvas = img.Image.from(img.bakeOrientation(decoded));
      if (stampText.isEmpty) {
        return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
      }

      img.Image rawMask;
      if (ovRgba != null && ovW > 0 && ovH > 0) {
        rawMask = img.Image.fromBytes(
          width: ovW,
          height: ovH,
          bytes: Uint8List.fromList(ovRgba).buffer,
          numChannels: 4,
          order: img.ChannelOrder.rgba,
        );
      } else {
        final font = img.arial48;
        int tw = 0;
        for (final ch in stampText.codeUnits) {
          tw += font.characters[ch]?.xAdvance ?? 26;
        }
        final th = font.lineHeight;
        const pad = 16;
        rawMask = img.Image(
          width: math.max(32, tw + pad * 2),
          height: math.max(32, th + pad * 2),
          numChannels: 4,
        );
        final sr = (colorValue >> 16) & 0xFF;
        final sg = (colorValue >> 8) & 0xFF;
        final sb = colorValue & 0xFF;
        img.drawString(
          rawMask,
          stampText,
          font: font,
          x: pad,
          y: pad,
          color: img.ColorRgba8(sr, sg, sb, 255),
        );
      }

      final targetW = (math.max(canvas.width, canvas.height) * 0.26 * sizeScale)
          .round()
          .clamp(80, canvas.width * 2);
      final scaledMask = img.copyResize(
        rawMask,
        width: targetW,
        interpolation: img.Interpolation.linear,
      );
      final rotated = angleDeg.abs() > 0.5
          ? img.copyRotate(scaledMask, angle: angleDeg)
          : scaledMask;

      final alpha = opacity.clamp(0.05, 0.9);
      if (tiled) {
        final stepX = (rotated.width * 1.25).round().clamp(120, canvas.width);
        final stepY = (rotated.height * 1.35).round().clamp(120, canvas.height);
        for (int cy = (stepY * 0.45).round(); cy < canvas.height + rotated.height; cy += stepY) {
          final rowOffset = ((cy ~/ stepY) % 2) * (stepX ~/ 2);
          for (int cx = -rotated.width + rowOffset; cx < canvas.width + rotated.width; cx += stepX) {
            _alphaCompositeScaled(
              canvas,
              rotated,
              cx - rotated.width ~/ 2,
              cy - rotated.height ~/ 2,
              alpha,
            );
          }
        }
      } else {
        _alphaCompositeScaled(
          canvas,
          rotated,
          (canvas.width - rotated.width) ~/ 2,
          (canvas.height - rotated.height) ~/ 2,
          alpha,
        );
      }

      return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    });
  }

  /// Applies manual erase strokes (`whiteout` or neighborhood-sampled `smartPatch`).
  static Future<Uint8List> applySmartErase({
    required Uint8List rawBytes,
    required List<EraseStrokeInput> strokes,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode image.');
      }
      final canvas = img.Image.from(img.bakeOrientation(decoded));
      final w = canvas.width;
      final h = canvas.height;
      final shortEdge = math.min(w, h).toDouble();

      for (final stroke in strokes) {
        if (stroke.xs.isEmpty || stroke.xs.length != stroke.ys.length) continue;
        final radius = math.max(3.0, stroke.radiusRatio * shortEdge);
        final r2 = radius * radius;

        // Estimate surround paper color once per smart-patch stroke using ring sampling.
        int fillR = 255, fillG = 255, fillB = 255;
        if (stroke.mode == EraseBrushMode.smartPatch) {
          double sr = 0, sg = 0, sb = 0;
          int count = 0;
          final sampleStep = math.max(1, stroke.xs.length ~/ 12);
          for (int i = 0; i < stroke.xs.length; i += sampleStep) {
            final cx = stroke.xs[i] * w;
            final cy = stroke.ys[i] * h;
            final outerR = radius * 1.45;
            for (int a = 0; a < 8; a++) {
              final ang = a * math.pi / 4.0;
              final sx = (cx + math.cos(ang) * outerR).round().clamp(0, w - 1);
              final sy = (cy + math.sin(ang) * outerR).round().clamp(0, h - 1);
              final px = canvas.getPixel(sx, sy);
              sr += px.r;
              sg += px.g;
              sb += px.b;
              count++;
            }
          }
          if (count > 0) {
            fillR = (sr / count).round().clamp(0, 255);
            fillG = (sg / count).round().clamp(0, 255);
            fillB = (sb / count).round().clamp(0, 255);
          }
        }

        // Paint interpolated discs with soft outer feathering for smart patch.
        for (int i = 0; i < stroke.xs.length; i++) {
          final x0 = stroke.xs[i] * w;
          final y0 = stroke.ys[i] * h;
          final x1 = (i + 1 < stroke.xs.length ? stroke.xs[i + 1] : stroke.xs[i]) * w;
          final y1 = (i + 1 < stroke.ys.length ? stroke.ys[i + 1] : stroke.ys[i]) * h;
          final dist = math.sqrt((x1 - x0) * (x1 - x0) + (y1 - y0) * (y1 - y0));
          final steps = math.max(1, (dist / math.max(1.5, radius * 0.35)).ceil());
          for (int s = 0; s <= steps; s++) {
            final t = s / steps;
            final cx = x0 + (x1 - x0) * t;
            final cy = y0 + (y1 - y0) * t;
            final xMin = math.max(0, (cx - radius).floor());
            final xMax = math.min(w - 1, (cx + radius).ceil());
            final yMin = math.max(0, (cy - radius).floor());
            final yMax = math.min(h - 1, (cy + radius).ceil());
            for (int y = yMin; y <= yMax; y++) {
              final dy = y - cy;
              for (int x = xMin; x <= xMax; x++) {
                final dx = x - cx;
                final d2 = dx * dx + dy * dy;
                if (d2 > r2) continue;
                if (stroke.mode == EraseBrushMode.whiteout) {
                  canvas.setPixelRgb(x, y, 255, 255, 255);
                } else {
                  final d = math.sqrt(d2) / radius;
                  final blend = d > 0.7 ? ((1.0 - d) / 0.3).clamp(0.0, 1.0) : 1.0;
                  final dst = canvas.getPixel(x, y);
                  canvas.setPixelRgb(
                    x,
                    y,
                    (dst.r * (1 - blend) + fillR * blend).round().clamp(0, 255),
                    (dst.g * (1 - blend) + fillG * blend).round().clamp(0, 255),
                    (dst.b * (1 - blend) + fillB * blend).round().clamp(0, 255),
                  );
                }
              }
            }
          }
        }
      }

      return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    });
  }

  /// Automatically fades pastel highlighter ink & faint pencil/shadow marks
  /// while keeping dark printed/handwritten ink crisp.
  static Future<Uint8List> autoEraseMarks({
    required Uint8List rawBytes,
    double sensitivity = 0.55,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode image.');
      }
      final src = img.bakeOrientation(decoded);
      final w = src.width;
      final h = src.height;
      final out = img.Image(width: w, height: h, numChannels: 3);
      final radius = math.max(12, math.max(w, h) ~/ 20);
      final integral = _buildLumaIntegral(src);

      final satThresh = (0.34 - sensitivity * 0.16).clamp(0.12, 0.45);
      final faintRatio = (0.68 - sensitivity * 0.14).clamp(0.45, 0.80);

      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final p = src.getPixel(x, y);
          final r = p.r.toDouble();
          final g = p.g.toDouble();
          final b = p.b.toDouble();
          final maxC = math.max(r, math.max(g, b));
          final minC = math.min(r, math.min(g, b));
          final sat = maxC > 1.0 ? (maxC - minC) / maxC : 0.0;
          final luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
          final bg = math.max(60.0, _boxMean(integral, w, h, x, y, radius));

          // Remove bright colored highlighter ink & faint marks near paper luminance.
          final isHighlighter = sat > satThresh && luma > bg * 0.48;
          final isFaintMark = sat <= satThresh && luma > bg * faintRatio;
          if (isHighlighter || isFaintMark) {
            out.setPixelRgb(x, y, 255, 255, 255);
          } else {
            // Gently normalize dark ink contrast against white paper.
            final gain = (250.0 / bg).clamp(0.9, 1.8);
            out.setPixelRgb(
              x,
              y,
              (r * gain).round().clamp(0, 255),
              (g * gain).round().clamp(0, 255),
              (b * gain).round().clamp(0, 255),
            );
          }
        }
      }
      return Uint8List.fromList(img.encodeJpg(out, quality: 92));
    });
  }

  /// Restores faded or noisy photos with gray-world auto white balance,
  /// 1%/99% percentile contrast stretch, gentle smoothing, and unsharp sharpening.
  static Future<Uint8List> restorePhoto({
    required Uint8List rawBytes,
    double autoLevel = 0.8,
    double denoise = 0.35,
    double sharpness = 0.45,
    double warmth = 0.0,
    int maxPreviewDim = 0,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode image.');
      }
      var src = img.bakeOrientation(decoded);
      if (maxPreviewDim > 0 && math.max(src.width, src.height) > maxPreviewDim) {
        src = src.width >= src.height
            ? img.copyResize(src, width: maxPreviewDim, interpolation: img.Interpolation.linear)
            : img.copyResize(src, height: maxPreviewDim, interpolation: img.Interpolation.linear);
      }

      final w = src.width;
      final h = src.height;
      final total = w * h;

      // 1. Histogram + channel averages for auto white balance & levels.
      final hist = Int32List(256);
      double sumR = 0, sumG = 0, sumB = 0;
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final p = src.getPixel(x, y);
          sumR += p.r;
          sumG += p.g;
          sumB += p.b;
          final l = (0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b).round().clamp(0, 255);
          hist[l]++;
        }
      }

      final avgR = sumR / total;
      final avgG = sumG / total;
      final avgB = sumB / total;
      final avgGray = (avgR + avgG + avgB) / 3.0;
      final wbR = avgR > 5 ? (avgGray / avgR).clamp(0.82, 1.22) : 1.0;
      final wbG = avgG > 5 ? (avgGray / avgG).clamp(0.82, 1.22) : 1.0;
      final wbB = avgB > 5 ? (avgGray / avgB).clamp(0.82, 1.22) : 1.0;

      int lo = 0, hi = 255, acc = 0;
      final loTarget = (total * 0.01).round();
      final hiTarget = (total * 0.99).round();
      for (int i = 0; i < 256; i++) {
        acc += hist[i];
        if (acc >= loTarget && lo == 0) lo = i;
        if (acc >= hiTarget) {
          hi = i;
          break;
        }
      }
      final span = math.max(24, hi - lo).toDouble();

      final leveled = img.Image(width: w, height: h, numChannels: 3);
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final p = src.getPixel(x, y);
          var r = p.r * (1.0 + (wbR - 1.0) * autoLevel);
          var g = p.g * (1.0 + (wbG - 1.0) * autoLevel);
          var b = p.b * (1.0 + (wbB - 1.0) * autoLevel);

          final sr = ((r - lo) * 255.0 / span).clamp(0.0, 255.0);
          final sg = ((g - lo) * 255.0 / span).clamp(0.0, 255.0);
          final sb = ((b - lo) * 255.0 / span).clamp(0.0, 255.0);

          r = r * (1.0 - autoLevel) + sr * autoLevel + warmth * 18.0;
          g = g * (1.0 - autoLevel) + sg * autoLevel + warmth * 4.0;
          b = b * (1.0 - autoLevel) + sb * autoLevel - warmth * 18.0;

          leveled.setPixelRgb(
            x,
            y,
            r.round().clamp(0, 255),
            g.round().clamp(0, 255),
            b.round().clamp(0, 255),
          );
        }
      }

      var result = leveled;
      if (denoise > 0.05) {
        final blurred = img.gaussianBlur(img.Image.from(result), radius: 1);
        final mix = (denoise * 0.65).clamp(0.0, 0.65);
        for (int y = 0; y < h; y++) {
          for (int x = 0; x < w; x++) {
            final a = result.getPixel(x, y);
            final bl = blurred.getPixel(x, y);
            result.setPixelRgb(
              x,
              y,
              (a.r * (1 - mix) + bl.r * mix).round().clamp(0, 255),
              (a.g * (1 - mix) + bl.g * mix).round().clamp(0, 255),
              (a.b * (1 - mix) + bl.b * mix).round().clamp(0, 255),
            );
          }
        }
      }

      if (sharpness > 0.05) {
        result = ImageFilters.apply(
          result,
          FilterParams(sharpness: sharpness * 100.0),
        );
      }

      return Uint8List.fromList(img.encodeJpg(result, quality: 92));
    });
  }

  /// Detects separated high-contrast object centroids via connected components.
  static Future<List<NormPoint>> countBlobs({
    required Uint8List rawBytes,
    bool detectDark = true,
    double sensitivity = 0.5,
    int maxItems = 500,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) return const <NormPoint>[];
      var src = img.bakeOrientation(decoded);
      const maxDim = 420;
      if (math.max(src.width, src.height) > maxDim) {
        src = src.width >= src.height
            ? img.copyResize(src, width: maxDim, interpolation: img.Interpolation.average)
            : img.copyResize(src, height: maxDim, interpolation: img.Interpolation.average);
      }
      final w = src.width;
      final h = src.height;
      final gray = Uint8List(w * h);
      final integral = _buildLumaIntegral(src, gray);
      final radius = math.max(10, math.max(w, h) ~/ 14);
      final delta = 8.0 + (1.0 - sensitivity.clamp(0.0, 1.0)) * 28.0;

      final mask = Uint8List(w * h);
      for (int y = 0; y < h; y++) {
        for (int x = 0; x < w; x++) {
          final mean = _boxMean(integral, w, h, x, y, radius);
          final v = gray[y * w + x].toDouble();
          if (detectDark ? (mean - v > delta) : (v - mean > delta)) {
            mask[y * w + x] = 1;
          }
        }
      }

      final visited = Uint8List(w * h);
      final totalArea = w * h;
      final minArea = math.max(12, (totalArea * 0.00045).round());
      final maxArea = (totalArea * 0.14).round();
      final points = <NormPoint>[];
      final queue = Queue<int>();

      for (int start = 0; start < totalArea; start++) {
        if (mask[start] == 0 || visited[start] == 1) continue;
        visited[start] = 1;
        queue.add(start);
        int count = 0;
        double sumX = 0, sumY = 0;
        bool touchesEdge = false;

        while (queue.isNotEmpty) {
          final idx = queue.removeFirst();
          final cx = idx % w;
          final cy = idx ~/ w;
          count++;
          sumX += cx;
          sumY += cy;
          if (cx == 0 || cy == 0 || cx == w - 1 || cy == h - 1) {
            touchesEdge = true;
          }
          if (cx > 0 && mask[idx - 1] == 1 && visited[idx - 1] == 0) {
            visited[idx - 1] = 1;
            queue.add(idx - 1);
          }
          if (cx < w - 1 && mask[idx + 1] == 1 && visited[idx + 1] == 0) {
            visited[idx + 1] = 1;
            queue.add(idx + 1);
          }
          if (cy > 0 && mask[idx - w] == 1 && visited[idx - w] == 0) {
            visited[idx - w] = 1;
            queue.add(idx - w);
          }
          if (cy < h - 1 && mask[idx + w] == 1 && visited[idx + w] == 0) {
            visited[idx + w] = 1;
            queue.add(idx + w);
          }
        }

        if (!touchesEdge && count >= minArea && count <= maxArea) {
          points.add(NormPoint(sumX / count / w, sumY / count / h));
          if (points.length >= maxItems) break;
        }
      }

      return points;
    });
  }

  /// Renders numbered badge circles onto a photo for exporting counted items.
  static Future<Uint8List> bakeCountMarkers({
    required Uint8List rawBytes,
    required List<NormPoint> points,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode image.');
      }
      final canvas = img.Image.from(img.bakeOrientation(decoded));
      final r = (math.min(canvas.width, canvas.height) * 0.022).round().clamp(12, 34);
      final font = r >= 22 ? img.arial24 : img.arial14;

      for (int i = 0; i < points.length; i++) {
        final cx = (points[i].x * canvas.width).round().clamp(r, canvas.width - r);
        final cy = (points[i].y * canvas.height).round().clamp(r, canvas.height - r);
        img.fillCircle(
          canvas,
          x: cx,
          y: cy,
          radius: r,
          color: img.ColorRgba8(9, 9, 11, 235),
        );
        img.drawCircle(
          canvas,
          x: cx,
          y: cy,
          radius: r,
          color: img.ColorRgb8(255, 255, 255),
        );
        final label = '${i + 1}';
        int tw = 0;
        for (final ch in label.codeUnits) {
          tw += font.characters[ch]?.xAdvance ?? (font.size ~/ 2);
        }
        img.drawString(
          canvas,
          label,
          font: font,
          x: cx - tw ~/ 2,
          y: cy - font.lineHeight ~/ 2,
          color: img.ColorRgb8(255, 255, 255),
        );
      }
      return Uint8List.fromList(img.encodeJpg(canvas, quality: 92));
    });
  }

  /// Crops a portrait to exact passport/ID ratio with optional edge-flood solid backdrop replacement.
  static Future<Uint8List> makeIdPhoto({
    required Uint8List rawBytes,
    required double aspectRatio,
    double zoom = 1.0,
    double panX = 0.0,
    double panY = 0.0,
    int? backgroundColorValue,
    double bgTolerance = 0.16,
    double brightness = 0.0,
    double contrast = 0.0,
    int outputWidth = 826,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode portrait image.');
      }
      final src = img.bakeOrientation(decoded);
      final targetRatio = aspectRatio.clamp(0.4, 2.0);
      final srcRatio = src.width / math.max(1, src.height);

      double baseW, baseH;
      if (srcRatio > targetRatio) {
        baseH = src.height.toDouble();
        baseW = baseH * targetRatio;
      } else {
        baseW = src.width.toDouble();
        baseH = baseW / targetRatio;
      }
      final z = zoom.clamp(1.0, 3.0);
      final cropW = (baseW / z).round().clamp(16, src.width);
      final cropH = (baseH / z).round().clamp(16, src.height);
      final maxOffsetX = (src.width - cropW) / 2.0;
      final maxOffsetY = (src.height - cropH) / 2.0;
      final cx = (src.width / 2.0 + panX.clamp(-1.0, 1.0) * maxOffsetX);
      final cy = (src.height / 2.0 + panY.clamp(-1.0, 1.0) * maxOffsetY);
      final x0 = (cx - cropW / 2.0).round().clamp(0, src.width - cropW);
      final y0 = (cy - cropH / 2.0).round().clamp(0, src.height - cropH);

      var cropped = img.copyCrop(src, x: x0, y: y0, width: cropW, height: cropH);
      final outH = (outputWidth / targetRatio).round();
      cropped = img.copyResize(
        cropped,
        width: outputWidth,
        height: outH,
        interpolation: img.Interpolation.linear,
      );

      if (backgroundColorValue != null) {
        _replaceExteriorBackdrop(
          cropped,
          (backgroundColorValue >> 16) & 0xFF,
          (backgroundColorValue >> 8) & 0xFF,
          backgroundColorValue & 0xFF,
          bgTolerance,
        );
      }

      if (brightness.abs() > 0.5 || contrast.abs() > 0.5) {
        cropped = ImageFilters.apply(
          cropped,
          FilterParams(brightness: brightness, contrast: contrast),
        );
      }

      return Uint8List.fromList(img.encodeJpg(cropped, quality: 94));
    });
  }

  /// Tiles copies of an ID photo cleanly onto a printable A4 or 4×6" PDF sheet.
  static Future<Uint8List> makeIdPhotoSheetPdf({
    required Uint8List photoBytes,
    required double photoWidthMm,
    required double photoHeightMm,
    bool isA4 = true,
  }) async {
    final format = isA4
        ? PdfPageFormat.a4
        : const PdfPageFormat(4 * PdfPageFormat.inch, 6 * PdfPageFormat.inch);
    const margin = 8 * PdfPageFormat.mm;
    const gap = 3 * PdfPageFormat.mm;
    final boxW = photoWidthMm * PdfPageFormat.mm;
    final boxH = photoHeightMm * PdfPageFormat.mm;

    final cols = math.max(1, ((format.width - margin * 2 + gap) / (boxW + gap)).floor());
    final rows = math.max(1, ((format.height - margin * 2 + gap) / (boxH + gap)).floor());
    final mem = pw.MemoryImage(photoBytes);

    final doc = pw.Document(title: 'Scankel ID Photo Sheet');
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: const pw.EdgeInsets.all(margin),
        build: (_) => pw.Center(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: List.generate(rows, (r) {
              return pw.Padding(
                padding: pw.EdgeInsets.only(bottom: r == rows - 1 ? 0 : gap),
                child: pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.center,
                  children: List.generate(cols, (c) {
                    return pw.Padding(
                      padding: pw.EdgeInsets.only(right: c == cols - 1 ? 0 : gap),
                      child: pw.Container(
                        width: boxW,
                        height: boxH,
                        decoration: pw.BoxDecoration(
                          border: pw.Border.all(
                            color: PdfColors.grey400,
                            width: 0.5,
                          ),
                        ),
                        child: pw.Image(mem, fit: pw.BoxFit.cover),
                      ),
                    );
                  }),
                ),
              );
            }),
          ),
        ),
      ),
    );
    return Uint8List.fromList(await doc.save());
  }

  static void _replaceExteriorBackdrop(
    img.Image image,
    int tr,
    int tg,
    int tb,
    double tolerance,
  ) {
    final w = image.width;
    final h = image.height;
    // Sample average top/upper-side edge background color.
    double sr = 0, sg = 0, sb = 0;
    int count = 0;
    for (int x = 0; x < w; x += math.max(1, w ~/ 24)) {
      final p = image.getPixel(x, 2);
      sr += p.r;
      sg += p.g;
      sb += p.b;
      count++;
    }
    for (int y = 0; y < h ~/ 2; y += math.max(1, h ~/ 20)) {
      final pL = image.getPixel(2, y);
      final pR = image.getPixel(w - 3, y);
      sr += pL.r + pR.r;
      sg += pL.g + pR.g;
      sb += pL.b + pR.b;
      count += 2;
    }
    final br = sr / count;
    final bg = sg / count;
    final bb = sb / count;
    final thr = (tolerance * 255.0 * 1.9).clamp(18.0, 145.0);
    final thr2 = thr * thr;

    final visited = Uint8List(w * h);
    final queue = Queue<int>();

    void trySeed(int x, int y) {
      final idx = y * w + x;
      if (visited[idx] == 1) return;
      final p = image.getPixel(x, y);
      final dr = p.r - br;
      final dg = p.g - bg;
      final db = p.b - bb;
      if (dr * dr + dg * dg + db * db <= thr2) {
        visited[idx] = 1;
        queue.add(idx);
      }
    }

    for (int x = 0; x < w; x++) {
      trySeed(x, 0);
    }
    for (int y = 0; y < (h * 0.72).round(); y++) {
      trySeed(0, y);
      trySeed(w - 1, y);
    }

    while (queue.isNotEmpty) {
      final idx = queue.removeFirst();
      final x = idx % w;
      final y = idx ~/ w;
      image.setPixelRgb(x, y, tr, tg, tb);
      if (x > 0) trySeed(x - 1, y);
      if (x < w - 1) trySeed(x + 1, y);
      if (y > 0) trySeed(x, y - 1);
      if (y < h - 1) trySeed(x, y + 1);
    }
  }

  static Float64List _buildLumaIntegral(img.Image src, [Uint8List? outGray]) {
    final w = src.width;
    final h = src.height;
    final stride = w + 1;
    final integral = Float64List((w + 1) * (h + 1));
    for (int y = 0; y < h; y++) {
      double rowSum = 0;
      for (int x = 0; x < w; x++) {
        final p = src.getPixel(x, y);
        final luma = 0.2126 * p.r + 0.7152 * p.g + 0.0722 * p.b;
        if (outGray != null) outGray[y * w + x] = luma.round().clamp(0, 255);
        rowSum += luma;
        integral[(y + 1) * stride + (x + 1)] =
            integral[y * stride + (x + 1)] + rowSum;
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

  static void _alphaFillRect(
    img.Image canvas,
    int x0,
    int y0,
    int x1,
    int y1,
    int r,
    int g,
    int b,
    double alpha,
  ) {
    final lx0 = x0.clamp(0, canvas.width - 1);
    final ly0 = y0.clamp(0, canvas.height - 1);
    final lx1 = x1.clamp(0, canvas.width);
    final ly1 = y1.clamp(0, canvas.height);
    for (int y = ly0; y < ly1; y++) {
      for (int x = lx0; x < lx1; x++) {
        final dst = canvas.getPixel(x, y);
        canvas.setPixelRgb(
          x,
          y,
          (dst.r * (1 - alpha) + r * alpha).round().clamp(0, 255),
          (dst.g * (1 - alpha) + g * alpha).round().clamp(0, 255),
          (dst.b * (1 - alpha) + b * alpha).round().clamp(0, 255),
        );
      }
    }
  }

  static void _alphaCompositeScaled(
    img.Image canvas,
    img.Image overlay,
    int dstX,
    int dstY,
    double opacity,
  ) {
    for (int y = 0; y < overlay.height; y++) {
      final cy = dstY + y;
      if (cy < 0 || cy >= canvas.height) continue;
      for (int x = 0; x < overlay.width; x++) {
        final cx = dstX + x;
        if (cx < 0 || cx >= canvas.width) continue;
        final src = overlay.getPixel(x, y);
        final a = (src.a / 255.0) * opacity;
        if (a <= 0.01) continue;
        final dst = canvas.getPixel(cx, cy);
        canvas.setPixelRgb(
          cx,
          cy,
          (dst.r * (1 - a) + src.r * a).round().clamp(0, 255),
          (dst.g * (1 - a) + src.g * a).round().clamp(0, 255),
          (dst.b * (1 - a) + src.b * a).round().clamp(0, 255),
        );
      }
    }
  }
}
