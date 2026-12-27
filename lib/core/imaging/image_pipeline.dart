import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import '../constants/app_constants.dart';
import '../models/document_model.dart';
import '../models/filter_params.dart';
import 'annotation_baker.dart';
import 'edge_detector.dart';
import 'image_filters.dart';
import 'native_fast_image.dart';
import 'perspective_transformer.dart';

/// Stage 1 output for progressive [CaptureReviewScreen] loading.
class WarpedBaseBundle {
  final Uint8List warpedBaseJpg;
  final QuadPoints detectedQuad;

  const WarpedBaseBundle({
    required this.warpedBaseJpg,
    this.detectedQuad = QuadPoints.full,
  });
}

/// Stage 2 output for progressive [CaptureReviewScreen] loading.
class EnhancedReviewBundle {
  final Uint8List previewJpg;
  final Map<DocumentFilter, Uint8List> thumbnails;

  const EnhancedReviewBundle({
    required this.previewJpg,
    required this.thumbnails,
  });
}

/// Fast single-pass bundle for [CaptureReviewScreen] so we decode a captured
/// page only ONCE instead of spawning 7 separate isolates.
class ReviewBundle {
  final Uint8List warpedBaseJpg;
  final Uint8List previewJpg;
  final Map<DocumentFilter, Uint8List> thumbnails;
  final QuadPoints detectedQuad;

  const ReviewBundle({
    required this.warpedBaseJpg,
    required this.previewJpg,
    required this.thumbnails,
    this.detectedQuad = QuadPoints.full,
  });
}

/// Output bundle returned after rendering a scanned page.
class RenderedPageResult {
  final Uint8List jpegBytes;
  final Uint8List thumbnailBytes;
  final int width;
  final int height;

  const RenderedPageResult({
    required this.jpegBytes,
    required this.thumbnailBytes,
    required this.width,
    required this.height,
  });
}

/// Output bundle returned after processing an imported/drawn signature.
class ProcessedSignatureResult {
  final Uint8List pngBytes;
  final double aspectRatio;

  const ProcessedSignatureResult({
    required this.pngBytes,
    required this.aspectRatio,
  });
}

/// Isolate-offloaded image processing pipeline so the UI thread stays responsive.
class ImagePipeline {
  ImagePipeline._();

  /// Normalizes EXIF orientation and converts any JPG/PNG/WebP/BMP into upright JPEG bytes.
  static Future<Uint8List> normalizeImportedImage(Uint8List rawBytes) async {
    final nativeBytes = await NativeFastImage.normalizeImage(bytes: rawBytes);
    if (nativeBytes != null) return nativeBytes;
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Unsupported or corrupted image file.');
      }
      final upright = img.bakeOrientation(decoded);
      final maxSide = math.max(upright.width, upright.height);
      final sized = maxSide > 2400
          ? (upright.width >= upright.height
              ? img.copyResize(upright, width: 2400, interpolation: img.Interpolation.linear)
              : img.copyResize(upright, height: 2400, interpolation: img.Interpolation.linear))
          : upright;
      return Uint8List.fromList(img.encodeJpg(sized, quality: 92));
    });
  }

  /// Runs native Android DocCornerNet edge detection when available, falling
  /// back to pure-Dart multi-channel document edge detection off the UI thread.
  static Future<EdgeDetectionResult> detectEdges(Uint8List imageBytes) async {
    final native = await NativeFastImage.detectCornersBytes(imageBytes);
    if (native != null) return native;
    return Isolate.run(() => EdgeDetector.detectFromBytes(imageBytes));
  }

  /// Stage 1 (~60ms on Android): resolves/snaps the 4-corner quad on the full-res
  /// image and returns the sharp cropped upright `warpedBaseJpg` (`2000px`, quality 90)
  /// so [CaptureReviewScreen] can show the cropped Original immediately.
  static Future<WarpedBaseBundle> prepareWarpedBase({
    required Uint8List originalBytes,
    required QuadPoints cropQuad,
    QuadPoints? fallbackQuad,
    bool autoDetectQuad = false,
    int previewMaxDim = 2000,
  }) async {
    final native = await NativeFastImage.prepareWarpedBase(
      bytes: originalBytes,
      quad: cropQuad.isFullFrame ? null : cropQuad,
      fallbackQuad:
          (fallbackQuad != null && !fallbackQuad.isFullFrame) ? fallbackQuad : null,
      autoDetectQuad: autoDetectQuad && cropQuad.isFullFrame,
      previewMaxDim: previewMaxDim,
    );
    if (native != null) {
      return WarpedBaseBundle(
        warpedBaseJpg: native.warpedBaseJpg,
        detectedQuad: native.detectedQuad,
      );
    }

    final quadJson = cropQuad.toJson();
    final fallbackQuadJson =
        (fallbackQuad != null && !fallbackQuad.isFullFrame)
            ? fallbackQuad.toJson()
            : null;
    return Isolate.run(() {
      final decoded = img.decodeImage(originalBytes);
      if (decoded == null) {
        return WarpedBaseBundle(warpedBaseJpg: originalBytes);
      }
      final needsOrient = decoded.exif.imageIfd.hasOrientation &&
          decoded.exif.imageIfd.orientation != 1;
      var base = img.bakeOrientation(decoded);
      var quad = QuadPoints.fromJson(quadJson);
      if (quad.isFullFrame) {
        if (fallbackQuadJson != null) {
          quad = QuadPoints.fromJson(fallbackQuadJson);
        } else if (autoDetectQuad) {
          final det = EdgeDetector.detectFromImage(base);
          if (det.foundDocument && !det.quad.isFullFrame) {
            quad = det.quad;
          }
        }
      }
      if (!quad.isFullFrame) {
        base = PerspectiveTransformer.warpQuad(
          base,
          quad,
          maxOutputDim: previewMaxDim,
        );
      } else {
        final maxSide = math.max(base.width, base.height);
        if (maxSide > previewMaxDim) {
          base = base.width >= base.height
              ? img.copyResize(base, width: previewMaxDim, interpolation: img.Interpolation.linear)
              : img.copyResize(base, height: previewMaxDim, interpolation: img.Interpolation.linear);
        }
      }
      final baseJpg = !needsOrient &&
              quad.isFullFrame &&
              math.max(decoded.width, decoded.height) <= previewMaxDim
          ? originalBytes
          : Uint8List.fromList(img.encodeJpg(base, quality: 90));
      return WarpedBaseBundle(warpedBaseJpg: baseJpg, detectedQuad: quad);
    });
  }

  /// Stage 2: enhances the already-cropped `warpedBaseJpg` + generates filter thumbnails.
  static Future<EnhancedReviewBundle> enhanceReviewFromBase({
    required Uint8List warpedBaseJpg,
    required FilterParams initialParams,
    required List<DocumentFilter> filterOrder,
    int previewMaxDim = 2000,
    int thumbMaxDim = 160,
  }) async {
    if (initialParams.brightness.abs() < 0.01 &&
        initialParams.contrast.abs() < 0.01 &&
        initialParams.sharpness < 0.5) {
      final native = await NativeFastImage.enhanceReviewFromBase(
        warpedBaseJpg: warpedBaseJpg,
        initialFilter: initialParams.filter,
        quarterTurns: initialParams.quarterTurns,
        filterOrder: filterOrder,
        previewMaxDim: previewMaxDim,
        thumbMaxDim: thumbMaxDim,
      );
      if (native != null) {
        return EnhancedReviewBundle(
          previewJpg: native.previewJpg,
          thumbnails: native.thumbnails,
        );
      }
    }

    final filterJson = initialParams.toJson();
    final filterNames = filterOrder.map((f) => f.name).toList();
    return Isolate.run(() {
      final decoded = img.decodeImage(warpedBaseJpg);
      if (decoded == null) {
        return EnhancedReviewBundle(
          previewJpg: warpedBaseJpg,
          thumbnails: {for (final f in filterOrder) f: warpedBaseJpg},
        );
      }
      final fp = FilterParams.fromJson(filterJson);
      final previewImg =
          fp.filter == DocumentFilter.original && fp.quarterTurns % 4 == 0
              ? decoded
              : ImageFilters.apply(decoded, fp);
      final previewJpg = identical(previewImg, decoded)
          ? warpedBaseJpg
          : Uint8List.fromList(img.encodeJpg(previewImg, quality: 90));

      final thumbBase = _makeThumbnail(decoded, thumbMaxDim);
      final thumbs = <DocumentFilter, Uint8List>{};
      for (final name in filterNames) {
        final f = DocumentFilter.values.firstWhere((e) => e.name == name);
        final rendered = ImageFilters.apply(
          thumbBase,
          FilterParams(filter: f, quarterTurns: fp.quarterTurns),
        );
        thumbs[f] = Uint8List.fromList(img.encodeJpg(rendered, quality: 76));
      }
      return EnhancedReviewBundle(previewJpg: previewJpg, thumbnails: thumbs);
    });
  }

  /// Decodes a captured page **once** in a background isolate and returns:
  /// - `warpedBaseJpg` (deskewed unfiltered base, capped at `previewMaxDim`)
  /// - `previewJpg` (filtered preview for `initialParams`)
  /// - `thumbnails` (all requested filter strip thumbnails at `thumbMaxDim`)
  static Future<ReviewBundle> prepareReviewBundle({
    required Uint8List originalBytes,
    required QuadPoints cropQuad,
    required FilterParams initialParams,
    required List<DocumentFilter> filterOrder,
    QuadPoints? fallbackQuad,
    bool autoDetectQuad = false,
    int previewMaxDim = 2000,
    int thumbMaxDim = 160,
  }) async {
    if (initialParams.brightness.abs() < 0.01 &&
        initialParams.contrast.abs() < 0.01 &&
        initialParams.sharpness < 0.5) {
      final native = await NativeFastImage.prepareReviewBundle(
        bytes: originalBytes,
        initialFilter: initialParams.filter,
        quarterTurns: initialParams.quarterTurns,
        filterOrder: filterOrder,
        quad: cropQuad.isFullFrame ? null : cropQuad,
        fallbackQuad: (fallbackQuad != null && !fallbackQuad.isFullFrame)
            ? fallbackQuad
            : null,
        autoDetectQuad: autoDetectQuad && cropQuad.isFullFrame,
        previewMaxDim: previewMaxDim,
        thumbMaxDim: thumbMaxDim,
      );
      if (native != null) {
        return ReviewBundle(
          warpedBaseJpg: native.warpedBaseJpg,
          previewJpg: native.previewJpg,
          thumbnails: native.thumbnails,
          detectedQuad: native.detectedQuad,
        );
      }
    }

    final quadJson = cropQuad.toJson();
    final fallbackQuadJson =
        (fallbackQuad != null && !fallbackQuad.isFullFrame)
            ? fallbackQuad.toJson()
            : null;
    final filterJson = initialParams.toJson();
    final filterNames = filterOrder.map((f) => f.name).toList();

    return Isolate.run(() {
      final decoded = img.decodeImage(originalBytes);
      if (decoded == null) {
        return ReviewBundle(
          warpedBaseJpg: originalBytes,
          previewJpg: originalBytes,
          thumbnails: {for (final f in filterOrder) f: originalBytes},
        );
      }

      final needsOrient = decoded.exif.imageIfd.hasOrientation &&
          decoded.exif.imageIfd.orientation != 1;
      var base = img.bakeOrientation(decoded);
      var quad = QuadPoints.fromJson(quadJson);
      if (quad.isFullFrame) {
        if (fallbackQuadJson != null) {
          quad = QuadPoints.fromJson(fallbackQuadJson);
        } else if (autoDetectQuad) {
          final det = EdgeDetector.detectFromImage(base);
          if (det.foundDocument && !det.quad.isFullFrame) {
            quad = det.quad;
          }
        }
      }
      if (!quad.isFullFrame) {
        base = PerspectiveTransformer.warpQuad(
          base,
          quad,
          maxOutputDim: previewMaxDim,
        );
      } else {
        final maxSide = math.max(base.width, base.height);
        if (maxSide > previewMaxDim) {
          base = base.width >= base.height
              ? img.copyResize(base, width: previewMaxDim, interpolation: img.Interpolation.linear)
              : img.copyResize(base, height: previewMaxDim, interpolation: img.Interpolation.linear);
        }
      }

      final fp = FilterParams.fromJson(filterJson);
      final baseJpg = !needsOrient &&
              quad.isFullFrame &&
              math.max(decoded.width, decoded.height) <= previewMaxDim
          ? originalBytes
          : Uint8List.fromList(img.encodeJpg(base, quality: 90));

      final previewImg = fp.filter == DocumentFilter.original && fp.quarterTurns % 4 == 0
          ? base
          : ImageFilters.apply(base, fp);
      final previewJpg = identical(previewImg, base)
          ? baseJpg
          : Uint8List.fromList(img.encodeJpg(previewImg, quality: 90));

      final thumbBase = _makeThumbnail(base, thumbMaxDim);
      final thumbs = <DocumentFilter, Uint8List>{};
      for (final name in filterNames) {
        final f = DocumentFilter.values.firstWhere((e) => e.name == name);
        final rendered = ImageFilters.apply(
          thumbBase,
          FilterParams(filter: f, quarterTurns: fp.quarterTurns),
        );
        thumbs[f] = Uint8List.fromList(img.encodeJpg(rendered, quality: 72));
      }

      return ReviewBundle(
        warpedBaseJpg: baseJpg,
        previewJpg: previewJpg,
        thumbnails: thumbs,
        detectedQuad: quad,
      );
    });
  }

  /// Full render: crop/deskew -> filter + sliders + rotate -> bake annotations -> JPEG + thumbnail.
  static Future<RenderedPageResult> renderPage({
    required Uint8List originalBytes,
    required QuadPoints cropQuad,
    required FilterParams filterParams,
    PageAnnotations annotations = const PageAnnotations(),
    Map<String, Uint8List> signaturePngBytes = const {},
    int maxOutputDim = 2400,
    double? forcedAspectRatio,
    int jpegQuality = 92,
  }) {
    final quadJson = cropQuad.toJson();
    final filterJson = filterParams.toJson();
    final annJson = annotations.toJson();

    return Isolate.run(() {
      final decoded = img.decodeImage(originalBytes);
      if (decoded == null) {
        throw const FormatException('Could not decode original page image.');
      }
      var working = img.bakeOrientation(decoded);
      final quad = QuadPoints.fromJson(quadJson);
      final filters = FilterParams.fromJson(filterJson);
      final ann = PageAnnotations.fromJson(annJson);

      if (!quad.isFullFrame) {
        working = PerspectiveTransformer.warpQuad(
          working,
          quad,
          maxOutputDim: maxOutputDim,
          forcedAspectRatio: forcedAspectRatio,
        );
      }

      working = ImageFilters.apply(working, filters);

      if (!ann.isEmpty) {
        working = AnnotationBaker.bake(
          baseImage: working,
          annotations: ann,
          signaturePngBytes: signaturePngBytes,
        );
      }

      final jpg = Uint8List.fromList(img.encodeJpg(working, quality: jpegQuality));
      final thumbImg = _makeThumbnail(working, AppConstants.thumbnailMaxDim);
      final thumb = Uint8List.fromList(img.encodeJpg(thumbImg, quality: 78));

      return RenderedPageResult(
        jpegBytes: jpg,
        thumbnailBytes: thumb,
        width: working.width,
        height: working.height,
      );
    });
  }

  /// Fast downscaled preview for interactive filter sliders.
  static Future<Uint8List> renderFilterPreview({
    required Uint8List croppedBaseBytes,
    required FilterParams filterParams,
    int maxDim = AppConstants.previewMaxDim,
    int jpegQuality = 90,
  }) async {
    if (filterParams.brightness.abs() < 0.01 &&
        filterParams.contrast.abs() < 0.01 &&
        filterParams.sharpness < 0.5) {
      final nativeBytes = await NativeFastImage.filterImage(
        bytes: croppedBaseBytes,
        filter: filterParams.filter,
        quarterTurns: filterParams.quarterTurns,
        maxDim: maxDim,
        jpegQuality: jpegQuality,
      );
      if (nativeBytes != null) return nativeBytes;
    }
    final filterJson = filterParams.toJson();
    return Isolate.run(() {
      final decoded = img.decodeImage(croppedBaseBytes);
      if (decoded == null) return croppedBaseBytes;
      final maxSide = math.max(decoded.width, decoded.height);
      final base = maxSide > maxDim
          ? (decoded.width >= decoded.height
              ? img.copyResize(decoded, width: maxDim, interpolation: img.Interpolation.linear)
              : img.copyResize(decoded, height: maxDim, interpolation: img.Interpolation.linear))
          : decoded;
      final filtered = ImageFilters.apply(base, FilterParams.fromJson(filterJson));
      return Uint8List.fromList(img.encodeJpg(filtered, quality: jpegQuality));
    });
  }

  /// Returns a deskewed, unfiltered base image bytes (useful for smooth live filter previews).
  static Future<Uint8List> warpPreviewBase({
    required Uint8List originalBytes,
    required QuadPoints cropQuad,
    int maxDim = AppConstants.previewMaxDim,
    double? forcedAspectRatio,
  }) {
    final quadJson = cropQuad.toJson();
    return Isolate.run(() {
      final decoded = img.decodeImage(originalBytes);
      if (decoded == null) return originalBytes;
      var base = img.bakeOrientation(decoded);
      final quad = QuadPoints.fromJson(quadJson);
      if (!quad.isFullFrame) {
        base = PerspectiveTransformer.warpQuad(
          base,
          quad,
          maxOutputDim: maxDim,
          forcedAspectRatio: forcedAspectRatio,
        );
      } else {
        final maxSide = math.max(base.width, base.height);
        if (maxSide > maxDim) {
          base = base.width >= base.height
              ? img.copyResize(base, width: maxDim, interpolation: img.Interpolation.linear)
              : img.copyResize(base, height: maxDim, interpolation: img.Interpolation.linear);
        }
      }
      return Uint8List.fromList(img.encodeJpg(base, quality: 88));
    });
  }

  /// Resizes and encodes an image for PDF compression or JPG/PNG export.
  static Future<Uint8List> encodeForExport({
    required Uint8List sourceBytes,
    required int maxLongEdge,
    required int jpegQuality,
    bool asPng = false,
  }) {
    return Isolate.run(() {
      final decoded = img.decodeImage(sourceBytes);
      if (decoded == null) return sourceBytes;
      var out = decoded;
      if (maxLongEdge > 0) {
        final maxSide = math.max(out.width, out.height);
        if (maxSide > maxLongEdge) {
          out = out.width >= out.height
              ? img.copyResize(out, width: maxLongEdge, interpolation: img.Interpolation.average)
              : img.copyResize(out, height: maxLongEdge, interpolation: img.Interpolation.average);
        }
      }
      if (asPng) {
        return Uint8List.fromList(img.encodePng(out, level: 6));
      }
      return Uint8List.fromList(img.encodeJpg(out, quality: jpegQuality));
    });
  }

  /// Cleans an imported signature image (removes white paper background if needed) and trims it.
  static Future<ProcessedSignatureResult> processSignatureImage(Uint8List rawBytes) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Unsupported signature image.');
      }
      final cleaned = ImageFilters.extractTransparentSignature(decoded);
      final ratio = cleaned.height / math.max(1, cleaned.width);
      return ProcessedSignatureResult(
        pngBytes: Uint8List.fromList(img.encodePng(cleaned)),
        aspectRatio: ratio.clamp(0.1, 3.0),
      );
    });
  }

  static img.Image _makeThumbnail(img.Image src, int maxDim) {
    final maxSide = math.max(src.width, src.height);
    if (maxSide <= maxDim) return src;
    return src.width >= src.height
        ? img.copyResize(src, width: maxDim, interpolation: img.Interpolation.average)
        : img.copyResize(src, height: maxDim, interpolation: img.Interpolation.average);
  }
}
