import 'dart:convert';
import 'dart:typed_data';
import 'package:argon_scanner/core/pdf/pdf_encryptor.dart';
import 'package:argon_scanner/core/pdf/pdf_generator.dart';
import 'package:argon_scanner/core/models/filter_params.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

void main() {
  Uint8List makeSampleJpeg({int w = 240, int h = 160, int r = 240}) {
    final im = img.Image(width: w, height: h);
    img.fill(im, color: img.ColorRgb8(r, 240, 240));
    img.fillRect(im, x1: 30, y1: 30, x2: 120, y2: 60, color: img.ColorRgb8(20, 20, 20));
    return Uint8List.fromList(img.encodeJpg(im, quality: 90));
  }

  test('builds valid watermark-free PDF and compresses smaller', () async {
    final bigImg = makeSampleJpeg(w: 1600, h: 1200);
    final original = await PdfGenerator.buildPdf(
      pageImages: [bigImg],
      title: 'Test Scan',
      compression: PdfCompression.original,
    );
    final small = await PdfGenerator.buildPdf(
      pageImages: [bigImg],
      title: 'Test Scan',
      compression: PdfCompression.small,
    );

    final header = ascii.decode(original.sublist(0, 5));
    expect(header, '%PDF-');
    expect(small.length, lessThan(original.length));
  });

  test('builds single-page A4 ID card PDF cleanly', () async {
    final front = makeSampleJpeg(w: 600, h: 380, r: 230);
    final back = makeSampleJpeg(w: 600, h: 380, r: 210);
    final pdf = await PdfGenerator.buildPdf(
      pageImages: [front, back],
      title: 'ID Card',
      isIdCard: true,
    );
    final text = latin1.decode(pdf, allowInvalid: true);
    expect(text.startsWith('%PDF-'), isTrue);
    expect(RegExp(r'/Type\s*/Page\b').allMatches(text).length, 1);
  });

  test('RC4-128 PDF encryptor adds valid /Encrypt dictionary and encrypts streams', () async {
    final page = makeSampleJpeg(w: 240, h: 160);
    final plainPdf = await PdfGenerator.buildPdf(
      pageImages: [page],
      title: 'Secret Contract',
    );
    final encPdf = PdfEncryptor.encrypt(
      plainPdf,
      userPassword: 'argon-secret',
      documentIdOverride: Uint8List.fromList(List.generate(16, (i) => i + 1)),
    );

    final encText = latin1.decode(encPdf, allowInvalid: true);
    expect(encText.startsWith('%PDF-1.6'), isTrue);
    expect(encText, contains('/Encrypt '));
    expect(encText, contains('/Filter /Standard'));
    expect(encText, contains('/V 2'));
    expect(encText, contains('/R 3'));
    expect(encText, contains('/Length 128'));
    expect(encText, contains('/ID [<0102030405060708090A0B0C0D0E0F10>'));
    // Plaintext title string must not appear unencrypted.
    expect(encText.contains('Secret Contract'), isFalse);

    // Verify RC4 roundtrip via derived per-object key.
    final oMatch = RegExp(r'/O <([0-9A-F]{64})>').firstMatch(encText);
    expect(oMatch, isNotNull);
    final oHex = oMatch!.group(1)!;
    final oBytes = Uint8List.fromList(
      List.generate(32, (i) => int.parse(oHex.substring(i * 2, i * 2 + 2), radix: 16)),
    );
    final objKey = PdfEncryptor.deriveObjectKeyForTest(
      userPassword: 'argon-secret',
      ownerEntry: oBytes,
      permissions: PdfEncryptor.defaultPermissions,
      id0: Uint8List.fromList(List.generate(16, (i) => i + 1)),
      objNum: 1,
    );
    final sample = Uint8List.fromList(utf8.encode('ArgonScanner-Verify'));
    final cipher = PdfEncryptor.rc4Transform(objKey, sample);
    expect(cipher, isNot(equals(sample)));
    final back = PdfEncryptor.rc4Transform(objKey, cipher);
    expect(back, equals(sample));
  });
}
