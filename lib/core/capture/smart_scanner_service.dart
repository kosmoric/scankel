import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_document_scanner/google_mlkit_document_scanner.dart';

/// Outcome of launching the on-device ML Kit Document Scanner on Android.
sealed class SmartScanOutcome {
  const SmartScanOutcome();
}

/// User completed scanning and returned one or more cropped/straightened pages.
class SmartScanSuccess extends SmartScanOutcome {
  final List<Uint8List> pages;
  const SmartScanSuccess(this.pages);
}

/// User cancelled / backed out of the scanner UI.
class SmartScanCancelled extends SmartScanOutcome {
  const SmartScanCancelled();
}

/// ML Kit Document Scanner is unavailable on this platform or device
/// (e.g., Desktop, or Android device without Google Play Services).
/// Callers should fall back automatically to the custom Manual Camera.
class SmartScanUnavailable extends SmartScanOutcome {
  final String reason;
  const SmartScanUnavailable(this.reason);
}

/// Wraps `google_mlkit_document_scanner` (100% free, offline on-device ML model,
/// zero watermarks, zero cloud uploads of documents) on Android.
class SmartScannerService {
  SmartScannerService._();

  static bool get isSupportedPlatform => Platform.isAndroid;

  /// Launches Google ML Kit's on-device Smart AI Document Scanner.
  ///
  /// Returns raw JPEG bytes of each cropped, deskewed page so ArgonScanner can
  /// import them directly into its own editor, filter pipeline, OCR, signature,
  /// and PDF engine.
  static Future<SmartScanOutcome> scan({
    int pageLimit = 50,
    bool allowGalleryImport = true,
  }) async {
    if (!isSupportedPlatform) {
      return const SmartScanUnavailable('Not an Android device.');
    }

    final scanner = DocumentScanner(
      options: DocumentScannerOptions(
        documentFormats: const {DocumentFormat.jpeg},
        pageLimit: pageLimit,
        mode: ScannerMode.full,
        isGalleryImport: allowGalleryImport,
      ),
    );

    try {
      final result = await scanner.scanDocument();
      final paths = result.images ?? const <String>[];
      if (paths.isEmpty) {
        return const SmartScanCancelled();
      }

      final pages = <Uint8List>[];
      for (final rawPath in paths) {
        final normalizedPath = rawPath.startsWith('file://')
            ? Uri.parse(rawPath).toFilePath()
            : rawPath;
        final file = File(normalizedPath);
        if (await file.exists()) {
          pages.add(await file.readAsBytes());
        }
      }

      if (pages.isEmpty) {
        return const SmartScanCancelled();
      }
      return SmartScanSuccess(pages);
    } on PlatformException catch (e) {
      final combined = '${e.code} ${e.message ?? ''} ${e.details ?? ''}'.toLowerCase();
      if (combined.contains('cancel')) {
        return const SmartScanCancelled();
      }
      final parts = <String>[
        'code=${e.code}',
        'message=${e.message ?? '<null>'}',
        if (e.details != null) 'details=${e.details}',
      ];
      final fullError = parts.join(' | ');
      debugPrint('SmartScannerService PlatformException: $fullError');
      return SmartScanUnavailable(fullError);
    } catch (e, st) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('cancel')) {
        return const SmartScanCancelled();
      }
      final fullError = '${e.runtimeType}: $e';
      debugPrint('SmartScannerService error: $fullError\n$st');
      return SmartScanUnavailable(fullError);
    } finally {
      try {
        await scanner.close();
      } catch (_) {}
    }
  }
}
