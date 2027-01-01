import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:image/image.dart' as img;

/// Pure-Dart on-device converters generating valid OOXML Office files
/// (`.docx`, `.xlsx`, `.pptx`), `.csv`, and stitched vertical long images.
/// Zero cloud calls, zero watermarks, zero native dependencies.
class OfficeExporters {
  OfficeExporters._();

  static final RegExp _rtlCharRe = RegExp(r'[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF]');

  static bool _hasRtl(String s) => _rtlCharRe.hasMatch(s);

  static String _xmlEscape(String s) {
    final buf = StringBuffer();
    for (final rune in s.runes) {
      // Strip illegal XML 1.0 control characters.
      if (rune == 0x09 ||
          rune == 0x0A ||
          rune == 0x0D ||
          (rune >= 0x20 && rune <= 0xD7FF) ||
          (rune >= 0xE000 && rune <= 0xFFFD)) {
        switch (rune) {
          case 0x26:
            buf.write('&amp;');
            break;
          case 0x3C:
            buf.write('&lt;');
            break;
          case 0x3E:
            buf.write('&gt;');
            break;
          case 0x22:
            buf.write('&quot;');
            break;
          case 0x27:
            buf.write('&apos;');
            break;
          default:
            buf.writeCharCode(rune);
        }
      }
    }
    return buf.toString();
  }

  static void _addUtf8File(Archive archive, String path, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(path, bytes.length, bytes));
  }

  static Uint8List _encodeZip(Archive archive) {
    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  /// Generates a valid OOXML `.docx` Word document from extracted OCR text pages.
  /// Automatically marks paragraphs containing Arabic/Kurdish characters as RTL.
  static Future<Uint8List> buildDocx({
    required List<String> pageTexts,
    required String title,
    bool forceRtl = false,
  }) {
    return Isolate.run(() => _buildDocxSync(pageTexts, title, forceRtl));
  }

  static Uint8List _buildDocxSync(
    List<String> pageTexts,
    String title,
    bool forceRtl,
  ) {
    final archive = Archive();

    _addUtf8File(
      archive,
      '[Content_Types].xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>
  <Override PartName="/word/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.styles+xml"/>
</Types>''',
    );

    _addUtf8File(
      archive,
      '_rels/.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>
</Relationships>''',
    );

    _addUtf8File(
      archive,
      'word/_rels/document.xml.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>''',
    );

    _addUtf8File(
      archive,
      'word/styles.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:docDefaults>
    <w:rPrDefault>
      <w:rPr>
        <w:rFonts w:ascii="Calibri" w:hAnsi="Calibri" w:cs="Arial"/>
        <w:sz w:val="22"/>
        <w:szCs w:val="22"/>
      </w:rPr>
    </w:rPrDefault>
  </w:docDefaults>
  <w:style w:type="paragraph" w:default="1" w:styleId="Normal">
    <w:name w:val="Normal"/>
    <w:pPr><w:spacing w:after="120" w:line="276" w:lineRule="auto"/></w:pPr>
  </w:style>
</w:styles>''',
    );

    final body = StringBuffer();
    for (int pIdx = 0; pIdx < pageTexts.length; pIdx++) {
      final rawPage = pageTexts[pIdx].replaceAll('\r\n', '\n').replaceAll('\r', '\n');
      final lines = rawPage.split('\n');
      if (lines.isEmpty || (lines.length == 1 && lines.first.trim().isEmpty)) {
        body.write('<w:p><w:r><w:t></w:t></w:r></w:p>');
      } else {
        for (final line in lines) {
          final isRtl = forceRtl || _hasRtl(line);
          final escaped = _xmlEscape(line);
          body.write('<w:p>');
          if (isRtl) {
            body.write('<w:pPr><w:bidi/></w:pPr>');
          }
          body.write('<w:r>');
          if (isRtl) {
            body.write('<w:rPr><w:rtl/></w:rPr>');
          }
          body.write('<w:t xml:space="preserve">$escaped</w:t>');
          body.write('</w:r></w:p>');
        }
      }
      if (pIdx < pageTexts.length - 1) {
        body.write('<w:p><w:r><w:br w:type="page"/></w:r></w:p>');
      }
    }

    _addUtf8File(
      archive,
      'word/document.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
  <w:body>
    $body
    <w:sectPr>
      <w:pgSz w:w="11906" w:h="16838"/>
      <w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134"/>
    </w:sectPr>
  </w:body>
</w:document>''',
    );

    return _encodeZip(archive);
  }

  /// Splits OCR page texts into spreadsheet rows & columns heuristically.
  static List<List<String>> parseTableRows(List<String> pageTexts) {
    final rows = <List<String>>[];
    final multiSpace = RegExp(r'\s{2,}');
    for (int i = 0; i < pageTexts.length; i++) {
      final lines = pageTexts[i]
          .replaceAll('\r\n', '\n')
          .replaceAll('\r', '\n')
          .split('\n');
      for (final raw in lines) {
        final line = raw.trim();
        if (line.isEmpty) continue;
        List<String> cells;
        if (line.contains('\t')) {
          cells = line.split('\t').map((c) => c.trim()).toList();
        } else if (line.contains('|')) {
          cells = line
              .split('|')
              .map((c) => c.trim())
              .where((c) => c.isNotEmpty)
              .toList();
        } else if (multiSpace.hasMatch(line)) {
          cells = line.split(multiSpace).map((c) => c.trim()).toList();
        } else {
          cells = [line];
        }
        if (cells.isNotEmpty) rows.add(cells);
      }
      if (i < pageTexts.length - 1 && rows.isNotEmpty) {
        rows.add(['']);
      }
    }
    return rows;
  }

  static String _excelColumnName(int zeroBasedIndex) {
    var n = zeroBasedIndex;
    var name = '';
    while (n >= 0) {
      name = String.fromCharCode(65 + (n % 26)) + name;
      n = (n ~/ 26) - 1;
    }
    return name;
  }

  /// Generates a valid OOXML `.xlsx` Excel workbook using inline strings,
  /// setting `rightToLeft="1"` on the worksheet view whenever Arabic/Kurdish
  /// RTL text is detected or [forceRtl] is requested.
  static Future<Uint8List> buildXlsx({
    required List<String> pageTexts,
    String sheetName = 'Scanned Data',
    bool forceRtl = false,
  }) {
    return Isolate.run(() => _buildXlsxSync(pageTexts, sheetName, forceRtl));
  }

  static Uint8List _buildXlsxSync(
    List<String> pageTexts,
    String sheetName,
    bool forceRtl,
  ) {
    final cleaned = sheetName
        .replaceAll(RegExp(r'[:\\/?*\[\]]+'), ' ')
        .trim();
    final bounded = cleaned.isEmpty
        ? 'Sheet1'
        : cleaned.substring(0, math.min(31, cleaned.length));
    final safeSheet = _xmlEscape(bounded);
    final rows = parseTableRows(pageTexts);
    final isRtlSheet = forceRtl || pageTexts.any(_hasRtl);

    final archive = Archive();
    _addUtf8File(
      archive,
      '[Content_Types].xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>
  <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>
  <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>
</Types>''',
    );

    _addUtf8File(
      archive,
      '_rels/.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>
</Relationships>''',
    );

    _addUtf8File(
      archive,
      'xl/workbook.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">
  <sheets>
    <sheet name="${safeSheet.isEmpty ? 'Sheet1' : safeSheet}" sheetId="1" r:id="rId1"/>
  </sheets>
</workbook>''',
    );

    _addUtf8File(
      archive,
      'xl/_rels/workbook.xml.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>
</Relationships>''',
    );

    _addUtf8File(
      archive,
      'xl/styles.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
  <fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts>
  <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>
  <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
  <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
  <cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>
</styleSheet>''',
    );

    final sheetData = StringBuffer();
    for (int r = 0; r < rows.length; r++) {
      final rowNum = r + 1;
      sheetData.write('<row r="$rowNum">');
      final cells = rows[r];
      for (int c = 0; c < cells.length; c++) {
        final col = _excelColumnName(c);
        final val = cells[c];
        final numVal = num.tryParse(val.replaceAll(',', ''));
        if (val.isEmpty) continue;
        if (numVal != null &&
            !val.startsWith('0') &&
            !val.contains(RegExp(r'[a-zA-Z]'))) {
          sheetData.write('<c r="$col$rowNum"><v>${val.replaceAll(',', '')}</v></c>');
        } else {
          sheetData.write(
            '<c r="$col$rowNum" t="inlineStr"><is><t xml:space="preserve">${_xmlEscape(val)}</t></is></c>',
          );
        }
      }
      sheetData.write('</row>');
    }

    final sheetViewsXml = isRtlSheet
        ? '  <sheetViews><sheetView tabSelected="1" rightToLeft="1" workbookViewId="0"/></sheetViews>\n'
        : '';

    _addUtf8File(
      archive,
      'xl/worksheets/sheet1.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">
$sheetViewsXml  <sheetData>$sheetData</sheetData>
</worksheet>''',
    );

    return _encodeZip(archive);
  }

  /// Exports parsed OCR rows as UTF-8 BOM CSV (cleanly opens accented/RTL text in Excel).
  static Uint8List buildCsv(List<String> pageTexts) {
    final rows = parseTableRows(pageTexts);
    final buf = StringBuffer('\uFEFF');
    for (final row in rows) {
      buf.writeln(row.map((cell) {
        final escaped = cell.replaceAll('"', '""');
        if (escaped.contains(',') ||
            escaped.contains('"') ||
            escaped.contains('\n')) {
          return '"$escaped"';
        }
        return escaped;
      }).join(','));
    }
    return Uint8List.fromList(utf8.encode(buf.toString()));
  }

  /// Generates a valid OOXML `.pptx` PowerPoint presentation with one clean
  /// aspect-preserving slide per scanned page image.
  static Future<Uint8List> buildPptx({
    required List<Uint8List> pageImages,
    required String title,
    int maxImageDim = 2000,
    int jpegQuality = 86,
  }) {
    return Isolate.run(
      () => _buildPptxSync(pageImages, title, maxImageDim, jpegQuality),
    );
  }

  static Uint8List _buildPptxSync(
    List<Uint8List> pageImages,
    String title,
    int maxImageDim,
    int jpegQuality,
  ) {
    if (pageImages.isEmpty) {
      throw ArgumentError('Cannot build a PPTX with zero pages.');
    }

    // 16:9 widescreen slide in EMU (10" x 5.625"? Standard OOXML 13.333" x 7.5" = 12192000 x 6858000).
    const slideW = 12192000;
    const slideH = 6858000;
    const margin = 180000;

    final archive = Archive();
    final contentOverrides = StringBuffer();
    final presRels = StringBuffer();
    final sldIdLst = StringBuffer();

    for (int i = 0; i < pageImages.length; i++) {
      final n = i + 1;
      final decoded = img.decodeImage(pageImages[i]);
      if (decoded == null) {
        throw const FormatException('Could not decode slide image.');
      }
      var prepared = img.bakeOrientation(decoded);
      final maxSide = math.max(prepared.width, prepared.height);
      if (maxSide > maxImageDim) {
        prepared = prepared.width >= prepared.height
            ? img.copyResize(prepared,
                width: maxImageDim, interpolation: img.Interpolation.linear)
            : img.copyResize(prepared,
                height: maxImageDim, interpolation: img.Interpolation.linear);
      }
      final jpgBytes = Uint8List.fromList(img.encodeJpg(prepared, quality: jpegQuality));
      archive.addFile(ArchiveFile('ppt/media/image$n.jpg', jpgBytes.length, jpgBytes));

      // Compute aspect-fit box centered inside slide.
      final maxW = slideW - margin * 2;
      final maxH = slideH - margin * 2;
      final imgRatio = prepared.width / math.max(1, prepared.height);
      final slideRatio = maxW / maxH;
      int boxW, boxH;
      if (imgRatio > slideRatio) {
        boxW = maxW;
        boxH = (maxW / imgRatio).round();
      } else {
        boxH = maxH;
        boxW = (maxH * imgRatio).round();
      }
      final offX = ((slideW - boxW) / 2).round();
      final offY = ((slideH - boxH) / 2).round();

      _addUtf8File(
        archive,
        'ppt/slides/slide$n.xml',
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sld xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
  <p:cSld>
    <p:spTree>
      <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
      <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
      <p:pic>
        <p:nvPicPr>
          <p:cNvPr id="${n + 1}" name="Page $n"/>
          <p:cNvPicPr><a:picLocks noChangeAspect="1"/></p:cNvPicPr>
          <p:nvPr/>
        </p:nvPicPr>
        <p:blipFill>
          <a:blip r:embed="rId2"/>
          <a:stretch><a:fillRect/></a:stretch>
        </p:blipFill>
        <p:spPr>
          <a:xfrm><a:off x="$offX" y="$offY"/><a:ext cx="$boxW" cy="$boxH"/></a:xfrm>
          <a:prstGeom prst="rect"><a:avLst/></a:prstGeom>
        </p:spPr>
      </p:pic>
    </p:spTree>
  </p:cSld>
  <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>
</p:sld>''',
      );

      _addUtf8File(
        archive,
        'ppt/slides/_rels/slide$n.xml.rels',
        '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/image" Target="../media/image$n.jpg"/>
</Relationships>''',
      );

      contentOverrides.write(
        '  <Override PartName="/ppt/slides/slide$n.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slide+xml"/>\n',
      );
      presRels.write(
        '  <Relationship Id="rIdSlide$n" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slide" Target="slides/slide$n.xml"/>\n',
      );
      sldIdLst.write('    <p:sldId id="${255 + n}" r:id="rIdSlide$n"/>\n');
    }

    _addUtf8File(
      archive,
      '[Content_Types].xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
  <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
  <Default Extension="xml" ContentType="application/xml"/>
  <Default Extension="jpg" ContentType="image/jpeg"/>
  <Override PartName="/ppt/presentation.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.presentation.main+xml"/>
  <Override PartName="/ppt/slideMasters/slideMaster1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideMaster+xml"/>
  <Override PartName="/ppt/slideLayouts/slideLayout1.xml" ContentType="application/vnd.openxmlformats-officedocument.presentationml.slideLayout+xml"/>
  <Override PartName="/ppt/theme/theme1.xml" ContentType="application/vnd.openxmlformats-officedocument.theme+xml"/>
$contentOverrides</Types>''',
    );

    _addUtf8File(
      archive,
      '_rels/.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="ppt/presentation.xml"/>
</Relationships>''',
    );

    _addUtf8File(
      archive,
      'ppt/presentation.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:presentation xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
  <p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rIdMaster1"/></p:sldMasterIdLst>
  <p:sldIdLst>
$sldIdLst  </p:sldIdLst>
  <p:sldSz cx="$slideW" cy="$slideH"/>
  <p:notesSz cx="$slideH" cy="$slideW"/>
</p:presentation>''',
    );

    _addUtf8File(
      archive,
      'ppt/_rels/presentation.xml.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rIdMaster1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="slideMasters/slideMaster1.xml"/>
  <Relationship Id="rIdTheme1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="theme/theme1.xml"/>
$presRels</Relationships>''',
    );

    _addUtf8File(
      archive,
      'ppt/slideMasters/slideMaster1.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sldMaster xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main">
  <p:cSld>
    <p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg>
    <p:spTree>
      <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
      <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
    </p:spTree>
  </p:cSld>
  <p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>
  <p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>
</p:sldMaster>''',
    );

    _addUtf8File(
      archive,
      'ppt/slideMasters/_rels/slideMaster1.xml.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideLayout" Target="../slideLayouts/slideLayout1.xml"/>
  <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/theme" Target="../theme/theme1.xml"/>
</Relationships>''',
    );

    _addUtf8File(
      archive,
      'ppt/slideLayouts/slideLayout1.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<p:sldLayout xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main" type="blank" preserve="1">
  <p:cSld name="Blank">
    <p:spTree>
      <p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>
      <p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm></p:grpSpPr>
    </p:spTree>
  </p:cSld>
  <p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr>
</p:sldLayout>''',
    );

    _addUtf8File(
      archive,
      'ppt/slideLayouts/_rels/slideLayout1.xml.rels',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">
  <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/slideMaster" Target="../slideMasters/slideMaster1.xml"/>
</Relationships>''',
    );

    _addUtf8File(
      archive,
      'ppt/theme/theme1.xml',
      '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="ScankelClean">
  <a:themeElements>
    <a:clrScheme name="ScankelClean">
      <a:dk1><a:srgbClr val="111113"/></a:dk1>
      <a:lt1><a:srgbClr val="FFFFFF"/></a:lt1>
      <a:dk2><a:srgbClr val="2A2A2D"/></a:dk2>
      <a:lt2><a:srgbClr val="F4F4F6"/></a:lt2>
      <a:accent1><a:srgbClr val="18181B"/></a:accent1>
      <a:accent2><a:srgbClr val="3F3F46"/></a:accent2>
      <a:accent3><a:srgbClr val="71717A"/></a:accent3>
      <a:accent4><a:srgbClr val="A1A1AA"/></a:accent4>
      <a:accent5><a:srgbClr val="52525B"/></a:accent5>
      <a:accent6><a:srgbClr val="27272A"/></a:accent6>
      <a:hlink><a:srgbClr val="09090B"/></a:hlink>
      <a:folHlink><a:srgbClr val="52525B"/></a:folHlink>
    </a:clrScheme>
    <a:fontScheme name="ScankelClean">
      <a:majorFont><a:latin typeface="Calibri"/></a:majorFont>
      <a:minorFont><a:latin typeface="Calibri"/></a:minorFont>
    </a:fontScheme>
    <a:fmtScheme name="ScankelClean">
      <a:fillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:fillStyleLst>
      <a:lnStyleLst><a:ln w="9525"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="25400"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln><a:ln w="38100"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln></a:lnStyleLst>
      <a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>
      <a:bgFillStyleLst><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:bgFillStyleLst>
    </a:fmtScheme>
  </a:themeElements>
</a:theme>''',
    );

    return _encodeZip(archive);
  }

  /// Stitches multiple page images vertically into a single continuous long image.
  /// Automatically caps total height to stay safe for mobile memory/decoders.
  static Future<Uint8List> stitchVerticalLongImage({
    required List<Uint8List> pageImages,
    int maxWidth = 1400,
    int gapPx = 12,
    bool asPng = false,
    int jpegQuality = 88,
  }) {
    return Isolate.run(() {
      if (pageImages.isEmpty) {
        throw ArgumentError('Cannot stitch zero pages.');
      }

      final decoded = <img.Image>[];
      int targetW = maxWidth;
      for (final bytes in pageImages) {
        final d = img.decodeImage(bytes);
        if (d == null) continue;
        decoded.add(img.bakeOrientation(d));
      }
      if (decoded.isEmpty) {
        throw const FormatException('No readable page images found.');
      }
      targetW = math.min(maxWidth, decoded.first.width.clamp(400, maxWidth));

      // Compute scaled heights; shrink width proportionally if total height > 24000 px.
      var scaleW = targetW;
      int totalH = 0;
      for (final p in decoded) {
        totalH += (p.height * (scaleW / math.max(1, p.width))).round();
      }
      totalH += gapPx * (decoded.length - 1);
      if (totalH > 24000) {
        final factor = 24000.0 / totalH;
        scaleW = math.max(360, (scaleW * factor).round());
      }

      final resized = <img.Image>[];
      int finalH = 0;
      for (final p in decoded) {
        final h = math.max(1, (p.height * (scaleW / math.max(1, p.width))).round());
        resized.add(
          img.copyResize(
            p,
            width: scaleW,
            height: h,
            interpolation: img.Interpolation.linear,
          ),
        );
        finalH += h;
      }
      finalH += gapPx * (resized.length - 1);

      final canvas = img.Image(width: scaleW, height: finalH, numChannels: 3);
      img.fill(canvas, color: img.ColorRgb8(232, 232, 238));

      int y = 0;
      for (int i = 0; i < resized.length; i++) {
        img.compositeImage(canvas, resized[i], dstX: 0, dstY: y);
        y += resized[i].height + gapPx;
      }

      if (asPng) {
        return Uint8List.fromList(img.encodePng(canvas, level: 6));
      }
      return Uint8List.fromList(img.encodeJpg(canvas, quality: jpegQuality));
    });
  }
}
