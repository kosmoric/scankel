import 'dart:io';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:printing/printing.dart';
import '../imaging/image_pipeline.dart';
import '../models/filter_params.dart';
import 'pdf_generator.dart';

/// Cross-platform PDF utilities: streaming page rasterization, merging multiple
/// PDFs, and splitting a PDF into individual pages. No watermarks, private & on-device.
///
/// On Android, [mergePdfFiles] and [splitPdfFile] delegate directly to Apache-2.0
/// `pdfbox-android` (`NativePdfTools.kt`) so vector text/fonts are preserved and
/// large multi-page PDFs never OOM from in-memory PNG rasterization.
class PdfTools {
  PdfTools._();

  static const MethodChannel _nativePdfChannel =
      MethodChannel('scankel/native_pdf');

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

  /// Merges multiple existing PDF files directly to an output [File], avoiding
  /// RAM blowup on Android via native `pdfbox-android` `PDFMergerUtility`
  /// (vector-preserving + native AES-256) and streaming JPEG compression on Desktop.
  static Future<File> mergePdfFilesToFile({
    required List<File> files,
    required String title,
    required Directory outputDir,
    PdfCompression compression = PdfCompression.medium,
    String? password,
    double renderDpi = 170,
    void Function(int currentFile, int totalFiles)? onProgress,
  }) async {
    if (files.length < 2) {
      throw ArgumentError('Select at least two PDF files to merge.');
    }
    await outputDir.create(recursive: true);
    final outFile = File(
      p.join(outputDir.path, 'merged_${DateTime.now().millisecondsSinceEpoch}.pdf'),
    );

    if (Platform.isAndroid) {
      try {
        onProgress?.call(1, files.length);
        final res = await _nativePdfChannel.invokeMapMethod<Object?, Object?>(
          'mergePdfFiles',
          {
            'inputPaths': files.map((f) => f.path).toList(),
            'outputPath': outFile.path,
            if (password != null && password.isNotEmpty) 'userPassword': password,
          },
        );
        if (res != null && await outFile.exists() && await outFile.length() > 0) {
          onProgress?.call(files.length, files.length);
          return outFile;
        }
      } catch (_) {
        // Fall through cleanly to cross-platform streaming rasterizer below.
      }
    }

    // Streaming Desktop/fallback path: immediately JPEG-compress each rasterized
    // page so we never retain raw multi-MB PNGs simultaneously in RAM.
    final jpegPages = <Uint8List>[];
    for (int i = 0; i < files.length; i++) {
      onProgress?.call(i + 1, files.length);
      final bytes = await files[i].readAsBytes();
      await for (final raster in Printing.raster(bytes, dpi: renderDpi)) {
        final png = await raster.toPng();
        final jpg = await ImagePipeline.encodeForExport(
          sourceBytes: png,
          maxLongEdge: compression.maxLongEdge,
          jpegQuality: compression.jpegQuality,
          asPng: false,
        );
        jpegPages.add(jpg);
      }
    }

    if (jpegPages.isEmpty) {
      throw const FormatException('No readable pages found in the selected PDFs.');
    }

    final mergedBytes = await PdfGenerator.buildPdf(
      pageImages: jpegPages,
      title: title,
      compression: PdfCompression.original,
      password: password,
      fitToImage: true,
      scratchDir: outputDir,
    );
    await outFile.writeAsBytes(mergedBytes, flush: true);
    return outFile;
  }

  /// Merges multiple existing PDF files into in-memory bytes.
  static Future<Uint8List> mergePdfFiles({
    required List<File> files,
    required String title,
    PdfCompression compression = PdfCompression.medium,
    String? password,
    double renderDpi = 170,
    Directory? scratchDir,
    void Function(int currentFile, int totalFiles)? onProgress,
  }) async {
    final dir = scratchDir ?? Directory.systemTemp;
    final outFile = await mergePdfFilesToFile(
      files: files,
      title: title,
      outputDir: dir,
      compression: compression,
      password: password,
      renderDpi: renderDpi,
      onProgress: onProgress,
    );
    try {
      return await outFile.readAsBytes();
    } finally {
      if (await outFile.exists()) {
        try {
          await outFile.delete();
        } catch (_) {}
      }
    }
  }

  /// Splits [pdfFile] into separate single-page PDFs inside [outputDir].
  ///
  /// On Android, uses `pdfbox-android` `Splitter` to preserve vectors & avoid OOM.
  /// On Desktop, streams one rasterized page to disk at a time (never holding all
  /// PNG pages in memory simultaneously).
  static Future<List<File>> splitPdfFile({
    required File pdfFile,
    required Directory outputDir,
    Set<int>? selectedPages,
    PdfCompression compression = PdfCompression.original,
    String? password,
    double renderDpi = 170,
    Directory? scratchDir,
    void Function(int currentPage, int totalPages)? onProgress,
  }) async {
    await outputDir.create(recursive: true);
    final baseName = p.basenameWithoutExtension(pdfFile.path);

    if (Platform.isAndroid) {
      try {
        final sortedOneBased = selectedPages
            ?.where((n) => n >= 1)
            .toList()
          ?..sort();
        final res = await _nativePdfChannel.invokeMapMethod<Object?, Object?>(
          'splitPdfFile',
          {
            'inputPath': pdfFile.path,
            'outputDir': outputDir.path,
            'baseName': baseName,
            if (sortedOneBased != null && sortedOneBased.isNotEmpty)
              'selectedPages': sortedOneBased,
            if (password != null && password.isNotEmpty) 'userPassword': password,
          },
        );
        final paths = (res?['files'] as List<Object?>?)
            ?.whereType<String>()
            .map(File.new)
            .toList();
        if (paths != null && paths.isNotEmpty) {
          onProgress?.call(paths.length, paths.length);
          return paths;
        }
      } catch (_) {
        // Fall through cleanly to streaming single-page rasterizer below.
      }
    }

    final pdfBytes = await pdfFile.readAsBytes();
    final zeroBased = selectedPages
        ?.where((n) => n >= 1)
        .map((n) => n - 1)
        .toList()
      ?..sort();

    final written = <File>[];
    int idx = 0;
    final totalEstimate = zeroBased?.length ?? 0;

    await for (final raster
        in Printing.raster(pdfBytes, dpi: renderDpi, pages: zeroBased)) {
      final pageLabel = (zeroBased != null && idx < zeroBased.length)
          ? zeroBased[idx] + 1
          : idx + 1;
      idx++;
      onProgress?.call(idx, totalEstimate > 0 ? totalEstimate : idx);

      final png = await raster.toPng();
      final singlePdf = await PdfGenerator.buildPdf(
        pageImages: [png],
        title: '$baseName - Page $pageLabel',
        compression: compression,
        password: password,
        fitToImage: true,
        scratchDir: scratchDir ?? outputDir,
      );
      final outPath = p.join(
        outputDir.path,
        '${baseName}_page_${pageLabel.toString().padLeft(3, '0')}.pdf',
      );
      final outFile = File(outPath);
      await outFile.writeAsBytes(singlePdf, flush: true);
      written.add(outFile);
    }

    if (written.isEmpty) {
      throw const FormatException('No pages extracted from PDF.');
    }
    return written;
  }
}
