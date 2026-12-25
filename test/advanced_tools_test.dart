import 'dart:typed_data';
import 'package:argon_scanner/core/imaging/advanced_tools.dart';
import 'package:argon_scanner/core/qr/qr_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _encodePng(img.Image image) => Uint8List.fromList(img.encodePng(image));

void main() {
  test('splitBookSpread honors LTR and RTL reading order', () async {
    final spread = img.Image(width: 400, height: 200, numChannels: 3);
    img.fillRect(spread, x1: 0, y1: 0, x2: 199, y2: 199, color: img.ColorRgb8(255, 0, 0));
    img.fillRect(spread, x1: 200, y1: 0, x2: 399, y2: 199, color: img.ColorRgb8(0, 0, 255));
    final bytes = _encodePng(spread);

    final ltr = await AdvancedTools.splitBookSpread(rawBytes: bytes, splitRatio: 0.5, rtlOrder: false);
    final rtl = await AdvancedTools.splitBookSpread(rawBytes: bytes, splitRatio: 0.5, rtlOrder: true);
    expect(img.decodeImage(ltr[0])!.getPixel(50, 50).r, greaterThan(200));
    expect(img.decodeImage(ltr[1])!.getPixel(50, 50).b, greaterThan(200));
    expect(img.decodeImage(rtl[0])!.getPixel(50, 50).b, greaterThan(200));
    expect(img.decodeImage(rtl[1])!.getPixel(50, 50).r, greaterThan(200));
  });

  test('bakeTimestamp and bakeCustomStamp modify image cleanly', () async {
    final base = img.Image(width: 600, height: 400, numChannels: 3);
    img.fill(base, color: img.ColorRgb8(245, 245, 245));
    final bytes = _encodePng(base);

    final stamped = await AdvancedTools.bakeTimestamp(
      rawBytes: bytes,
      text: '2026-12-22 02:05',
      corner: TimestampCorner.bottomRight,
    );
    final stampImg = img.decodeImage(stamped)!;
    expect(stampImg.width, equals(600));
    int darkPillPixels = 0;
    for (int y = 340; y < 395; y++) {
      for (int x = 180; x < 595; x++) {
        if (stampImg.getPixel(x, y).r < 180) darkPillPixels++;
      }
    }
    expect(darkPillPixels, greaterThan(500));

    // Kurdish Sorani RTL timestamp also renders cleanly without crashing.
    final rtlStamped = await AdvancedTools.bakeTimestamp(
      rawBytes: bytes,
      text: '2026-12-25 | سەرچاوە',
      corner: TimestampCorner.bottomLeft,
    );
    final rtlImg = img.decodeImage(rtlStamped)!;
    expect(rtlImg.width, equals(600));
    int rtlPillPixels = 0;
    for (int y = 340; y < 395; y++) {
      for (int x = 5; x < 420; x++) {
        if (rtlImg.getPixel(x, y).r < 180) rtlPillPixels++;
      }
    }
    expect(rtlPillPixels, greaterThan(500));

    final wm = await AdvancedTools.bakeCustomStamp(
      rawBytes: bytes,
      text: 'DRAFT',
      tiled: false,
      opacity: 0.5,
      angleDeg: 0,
    );
    expect(img.decodeImage(wm)!.width, equals(600));

    final rtlWm = await AdvancedTools.bakeCustomStamp(
      rawBytes: bytes,
      text: 'کۆپی',
      tiled: false,
      opacity: 0.5,
      angleDeg: -20,
    );
    expect(img.decodeImage(rtlWm)!.width, equals(600));
  });

  test('applySmartErase and autoEraseMarks remove strokes and yellow highlights', () async {
    final doc = img.Image(width: 300, height: 300, numChannels: 3);
    img.fill(doc, color: img.ColorRgb8(255, 255, 255));
    // Yellow highlighter band
    img.fillRect(doc, x1: 60, y1: 120, x2: 240, y2: 155, color: img.ColorRgb8(255, 248, 80));
    // Dark printed text block
    img.fillRect(doc, x1: 90, y1: 130, x2: 130, y2: 145, color: img.ColorRgb8(20, 20, 20));
    final bytes = _encodePng(doc);

    final cleaned = await AdvancedTools.autoEraseMarks(rawBytes: bytes);
    final cleanedImg = img.decodeImage(cleaned)!;
    // Highlight should become nearly white while dark text remains dark.
    expect(cleanedImg.getPixel(200, 138).b, greaterThan(220));
    expect(cleanedImg.getPixel(110, 138).r, lessThan(60));

    final erased = await AdvancedTools.applySmartErase(
      rawBytes: bytes,
      strokes: const [
        EraseStrokeInput(
          xs: [0.36, 0.37],
          ys: [0.46, 0.46],
          radiusRatio: 0.08,
          mode: EraseBrushMode.whiteout,
        ),
      ],
    );
    expect(img.decodeImage(erased)!.getPixel(110, 138).r, greaterThan(230));
  });

  test('restorePhoto stretches contrast and countBlobs counts separated dark discs', () async {
    final hazy = img.Image(width: 240, height: 240, numChannels: 3);
    img.fill(hazy, color: img.ColorRgb8(165, 165, 165));
    img.fillCircle(hazy, x: 60, y: 80, radius: 14, color: img.ColorRgb8(90, 90, 90));
    img.fillCircle(hazy, x: 140, y: 80, radius: 14, color: img.ColorRgb8(90, 90, 90));
    img.fillCircle(hazy, x: 100, y: 165, radius: 14, color: img.ColorRgb8(90, 90, 90));
    final bytes = _encodePng(hazy);

    final restored = await AdvancedTools.restorePhoto(rawBytes: bytes);
    final restImg = img.decodeImage(restored)!;
    expect(restImg.getPixel(10, 10).r, greaterThan(210));
    expect(restImg.getPixel(60, 80).r, lessThan(40));

    final blobs = await AdvancedTools.countBlobs(
      rawBytes: bytes,
      detectDark: true,
      sensitivity: 0.6,
    );
    expect(blobs.length, equals(3));
  });

  test('makeIdPhoto & printable PDF sheet and QrService roundtrip work offline', () async {
    final portrait = img.Image(width: 400, height: 400, numChannels: 3);
    img.fill(portrait, color: img.ColorRgb8(210, 215, 220));
    img.fillCircle(portrait, x: 200, y: 180, radius: 70, color: img.ColorRgb8(90, 60, 50));
    final photo = await AdvancedTools.makeIdPhoto(
      rawBytes: _encodePng(portrait),
      aspectRatio: 35 / 45,
      backgroundColorValue: 0xFFFFFFFF,
      outputWidth: 350,
    );
    final decodedPhoto = img.decodeImage(photo)!;
    expect(decodedPhoto.width, equals(350));
    expect(decodedPhoto.getPixel(5, 5).r, greaterThan(240));

    final sheetPdf = await AdvancedTools.makeIdPhotoSheetPdf(
      photoBytes: photo,
      photoWidthMm: 35,
      photoHeightMm: 45,
      isA4: true,
    );
    expect(sheetPdf.length, greaterThan(500));

    const payload = 'https://kynstel.pages.dev';
    final qrPng = QrService.generateQrPng(payload);
    final decodedQr = await QrService.decodeFromBytes(qrPng);
    expect(decodedQr, equals(payload));
  });
}
