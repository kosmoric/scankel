import 'dart:typed_data';
import 'package:image/image.dart' as img;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../constants/app_constants.dart';
import '../imaging/image_pipeline.dart';
import '../models/filter_params.dart';
import 'pdf_encryptor.dart';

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
    bool isIdCard = false,
    bool idCardCutBorder = true,
    String? password,
    bool fitToImage = false,
  }) async {
    if (pageImages.isEmpty) {
      throw ArgumentError('Cannot build a PDF with zero pages.');
    }

    final preparedImages = <Uint8List>[];
    for (final bytes in pageImages) {
      final compressed = await ImagePipeline.encodeForExport(
        sourceBytes: bytes,
        maxLongEdge: compression.maxLongEdge,
        jpegQuality: compression.jpegQuality,
        asPng: false,
      );
      preparedImages.add(compressed);
    }

    final doc = pw.Document(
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
      pdfBytes = PdfEncryptor.encrypt(pdfBytes, userPassword: password);
    }

    return pdfBytes;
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

  static void _addStandardPage(
    pw.Document doc,
    Uint8List imgBytes, {
    required bool fitToImage,
  }) {
    final mem = pw.MemoryImage(imgBytes);
    final decoded = img.decodeImage(imgBytes);
    final isLandscape = decoded != null && decoded.width > decoded.height;

    PdfPageFormat format;
    if (fitToImage && decoded != null) {
      // Map longest side to A4 long edge while preserving exact aspect ratio.
      final ratio = decoded.width / decoded.height;
      final w = isLandscape
          ? PdfPageFormat.a4.height
          : PdfPageFormat.a4.width;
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

  /// Human-readable file size formatter (e.g. "412 KB", "2.4 MB").
  static String formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(2)} MB';
  }
}
