import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:argon_scanner/app.dart';
import 'package:argon_scanner/core/l10n/app_localizations.dart';
import 'package:argon_scanner/core/models/filter_params.dart';
import 'package:argon_scanner/core/ocr/ocr_pack_manager.dart';
import 'package:argon_scanner/core/ocr/ocr_service.dart';
import 'package:argon_scanner/core/pdf/pdf_encryptor.dart';
import 'package:argon_scanner/core/pdf/pdf_generator.dart';
import 'package:argon_scanner/core/state/app_controller.dart';
import 'package:argon_scanner/core/storage/local_paths.dart';
import 'package:argon_scanner/core/storage/local_repository.dart';
import 'package:argon_scanner/features/capture/camera_scan_screen.dart';
import 'package:argon_scanner/features/document/ocr_viewer_screen.dart';
import 'package:argon_scanner/features/tools/pdf_quick_action_screen.dart';
import 'package:argon_scanner/features/tools/source_picker.dart';
import 'package:argon_scanner/ui/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:provider/provider.dart';

Uint8List _makeRichTestPage({int w = 1400, int h = 1000, int seed = 1}) {
  final im = img.Image(width: w, height: h, numChannels: 3);
  img.fill(im, color: img.ColorRgb8(244, 244, 240));
  // Draw high-frequency text-like bars + subtle textured gradient so JPEG
  // compression tiers produce clean monotonic size reduction.
  for (int y = 40; y < h - 40; y += 22) {
    for (int x = 40; x < w - 40; x += 28) {
      final v = ((x * 13 + y * 7 + seed * 31) % 180);
      img.fillRect(
        im,
        x1: x,
        y1: y,
        x2: x + 16,
        y2: y + 9,
        color: img.ColorRgb8(v, (v + 30) % 200, (v + 60) % 200),
      );
    }
  }
  return Uint8List.fromList(img.encodeJpg(im, quality: 95));
}

void main() {
  group('1. On-Device 4-Tier PDF Compression & Password Encryption', () {
    test('PdfCompressTier defines exact 4 graduated DPI/quality presets', () {
      expect(PdfCompressTier.light.dpi, 180.0);
      expect(PdfCompressTier.light.jpegQuality, 86);
      expect(PdfCompressTier.balanced.dpi, 150.0);
      expect(PdfCompressTier.balanced.jpegQuality, 74);
      expect(PdfCompressTier.high.dpi, 120.0);
      expect(PdfCompressTier.high.jpegQuality, 60);
      expect(PdfCompressTier.maximum.dpi, 96.0);
      expect(PdfCompressTier.maximum.jpegQuality, 45);
    });

    test('compressPdf produces valid PDFs with monotonic tier reduction and accurate savings', () async {
      final p1 = _makeRichTestPage(seed: 1);
      final p2 = _makeRichTestPage(seed: 2);
      final origSize = p1.length + p2.length;

      final results = <PdfCompressTier, CompressedPdfResult>{};
      for (final tier in PdfCompressTier.values) {
        double lastProgress = 0.0;
        final res = await PdfGenerator.compressPdf(
          title: 'MultiPage Report',
          tier: tier,
          pageImages: [p1, p2],
          originalSizeOverride: origSize,
          onProgress: (p, _, _) => lastProgress = p,
        );
        expect(lastProgress, closeTo(1.0, 0.001));
        expect(res.pageCount, 2);
        final header = ascii.decode(res.pdfBytes.sublist(0, 5));
        expect(header, '%PDF-');
        final text = latin1.decode(res.pdfBytes, allowInvalid: true);
        expect(RegExp(r'/Type\s*/Page(?!s)\b').allMatches(text).length, 2);
        results[tier] = res;
      }

      expect(
        results[PdfCompressTier.maximum]!.compressedBytes,
        lessThan(results[PdfCompressTier.high]!.compressedBytes),
      );
      expect(
        results[PdfCompressTier.high]!.compressedBytes,
        lessThan(results[PdfCompressTier.balanced]!.compressedBytes),
      );
      expect(
        results[PdfCompressTier.balanced]!.compressedBytes,
        lessThan(results[PdfCompressTier.light]!.compressedBytes),
      );
      expect(results[PdfCompressTier.maximum]!.savedPercent, greaterThan(40));
    });

    test('protectPdfBytes embeds standard /Encrypt dictionary and hides plaintext metadata', () async {
      final page = _makeRichTestPage(w: 400, h: 300);
      final plain = await PdfGenerator.buildPdf(
        pageImages: [page],
        title: 'Confidential-Scankel-Contract',
        tier: PdfCompressTier.high,
      );
      expect(PdfEncryptor.hasEncryptDictionary(plain), isFalse);

      final locked = await PdfEncryptor.protectPdfBytes(
        pdfBytes: plain,
        userPassword: 'my-strong-password',
      );
      expect(PdfEncryptor.hasEncryptDictionary(locked.bytes), isTrue);
      final encText = latin1.decode(locked.bytes, allowInvalid: true);
      expect(encText, contains('/Encrypt '));
      expect(encText, contains('/Filter /Standard'));
      expect(encText.contains('Confidential-Scankel-Contract'), isFalse);
    });
  });

  group('2. On-Device OCR Pack Manager & RTL Detection', () {
    test('maps Kurdish Sorani, Arabic & English language hints and tracks local packs', () async {
      expect(OcrPackManager.toTesseractLangArg('eng'), 'eng');
      expect(OcrPackManager.toTesseractLangArg('ara'), 'ara');
      expect(OcrPackManager.toTesseractLangArg('ckb'), 'Arabic');
      expect(OcrPackManager.toTesseractLangArg('eng+ckb'), 'eng+Arabic');
      expect(OcrPackManager.toTesseractLangArg('eng+ara'), 'eng+ara');

      expect(OcrService.isRtlText('سڵاو کوردستان — بەخێربێن'), isTrue);
      expect(OcrService.isRtlText('مرحباً بكم في سکانكل'), isTrue);
      expect(OcrService.isRtlText('Scankel Document Scanner 1.1.4'), isFalse);

      final tmp = await Directory.systemTemp.createTemp('scankel_ocr_packs_');
      try {
        final missingInit = await OcrPackManager.missingPacks(tmp, 'ckb');
        expect(missingInit.map((p) => p.id), ['ckb']);

        // Simulate an installed Arabic-script Kurdish model (> 100 KB).
        final ckbFile = OcrPackManager.packFile(tmp, OcrPackManager.kurdishSorani);
        await ckbFile.writeAsBytes(Uint8List(150 * 1024));

        final missingAfter = await OcrPackManager.missingPacks(tmp, 'ckb');
        expect(missingAfter, isEmpty);

        final sizes = await OcrPackManager.installedPackSizes(tmp);
        expect(sizes['ckb'], 150 * 1024);

        await OcrPackManager.deletePack(tmp, OcrPackManager.kurdishSorani);
        expect(await OcrPackManager.isInstalled(tmp, OcrPackManager.kurdishSorani), isFalse);
      } finally {
        if (await tmp.exists()) await tmp.delete(recursive: true);
      }
    });
  });

  group('3. Mobile (390x844) & Desktop (1280x720) UI Smoke Tests', () {
    late Directory tempDir;
    late AppController controller;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('scankel_v11_smoke_');
      final repo = LocalRepository(LocalPaths(tempDir));
      controller = AppController(repo);
      await controller.init();
    });

    tearDown(() async {
      controller.dispose();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    Widget wrapScreen(Widget home, {Locale locale = const Locale('en')}) {
      return ChangeNotifierProvider<AppController>.value(
        value: controller,
        child: MaterialApp(
          theme: AppTheme.dark(),
          locale: locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
            CkbMaterialLocalizationsFallback(),
            CkbCupertinoLocalizationsFallback(),
          ],
          home: home,
        ),
      );
    }

    Future<void> waitRealAsync(WidgetTester tester, {int ms = 300}) async {
      await tester.runAsync(() => Future<void>.delayed(Duration(milliseconds: ms)));
      await tester.pump();
    }

    Future<void> waitUntilFound(
      WidgetTester tester,
      Finder finder, {
      int maxAttempts = 25,
    }) async {
      for (int i = 0; i < maxAttempts; i++) {
        if (finder.evaluate().isNotEmpty) return;
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 120)),
        );
        await tester.pump();
      }
    }

    testWidgets(
        'Mobile 390x844 full smoke: bottom tabs, Tools categories, Single|Batch camera, Compress, Protect & OCR',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      // A) Full ScankelApp bottom tab cycle 0 -> 1 -> 2 -> 3 -> 0 + Tools 5-category jump.
      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: controller,
          child: const ScankelApp(),
        ),
      );
      await tester.pumpAndSettle();

      for (final idx in [1, 2, 3, 2]) {
        await tester.tap(find.byKey(ValueKey<String>('mobile_dock_tab_$idx')));
        await tester.pumpAndSettle();
      }

      // On Tools tab: verify Book Scan is removed while Compress & Protect PDF remain in Utilities.
      expect(find.text('Book Scan'), findsNothing);
      final utilTab = find.byKey(const ValueKey<String>('tools_category_tab_4'));
      await tester.ensureVisible(utilTab);
      await tester.pumpAndSettle();
      await tester.tap(utilTab);
      await tester.pumpAndSettle();
      expect(find.text('Compress'), findsOneWidget);
      expect(find.text('Protect PDF'), findsOneWidget);

      final scanTab = find.byKey(const ValueKey<String>('tools_category_tab_0'));
      await tester.ensureVisible(scanTab);
      await tester.pumpAndSettle();
      await tester.tap(scanTab);
      await tester.pumpAndSettle();

      // Return cleanly to Home tab (0).
      await tester.tap(find.byKey(const ValueKey<String>('mobile_dock_tab_0')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // B) CameraScanScreen cleanly exposes Single | Batch capsule only.
      await tester.pumpWidget(
        wrapScreen(const CameraScanScreen()),
      );
      await waitUntilFound(
        tester,
        find.byKey(const ValueKey<String>('camera_mode_single')),
      );
      await waitRealAsync(tester, ms: 200);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('camera_mode_single')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('camera_mode_batch')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('camera_mode_book')), findsNothing);
      expect(find.byKey(const ValueKey<String>('camera_book_order_toggle')), findsNothing);
      await tester.tap(find.byKey(const ValueKey<String>('camera_mode_batch')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey<String>('camera_mode_single')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // C) Compress PDF screen (4 tiers + live Before -> After savings badge).
      final sampleImg = _makeRichTestPage(w: 400, h: 300);
      await tester.pumpWidget(
        wrapScreen(
          PdfQuickActionScreen(
            kind: PdfQuickActionKind.compressPdf,
            source: ToolSource(title: 'Invoice', pageImages: [sampleImg]),
          ),
        ),
      );
      await waitUntilFound(
        tester,
        find.byKey(const ValueKey<String>('compress_savings_badge')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('compress_tier_light')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('compress_tier_balanced')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('compress_tier_high')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('compress_tier_maximum')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('compress_savings_badge')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey<String>('compress_tier_maximum')));
      await tester.pump();
      await waitUntilFound(
        tester,
        find.byKey(const ValueKey<String>('compress_savings_badge')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // D) Protect PDF screen (password + confirm-password mismatch validation).
      await tester.pumpWidget(
        wrapScreen(
          PdfQuickActionScreen(
            kind: PdfQuickActionKind.lockPdf,
            source: ToolSource(title: 'Secret', pageImages: [sampleImg]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey<String>('protect_pdf_password')),
        'secret123',
      );
      await tester.enterText(
        find.byKey(const ValueKey<String>('protect_pdf_confirm_password')),
        'mismatch456',
      );
      await tester.tap(find.byKey(const ValueKey<String>('pdf_quick_save_btn')));
      await tester.pumpAndSettle();
      expect(find.text('Passwords do not match.'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // E) OcrViewerScreen in Kurdish Sorani (`ckb`) with RTL auto-detection & Pack Manager.
      OcrService.debugOverrideHasTesseractEngine = true;
      addTearDown(() => OcrService.debugOverrideHasTesseractEngine = null);
      final doc = (await tester.runAsync(
        () => controller.createDocumentFromImages(
          images: [sampleImg],
          title: 'KurdishDoc',
          autoDetectEdges: false,
        ),
      ))!;
      await tester.pumpWidget(
        wrapScreen(
          OcrViewerScreen(
            documentId: doc.id,
            pageId: doc.pages.first.id,
            initialText: 'سڵاو کوردستان',
          ),
          locale: const Locale('ckb'),
        ),
      );
      await waitUntilFound(
        tester,
        find.byKey(const ValueKey<String>('ocr_one_tap_download_pill')),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey<String>('ocr_one_tap_download_pill')), findsOneWidget);
      expect(find.byKey(const ValueKey<String>('ocr_export_txt_btn')), findsOneWidget);
      final editor = tester.widget<TextField>(
        find.byKey(const ValueKey<String>('ocr_text_editor')),
      );
      expect(editor.textAlign, TextAlign.right);

      // Open Manage OCR Packs sheet cleanly.
      await tester.tap(find.byKey(const ValueKey<String>('ocr_manage_packs_btn')));
      await tester.pumpAndSettle();
      expect(find.text('کوردیی سۆرانی (ئەلفوبێی عەرەبی)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'Desktop 1280x720 smoke: app shell and all new Tool screens render with zero overflow',
        (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        ChangeNotifierProvider<AppController>.value(
          value: controller,
          child: const ScankelApp(),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      final sampleImg = _makeRichTestPage(w: 400, h: 300);
      final doc = (await tester.runAsync(
        () => controller.createDocumentFromImages(
          images: [sampleImg],
          title: 'DesktopDoc',
          autoDetectEdges: false,
        ),
      ))!;

      await tester.pumpWidget(
        wrapScreen(const CameraScanScreen()),
      );
      await waitUntilFound(
        tester,
        find.byKey(const ValueKey<String>('camera_mode_single')),
      );
      await waitRealAsync(tester, ms: 200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        wrapScreen(
          PdfQuickActionScreen(
            kind: PdfQuickActionKind.compressPdf,
            source: ToolSource(title: 'DesktopCompress', pageImages: [sampleImg]),
          ),
        ),
      );
      await waitUntilFound(
        tester,
        find.byKey(const ValueKey<String>('compress_savings_badge')),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        wrapScreen(
          PdfQuickActionScreen(
            kind: PdfQuickActionKind.lockPdf,
            source: ToolSource(title: 'DesktopProtect', pageImages: [sampleImg]),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        wrapScreen(
          OcrViewerScreen(
            documentId: doc.id,
            pageId: doc.pages.first.id,
            initialText: 'Desktop OCR Ready',
          ),
        ),
      );
      await waitRealAsync(tester, ms: 200);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });
}
