import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../constants/app_constants.dart';
import '../imaging/image_pipeline.dart';
import '../models/filter_params.dart';
import 'pdf_encryptor.dart';

/// Result of on-device PDF compression with exact size savings metrics.
class CompressedPdfResult {
  final Uint8List pdfBytes;
  final File? outputFile;
  final int originalBytes;
  final int compressedBytes;
  final int pageCount;
  final PdfCompressTier tier;

  const CompressedPdfResult({
    required this.pdfBytes,
    this.outputFile,
    required this.originalBytes,
    required this.compressedBytes,
    required this.pageCount,
    required this.tier,
  });

  /// Percentage saved (`0..100` when smaller, negative if larger).
  int get savedPercent {
    if (originalBytes <= 0) return 0;
    return (((originalBytes - compressedBytes) / originalBytes) * 100.0).round();
  }
}

/// Builds clean, watermark-free PDFs from scanned images (standard multi-page
/// documents and single-page A4 ID Card layouts), with compression profiles
/// and optional ISO 32000-1 RC4-128 password encryption.
class PdfGenerator {
  PdfGenerator._();

  /// Builds a PDF from ordered page image bytes.
  ///
  /// When [isIdCard] is true and at least 2 images are provided, pairs front & back
  /// sides cleanly on a single A4 page at real ISO/IEC 7810 ID-1 proportions.
  static Future<Uint8List> buildPdf({
    required List<Uint8List> pageImages,
    required String title,
    PdfCompression compression = PdfCompression.medium,
    PdfCompressTier? tier,
    bool isIdCard = false,
    bool idCardCutBorder = true,
    String? password,
    bool fitToImage = false,
    Directory? scratchDir,
  }) async {
    if (pageImages.isEmpty) {
      throw ArgumentError('Cannot build a PDF with zero pages.');
    }

    final maxLongEdge = tier?.maxLongEdge ?? compression.maxLongEdge;
    final jpegQuality = tier?.jpegQuality ?? compression.jpegQuality;

    final preparedImages = <Uint8List>[];
    for (final bytes in pageImages) {
      final compressed = await ImagePipeline.encodeForExport(
        sourceBytes: bytes,
        maxLongEdge: maxLongEdge,
        jpegQuality: jpegQuality,
        asPng: false,
      );
      preparedImages.add(compressed);
    }

    final doc = pw.Document(
      version: PdfVersion.pdf_1_4,
      title: title,
      creator: AppConstants.appName,
      producer: AppConstants.appName,
    );

    if (isIdCard && preparedImages.length >= 2) {
      _addIdCardA4Page(
        doc,
        frontBytes: preparedImages[0],
        backBytes: preparedImages[1],
        drawCutBorder: idCardCutBorder,
      );
      // Append any extra pages normally.
      for (int i = 2; i < preparedImages.length; i++) {
        _addStandardPage(doc, preparedImages[i], fitToImage: fitToImage);
      }
    } else {
      for (final imgBytes in preparedImages) {
        _addStandardPage(doc, imgBytes, fitToImage: fitToImage);
      }
    }

    var pdfBytes = Uint8List.fromList(await doc.save());

    if (password != null && password.isNotEmpty) {
      final res = await PdfEncryptor.protectPdfBytes(
        pdfBytes: pdfBytes,
        userPassword: password,
        scratchDir: scratchDir,
      );
      pdfBytes = res.bytes;
    }

    return pdfBytes;
  }

  /// Compresses either an existing local [pdfFile] (streaming one rasterized page
  /// at a time at [tier.dpi] -> JPEG [tier.jpegQuality] to avoid Android OOM) or
  /// an in-memory list of scanned [pageImages], reporting live progress `0.0..1.0`.
  static Future<CompressedPdfResult> compressPdf({
    required String title,
    required PdfCompressTier tier,
    File? pdfFile,
    List<Uint8List>? pageImages,
    int? originalSizeOverride,
    Directory? outputDir,
    void Function(double progress, int currentPage, int totalPages)? onProgress,
  }) async {
    final doc = pw.Document(
      version: PdfVersion.pdf_1_4,
      title: title,
      creator: AppConstants.appName,
      producer: AppConstants.appName,
    );

    int originalBytes = originalSizeOverride ?? 0;
    int pageCount = 0;

    if (pdfFile != null) {
      final rawPdf = await pdfFile.readAsBytes();
      if (originalBytes <= 0) originalBytes = rawPdf.length;

      final estTotal = math.max(1, _estimatePdfPageCount(rawPdf));
      onProgress?.call(0.05, 0, estTotal);

      await for (final raster in Printing.raster(rawPdf, dpi: tier.dpi)) {
        pageCount++;
        final totalForProgress = math.max(estTotal, pageCount);
        onProgress?.call(
          (pageCount / (totalForProgress + 1)).clamp(0.08, 0.92),
          pageCount,
          totalForProgress,
        );

        final rgba = raster.pixels;
        final rw = raster.width;
        final rh = raster.height;
        final jpg = await _encodeRgbaToJpeg(
          rgba: rgba,
          width: rw,
          height: rh,
          maxLongEdge: tier.maxLongEdge,
          jpegQuality: tier.jpegQuality,
        );
        _addStandardPageWithSize(doc, jpg, rw, rh, fitToImage: true);
      }

      if (pageCount == 0) {
        throw const FormatException('No readable pages found in the selected PDF.');
      }
    } else if (pageImages != null && pageImages.isNotEmpty) {
      final total = pageImages.length;
      if (originalBytes <= 0) {
        for (final b in pageImages) {
          originalBytes += b.length;
        }
      }
      onProgress?.call(0.05, 0, total);
      for (int i = 0; i < total; i++) {
        pageCount++;
        onProgress?.call(
          ((i + 1) / (total + 1)).clamp(0.08, 0.92),
          i + 1,
          total,
        );
        final compressed = await ImagePipeline.encodeForExport(
          sourceBytes: pageImages[i],
          maxLongEdge: tier.maxLongEdge,
          jpegQuality: tier.jpegQuality,
          asPng: false,
        );
        _addStandardPage(doc, compressed, fitToImage: true);
      }
    } else {
      throw ArgumentError('Either pdfFile or non-empty pageImages is required.');
    }

    onProgress?.call(0.95, pageCount, pageCount);
    final outBytes = Uint8List.fromList(await doc.save());

    File? written;
    if (outputDir != null) {
      await outputDir.create(recursive: true);
      written = File(
        p.join(
          outputDir.path,
          'compressed_${tier.name}_${DateTime.now().millisecondsSinceEpoch}.pdf',
        ),
      );
      await written.writeAsBytes(outBytes, flush: true);
    }

    onProgress?.call(1.0, pageCount, pageCount);
    return CompressedPdfResult(
      pdfBytes: outBytes,
      outputFile: written,
      originalBytes: originalBytes,
      compressedBytes: outBytes.length,
      pageCount: pageCount,
      tier: tier,
    );
  }

  static int _estimatePdfPageCount(Uint8List pdfBytes) {
    final text = latin1.decode(pdfBytes, allowInvalid: true);
    return RegExp(r'/Type\s*/Page(?!s)\b').allMatches(text).length;
  }

  static Future<Uint8List> _encodeRgbaToJpeg({
    required Uint8List rgba,
    required int width,
    required int height,
    required int maxLongEdge,
    required int jpegQuality,
  }) {
    final copy = Uint8List.fromList(rgba);
    return Isolate.run(() {
      var im = img.Image.fromBytes(
        width: width,
        height: height,
        bytes: copy.buffer,
        numChannels: 4,
        order: img.ChannelOrder.rgba,
      );
      // Flatten alpha over crisp white paper before JPEG encoding.
      final rgb = img.Image(width: im.width, height: im.height, numChannels: 3);
      for (int y = 0; y < im.height; y++) {
        for (int x = 0; x < im.width; x++) {
          final px = im.getPixel(x, y);
          final a = px.a / 255.0;
          final r = (px.r * a + 255.0 * (1.0 - a)).round().clamp(0, 255);
          final g = (px.g * a + 255.0 * (1.0 - a)).round().clamp(0, 255);
          final b = (px.b * a + 255.0 * (1.0 - a)).round().clamp(0, 255);
          rgb.setPixelRgb(x, y, r, g, b);
        }
      }
      var target = rgb;
      if (maxLongEdge > 0 && math.max(target.width, target.height) > maxLongEdge) {
        target = target.width >= target.height
            ? img.copyResize(target, width: maxLongEdge, interpolation: img.Interpolation.linear)
            : img.copyResize(target, height: maxLongEdge, interpolation: img.Interpolation.linear);
      }
      return Uint8List.fromList(
        img.encodeJpg(target, quality: jpegQuality.clamp(35, 96)),
      );
    });
  }

  static void _addStandardPageWithSize(
    pw.Document doc,
    Uint8List imgBytes,
    int width,
    int height, {
    required bool fitToImage,
  }) {
    final mem = pw.MemoryImage(imgBytes);
    final isLandscape = width > height;
    PdfPageFormat format;
    if (fitToImage && width > 0 && height > 0) {
      final ratio = width / height;
      final w = isLandscape ? PdfPageFormat.a4.height : PdfPageFormat.a4.width;
      final h = w / ratio;
      format = PdfPageFormat(w, h, marginAll: 0);
    } else {
      format = isLandscape ? PdfPageFormat.a4.landscape : PdfPageFormat.a4;
    }
    doc.addPage(
      pw.Page(
        pageFormat: format,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Center(
          child: pw.Image(mem, fit: pw.BoxFit.contain),
        ),
      ),
    );
  }

  /// Combines rendered image pages into a single A4 PDF (used by ID Card Mode).
  static void _addIdCardA4Page(
    pw.Document doc, {
    required Uint8List frontBytes,
    required Uint8List backBytes,
    required bool drawCutBorder,
  }) {
    final frontImg = pw.MemoryImage(frontBytes);
    final backImg = pw.MemoryImage(backBytes);

    // Real-world ID-1 ratio slightly enlarged (1.18x) only if requested? Keep exact standard scale!
    const cardW = AppConstants.idCardWidthMm * PdfPageFormat.mm;
    const cardH = AppConstants.idCardHeightMm * PdfPageFormat.mm;

    pw.Widget buildCardBox(pw.MemoryImage image) {
      final content = pw.Container(
        width: cardW,
        height: cardH,
        alignment: pw.Alignment.center,
        decoration: drawCutBorder
            ? pw.BoxDecoration(
                border: pw.Border.all(
                  color: PdfColors.grey500,
                  width: 0.7,
                  style: pw.BorderStyle.dashed,
                ),
                borderRadius: pw.BorderRadius.circular(3.0 * PdfPageFormat.mm),
              )
            : null,
        child: pw.ClipRRect(
          horizontalRadius: 2.5 * PdfPageFormat.mm,
          verticalRadius: 2.5 * PdfPageFormat.mm,
          child: pw.Image(image, fit: pw.BoxFit.contain),
        ),
      );
      return content;
    }

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.Center(
          child: pw.Column(
            mainAxisAlignment: pw.MainAxisAlignment.center,
            children: [
              buildCardBox(frontImg),
              pw.SizedBox(height: 18 * PdfPageFormat.mm),
              buildCardBox(backImg),
            ],
          ),
        ),
      ),
    );
  }

  /// O(1) header dimension parser for JPEG / PNG / BMP / WebP so adding pages
  /// to a PDF never runs a full pure-Dart JPEG decode on the main UI thread.
  static ({int width, int height})? readImageDimensions(Uint8List bytes) {
    if (bytes.length < 16) return null;

    // PNG: 89 50 4E 47 0D 0A 1A 0A, IHDR width/height at offsets 16..23.
    if (bytes.length >= 24 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      final bd = ByteData.sublistView(bytes, 16, 24);
      final w = bd.getUint32(0, Endian.big);
      final h = bd.getUint32(4, Endian.big);
      if (w > 0 && h > 0) return (width: w, height: h);
    }

    // JPEG: FF D8 ... walk markers to SOF0..SOF15 (excluding DHT/DAC/JPG).
    if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      int pos = 2;
      while (pos + 4 < bytes.length) {
        if (bytes[pos] != 0xFF) {
          pos++;
          continue;
        }
        while (pos < bytes.length && bytes[pos] == 0xFF) {
          pos++;
        }
        if (pos >= bytes.length) break;
        final marker = bytes[pos++];
        if (marker == 0xD9 || marker == 0xDA) break; // EOI / SOS
        if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) continue;
        if (pos + 2 > bytes.length) break;
        final segLen = (bytes[pos] << 8) | bytes[pos + 1];
        if (segLen < 2 || pos + segLen > bytes.length) break;

        final isSof = (marker >= 0xC0 && marker <= 0xC3) ||
            (marker >= 0xC5 && marker <= 0xC7) ||
            (marker >= 0xC9 && marker <= 0xCB) ||
            (marker >= 0xCD && marker <= 0xCF);
        if (isSof && pos + 7 < bytes.length) {
          final h = (bytes[pos + 3] << 8) | bytes[pos + 4];
          final w = (bytes[pos + 5] << 8) | bytes[pos + 6];
          if (w > 0 && h > 0) return (width: w, height: h);
        }
        pos += segLen;
      }
    }

    // BMP: 'BM', signed 32-bit LE width/height at offsets 18..25.
    if (bytes.length >= 26 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      final bd = ByteData.sublistView(bytes, 18, 26);
      final w = bd.getInt32(0, Endian.little).abs();
      final h = bd.getInt32(4, Endian.little).abs();
      if (w > 0 && h > 0) return (width: w, height: h);
    }

    return null;
  }

  static void _addStandardPage(
    pw.Document doc,
    Uint8List imgBytes, {
    required bool fitToImage,
  }) {
    final dims = readImageDimensions(imgBytes);
    final w = dims?.width ?? 0;
    final h = dims?.height ?? 0;
    _addStandardPageWithSize(doc, imgBytes, w, h, fitToImage: fitToImage);
  }

  /// Human-readable file size formatter (e.g. "412 KB", "2.4 MB").
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
