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
import 'perspective_transformer.dart';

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
  static Future<Uint8List> normalizeImportedImage(Uint8List rawBytes) {
    return Isolate.run(() {
      final decoded = img.decodeImage(rawBytes);
      if (decoded == null) {
        throw const FormatException('Unsupported or corrupted image file.');
      }
      final upright = img.bakeOrientation(decoded);
      // Cap extreme dimensions only if above 4096px to keep memory safe on mobile devices.
      final maxSide = math.max(upright.width, upright.height);
      final sized = maxSide > 4096
          ? (upright.width >= upright.height
              ? img.copyResize(upright, width: 4096, interpolation: img.Interpolation.linear)
              : img.copyResize(upright, height: 4096, interpolation: img.Interpolation.linear))
          : upright;
      return Uint8List.fromList(img.encodeJpg(sized, quality: 94));
    });
  }

  /// Runs smart document edge detection off the UI thread.
  static Future<EdgeDetectionResult> detectEdges(Uint8List imageBytes) {
    return Isolate.run(() => EdgeDetector.detectFromBytes(imageBytes));
  }

  /// Full render: crop/deskew -> filter + sliders + rotate -> bake annotations -> JPEG + thumbnail.
  static Future<RenderedPageResult> renderPage({
    required Uint8List originalBytes,
    required QuadPoints cropQuad,
    required FilterParams filterParams,
    PageAnnotations annotations = const PageAnnotations(),
    Map<String, Uint8List> signaturePngBytes = const {},
    int maxOutputDim = 3000,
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
  }) {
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
      return Uint8List.fromList(img.encodeJpg(filtered, quality: 82));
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
