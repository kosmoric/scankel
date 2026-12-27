import 'dart:async';
import 'dart:io';
import 'package:path/path.dart' as p;

/// Metadata for an on-demand offline Tesseract 5 (`tessdata_fast`, Apache-2.0) language pack.
class OcrLanguagePack {
  /// Stable pack identifier (`'eng'`, `'ara'`, `'ckb'`).
  final String id;

  /// Tesseract `.traineddata` stem filename (without extension).
  final String tessCode;

  /// Official `tesseract-ocr/tessdata_fast` raw download URL (Apache-2.0).
  final String downloadUrl;

  /// Approximate download size in bytes (used before server Content-Length arrives).
  final int approxBytes;

  const OcrLanguagePack({
    required this.id,
    required this.tessCode,
    required this.downloadUrl,
    required this.approxBytes,
  });

  String get fileName => '$tessCode.traineddata';

  String get approxSizeLabel {
    final mb = approxBytes / (1024 * 1024);
    return '${mb.toStringAsFixed(1)} MB';
  }
}

/// Manages persistent on-demand `tessdata_fast` models stored inside
/// `<appDocuments>/ArgonScannerData/tessdata/` (outside `cache/`).
///
/// Base APK stays lightweight; users optionally download only the language
/// packs they need (and can delete them anytime).
class OcrPackManager {
  OcrPackManager._();

  static const OcrLanguagePack english = OcrLanguagePack(
    id: 'eng',
    tessCode: 'eng',
    downloadUrl:
        'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/eng.traineddata',
    approxBytes: 4113088,
  );

  static const OcrLanguagePack arabic = OcrLanguagePack(
    id: 'ara',
    tessCode: 'ara',
    downloadUrl:
        'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/ara.traineddata',
    approxBytes: 1432056,
  );

  /// Official `tesseract-ocr/tessdata_fast` Arabic-script LSTM model supporting
  /// Kurdish Sorani (`ckb`: پ چ ژ گ ڤ ڕ ڵ ۆ ێ ە ک ی) + Arabic + Persian.
  static const OcrLanguagePack kurdishSorani = OcrLanguagePack(
    id: 'ckb',
    tessCode: 'Arabic',
    downloadUrl:
        'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/script/Arabic.traineddata',
    approxBytes: 9311038,
  );

  static const List<OcrLanguagePack> allPacks = [
    kurdishSorani,
    arabic,
    english,
  ];

  static OcrLanguagePack? packById(String id) {
    for (final pack in allPacks) {
      if (pack.id == id || pack.tessCode == id) return pack;
    }
    return null;
  }

  /// Maps a user-facing language hint (`'eng'`, `'ara'`, `'ckb'`, `'eng+ara'`, `'eng+ckb'`)
  /// into the required [OcrLanguagePack] list.
  static List<OcrLanguagePack> packsForLanguageHint(String languageHint) {
    final seen = <String>{};
    final out = <OcrLanguagePack>[];
    for (final raw in languageHint.split('+')) {
      final token = raw.trim().toLowerCase();
      if (token.isEmpty) continue;
      final pack = switch (token) {
        'ckb' || 'kur' || 'arabic' => kurdishSorani,
        'ara' || 'ar' => arabic,
        'eng' || 'en' => english,
        _ => null,
      };
      if (pack != null && seen.add(pack.id)) {
        out.add(pack);
      }
    }
    return out.isEmpty ? [english] : out;
  }

  /// Converts a user-facing language hint into Tesseract's `-l` language argument
  /// (e.g., `'eng+ckb'` -> `'eng+Arabic'`).
  static String toTesseractLangArg(String languageHint) {
    final packs = packsForLanguageHint(languageHint);
    return packs.map((p) => p.tessCode).join('+');
  }

  static File packFile(Directory tessdataDir, OcrLanguagePack pack) =>
      File(p.join(tessdataDir.path, pack.fileName));

  static Future<bool> isInstalled(
    Directory tessdataDir,
    OcrLanguagePack pack,
  ) async {
    final f = packFile(tessdataDir, pack);
    if (!await f.exists()) return false;
    return (await f.length()) > 100 * 1024;
  }

  static Future<int> installedBytes(
    Directory tessdataDir,
    OcrLanguagePack pack,
  ) async {
    final f = packFile(tessdataDir, pack);
    if (!await f.exists()) return 0;
    return f.length();
  }

  static Future<List<OcrLanguagePack>> missingPacks(
    Directory tessdataDir,
    String languageHint,
  ) async {
    final required = packsForLanguageHint(languageHint);
    final missing = <OcrLanguagePack>[];
    for (final pack in required) {
      if (!await isInstalled(tessdataDir, pack)) {
        missing.add(pack);
      }
    }
    return missing;
  }

  static Future<Map<String, int>> installedPackSizes(
      Directory tessdataDir) async {
    final map = <String, int>{};
    for (final pack in allPacks) {
      final sz = await installedBytes(tessdataDir, pack);
      if (sz > 100 * 1024) {
        map[pack.id] = sz;
      }
    }
    return map;
  }

  /// Downloads [pack] atomically to `<tessdataDir>/<fileName>` via a `.part` temp file.
  static Future<File> downloadPack({
    required Directory tessdataDir,
    required OcrLanguagePack pack,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    HttpClient? httpClient,
  }) async {
    await tessdataDir.create(recursive: true);
    final target = packFile(tessdataDir, pack);
    final part = File('${target.path}.part');
    if (await part.exists()) {
      await part.delete();
    }

    final client = httpClient ?? HttpClient();
    client.connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(Uri.parse(pack.downloadUrl));
      req.headers.set(HttpHeaders.userAgentHeader, 'Scankel-OfflineOCR/1.1');
      final res = await req.close();
      if (res.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Failed to download ${pack.fileName} (HTTP ${res.statusCode}).',
          uri: Uri.parse(pack.downloadUrl),
        );
      }

      final total = res.contentLength > 0 ? res.contentLength : pack.approxBytes;
      int received = 0;
      final sink = part.openWrite();
      try {
        await for (final chunk in res) {
          sink.add(chunk);
          received += chunk.length;
          onProgress?.call(received, total);
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (received < 100 * 1024) {
        if (await part.exists()) await part.delete();
        throw const FormatException(
          'Downloaded OCR language pack is incomplete or corrupted.',
        );
      }

      if (await target.exists()) {
        await target.delete();
      }
      return await part.rename(target.path);
    } catch (e) {
      if (await part.exists()) {
        try {
          await part.delete();
        } catch (_) {}
      }
      rethrow;
    } finally {
      if (httpClient == null) {
        client.close(force: true);
      }
    }
  }

  static Future<void> deletePack(
    Directory tessdataDir,
    OcrLanguagePack pack,
  ) async {
    final f = packFile(tessdataDir, pack);
    if (await f.exists()) {
      await f.delete();
    }
    final part = File('${f.path}.part');
    if (await part.exists()) {
      await part.delete();
    }
  }
}
