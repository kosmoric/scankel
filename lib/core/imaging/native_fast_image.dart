import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/document_model.dart';
import '../models/filter_params.dart';
import 'edge_detector.dart';

/// Output of native single-pass full-res render + upright original + thumbnail.
class NativeRenderedPage {
  final Uint8List originalJpg;
  final Uint8List jpegBytes;
  final Uint8List thumbnailBytes;
  final int width;
  final int height;

  const NativeRenderedPage({
    required this.originalJpg,
    required this.jpegBytes,
    required this.thumbnailBytes,
    required this.width,
    required this.height,
  });
}

/// Output of Stage 1 progressive review (cropped upright base + resolved quad).
class NativeWarpedBase {
  final Uint8List warpedBaseJpg;
  final QuadPoints detectedQuad;

  const NativeWarpedBase({
    required this.warpedBaseJpg,
    required this.detectedQuad,
  });
}

/// Output of Stage 2 progressive review (enhanced preview + filter strip thumbnails).
class NativeEnhancedReview {
  final Uint8List previewJpg;
  final Map<DocumentFilter, Uint8List> thumbnails;

  const NativeEnhancedReview({
    required this.previewJpg,
    required this.thumbnails,
  });
}

/// Output of native single-pass review preview bundle (with perspective crop).
class NativeReviewBundle {
  final Uint8List warpedBaseJpg;
  final Uint8List previewJpg;
  final Map<DocumentFilter, Uint8List> thumbnails;
  final QuadPoints detectedQuad;

  const NativeReviewBundle({
    required this.warpedBaseJpg,
    required this.previewJpg,
    required this.thumbnails,
    required this.detectedQuad,
  });
}

/// Thin bridge to Android's native `FastImageProcessor` + `DocCornerDetector`
/// (`scankel/fast_image`, LiteRT 1.4.0, 16KB aligned).
/// Returns `null` on non-Android platforms or on any error so callers fall back
/// cleanly to pure-Dart [ImagePipeline].
class NativeFastImage {
  NativeFastImage._();

  static const MethodChannel _channel = MethodChannel('scankel/fast_image');

  static bool get isSupported => Platform.isAndroid;

  static Future<bool> warmupDetector() async {
    if (!isSupported) return false;
    try {
      return (await _channel.invokeMethod<bool>('warmupDetector')) ?? false;
    } catch (e) {
      debugPrint('NativeFastImage.warmupDetector failed: $e');
      return false;
    }
  }

  static Future<EdgeDetectionResult?> detectCornersYuv({
    required Uint8List yBytes,
    required Uint8List uBytes,
    required Uint8List vBytes,
    required int width,
    required int height,
    required int yRowStride,
    required int uvRowStride,
    required int uvPixelStride,
    int rotationQuarterTurns = 0,
  }) async {
    if (!isSupported) return null;
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>(
        'detectCornersYuv',
        {
          'yBytes': yBytes,
          'uBytes': uBytes,
          'vBytes': vBytes,
          'width': width,
          'height': height,
          'yRowStride': yRowStride,
          'uvRowStride': uvRowStride,
          'uvPixelStride': uvPixelStride,
          'rotationQuarterTurns': rotationQuarterTurns,
        },
      );
      if (res == null) return null;
      final found = (res['found'] as bool?) ?? false;
      final conf = ((res['confidence'] as num?) ?? 0.0).toDouble();
      final rawQuad = res['quad'];
      final quad = _parseQuad(rawQuad) ?? QuadPoints.full;
      return EdgeDetectionResult(
        quad: quad,
        confidence: conf,
        foundDocument: found,
      );
    } catch (e) {
      debugPrint('NativeFastImage.detectCornersYuv failed: $e');
      return null;
    }
  }

  static Future<NativeWarpedBase?> prepareWarpedBase({
    required Uint8List bytes,
    QuadPoints? quad,
    QuadPoints? fallbackQuad,
    bool autoDetectQuad = false,
    int previewMaxDim = 2000,
  }) async {
    if (!isSupported) return null;
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>(
        'prepareWarpedBase',
        {
          'bytes': bytes,
          'previewMaxDim': previewMaxDim,
          'autoDetectQuad': autoDetectQuad,
          if (quad != null && !quad.isFullFrame) 'quad': _quadToList(quad),
          if (fallbackQuad != null && !fallbackQuad.isFullFrame)
            'fallbackQuad': _quadToList(fallbackQuad),
        },
      );
      if (res == null) return null;
      final base = res['warpedBaseJpg'] as Uint8List?;
      if (base == null) return null;
      return NativeWarpedBase(
        warpedBaseJpg: base,
        detectedQuad: _parseQuad(res['quad']) ?? quad ?? QuadPoints.full,
      );
    } catch (e) {
      debugPrint('NativeFastImage.prepareWarpedBase failed: $e');
      return null;
    }
  }

  static Future<NativeEnhancedReview?> enhanceReviewFromBase({
    required Uint8List warpedBaseJpg,
    required DocumentFilter initialFilter,
    required int quarterTurns,
    required List<DocumentFilter> filterOrder,
    int previewMaxDim = 2000,
    int thumbMaxDim = 160,
  }) async {
    if (!isSupported) return null;
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>(
        'enhanceReviewFromBase',
        {
          'warpedBaseJpg': warpedBaseJpg,
          'initialFilter': initialFilter.name,
          'quarterTurns': quarterTurns,
          'previewMaxDim': previewMaxDim,
          'thumbMaxDim': thumbMaxDim,
          'filterOrder': filterOrder.map((f) => f.name).toList(),
        },
      );
      if (res == null) return null;
      final prev = res['previewJpg'] as Uint8List?;
      final rawThumbs = res['thumbnails'] as Map<Object?, Object?>?;
      if (prev == null || rawThumbs == null) return null;
      final thumbs = <DocumentFilter, Uint8List>{};
      for (final f in filterOrder) {
        final tb = rawThumbs[f.name];
        if (tb is Uint8List) thumbs[f] = tb;
      }
      return NativeEnhancedReview(
        previewJpg: prev,
        thumbnails: thumbs,
      );
    } catch (e) {
      debugPrint('NativeFastImage.enhanceReviewFromBase failed: $e');
      return null;
    }
  }

  static Future<NativeReviewBundle?> prepareReviewBundle({
    required Uint8List bytes,
    required DocumentFilter initialFilter,
    required int quarterTurns,
    required List<DocumentFilter> filterOrder,
    QuadPoints? quad,
    QuadPoints? fallbackQuad,
    bool autoDetectQuad = false,
    int previewMaxDim = 2000,
    int thumbMaxDim = 160,
  }) async {
    if (!isSupported) return null;
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>(
        'prepareReviewBundle',
        {
          'bytes': bytes,
          'initialFilter': initialFilter.name,
          'quarterTurns': quarterTurns,
          'previewMaxDim': previewMaxDim,
          'thumbMaxDim': thumbMaxDim,
          'autoDetectQuad': autoDetectQuad,
          if (quad != null && !quad.isFullFrame) 'quad': _quadToList(quad),
          if (fallbackQuad != null && !fallbackQuad.isFullFrame)
            'fallbackQuad': _quadToList(fallbackQuad),
          'filterOrder': filterOrder.map((f) => f.name).toList(),
        },
      );
      if (res == null) return null;
      final base = res['warpedBaseJpg'] as Uint8List?;
      final prev = res['previewJpg'] as Uint8List?;
      final rawThumbs = res['thumbnails'] as Map<Object?, Object?>?;
      if (base == null || prev == null || rawThumbs == null) return null;

      final thumbs = <DocumentFilter, Uint8List>{};
      for (final f in filterOrder) {
        final tb = rawThumbs[f.name];
        if (tb is Uint8List) thumbs[f] = tb;
      }
      return NativeReviewBundle(
        warpedBaseJpg: base,
        previewJpg: prev,
        thumbnails: thumbs,
        detectedQuad: _parseQuad(res['quad']) ?? quad ?? QuadPoints.full,
      );
    } catch (e) {
      debugPrint('NativeFastImage.prepareReviewBundle failed: $e');
      return null;
    }
  }

  static Future<Uint8List?> filterImage({
    required Uint8List bytes,
    required DocumentFilter filter,
    required int quarterTurns,
    int maxDim = 2000,
    int jpegQuality = 90,
  }) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('filterImage', {
        'bytes': bytes,
        'filter': filter.name,
        'quarterTurns': quarterTurns,
        'maxDim': maxDim,
        'jpegQuality': jpegQuality,
      });
    } catch (e) {
      debugPrint('NativeFastImage.filterImage failed: $e');
      return null;
    }
  }

  static Future<Uint8List?> normalizeImage({
    required Uint8List bytes,
    int maxDim = 2400,
    int jpegQuality = 92,
  }) async {
    if (!isSupported) return null;
    try {
      return await _channel.invokeMethod<Uint8List>('normalizeImage', {
        'bytes': bytes,
        'maxDim': maxDim,
        'jpegQuality': jpegQuality,
      });
    } catch (e) {
      debugPrint('NativeFastImage.normalizeImage failed: $e');
      return null;
    }
  }

  /// Native Android 2-page book spread warp + center split with subtle gutter trim.
  /// Returns `[page1Jpg, page2Jpg]` ordered according to [rtlOrder].
  static Future<List<Uint8List>?> splitBookSpread({
    required Uint8List bytes,
    double splitRatio = 0.5,
    double gutterTrimRatio = 0.015,
    bool rtlOrder = false,
    bool autoDetectQuad = true,
    QuadPoints? quad,
    QuadPoints? fallbackQuad,
    int maxSpreadDim = 3200,
    int jpegQuality = 92,
  }) async {
    if (!isSupported) return null;
    try {
      final res = await _channel.invokeListMethod<Uint8List>(
        'splitBookSpread',
        {
          'bytes': bytes,
          'splitRatio': splitRatio,
          'gutterTrimRatio': gutterTrimRatio,
          'rtlOrder': rtlOrder,
          'autoDetectQuad': autoDetectQuad,
          'maxSpreadDim': maxSpreadDim,
          'jpegQuality': jpegQuality,
          if (quad != null && !quad.isFullFrame) 'quad': _quadToList(quad),
          if (fallbackQuad != null && !fallbackQuad.isFullFrame)
            'fallbackQuad': _quadToList(fallbackQuad),
        },
      );
      if (res == null || res.length != 2) return null;
      return res;
    } catch (e) {
      debugPrint('NativeFastImage.splitBookSpread failed: $e');
      return null;
    }
  }

  static Future<NativeRenderedPage?> renderAndSplitThumb({
    required Uint8List bytes,
    required DocumentFilter filter,
    required int quarterTurns,
    QuadPoints? quad,
    int maxDim = 2400,
    int jpegQuality = 92,
    int thumbMaxDim = 360,
  }) async {
    if (!isSupported) return null;
    try {
      final res = await _channel.invokeMapMethod<Object?, Object?>(
        'renderAndSplitThumb',
        {
          'bytes': bytes,
          'filter': filter.name,
          'quarterTurns': quarterTurns,
          if (quad != null && !quad.isFullFrame) 'quad': _quadToList(quad),
          'maxDim': maxDim,
          'jpegQuality': jpegQuality,
          'thumbMaxDim': thumbMaxDim,
        },
      );
      if (res == null) return null;
      final orig = res['originalJpg'] as Uint8List?;
      final jpg = res['jpegBytes'] as Uint8List?;
      final thumb = res['thumbnailBytes'] as Uint8List?;
      final w = res['width'] as int?;
      final h = res['height'] as int?;
      if (orig == null || jpg == null || thumb == null || w == null || h == null) {
        return null;
      }
      return NativeRenderedPage(
        originalJpg: orig,
        jpegBytes: jpg,
        thumbnailBytes: thumb,
        width: w,
        height: h,
      );
    } catch (e) {
      debugPrint('NativeFastImage.renderAndSplitThumb failed: $e');
      return null;
    }
  }

  static Float64List _quadToList(QuadPoints q) => Float64List.fromList([
        q.topLeft.x,
        q.topLeft.y,
        q.topRight.x,
        q.topRight.y,
        q.bottomRight.x,
        q.bottomRight.y,
        q.bottomLeft.x,
        q.bottomLeft.y,
      ]);

  static QuadPoints? _parseQuad(Object? raw) {
    if (raw is Float64List && raw.length == 8) {
      return QuadPoints(
        topLeft: PointF(raw[0], raw[1]),
        topRight: PointF(raw[2], raw[3]),
        bottomRight: PointF(raw[4], raw[5]),
        bottomLeft: PointF(raw[6], raw[7]),
      );
    }
    if (raw is List && raw.length == 8) {
      double d(int i) => (raw[i] as num).toDouble();
      return QuadPoints(
        topLeft: PointF(d(0), d(1)),
        topRight: PointF(d(2), d(3)),
        bottomRight: PointF(d(4), d(5)),
        bottomLeft: PointF(d(6), d(7)),
      );
    }
    return null;
  }
}
