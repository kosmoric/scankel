import 'dart:convert';
import 'dart:io';
import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;

/// Thrown when no offline OCR engine is available on the current desktop system.
class OcrUnavailableException implements Exception {
  final String message;
  const OcrUnavailableException(this.message);

  @override
  String toString() => message;
}

/// 100% offline text extraction service.
///
/// - **Android:** Google ML Kit on-device text recognition (zero cloud calls).
/// - **Windows:** Local Tesseract executable (if bundled or in PATH), with
///   automatic fallback to built-in offline Windows Media OCR (`Windows.Media.Ocr`).
/// - **Linux:** Local Tesseract executable (bundled in AppImage or installed via apt).
class OcrService {
  OcrService._();

  /// Extracts text from an image file path completely offline.
  ///
  /// [languageHint] accepts `'eng'`, `'ara'`, `'ckb'`, or `'eng+ara'`.
  static Future<String> recognizeFile(
    String imagePath, {
    String languageHint = 'eng',
  }) async {
    final file = File(imagePath);
    if (!await file.exists()) {
      throw FileSystemException('Image file not found for OCR.', imagePath);
    }

    if (Platform.isAndroid || Platform.isIOS) {
      return _recognizeWithMlKit(imagePath);
    }

    // Desktop: prefer Tesseract when available (supports Arabic & Kurdish Sorani traineddata).
    final tesseractExe = await _findTesseractExecutable();
    if (tesseractExe != null) {
      return _recognizeWithTesseract(
        tesseractExe,
        imagePath,
        languageHint: languageHint,
      );
    }

    // Windows built-in offline fallback (zero external downloads needed!).
    if (Platform.isWindows) {
      return _recognizeWithWindowsMediaOcr(imagePath);
    }

    throw const OcrUnavailableException(
      'Offline OCR engine not found. On Linux, install Tesseract:\n'
      'sudo apt install tesseract-ocr tesseract-ocr-eng tesseract-ocr-ara',
    );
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
        final first = probe.stdout.toString().split(RegExp(r'\r?\n')).first.trim();
        if (first.isNotEmpty) return first;
      }
    } catch (_) {}
    return null;
  }

  static Future<String> _recognizeWithTesseract(
    String tesseractPath,
    String imagePath, {
    required String languageHint,
  }) async {
    // Verify requested language packs exist; fall back cleanly to 'eng' or default.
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
        final requested = languageHint.split('+').where(installed.contains).toList();
        if (requested.isNotEmpty) {
          langArg = requested.join('+');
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

  /// Uses Windows 10/11 built-in offline `Windows.Media.Ocr.OcrEngine` via PowerShell.
  static Future<String> _recognizeWithWindowsMediaOcr(String imagePath) async {
    final escapedPath = imagePath.replaceAll("'", "''");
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
\$engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromUserProfileLanguages()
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
        'Install Tesseract OCR (with eng/ara/ckb traineddata) or enable a Windows OCR language pack.',
      );
    }
    return res.stdout.toString().trim();
  }
}
