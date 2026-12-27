import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:argon_scanner/core/convert/office_exporters.dart';
import 'package:argon_scanner/core/imaging/advanced_tools.dart';
import 'package:argon_scanner/core/l10n/app_localizations.dart';
import 'package:argon_scanner/core/ocr/ocr_pack_manager.dart';
import 'package:argon_scanner/core/ocr/ocr_service.dart';
import 'package:argon_scanner/core/pdf/pdf_encryptor.dart';
import 'package:argon_scanner/core/pdf/pdf_generator.dart';
import 'package:argon_scanner/core/state/app_controller.dart';
import 'package:argon_scanner/core/storage/local_paths.dart';
import 'package:argon_scanner/core/storage/local_repository.dart';
import 'package:argon_scanner/features/document/ocr_viewer_screen.dart';
import 'package:argon_scanner/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

Uint8List _makeWarmColorPhoto({int w = 160, int h = 120}) {
  final im = img.Image(width: w, height: h, numChannels: 3);
  for (int y = 0; y < h; y++) {
    for (int x = 0; x < w; x++) {
      // Mid-tone natural warm portrait/landscape palette (definitely not white paper).
      final r = (135 + (x * 40 ~/ w)).clamp(0, 255);
      final g = (95 + (y * 35 ~/ h)).clamp(0, 255);
      final b = (70 + ((x + y) * 20 ~/ (w + h))).clamp(0, 255);
      im.setPixelRgb(x, y, r, g, b);
    }
  }
  return Uint8List.fromList(img.encodeJpg(im, quality: 92));
}

void main() {
  group('v1.1.2 Audit Regressions — PDF Encryption & Parsing', () {
    test('rejects PDF 1.5+ /ObjStm, /Type /XRef, and already-/Encrypt PDFs with UnsupportedError', () {
      final objStmPdf = Uint8List.fromList(ascii.encode(
        '%PDF-1.5\n'
        '1 0 obj\n<< /Type /ObjStm /N 1 /First 5 /Length 10 >>\nstream\n1234567890\nendstream\nendobj\n'
        'trailer\n<< /Size 2 /Root 1 0 R >>\nstartxref\n0\n%%EOF\n',
      ));
      expect(
        () => PdfEncryptor.encrypt(objStmPdf, userPassword: 'pass'),
        throwsUnsupportedError,
      );

      final xrefStreamPdf = Uint8List.fromList(ascii.encode(
        '%PDF-1.5\n'
        '1 0 obj\n<< /Type /Catalog >>\nendobj\n'
        '2 0 obj\n<< /Type /XRef /Size 3 /Root 1 0 R /Length 4 >>\nstream\n0000\nendstream\nendobj\n'
        'startxref\n0\n%%EOF\n',
      ));
      expect(
        () => PdfEncryptor.encrypt(xrefStreamPdf, userPassword: 'pass'),
        throwsUnsupportedError,
      );

      final alreadyEncryptedPdf = Uint8List.fromList(ascii.encode(
        '%PDF-1.4\n'
        '1 0 obj\n<< /Type /Catalog >>\nendobj\n'
        '2 0 obj\n<< /Filter /Standard /V 2 /R 3 /Length 128 >>\nendobj\n'
        'trailer\n<< /Size 3 /Root 1 0 R /Encrypt 2 0 R >>\nstartxref\n0\n%%EOF\n',
      ));
      expect(
        () => PdfEncryptor.encrypt(alreadyEncryptedPdf, userPassword: 'pass'),
        throwsUnsupportedError,
      );
    });

    test('uses the last /Root trailer on incremental-update PDFs and deduplicates objects', () {
      final incrementalPdf = Uint8List.fromList(ascii.encode(
        '%PDF-1.4\n'
        '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n'
        '2 0 obj\n<< /Type /Pages /Kids [] /Count 0 >>\nendobj\n'
        'trailer\n<< /Size 3 /Root 1 0 R >>\nstartxref\n0\n%%EOF\n'
        '3 0 obj\n<< /Type /Catalog /Pages 2 0 R /Metadata (Updated) >>\nendobj\n'
        'trailer\n<< /Size 4 /Root 3 0 R >>\nstartxref\n0\n%%EOF\n',
      ));
      final encrypted = PdfEncryptor.encrypt(incrementalPdf, userPassword: 'secret');
      final text = latin1.decode(encrypted, allowInvalid: true);
      expect(text, contains('/Root 3 0 R'));
      expect(text, contains('/Encrypt '));
    });

    test('hasNonLatin1Chars detects Kurdish/Arabic vs ASCII passwords accurately', () {
      expect(PdfEncryptor.hasNonLatin1Chars('Scankel-2026!'), isFalse);
      expect(PdfEncryptor.hasNonLatin1Chars('café123'), isFalse);
      expect(PdfEncryptor.hasNonLatin1Chars('سڵاو'), isTrue);
      expect(PdfEncryptor.hasNonLatin1Chars('كلمة_المرور'), isTrue);
    });
  });

  group('v1.1.2 Audit Regressions — Office Exporters', () {
    test('buildXlsx handles forbidden sheet characters without RangeError and sets RTL view', () async {
      // Previously crashed with RangeError when stripped cleaned.length < raw length.
      final xlsx = await OfficeExporters.buildXlsx(
        sheetName: 'Report: A/B?*[2026] — Long Sheet Name With Forbidden Chars',
        pageTexts: const ['ناونیشان\tژمارە\nکوردستان\t100'],
      );
      final archive = ZipDecoder().decodeBytes(xlsx);
      final wbFile = archive.findFile('xl/workbook.xml');
      final sheetFile = archive.findFile('xl/worksheets/sheet1.xml');
      expect(wbFile, isNotNull);
      expect(sheetFile, isNotNull);

      final wbXml = utf8.decode(wbFile!.content as List<int>);
      final sheetNameAttr =
          RegExp(r'<sheet name="([^"]+)"').firstMatch(wbXml)?.group(1) ?? '';
      expect(sheetNameAttr, isNotEmpty);
      expect(sheetNameAttr.length, lessThanOrEqualTo(31));
      expect(sheetNameAttr, isNot(contains('?')));
      expect(sheetNameAttr, isNot(contains('[')));
      expect(sheetNameAttr, isNot(contains(':')));
      expect(sheetNameAttr, isNot(contains('/')));

      final sheetXml = utf8.decode(sheetFile!.content as List<int>);
      expect(sheetXml, contains('rightToLeft="1"'));

      // Degenerate title consisting exclusively of forbidden characters -> falls back cleanly to Sheet1.
      final fallbackXlsx = await OfficeExporters.buildXlsx(
        sheetName: ':::///**??',
        pageTexts: const ['ColA\tColB'],
      );
      final fallbackArchive = ZipDecoder().decodeBytes(fallbackXlsx);
      final fallbackWb = utf8.decode(
        fallbackArchive.findFile('xl/workbook.xml')!.content as List<int>,
      );
      expect(fallbackWb, contains('name="Sheet1"'));
    });
  });

  group('v1.1.2 Audit Regressions — Photo Tools Preserve Natural Color', () {
    test('restorePhoto and makeIdPhoto do not bleach natural photos via magicColor', () async {
      final photo = _makeWarmColorPhoto();

      final restored = await AdvancedTools.restorePhoto(
        rawBytes: photo,
        autoLevel: 0.3,
        denoise: 0.2,
        sharpness: 0.6,
      );
      final restoredImg = img.decodeImage(restored)!;
      final rp = restoredImg.getPixel(restoredImg.width ~/ 2, restoredImg.height ~/ 2);
      // Natural mid-tone should NOT be bleached near pure white (>235 across channels).
      expect(rp.r < 230 || rp.g < 230 || rp.b < 230, isTrue);
      // Warm red channel should stay noticeably above blue channel.
      expect(rp.r, greaterThan(rp.b + 20));

      final idPhoto = await AdvancedTools.makeIdPhoto(
        rawBytes: photo,
        aspectRatio: 35 / 45,
        brightness: 10,
        contrast: 10,
        outputWidth: 140,
      );
      final idImg = img.decodeImage(idPhoto)!;
      final ip = idImg.getPixel(idImg.width ~/ 2, idImg.height ~/ 2);
      expect(ip.r < 230 || ip.g < 230 || ip.b < 230, isTrue);
      expect(ip.r, greaterThan(ip.b + 20));
    });
  });

  group('v1.1.2 Audit Regressions — Storage Concurrency & Clear Cache Safety', () {
    late Directory tempDir;
    late LocalPaths paths;
    late LocalRepository repo;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('scankel_v112_storage_');
      paths = LocalPaths(tempDir);
      repo = LocalRepository(paths);
      await repo.load();
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('concurrent _persist calls serialize safely without corrupting library_index.json', () async {
      final futures = <Future<void>>[];
      for (int i = 0; i < 12; i++) {
        futures.add(repo.createFolder('Folder $i'));
      }
      await Future.wait(futures);

      expect(await paths.indexFile.exists(), isTrue);
      final raw = await paths.indexFile.readAsString();
      final parsed = jsonDecode(raw) as Map<String, dynamic>;
      final folders = parsed['folders'] as List<dynamic>;
      expect(folders.length, 12);
    });

    test('clearCache deletes temp & exports while preserving docs, signatures & tessdata', () async {
      // Seed files in temp and exports (should be deleted).
      final tmpFile = File(p.join(paths.tempDir.path, 'scratch.pdf'));
      final expFile = File(p.join(paths.exportsDir.path, 'shared.pdf'));
      await tmpFile.writeAsBytes(Uint8List(4096));
      await expFile.writeAsBytes(Uint8List(8192));

      // Seed protected user assets (MUST be preserved!).
      final origFile = File(p.join(paths.pagesDir.path, 'doc1_orig.jpg'));
      final procFile = File(p.join(paths.processedDir.path, 'doc1_proc.jpg'));
      final thumbFile = File(p.join(paths.thumbsDir.path, 'doc1_thumb.jpg'));
      final sigFile = File(p.join(paths.signaturesDir.path, 'sig1.png'));
      final tessFile = File(p.join(paths.tessdataDir.path, 'Arabic.traineddata'));
      await origFile.writeAsBytes(Uint8List(1024));
      await procFile.writeAsBytes(Uint8List(1024));
      await thumbFile.writeAsBytes(Uint8List(512));
      await sigFile.writeAsBytes(Uint8List(512));
      await tessFile.writeAsBytes(Uint8List(2048));
      await repo.createFolder('Important');

      final freed = await repo.clearCache();
      expect(freed, 4096 + 8192);

      expect(await tmpFile.exists(), isFalse);
      expect(await expFile.exists(), isFalse);

      expect(await origFile.exists(), isTrue);
      expect(await procFile.exists(), isTrue);
      expect(await thumbFile.exists(), isTrue);
      expect(await sigFile.exists(), isTrue);
      expect(await tessFile.exists(), isTrue);
      expect(await paths.indexFile.exists(), isTrue);
      expect(repo.folders.length, 1);
    });
  });

  group('v1.1.2 Audit Regressions — OCR Cancellation & Desktop Hint', () {
    test('OcrPackManager cancel token aborts immediately and validatePackFile rejects HTML', () async {
      final tmp = await Directory.systemTemp.createTemp('scankel_v112_ocr_');
      try {
        final token = OcrDownloadCancelToken()..cancel();
        await expectLater(
          () => OcrPackManager.downloadPack(
            tessdataDir: tmp,
            pack: OcrPackManager.kurdishSorani,
            cancelToken: token,
          ),
          throwsA(isA<OcrDownloadCancelledException>()),
        );

        final htmlSpoof = File(p.join(tmp.path, 'bad.traineddata'));
        await htmlSpoof.writeAsBytes(
          utf8.encode('<html><body>${'x' * 120000}</body></html>'),
        );
        expect(await OcrPackManager.validatePackFile(htmlSpoof), isFalse);
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });

    testWidgets('OcrViewerScreen hides download pill on desktop when Tesseract is missing', (tester) async {
      OcrService.debugOverrideHasTesseractEngine = false;
      addTearDown(() => OcrService.debugOverrideHasTesseractEngine = null);

      late Directory tmp;
      late AppController ctrl;
      await tester.runAsync(() async {
        tmp = await Directory.systemTemp.createTemp('scankel_v112_ocr_ui_');
        final repo = LocalRepository(LocalPaths(tmp));
        ctrl = AppController(repo);
        await ctrl.init();
      });
      addTearDown(() async {
        ctrl.dispose();
        if (await tmp.exists()) await tmp.delete(recursive: true);
      });

      final sample = _makeWarmColorPhoto();
      final doc = (await tester.runAsync(
        () => ctrl.createDocumentFromImages(
          images: [sample],
          title: 'TestOcr',
          autoDetectEdges: false,
        ),
      ))!;

      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: ctrl,
          child: MaterialApp(
            theme: AppTheme.dark(),
            locale: const Locale('ckb'),
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
              CkbMaterialLocalizationsFallback(),
              CkbCupertinoLocalizationsFallback(),
            ],
            home: OcrViewerScreen(
              documentId: doc.id,
              pageId: doc.pages.first.id,
              initialText: 'سڵاو',
            ),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 250)));
      await tester.pumpAndSettle();

      if (!Platform.isAndroid) {
        expect(find.byKey(const ValueKey<String>('ocr_one_tap_download_pill')), findsNothing);
      }
      expect(tester.takeException(), isNull);
    });
  });

  group('v1.1.2 Audit Regressions — Fast JPEG Header Parser', () {
    test('readImageDimensions parses JPEG and PNG dimensions without full decode', () {
      final im = img.Image(width: 320, height: 240, numChannels: 3);
      final jpg = Uint8List.fromList(img.encodeJpg(im, quality: 80));
      final png = Uint8List.fromList(img.encodePng(im));

      expect(PdfGenerator.readImageDimensions(jpg), (width: 320, height: 240));
      expect(PdfGenerator.readImageDimensions(png), (width: 320, height: 240));
    });
  });
}
