import 'dart:io';
import 'dart:typed_data';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import '../models/filter_params.dart';
import 'pdf_generator.dart';

/// Cross-platform PDF utilities: page rasterization (for importing existing PDFs),
/// merging multiple PDFs, and splitting a PDF into individual pages.
/// Zero watermarks, 100% offline.
class PdfTools {
  PdfTools._();

  /// Renders each page of [pdfBytes] into PNG image bytes at [dpi].
  static Future<List<Uint8List>> renderPagesToPng(
    Uint8List pdfBytes, {
    double dpi = 160,
    List<int>? pageIndices,
  }) async {
    final pages = <Uint8List>[];
    await for (final page in Printing.raster(pdfBytes, dpi: dpi, pages: pageIndices)) {
      pages.add(await page.toPng());
    }
    return pages;
  }

  /// Merges multiple existing PDF files into one combined PDF with optional
  /// compression and password protection.
  static Future<Uint8List> mergePdfFiles({
    required List<File> files,
    required String title,
    PdfCompression compression = PdfCompression.medium,
    String? password,
    double renderDpi = 170,
    void Function(int currentFile, int totalFiles)? onProgress,
  }) async {
    if (files.length < 2) {
      throw ArgumentError('Select at least two PDF files to merge.');
    }

    final allPageImages = <Uint8List>[];
    for (int i = 0; i < files.length; i++) {
      onProgress?.call(i + 1, files.length);
      final bytes = await files[i].readAsBytes();
      final rendered = await renderPagesToPng(bytes, dpi: renderDpi);
      allPageImages.addAll(rendered);
    }

    if (allPageImages.isEmpty) {
      throw const FormatException('No readable pages found in the selected PDFs.');
    }

    return PdfGenerator.buildPdf(
      pageImages: allPageImages,
      title: title,
      compression: compression,
      password: password,
      fitToImage: true,
    );
  }

  /// Splits [pdfFile] into separate single-page PDFs inside [outputDir].
  /// Optionally restricts output to 1-based page numbers in [selectedPages].
  /// Returns the list of written output files.
  static Future<List<File>> splitPdfFile({
    required File pdfFile,
    required Directory outputDir,
    Set<int>? selectedPages,
    PdfCompression compression = PdfCompression.original,
    String? password,
    double renderDpi = 170,
    void Function(int currentPage, int totalPages)? onProgress,
  }) async {
    await outputDir.create(recursive: true);
    final baseName = p.basenameWithoutExtension(pdfFile.path);
    final pdfBytes = await pdfFile.readAsBytes();

    final zeroBased = selectedPages
        ?.where((n) => n >= 1)
        .map((n) => n - 1)
        .toList()
      ?..sort();

    final rendered = await renderPagesToPng(
      pdfBytes,
      dpi: renderDpi,
      pageIndices: zeroBased,
    );
    if (rendered.isEmpty) {
      throw const FormatException('No pages extracted from PDF.');
    }

    final written = <File>[];
    for (int i = 0; i < rendered.length; i++) {
      onProgress?.call(i + 1, rendered.length);
      final pageLabel = (zeroBased != null && i < zeroBased.length)
          ? zeroBased[i] + 1
          : i + 1;
      final singlePdf = await PdfGenerator.buildPdf(
        pageImages: [rendered[i]],
        title: '$baseName - Page $pageLabel',
        compression: compression,
        password: password,
        fitToImage: true,
      );
      final outPath = p.join(
        outputDir.path,
        '${baseName}_page_${pageLabel.toString().padLeft(3, '0')}.pdf',
      );
      final outFile = File(outPath);
      await outFile.writeAsBytes(singlePdf, flush: true);
      written.add(outFile);
    }
    return written;
  }
}
