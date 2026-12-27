import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'ocr_pack_manager.dart';

/// Thrown when no offline OCR engine is available on the current system.
class OcrUnavailableException implements Exception {
  final String message;
  const OcrUnavailableException(this.message);

  @override
  String toString() => message;
}

/// Thrown when an Arabic/Kurdish/bilingual OCR request needs an on-demand
/// `tessdata_fast` language pack that has not been downloaded locally yet.
class OcrPackMissingException implements Exception {
  final List<OcrLanguagePack> missingPacks;
  final String languageHint;

  const OcrPackMissingException({
    required this.missingPacks,
    required this.languageHint,
  });

  int get totalApproxBytes =>
      missingPacks.fold<int>(0, (sum, pack) => sum + pack.approxBytes);

  @override
  String toString() =>
      'Missing offline OCR language pack(s): ${missingPacks.map((e) => e.id).join(', ')}';
}

/// 100% offline text extraction service supporting **English (`eng`)**,
/// **Arabic (`ara`)**, and **Kurdish Sorani (`ckb`)**.
///
/// - **Android:** Native offline **Tesseract 5** (`tesseract4android`, Apache-2.0)
///   with persistent user-downloaded `tessdata_fast` packs for Kurdish Sorani,
///   Arabic, and English — plus zero-download **ML Kit Latin** fallback for
///   English-only scans when `eng.traineddata` is not yet installed.
/// - **Windows:** Local Tesseract executable (using downloaded `tessdataDir` or
///   system tessdata), with automatic fallback to built-in offline Windows Media OCR.
/// - **Linux:** Local Tesseract executable (using downloaded `tessdataDir` or
///   system tessdata).
class OcrService {
  OcrService._();

  static const MethodChannel _nativeOcrChannel =
      MethodChannel('scankel/native_ocr');

  static final RegExp _rtlScriptPattern = RegExp(
    r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]',
  );

  /// Returns true when [text] contains Arabic / Kurdish Sorani RTL script characters.
  static bool isRtlText(String text) => _rtlScriptPattern.hasMatch(text);

  /// Returns true when [languageHint] targets an RTL script (`ara` or `ckb`).
  static bool isRtlLanguageHint(String languageHint) {
    final lower = languageHint.toLowerCase();
    return lower.contains('ckb') || lower.contains('ara') || lower.contains('ar');
  }

  /// Test-only override for [hasTesseractEngine] so widget tests can verify
  /// both bundled-Tesseract (Android / installed desktop CLI) and missing-CLI paths.
  @visibleForTesting
  static bool? debugOverrideHasTesseractEngine;

  /// Returns true when a Tesseract OCR engine is available on the current platform:
  /// always true on Android (bundled `tesseract4android`), and probes for the local
  /// `tesseract` executable on Windows & Linux before offering `.traineddata` downloads.
  static Future<bool> hasTesseractEngine() async {
    final override = debugOverrideHasTesseractEngine;
    if (override != null) return override;
    if (Platform.isAndroid) return true;
    if (Platform.isIOS) return false;
    return (await _findTesseractExecutable()) != null;
  }

  /// Extracts text from an image file path completely offline.
  ///
  /// [languageHint] accepts `'eng'`, `'ara'`, `'ckb'`, `'eng+ara'`, or `'eng+ckb'`.
  /// [tessdataRootPath] should be `LocalPaths.root.path` (parent of `tessdata/`).
  static Future<String> recognizeFile(
    String imagePath, {
    String languageHint = 'eng',
    String? tessdataRootPath,
  }) async {
    final file = File(imagePath);
    if (!await file.exists()) {
      throw FileSystemException('Image file not found for OCR.', imagePath);
    }

    final tessdataDir = tessdataRootPath != null
        ? Directory(p.join(tessdataRootPath, 'tessdata'))
        : null;

    if (Platform.isAndroid) {
      return _recognizeOnAndroid(
        imagePath,
        languageHint: languageHint,
        tessdataRootPath: tessdataRootPath,
        tessdataDir: tessdataDir,
      );
    }

    if (Platform.isIOS) {
      return _recognizeWithMlKit(imagePath);
    }

    // Desktop: prefer Tesseract when available (supports downloaded tessdataDir + system).
    final tesseractExe = await _findTesseractExecutable();
    if (tesseractExe != null) {
      return _recognizeWithTesseractCli(
        tesseractExe,
        imagePath,
        languageHint: languageHint,
        localTessdataDir: tessdataDir,
      );
    }

    // Windows built-in offline fallback (zero external downloads needed!).
    if (Platform.isWindows) {
      return _recognizeWithWindowsMediaOcr(
        imagePath,
        languageHint: languageHint,
      );
    }

    throw const OcrUnavailableException(
      'Offline OCR engine not found. On Linux, install Tesseract:\n'
      'sudo apt install tesseract-ocr tesseract-ocr-eng tesseract-ocr-ara',
    );
  }

  static Future<String> _recognizeOnAndroid(
    String imagePath, {
    required String languageHint,
    required String? tessdataRootPath,
    required Directory? tessdataDir,
  }) async {
    final normalized = languageHint.trim().toLowerCase();
    final needsArabicScript = normalized.contains('ckb') ||
        normalized.contains('ara') ||
        normalized.contains('ar');

    if (tessdataRootPath != null && tessdataDir != null) {
      final missing = await OcrPackManager.missingPacks(tessdataDir, normalized);
      if (missing.isEmpty) {
        final tessLang = OcrPackManager.toTesseractLangArg(normalized);
        final text = await _nativeOcrChannel.invokeMethod<String>(
          'recognizeFile',
          {
            'imagePath': imagePath,
            'dataPath': tessdataRootPath,
            'language': tessLang,
          },
        );
        return (text ?? '').trim();
      }

      if (needsArabicScript) {
        throw OcrPackMissingException(
          missingPacks: missing,
          languageHint: normalized,
        );
      }
    } else if (needsArabicScript) {
      throw OcrPackMissingException(
        missingPacks: OcrPackManager.packsForLanguageHint(normalized),
        languageHint: normalized,
      );
    }

    // English-only zero-download fallback via on-device ML Kit Latin.
    return _recognizeWithMlKit(imagePath);
  }

  static Future<String> _recognizeWithMlKit(String imagePath) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final input = InputImage.fromFilePath(imagePath);
      final recognized = await recognizer.processImage(input);
      return recognized.text.trim();
    } finally {
      await recognizer.close();
    }
  }

  static Future<String?> _findTesseractExecutable() async {
    final exeDir = p.dirname(Platform.resolvedExecutable);
    final candidates = <String>[
      if (Platform.isWindows) ...[
        p.join(exeDir, 'tesseract', 'tesseract.exe'),
        p.join(exeDir, 'tesseract.exe'),
        r'C:\Program Files\Tesseract-OCR\tesseract.exe',
        r'C:\Program Files (x86)\Tesseract-OCR\tesseract.exe',
      ] else ...[
        p.join(exeDir, 'tesseract'),
        '/usr/bin/tesseract',
        '/usr/local/bin/tesseract',
      ],
    ];

    for (final c in candidates) {
      if (await File(c).exists()) return c;
    }

    try {
      final probe = await Process.run(
        Platform.isWindows ? 'where' : 'which',
        ['tesseract'],
      );
      if (probe.exitCode == 0) {
        final first =
            probe.stdout.toString().split(RegExp(r'\r?\n')).first.trim();
        if (first.isNotEmpty) return first;
      }
    } catch (_) {}
    return null;
  }

  static Future<String> _recognizeWithTesseractCli(
    String tesseractPath,
    String imagePath, {
    required String languageHint,
    Directory? localTessdataDir,
  }) async {
    // Prefer Scankel's persistent downloaded tessdata directory when it has the requested packs.
    if (localTessdataDir != null && await localTessdataDir.exists()) {
      final missing =
          await OcrPackManager.missingPacks(localTessdataDir, languageHint);
      if (missing.isEmpty) {
        final tessLang = OcrPackManager.toTesseractLangArg(languageHint);
        final res = await Process.run(
          tesseractPath,
          [
            imagePath,
            'stdout',
            '--tessdata-dir',
            localTessdataDir.path,
            '-l',
            tessLang,
            '--oem',
            '1',
            '--psm',
            '3',
          ],
          stdoutEncoding: utf8,
          stderrEncoding: utf8,
        );
        if (res.exitCode == 0) {
          return res.stdout.toString().trim();
        }
      }
    }

    // Fallback to system-installed tessdata packs.
    String langArg = languageHint;
    try {
      final listResult = await Process.run(tesseractPath, ['--list-langs']);
      if (listResult.exitCode == 0) {
        final installed = listResult.stdout
            .toString()
            .split(RegExp(r'\r?\n'))
            .map((s) => s.trim())
            .where((s) => s.isNotEmpty && !s.startsWith('List of'))
            .toSet();
        final requested =
            languageHint.split('+').where(installed.contains).toList();
        if (requested.isNotEmpty) {
          langArg = requested.join('+');
        } else if (installed.contains('Arabic') &&
            (languageHint.contains('ckb') || languageHint.contains('ara'))) {
          langArg = 'Arabic';
        } else if (installed.contains('ara') &&
            (languageHint.contains('ckb') || languageHint.contains('ara'))) {
          langArg = 'ara';
        } else if (installed.contains('eng')) {
          langArg = 'eng';
        } else if (installed.isNotEmpty) {
          langArg = installed.first;
        }
      }
    } catch (_) {}

    final result = await Process.run(
      tesseractPath,
      [imagePath, 'stdout', '-l', langArg, '--psm', '3'],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (result.exitCode != 0) {
      throw OcrUnavailableException(
        'Tesseract OCR failed: ${result.stderr.toString().trim()}',
      );
    }
    return result.stdout.toString().trim();
  }

  /// Uses Windows 10/11 built-in offline `Windows.Media.Ocr.OcrEngine` via PowerShell,
  /// honoring [languageHint] (`ar-SA` / `en-US`) when installed in Windows.
  static Future<String> _recognizeWithWindowsMediaOcr(
    String imagePath, {
    String languageHint = 'eng',
  }) async {
    final escapedPath = imagePath.replaceAll("'", "''");
    final lower = languageHint.toLowerCase();
    final preferredTag =
        (lower.contains('ara') || lower.contains('ckb') || lower.contains('ar'))
            ? 'ar-SA'
            : 'en-US';
    final script = '''
\$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Runtime.WindowsRuntime
\$asTaskGeneric = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object { \$_.Name -eq 'AsTask' -and \$_.GetParameters().Count -eq 1 -and \$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
Function Await(\$WinRtTask, \$ResultType) {
  \$asTask = \$asTaskGeneric.MakeGenericMethod(\$ResultType)
  \$netTask = \$asTask.Invoke(\$null, @(\$WinRtTask))
  \$netTask.Wait(-1) | Out-Null
  return \$netTask.Result
}
[Windows.Storage.StorageFile,Windows.Storage,ContentType=WindowsRuntime] | Out-Null
[Windows.Graphics.Imaging.BitmapDecoder,Windows.Graphics.Imaging,ContentType=WindowsRuntime] | Out-Null
[Windows.Media.Ocr.OcrEngine,Windows.Foundation,ContentType=WindowsRuntime] | Out-Null
\$file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync('$escapedPath')) ([Windows.Storage.StorageFile])
\$stream = Await (\$file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
\$decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync(\$stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
\$bitmap = Await (\$decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
\$engine = \$null
try {
  \$prefLang = [Windows.Globalization.Language]::new('$preferredTag')
  if ([Windows.Media.Ocr.OcrEngine]::IsLanguageSupported(\$prefLang)) {
    \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage(\$prefLang)
  }
} catch {}
if (\$null -eq \$engine) {
  \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
}
if (\$null -eq \$engine) {
  \$lang = [Windows.Globalization.Language]::new('en-US')
  \$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage(\$lang)
}
if (\$null -eq \$engine) {
  throw 'No Windows OCR language pack installed.'
}
\$ocrResult = Await (\$engine.RecognizeAsync(\$bitmap)) ([Windows.Media.Ocr.OcrResult])
\$lines = \$ocrResult.Lines | ForEach-Object { \$_.Text }
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
\$lines -join "`n"
''';

    final res = await Process.run(
      'powershell',
      ['-NoProfile', '-NonInteractive', '-Command', script],
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    if (res.exitCode != 0) {
      throw const OcrUnavailableException(
        'Offline OCR engine not available on this Windows system.\n'
        'Install Tesseract OCR (with eng/ara/Arabic traineddata) or enable a Windows OCR language pack.',
      );
    }
    return res.stdout.toString().trim();
  }
}
