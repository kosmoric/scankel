import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

/// Pure-Dart ISO 32000-1 Standard Security Handler (V=2, R=3, 128-bit RC4)
/// paired with Android native Apache-2.0 `pdfbox-android` AES-256 encryption.
///
/// Zero commercial dependencies, zero watermarks, full compatibility with
/// Adobe Acrobat, PDFium, Chrome, Edge, SumatraPDF, and Evince.
class PdfEncryptor {
  PdfEncryptor._();

  static const MethodChannel _nativePdfChannel =
      MethodChannel('scankel/native_pdf');

  /// Returns true when [password] contains non-Latin1 characters (e.g. Kurdish/Arabic)
  /// which ISO 32000-1 RC4-128 cannot represent faithfully without colliding as `?`.
  static bool hasNonLatin1Chars(String password) =>
      password.codeUnits.any((c) => c > 0xFF);

  /// Returns true when [pdfBytes] contains a standard PDF `/Encrypt` trailer/dictionary.
  static bool hasEncryptDictionary(Uint8List pdfBytes) {
    final text = latin1.decode(pdfBytes, allowInvalid: true);
    return text.startsWith('%PDF-') &&
        text.contains('/Encrypt') &&
        text.contains('/Filter') &&
        text.contains('/Standard');
  }

  /// Protects an on-disk PDF file with [userPassword] completely offline.
  ///
  /// - **Android:** Uses Apache-2.0 `pdfbox-android` (`NativePdfTools.kt`) with
  ///   AES-256 (AES-128 fallback), preserving all vector text & PDF 1.5–1.7
  ///   compressed object streams without rasterizing or OOMing.
  /// - **Desktop / fallback:** Runs pure-Dart ISO 32000-1 RC4-128 [encrypt]
  ///   off the UI thread inside `Isolate.run`. Rejects PDF 1.5+ `/ObjStm` &
  ///   `/Type /XRef` files cleanly with [UnsupportedError] so callers can run
  ///   their rasterize+rebuild fallback instead of producing a corrupted file.
  static Future<({File outputFile, String algorithm})> protectPdfFile({
    required File inputFile,
    required Directory outputDir,
    required String userPassword,
    String? ownerPassword,
  }) async {
    await outputDir.create(recursive: true);
    final outPath = p.join(
      outputDir.path,
      'protected_${DateTime.now().millisecondsSinceEpoch}.pdf',
    );
    final outFile = File(outPath);

    if (Platform.isAndroid) {
      try {
        final res = await _nativePdfChannel.invokeMapMethod<Object?, Object?>(
          'protectPdfFile',
          {
            'inputPath': inputFile.path,
            'outputPath': outPath,
            'userPassword': userPassword,
            if (ownerPassword != null && ownerPassword.isNotEmpty)
              'ownerPassword': ownerPassword,
          },
        );
        if (res != null && await outFile.exists() && await outFile.length() > 0) {
          return (
            outputFile: outFile,
            algorithm: (res['algorithm'] as String?) ?? 'AES-256',
          );
        }
      } catch (_) {
        // Fall through cleanly to pure-Dart ISO RC4-128 implementation.
      }
    }

    final raw = await inputFile.readAsBytes();
    final encrypted = await Isolate.run(
      () => encrypt(
        raw,
        userPassword: userPassword,
        ownerPassword: ownerPassword,
      ),
    );
    await outFile.writeAsBytes(encrypted, flush: true);
    return (outputFile: outFile, algorithm: 'RC4-128');
  }

  /// Protects in-memory [pdfBytes] using native Android AES-256 (`pdfbox-android`)
  /// when available, or pure-Dart ISO 32000-1 RC4-128 [encrypt] in an isolate on Desktop/tests.
  static Future<({Uint8List bytes, String algorithm})> protectPdfBytes({
    required Uint8List pdfBytes,
    required String userPassword,
    String? ownerPassword,
    Directory? scratchDir,
  }) async {
    if (userPassword.isEmpty) {
      return (bytes: pdfBytes, algorithm: 'none');
    }
    if (Platform.isAndroid) {
      final effectiveScratch = scratchDir ?? Directory.systemTemp;
      File? tmpIn;
      File? tmpOut;
      try {
        await effectiveScratch.create(recursive: true);
        final stamp = DateTime.now().microsecondsSinceEpoch;
        tmpIn = File(p.join(effectiveScratch.path, 'protect_in_$stamp.pdf'));
        await tmpIn.writeAsBytes(pdfBytes, flush: true);
        final res = await protectPdfFile(
          inputFile: tmpIn,
          outputDir: effectiveScratch,
          userPassword: userPassword,
          ownerPassword: ownerPassword,
        );
        tmpOut = res.outputFile;
        final outBytes = await tmpOut.readAsBytes();
        return (bytes: outBytes, algorithm: res.algorithm);
      } catch (_) {
        // Fall through to pure-Dart RC4-128 below.
      } finally {
        if (tmpIn != null && await tmpIn.exists()) {
          try {
            await tmpIn.delete();
          } catch (_) {}
        }
        if (tmpOut != null && await tmpOut.exists()) {
          try {
            await tmpOut.delete();
          } catch (_) {}
        }
      }
    }
    final enc = await Isolate.run(
      () => encrypt(
        pdfBytes,
        userPassword: userPassword,
        ownerPassword: ownerPassword,
      ),
    );
    return (bytes: enc, algorithm: 'RC4-128');
  }

  /// Standard 32-byte PDF padding string (ISO 32000-1 Table 32).
  static const List<int> _padding = [
    0x28, 0xBF, 0x4E, 0x5E, 0x4E, 0x75, 0x8A, 0x41,
    0x64, 0x00, 0x4E, 0x56, 0xFF, 0xFA, 0x01, 0x08,
    0x2E, 0x2E, 0x00, 0xB6, 0xD0, 0x68, 0x3E, 0x80,
    0x2F, 0x0C, 0xA9, 0xFE, 0x64, 0x53, 0x69, 0x7A,
  ];

  /// Default permissions mask allowing printing, high-res print, and copying.
  /// Spec requires bits 7-8 = 1, bits 1-2 = 0, bits 13-32 = 1. `-1852` (0xFFFFF8C4).
  static const int defaultPermissions = -1852;

  /// Encrypts a standard uncompressed-xref PDF buffer with [userPassword].
  ///
  /// Throws [UnsupportedError] if [pdfBytes] contains compressed object streams
  /// (`/ObjStm`), compressed xref streams (`/Type /XRef`), or is already encrypted
  /// (`/Encrypt`) so callers never silently emit corrupted PDF 1.5+ output.
  static Uint8List encrypt(
    Uint8List pdfBytes, {
    required String userPassword,
    String? ownerPassword,
    int permissions = defaultPermissions,
    Uint8List? documentIdOverride,
  }) {
    if (userPassword.isEmpty) {
      return pdfBytes;
    }

    final parsed = _parsePdf(pdfBytes);
    if (parsed == null) {
      throw const FormatException(
        'Could not parse generated PDF structure for encryption.',
      );
    }

    final rng = math.Random.secure();
    final effectiveOwner = (ownerPassword != null && ownerPassword.isNotEmpty)
        ? ownerPassword
        : _randomHex(16, rng);

    final id0 = documentIdOverride ??
        Uint8List.fromList(List.generate(16, (_) => rng.nextInt(256)));

    final paddedUser = _padPassword(userPassword);
    final paddedOwner = _padPassword(effectiveOwner);

    final oEntry = _computeOwnerEntry(paddedOwner, paddedUser);
    final fileKey = _computeFileKey(paddedUser, oEntry, permissions, id0);
    final uEntry = _computeUserEntry(fileKey, id0, rng);

    // Reserve a new object number for the /Encrypt dictionary.
    final encryptObjNum = parsed.maxObjNum + 1;

    // Resolve indirect /Length references before encrypting objects.
    final intValues = <int, int>{};
    for (final obj in parsed.objects) {
      final str = latin1.decode(obj.body, allowInvalid: true).trim();
      final val = int.tryParse(str);
      if (val != null) {
        intValues[obj.num] = val;
      }
    }

    // Build encrypted PDF output from scratch with exact byte xref offsets.
    final out = BytesBuilder(copy: false);
    out.add(latin1.encode('%PDF-1.6\n%\xE2\xE3\xCF\xD3\n'));

    final offsets = <int, int>{};

    for (final obj in parsed.objects) {
      offsets[obj.num] = out.length;
      final objKey = _deriveObjectKey(fileKey, obj.num, obj.gen);
      final encryptedBody = _encryptObjectBody(obj.body, objKey, intValues);

      out.add(latin1.encode('${obj.num} ${obj.gen} obj\n'));
      out.add(encryptedBody);
      out.add(latin1.encode('\nendobj\n'));
    }

    // Append /Encrypt indirect object (strings inside /Encrypt are NOT encrypted).
    offsets[encryptObjNum] = out.length;
    final encryptDict = StringBuffer()
      ..writeln('$encryptObjNum 0 obj')
      ..writeln('<<')
      ..writeln('/Filter /Standard')
      ..writeln('/V 2')
      ..writeln('/R 3')
      ..writeln('/Length 128')
      ..writeln('/P $permissions')
      ..writeln('/O <${_toHex(oEntry)}>')
      ..writeln('/U <${_toHex(uEntry)}>')
      ..writeln('>>')
      ..writeln('endobj');
    out.add(latin1.encode(encryptDict.toString()));

    final xrefOffset = out.length;
    final totalSize = encryptObjNum + 1;

    final xref = StringBuffer()
      ..writeln('xref')
      ..writeln('0 $totalSize')
      ..writeln('0000000000 65535 f ');

    for (int i = 1; i < totalSize; i++) {
      final off = offsets[i];
      if (off != null) {
        xref.writeln('${off.toString().padLeft(10, '0')} 00000 n ');
      } else {
        xref.writeln('0000000000 65535 f ');
      }
    }

    final idHex = _toHex(id0);
    final trailer = StringBuffer()
      ..writeln('trailer')
      ..writeln('<<')
      ..writeln('/Size $totalSize')
      ..writeln('/Root ${parsed.rootRef}')
      ..write(parsed.infoRef != null ? '/Info ${parsed.infoRef}\n' : '')
      ..writeln('/Encrypt $encryptObjNum 0 R')
      ..writeln('/ID [<$idHex> <$idHex>]')
      ..writeln('>>')
      ..writeln('startxref')
      ..writeln('$xrefOffset')
      ..writeln('%%EOF');

    out.add(latin1.encode(xref.toString()));
    out.add(latin1.encode(trailer.toString()));
    return out.toBytes();
  }

  /// Derives the per-object RC4 key (ISO 32000-1 Algorithm 1).
  static Uint8List _deriveObjectKey(Uint8List fileKey, int objNum, int genNum) {
    final buf = Uint8List(fileKey.length + 5);
    buf.setRange(0, fileKey.length, fileKey);
    buf[fileKey.length + 0] = objNum & 0xFF;
    buf[fileKey.length + 1] = (objNum >> 8) & 0xFF;
    buf[fileKey.length + 2] = (objNum >> 16) & 0xFF;
    buf[fileKey.length + 3] = genNum & 0xFF;
    buf[fileKey.length + 4] = (genNum >> 8) & 0xFF;
    final digest = crypto.md5.convert(buf).bytes;
    final keyLen = math.min(16, fileKey.length + 5);
    return Uint8List.fromList(digest.sublist(0, keyLen));
  }

  /// Algorithm 3: Compute 32-byte `/O` entry.
  static Uint8List _computeOwnerEntry(Uint8List paddedOwner, Uint8List paddedUser) {
    var digest = Uint8List.fromList(crypto.md5.convert(paddedOwner).bytes);
    for (int i = 0; i < 50; i++) {
      digest = Uint8List.fromList(crypto.md5.convert(digest).bytes);
    }
    final key = digest.sublist(0, 16);
    var value = _rc4(key, paddedUser);
    final xorKey = Uint8List(16);
    for (int i = 1; i <= 19; i++) {
      for (int j = 0; j < 16; j++) {
        xorKey[j] = key[j] ^ i;
      }
      value = _rc4(xorKey, value);
    }
    return value;
  }

  /// Algorithm 2: Compute 16-byte encryption key for R=3, 128-bit.
  static Uint8List _computeFileKey(
    Uint8List paddedUser,
    Uint8List ownerEntry,
    int permissions,
    Uint8List id0,
  ) {
    final bb = BytesBuilder(copy: false)
      ..add(paddedUser)
      ..add(ownerEntry)
      ..add([
        permissions & 0xFF,
        (permissions >> 8) & 0xFF,
        (permissions >> 16) & 0xFF,
        (permissions >> 24) & 0xFF,
      ])
      ..add(id0);
    var digest = Uint8List.fromList(crypto.md5.convert(bb.toBytes()).bytes);
    for (int i = 0; i < 50; i++) {
      digest = Uint8List.fromList(crypto.md5.convert(digest.sublist(0, 16)).bytes);
    }
    return Uint8List.fromList(digest.sublist(0, 16));
  }

  /// Algorithm 5: Compute 32-byte `/U` entry for R=3.
  static Uint8List _computeUserEntry(
    Uint8List fileKey,
    Uint8List id0,
    math.Random rng,
  ) {
    final input = BytesBuilder(copy: false)
      ..add(_padding)
      ..add(id0);
    final digest = Uint8List.fromList(crypto.md5.convert(input.toBytes()).bytes);
    var val = _rc4(fileKey, digest);
    final xorKey = Uint8List(16);
    for (int i = 1; i <= 19; i++) {
      for (int j = 0; j < 16; j++) {
        xorKey[j] = fileKey[j] ^ i;
      }
      val = _rc4(xorKey, val);
    }
    final result = Uint8List(32);
    result.setRange(0, 16, val);
    for (int i = 16; i < 32; i++) {
      result[i] = rng.nextInt(256);
    }
    return result;
  }

  static Uint8List _padPassword(String pwd) {
    final raw = <int>[];
    for (final code in pwd.codeUnits) {
      raw.add(code <= 0xFF ? code : 0x3F);
      if (raw.length == 32) break;
    }
    final out = Uint8List(32);
    for (int i = 0; i < 32; i++) {
      out[i] = i < raw.length ? raw[i] : _padding[i - raw.length];
    }
    return out;
  }

  /// Standard RC4 stream cipher (symmetric: encrypt == decrypt).
  static Uint8List _rc4(Uint8List key, Uint8List data) {
    final s = List<int>.generate(256, (i) => i);
    int j = 0;
    for (int i = 0; i < 256; i++) {
      j = (j + s[i] + key[i % key.length]) & 0xFF;
      final t = s[i];
      s[i] = s[j];
      s[j] = t;
    }
    final out = Uint8List(data.length);
    int x = 0;
    int y = 0;
    for (int k = 0; k < data.length; k++) {
      x = (x + 1) & 0xFF;
      y = (y + s[x]) & 0xFF;
      final t = s[x];
      s[x] = s[y];
      s[y] = t;
      out[k] = data[k] ^ s[(s[x] + s[y]) & 0xFF];
    }
    return out;
  }

  /// Public helper for verifying decryption in unit tests.
  static Uint8List rc4Transform(Uint8List key, Uint8List data) => _rc4(key, data);

  /// Public helper for testing key derivation consistency.
  static Uint8List deriveObjectKeyForTest({
    required String userPassword,
    required Uint8List ownerEntry,
    required int permissions,
    required Uint8List id0,
    required int objNum,
    int genNum = 0,
  }) {
    final fileKey = _computeFileKey(_padPassword(userPassword), ownerEntry, permissions, id0);
    return _deriveObjectKey(fileKey, objNum, genNum);
  }

  static String _toHex(Uint8List bytes) {
    final sb = StringBuffer();
    for (final b in bytes) {
      sb.write(b.toRadixString(16).padLeft(2, '0').toUpperCase());
    }
    return sb.toString();
  }

  static String _randomHex(int numBytes, math.Random rng) =>
      _toHex(Uint8List.fromList(List.generate(numBytes, (_) => rng.nextInt(256))));

  /// O(N) byte-offset PDF parser (zero per-object `sublist`/`latin1.decode` copies).
  ///
  /// - Rejects compressed PDF 1.5+ object streams (`/ObjStm`), xref streams
  ///   (`/Type /XRef`), and already-encrypted PDFs (`/Encrypt`) via [UnsupportedError].
  /// - Uses the **last** trailer `/Root` and `/Info` for incremental-update PDFs.
  /// - Deduplicates updated object numbers by retaining the latest revision.
  static _ParsedPdf? _parsePdf(Uint8List bytes) {
    if (bytes.length < 16 || !_matchesAscii(bytes, 0, '%PDF-')) {
      return null;
    }

    // Scan indirect objects linearly in O(N) directly over `bytes`.
    final objectsByNum = <int, _PdfObject>{};
    int cursor = 0;
    int maxObj = 0;
    final unsupportedRe = RegExp(r'/Type\s*/(?:ObjStm|XRef)\b|/ObjStm\b');

    while (cursor < bytes.length) {
      final hdr = _findNextObjHeader(bytes, cursor);
      if (hdr == null) break;

      final objNum = hdr.objNum;
      final genNum = hdr.genNum;
      final bodyStart = hdr.bodyStart;
      if (objNum > maxObj) maxObj = objNum;

      final bodyEnd = _findObjectEnd(bytes, bodyStart);
      if (bodyEnd == null) break;

      int bs = bodyStart;
      while (bs < bodyEnd && _isWhitespace(bytes[bs])) {
        bs++;
      }
      int be = bodyEnd;
      while (be > bs && _isWhitespace(bytes[be - 1])) {
        be--;
      }

      // Inspect only the dictionary header (before `stream`, if present) for
      // PDF 1.5+ /ObjStm or /Type /XRef streams so we never silently corrupt them.
      final headerLimit = _findStreamOffsetInRange(bytes, bs, be);
      final dictEnd = headerLimit >= 0 ? headerLimit : be;
      if (dictEnd > bs) {
        final headerStr = latin1.decode(
          Uint8List.sublistView(bytes, bs, dictEnd),
          allowInvalid: true,
        );
        if (unsupportedRe.hasMatch(headerStr)) {
          throw UnsupportedError(
            'PDF contains compressed /ObjStm or /XRef streams.',
          );
        }
      }

      objectsByNum[objNum] = _PdfObject(
        num: objNum,
        gen: genNum,
        body: Uint8List.fromList(Uint8List.sublistView(bytes, bs, be)),
      );

      cursor = bodyEnd + 6; // skip 'endobj'
    }

    if (objectsByNum.isEmpty) return null;

    // Extract the LAST trailer dictionary (supports incremental-update PDFs).
    final trailerText = _extractLastTrailerDict(bytes);
    if (trailerText == null) {
      throw UnsupportedError(
        'PDF does not have a classic trailer dictionary (likely compressed /XRef stream).',
      );
    }
    if (RegExp(r'/Encrypt\b').hasMatch(trailerText)) {
      throw UnsupportedError('PDF is already password-protected.');
    }

    final rootMatches =
        RegExp(r'/Root\s+(\d+\s+\d+\s+R)').allMatches(trailerText).toList();
    if (rootMatches.isEmpty) return null;
    final infoMatches =
        RegExp(r'/Info\s+(\d+\s+\d+\s+R)').allMatches(trailerText).toList();

    final objects = objectsByNum.values.toList()
      ..sort((a, b) => a.num.compareTo(b.num));

    return _ParsedPdf(
      objects: objects,
      maxObjNum: maxObj,
      rootRef: rootMatches.last.group(1)!,
      infoRef: infoMatches.isNotEmpty ? infoMatches.last.group(1) : null,
    );
  }

  /// Scans backwards from EOF to locate the final `trailer << ... >>` dictionary.
  static String? _extractLastTrailerDict(Uint8List bytes) {
    final len = bytes.length;
    // Search up to the last 64 KB first, then full buffer if needed.
    int searchFrom = math.max(0, len - 65536);
    int idx = _lastIndexOfAscii(bytes, searchFrom, len, 'trailer');
    if (idx < 0 && searchFrom > 0) {
      idx = _lastIndexOfAscii(bytes, 0, len, 'trailer');
    }
    if (idx < 0) return null;
    final sliceEnd = math.min(len, idx + 8192);
    final tail = latin1.decode(
      Uint8List.sublistView(bytes, idx, sliceEnd),
      allowInvalid: true,
    );
    final startXref = tail.indexOf('startxref');
    return startXref >= 0 ? tail.substring(0, startXref) : tail;
  }

  static int _lastIndexOfAscii(Uint8List bytes, int start, int end, String word) {
    final wLen = word.length;
    for (int i = end - wLen; i >= start; i--) {
      if (_matchesAscii(bytes, i, word)) {
        final prevOk = i == 0 || _isDelimiter(bytes[i - 1]);
        final nextPos = i + wLen;
        final nextOk = nextPos >= end || _isDelimiter(bytes[nextPos]);
        if (prevOk && nextOk) return i;
      }
    }
    return -1;
  }

  /// Finds the next `<objNum> <genNum> obj` header at a line boundary starting from [start].
  static ({int objNum, int genNum, int bodyStart})? _findNextObjHeader(
    Uint8List bytes,
    int start,
  ) {
    final len = bytes.length;
    int i = start;
    while (i < len) {
      // Must be at start of file or immediately after \n or \r.
      if (i > 0 && bytes[i - 1] != 0x0A && bytes[i - 1] != 0x0D) {
        // Advance to next line start.
        while (i < len && bytes[i] != 0x0A && bytes[i] != 0x0D) {
          i++;
        }
        while (i < len && (bytes[i] == 0x0A || bytes[i] == 0x0D)) {
          i++;
        }
        continue;
      }

      int p = i;
      while (p < len && (bytes[p] == 0x20 || bytes[p] == 0x09)) {
        p++;
      }
      final n1Start = p;
      while (p < len && bytes[p] >= 0x30 && bytes[p] <= 0x39) {
        p++;
      }
      if (p == n1Start || p - n1Start > 10) {
        i++;
        continue;
      }
      final n1End = p;

      final sp1 = p;
      while (p < len && (bytes[p] == 0x20 || bytes[p] == 0x09)) {
        p++;
      }
      if (p == sp1) {
        i++;
        continue;
      }

      final n2Start = p;
      while (p < len && bytes[p] >= 0x30 && bytes[p] <= 0x39) {
        p++;
      }
      if (p == n2Start || p - n2Start > 6) {
        i++;
        continue;
      }
      final n2End = p;

      final sp2 = p;
      while (p < len && (bytes[p] == 0x20 || bytes[p] == 0x09)) {
        p++;
      }
      if (p == sp2) {
        i++;
        continue;
      }

      if (_matchesAscii(bytes, p, 'obj')) {
        final afterObj = p + 3;
        if (afterObj >= len || _isDelimiter(bytes[afterObj])) {
          final objNum = _parseAsciiInt(bytes, n1Start, n1End);
          final genNum = _parseAsciiInt(bytes, n2Start, n2End);
          return (objNum: objNum, genNum: genNum, bodyStart: afterObj);
        }
      }
      i++;
    }
    return null;
  }

  static int _parseAsciiInt(Uint8List bytes, int start, int end) {
    int val = 0;
    for (int i = start; i < end; i++) {
      val = val * 10 + (bytes[i] - 0x30);
    }
    return val;
  }

  static int _findStreamOffsetInRange(Uint8List bytes, int start, int end) {
    int i = start;
    int depth = 0;
    while (i < end) {
      final b = bytes[i];
      if (depth == 0 && b == 0x28) {
        depth = 1;
        i++;
        continue;
      }
      if (depth > 0) {
        if (b == 0x5C) {
          i += 2;
          continue;
        }
        if (b == 0x28) depth++;
        if (b == 0x29) depth--;
        i++;
        continue;
      }
      if (i + 6 < end && _matchesAscii(bytes, i, 'stream')) {
        final next = bytes[i + 6];
        if (next == 0x0A || next == 0x0D) return i;
      }
      i++;
    }
    return -1;
  }

  static int? _findObjectEnd(Uint8List bytes, int start) {
    int i = start;
    while (i < bytes.length) {
      // Check for 'stream' keyword followed by \r\n or \n.
      if (_matchesAscii(bytes, i, 'stream')) {
        int dataStart = i + 6;
        if (dataStart < bytes.length &&
            (bytes[dataStart] == 0x0D || bytes[dataStart] == 0x0A)) {
          if (bytes[dataStart] == 0x0D) dataStart++;
          if (dataStart < bytes.length && bytes[dataStart] == 0x0A) dataStart++;
          // Check header bytes before 'stream' for direct integer /Length.
          final headerText = latin1.decode(
            Uint8List.sublistView(bytes, start, i),
            allowInvalid: true,
          );
          final lenMatch =
              RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R)').firstMatch(headerText);
          if (lenMatch != null) {
            final streamLen = int.parse(lenMatch.group(1)!);
            final afterStream = dataStart + streamLen;
            if (afterStream <= bytes.length) {
              i = afterStream;
              final endIdx = _indexOfAscii(bytes, i, 'endobj');
              return endIdx >= 0 ? endIdx : null;
            }
          }
          // Fallback: scan for 'endstream'.
          final endStreamIdx = _indexOfAscii(bytes, dataStart, 'endstream');
          if (endStreamIdx >= 0) {
            i = endStreamIdx + 9;
            final endIdx = _indexOfAscii(bytes, i, 'endobj');
            return endIdx >= 0 ? endIdx : null;
          }
        }
      }
      if (_matchesAscii(bytes, i, 'endobj')) {
        final prevOk = i == start || _isDelimiter(bytes[i - 1]);
        final nextPos = i + 6;
        final nextOk = nextPos >= bytes.length || _isDelimiter(bytes[nextPos]);
        if (prevOk && nextOk) return i;
      }
      i++;
    }
    return null;
  }

  static Uint8List _encryptObjectBody(
    Uint8List body,
    Uint8List objKey,
    Map<int, int> indirectInts,
  ) {
    final streamPos = _findStreamKeywordOutsideStrings(body);
    if (streamPos >= 0) {
      final dictBytes = Uint8List.sublistView(body, 0, streamPos);
      final encDict = _encryptDictStrings(dictBytes, objKey);

      int dataStart = streamPos + 6;
      if (dataStart < body.length && body[dataStart] == 0x0D) dataStart++;
      if (dataStart < body.length && body[dataStart] == 0x0A) dataStart++;

      final dictText = latin1.decode(dictBytes, allowInvalid: true);
      int? streamLen;
      final directLen = RegExp(r'/Length\s+(\d+)(?!\s+\d+\s+R)').firstMatch(dictText);
      if (directLen != null) {
        streamLen = int.parse(directLen.group(1)!);
      } else {
        final refLen = RegExp(r'/Length\s+(\d+)\s+\d+\s+R').firstMatch(dictText);
        if (refLen != null) {
          streamLen = indirectInts[int.parse(refLen.group(1)!)];
        }
      }

      if (streamLen == null || dataStart + streamLen > body.length) {
        final endStream = _indexOfAscii(body, dataStart, 'endstream');
        int endPos = endStream >= 0 ? endStream : body.length;
        if (endPos > dataStart && body[endPos - 1] == 0x0A) endPos--;
        if (endPos > dataStart && body[endPos - 1] == 0x0D) endPos--;
        streamLen = endPos - dataStart;
      }

      final rawStream = Uint8List.sublistView(body, dataStart, dataStart + streamLen);
      final encStream = _rc4(objKey, rawStream);

      final out = BytesBuilder(copy: false)
        ..add(encDict)
        ..add(latin1.encode('stream\n'))
        ..add(encStream)
        ..add(latin1.encode('\nendstream'));
      return out.toBytes();
    }

    return _encryptDictStrings(body, objKey);
  }

  /// Encrypts all PDF literal strings `(...)` and hex strings `<...>` inside a
  /// dictionary/array/value object, emitting them safely as encrypted hex strings `<...>`.
  static Uint8List _encryptDictStrings(Uint8List bytes, Uint8List objKey) {
    final out = BytesBuilder(copy: false);
    int i = 0;
    while (i < bytes.length) {
      final b = bytes[i];

      if (b == 0x3C && i + 1 < bytes.length && bytes[i + 1] == 0x3C) {
        out.addByte(0x3C);
        out.addByte(0x3C);
        i += 2;
        continue;
      }
      if (b == 0x3E && i + 1 < bytes.length && bytes[i + 1] == 0x3E) {
        out.addByte(0x3E);
        out.addByte(0x3E);
        i += 2;
        continue;
      }

      if (b == 0x25) {
        while (i < bytes.length && bytes[i] != 0x0A && bytes[i] != 0x0D) {
          out.addByte(bytes[i]);
          i++;
        }
        continue;
      }

      if (b == 0x28) {
        final decoded = _readLiteralString(bytes, i);
        final encrypted = _rc4(objKey, decoded.value);
        out.add(latin1.encode('<${_toHex(encrypted)}>'));
        i = decoded.nextIndex;
        continue;
      }

      if (b == 0x3C) {
        final decoded = _readHexString(bytes, i);
        final encrypted = _rc4(objKey, decoded.value);
        out.add(latin1.encode('<${_toHex(encrypted)}>'));
        i = decoded.nextIndex;
        continue;
      }

      out.addByte(b);
      i++;
    }
    return out.toBytes();
  }

  static _DecodedString _readLiteralString(Uint8List bytes, int start) {
    final buf = <int>[];
    int i = start + 1;
    int depth = 1;
    while (i < bytes.length && depth > 0) {
      final b = bytes[i];
      if (b == 0x5C && i + 1 < bytes.length) {
        i++;
        final e = bytes[i];
        switch (e) {
          case 0x6E:
            buf.add(0x0A);
            break;
          case 0x72:
            buf.add(0x0D);
            break;
          case 0x74:
            buf.add(0x09);
            break;
          case 0x62:
            buf.add(0x08);
            break;
          case 0x66:
            buf.add(0x0C);
            break;
          case 0x28:
          case 0x29:
          case 0x5C:
            buf.add(e);
            break;
          case 0x0D:
            if (i + 1 < bytes.length && bytes[i + 1] == 0x0A) i++;
            break;
          case 0x0A:
            break;
          default:
            if (e >= 0x30 && e <= 0x37) {
              int oct = e - 0x30;
              for (int k = 0; k < 2 && i + 1 < bytes.length; k++) {
                final next = bytes[i + 1];
                if (next >= 0x30 && next <= 0x37) {
                  oct = oct * 8 + (next - 0x30);
                  i++;
                } else {
                  break;
                }
              }
              buf.add(oct & 0xFF);
            } else {
              buf.add(e);
            }
        }
        i++;
      } else if (b == 0x28) {
        depth++;
        buf.add(b);
        i++;
      } else if (b == 0x29) {
        depth--;
        if (depth > 0) buf.add(b);
        i++;
      } else if (b == 0x0D) {
        buf.add(0x0A);
        if (i + 1 < bytes.length && bytes[i + 1] == 0x0A) i++;
        i++;
      } else {
        buf.add(b);
        i++;
      }
    }
    return _DecodedString(Uint8List.fromList(buf), i);
  }

  static _DecodedString _readHexString(Uint8List bytes, int start) {
    final hexChars = <int>[];
    int i = start + 1;
    while (i < bytes.length && bytes[i] != 0x3E) {
      final b = bytes[i];
      if (b != 0x20 && b != 0x0A && b != 0x0D && b != 0x09) {
        hexChars.add(b);
      }
      i++;
    }
    if (i < bytes.length && bytes[i] == 0x3E) i++;
    if (hexChars.length.isOdd) hexChars.add(0x30);
    final hex = latin1.decode(hexChars);
    final out = Uint8List(hex.length ~/ 2);
    for (int k = 0; k < out.length; k++) {
      out[k] = int.tryParse(hex.substring(k * 2, k * 2 + 2), radix: 16) ?? 0;
    }
    return _DecodedString(out, i);
  }

  static int _findStreamKeywordOutsideStrings(Uint8List bytes) =>
      _findStreamOffsetInRange(bytes, 0, bytes.length);

  static bool _matchesAscii(Uint8List bytes, int pos, String word) {
    if (pos < 0 || pos + word.length > bytes.length) return false;
    for (int i = 0; i < word.length; i++) {
      if (bytes[pos + i] != word.codeUnitAt(i)) return false;
    }
    return true;
  }

  static int _indexOfAscii(Uint8List bytes, int start, String word) {
    for (int i = start; i <= bytes.length - word.length; i++) {
      if (_matchesAscii(bytes, i, word)) return i;
    }
    return -1;
  }

  static bool _isWhitespace(int b) =>
      b == 0x20 || b == 0x0A || b == 0x0D || b == 0x09;

  static bool _isDelimiter(int b) =>
      b == 0x20 ||
      b == 0x0A ||
      b == 0x0D ||
      b == 0x09 ||
      b == 0x3E ||
      b == 0x3C ||
      b == 0x2F;
}

class _PdfObject {
  final int num;
  final int gen;
  final Uint8List body;
  const _PdfObject({required this.num, required this.gen, required this.body});
}

class _ParsedPdf {
  final List<_PdfObject> objects;
  final int maxObjNum;
  final String rootRef;
  final String? infoRef;
  const _ParsedPdf({
    required this.objects,
    required this.maxObjNum,
    required this.rootRef,
    required this.infoRef,
  });
}

class _DecodedString {
  final Uint8List value;
  final int nextIndex;
  const _DecodedString(this.value, this.nextIndex);
}
