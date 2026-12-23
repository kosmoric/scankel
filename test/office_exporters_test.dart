import 'dart:convert';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:argon_scanner/core/convert/office_exporters.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

Uint8List _makeSolidJpeg(int w, int h, int r, int g, int b) {
  final image = img.Image(width: w, height: h, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(r, g, b));
  return Uint8List.fromList(img.encodeJpg(image, quality: 85));
}

void main() {
  test('buildDocx emits valid OOXML zip with RTL bidi for Arabic/Kurdish', () async {
    final docxBytes = await OfficeExporters.buildDocx(
      pageTexts: ['Hello & <World>', 'سڵاو بەڵگەنامە'],
      title: 'Test Doc',
    );
    final archive = ZipDecoder().decodeBytes(docxBytes);
    final names = archive.files.map((f) => f.name).toSet();
    expect(names, contains('[Content_Types].xml'));
    expect(names, contains('_rels/.rels'));
    expect(names, contains('word/document.xml'));
    expect(names, contains('word/styles.xml'));

    final xml = utf8.decode(
      archive.findFile('word/document.xml')!.content as List<int>,
    );
    expect(xml, contains('Hello &amp; &lt;World&gt;'));
    expect(xml, contains('w:bidi'));
    expect(xml, contains('w:br w:type="page"'));
  });

  test('buildXlsx and buildCsv split tab/pipe/multi-space table rows cleanly', () async {
    final xlsxBytes = await OfficeExporters.buildXlsx(
      pageTexts: ['Item\tQty\tPrice\nPen   10   2.50\nBook | 3 | 12'],
      sheetName: 'Invoice:2026',
    );
    final archive = ZipDecoder().decodeBytes(xlsxBytes);
    final names = archive.files.map((f) => f.name).toSet();
    expect(names, contains('xl/workbook.xml'));
    expect(names, contains('xl/worksheets/sheet1.xml'));
    final sheetXml = utf8.decode(
      archive.findFile('xl/worksheets/sheet1.xml')!.content as List<int>,
    );
    expect(sheetXml, contains('Item'));
    expect(sheetXml, contains('<v>10</v>'));
    expect(sheetXml, contains('<v>2.50</v>'));
    expect(sheetXml, contains('Book'));

    final csv = utf8.decode(
      OfficeExporters.buildCsv(['Name, Co | Amount\nAlice | 42']),
    );
    expect(csv, contains('"Name, Co",Amount'));
    expect(csv, contains('Alice,42'));
  });

  test('buildPptx emits valid OOXML presentation with slide media', () async {
    final p1 = _makeSolidJpeg(400, 300, 200, 210, 230);
    final p2 = _makeSolidJpeg(300, 420, 240, 220, 210);
    final pptxBytes = await OfficeExporters.buildPptx(
      pageImages: [p1, p2],
      title: 'Slides',
    );
    final archive = ZipDecoder().decodeBytes(pptxBytes);
    final names = archive.files.map((f) => f.name).toSet();
    expect(names, contains('ppt/presentation.xml'));
    expect(names, contains('ppt/slides/slide1.xml'));
    expect(names, contains('ppt/slides/slide2.xml'));
    expect(names, contains('ppt/media/image1.jpg'));
    expect(names, contains('ppt/media/image2.jpg'));
  });

  test('stitchVerticalLongImage stacks pages with divider gap', () async {
    final p1 = _makeSolidJpeg(500, 300, 255, 255, 255);
    final p2 = _makeSolidJpeg(500, 400, 240, 240, 240);
    final stitched = await OfficeExporters.stitchVerticalLongImage(
      pageImages: [p1, p2],
      maxWidth: 500,
      gapPx: 10,
      asPng: true,
    );
    final decoded = img.decodeImage(stitched)!;
    expect(decoded.width, equals(500));
    expect(decoded.height, equals(710));
  });
}
