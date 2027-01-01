import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../../core/convert/office_exporters.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/ocr/ocr_pack_manager.dart';
import '../../core/ocr/ocr_service.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/state/app_controller.dart';
import 'source_picker.dart';

enum ConvertToolKind { toWord, toExcel, toPpt, pdfToImages, pdfToLongImage }

/// Unified on-device conversion screen handling:
/// - **To Word** (`.docx` built from on-device OCR text, RTL-aware)
/// - **To Excel** (`.xlsx` or `.csv` built from on-device OCR rows/columns)
/// - **To PPT** (`.pptx` presentation with one crisp slide per page image)
/// - **PDF to Images** (batch JPG / PNG export)
/// - **PDF to Long Image** (vertical stitched PNG / JPG preview + export)
class ConvertExportScreen extends StatefulWidget {
  final ConvertToolKind kind;
  final ToolSource source;

  const ConvertExportScreen({
    super.key,
    required this.kind,
    required this.source,
  });

  @override
  State<ConvertExportScreen> createState() => _ConvertExportScreenState();
}

class _ConvertExportScreenState extends State<ConvertExportScreen> {
  String _ocrLang = 'eng';
  bool _didInitLang = false;
  bool _exportPng = false;
  bool _exportCsvInstead = false;
  bool _working = false;
  String? _status;
  Uint8List? _resultBytes;
  String? _resultExt;
  String? _resultMime;
  List<String>? _ocrTexts;
  int _savedImageCount = 0;
  List<OcrLanguagePack> _missingPacks = [];

  static const List<(String code, String label)> _ocrLanguages = [
    ('eng', 'EN'),
    ('ara', 'AR'),
    ('ckb', 'CKB'),
    ('eng+ara', 'EN+AR'),
    ('eng+ckb', 'EN+CKB'),
  ];

  bool get _needsOcr =>
      widget.kind == ConvertToolKind.toWord ||
      widget.kind == ConvertToolKind.toExcel;

  String _titleFor(AppLocalizations l10n) => switch (widget.kind) {
        ConvertToolKind.toWord => l10n.toWord,
        ConvertToolKind.toExcel => l10n.toExcel,
        ConvertToolKind.toPpt => l10n.toPpt,
        ConvertToolKind.pdfToImages => l10n.pdfToImages,
        ConvertToolKind.pdfToLongImage => l10n.pdfToLongImage,
      };

  @override
  void initState() {
    super.initState();
    // Auto-run non-OCR conversions immediately for a fast 1-tap UX.
    if (!_needsOcr && widget.kind != ConvertToolKind.pdfToImages) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _run());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_didInitLang && _needsOcr) {
      _didInitLang = true;
      final code = AppLocalizations.of(context).locale.languageCode;
      _ocrLang = switch (code) {
        'ckb' => 'ckb',
        'ar' => 'ara',
        _ => 'eng',
      };
      _checkMissingPacks();
    }
  }

  Future<void> _checkMissingPacks() async {
    final tessDir = context.read<AppController>().paths.tessdataDir;
    final hasTess = await OcrService.hasTesseractEngine();
    if (!Platform.isAndroid && !hasTess) {
      if (mounted) setState(() => _missingPacks = []);
      return;
    }
    final missing = _ocrLang == 'eng'
        ? const <OcrLanguagePack>[]
        : await OcrPackManager.missingPacks(tessDir, _ocrLang);
    if (mounted) setState(() => _missingPacks = missing);
  }

  Future<void> _downloadMissingAndRun() async {
    final l10n = AppLocalizations.of(context);
    final tessDir = context.read<AppController>().paths.tessdataDir;
    final packs = List<OcrLanguagePack>.from(_missingPacks);
    if (packs.isEmpty) {
      await _run();
      return;
    }
    setState(() {
      _working = true;
      _status = l10n.downloading;
    });
    try {
      for (final pack in packs) {
        await OcrPackManager.downloadPack(
          tessdataDir: tessDir,
          pack: pack,
          onProgress: (rec, tot) {
            if (!mounted) return;
            setState(() {
              _status =
                  '${l10n.downloading} ${PdfGenerator.formatBytes(rec)} / ${PdfGenerator.formatBytes(tot)}';
            });
          },
        );
      }
      await _checkMissingPacks();
      if (mounted) await _run();
    } on OcrNetworkException {
      if (!mounted) return;
      setState(() {
        _working = false;
        _status = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.ocrDownloadNetworkError)),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _status = null;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Download failed: $e')),
      );
    }
  }

  Future<List<String>> _extractAllOcr(AppController ctrl) async {
    final texts = <String>[];
    final tmpDir = ctrl.paths.exportsDir;
    await tmpDir.create(recursive: true);

    final libDoc = widget.source.libraryDoc;
    for (int i = 0; i < widget.source.pageImages.length; i++) {
      if (mounted) {
        setState(() => _status =
            'OCR ${i + 1} / ${widget.source.pageImages.length}…');
      }
      // Reuse saved OCR text from library if present and non-empty.
      if (libDoc != null &&
          i < libDoc.pages.length &&
          libDoc.pages[i].ocrText.trim().isNotEmpty) {
        texts.add(libDoc.pages[i].ocrText);
        continue;
      }

      final tempFile = File(p.join(tmpDir.path, 'ocr_tmp_$i.jpg'));
      await tempFile.writeAsBytes(widget.source.pageImages[i], flush: true);
      try {
        final t = await OcrService.recognizeFile(
          tempFile.path,
          languageHint: _ocrLang,
          tessdataRootPath: ctrl.paths.root.path,
        );
        texts.add(t);
      } finally {
        if (await tempFile.exists()) await tempFile.delete();
      }
    }
    return texts;
  }

  Future<void> _run() async {
    final ctrl = context.read<AppController>();
    final l10n = AppLocalizations.of(context);
    setState(() {
      _working = true;
      _status = 'Preparing…';
      _resultBytes = null;
      _savedImageCount = 0;
    });

    try {
      switch (widget.kind) {
        case ConvertToolKind.toWord:
          final texts = _ocrTexts ?? await _extractAllOcr(ctrl);
          _ocrTexts = texts;
          final bytes = await OfficeExporters.buildDocx(
            pageTexts: texts,
            title: widget.source.title,
            forceRtl: OcrService.isRtlLanguageHint(_ocrLang),
          );
          _resultBytes = bytes;
          _resultExt = 'docx';
          _resultMime =
              'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
          break;

        case ConvertToolKind.toExcel:
          final texts = _ocrTexts ?? await _extractAllOcr(ctrl);
          _ocrTexts = texts;
          if (_exportCsvInstead) {
            _resultBytes = OfficeExporters.buildCsv(texts);
            _resultExt = 'csv';
            _resultMime = 'text/csv';
          } else {
            _resultBytes = await OfficeExporters.buildXlsx(
              pageTexts: texts,
              sheetName: widget.source.title,
              forceRtl: OcrService.isRtlLanguageHint(_ocrLang),
            );
            _resultExt = 'xlsx';
            _resultMime =
                'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
          }
          break;

        case ConvertToolKind.toPpt:
          setState(() => _status = 'Building slides…');
          _resultBytes = await OfficeExporters.buildPptx(
            pageImages: widget.source.pageImages,
            title: widget.source.title,
          );
          _resultExt = 'pptx';
          _resultMime =
              'application/vnd.openxmlformats-officedocument.presentationml.presentation';
          break;

        case ConvertToolKind.pdfToLongImage:
          setState(() => _status = 'Stitching ${widget.source.pageImages.length} pages…');
          _resultBytes = await OfficeExporters.stitchVerticalLongImage(
            pageImages: widget.source.pageImages,
            asPng: _exportPng,
          );
          _resultExt = _exportPng ? 'png' : 'jpg';
          _resultMime = _exportPng ? 'image/png' : 'image/jpeg';
          break;

        case ConvertToolKind.pdfToImages:
          final ext = _exportPng ? 'png' : 'jpg';
          final batch = <({String name, Uint8List bytes})>[];
          final safeBase = ToolSourcePicker.sanitizeFileName(widget.source.title);
          int totalBytes = 0;
          for (int i = 0; i < widget.source.pageImages.length; i++) {
            setState(() => _status = l10n.pageOf(i + 1, widget.source.pageImages.length));
            final encoded = await ImagePipeline.encodeForExport(
              sourceBytes: widget.source.pageImages[i],
              maxLongEdge: 0,
              jpegQuality: 92,
              asPng: _exportPng,
            );
            totalBytes += encoded.length;
            batch.add((
              name: '${safeBase}_page_${(i + 1).toString().padLeft(2, '0')}.$ext',
              bytes: encoded,
            ));
          }
          if (!mounted) return;
          final count = await ToolSourcePicker.saveOrShareMultipleFiles(
            context: context,
            files: batch,
            share: Platform.isAndroid || Platform.isIOS,
            shareText: widget.source.title,
          );
          _savedImageCount = count;
          if (mounted && count > 0 && !(Platform.isAndroid || Platform.isIOS)) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(
                content: Text(
                  l10n.exportedImages(
                    count,
                    ext.toUpperCase(),
                    PdfGenerator.formatBytes(totalBytes),
                  ),
                ),
              ),
            );
          }
          break;
      }
    } on OcrPackMissingException catch (e) {
      if (!mounted) return;
      setState(() => _missingPacks = e.missingPacks);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n.ocrPackMissingHint),
          action: SnackBarAction(
            label: l10n.downloadPack,
            onPressed: _downloadMissingAndRun,
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Conversion failed: $e')),
      );
    } finally {
      if (mounted) {
        setState(() {
          _working = false;
          _status = null;
        });
      }
    }
  }

  Future<void> _saveOrShare({required bool share}) async {
    final bytes = _resultBytes;
    final ext = _resultExt;
    final mime = _resultMime;
    if (bytes == null || ext == null || mime == null) return;
    final ok = await ToolSourcePicker.saveOrShareBytes(
      context: context,
      bytes: bytes,
      fileName: widget.source.title,
      ext: ext,
      mimeType: mime,
      share: share,
      shareText: widget.source.title,
    );
    if (ok && !share && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Saved .${ext.toUpperCase()} (${PdfGenerator.formatBytes(bytes.length)})',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final missingTotalBytes =
        _missingPacks.fold<int>(0, (s, pk) => s + pk.approxBytes);
    final missingSizeStr = missingTotalBytes > 0
        ? '~${(missingTotalBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '~9.3 MB';

    return Scaffold(
      appBar: AppBar(title: Text(_titleFor(l10n))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.source.title,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${widget.source.pageImages.length} ${l10n.pages}',
                    style: TextStyle(
                      fontSize: 13,
                      color: cs.onSurface.withAlpha(160),
                    ),
                  ),
                  if (_needsOcr) ...[
                    const SizedBox(height: 12),
                    Text(
                      l10n.ocrAndroidNote,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurface.withAlpha(170),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _ocrLanguages.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final (code, label) = _ocrLanguages[idx];
                          return ChoiceChip(
                            label: Text(label),
                            selected: _ocrLang == code,
                            showCheckmark: false,
                            onSelected: _working
                                ? null
                                : (_) {
                                    setState(() {
                                      _ocrLang = code;
                                      _ocrTexts = null;
                                    });
                                    _checkMissingPacks();
                                  },
                          );
                        },
                      ),
                    ),
                    if (_missingPacks.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Text(
                        l10n.ocrPackMissingHint,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withAlpha(185),
                        ),
                      ),
                    ],
                  ],
                  if (widget.kind == ConvertToolKind.toExcel) ...[
                    const SizedBox(height: 12),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('XLSX')),
                        ButtonSegment(value: true, label: Text('CSV')),
                      ],
                      selected: {_exportCsvInstead},
                      showSelectedIcon: false,
                      onSelectionChanged: (s) =>
                          setState(() => _exportCsvInstead = s.first),
                    ),
                  ],
                  if (widget.kind == ConvertToolKind.pdfToImages ||
                      widget.kind == ConvertToolKind.pdfToLongImage) ...[
                    const SizedBox(height: 12),
                    SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(value: false, label: Text('JPG')),
                        ButtonSegment(value: true, label: Text('PNG')),
                      ],
                      selected: {_exportPng},
                      showSelectedIcon: false,
                      onSelectionChanged: (s) =>
                          setState(() => _exportPng = s.first),
                    ),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          if (_working)
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Row(
                  children: [
                    const CircularProgressIndicator(),
                    const SizedBox(width: 16),
                    Expanded(child: Text(_status ?? 'Processing…')),
                  ],
                ),
              ),
            )
          else ...[
            FilledButton.icon(
              onPressed:
                  (_needsOcr && _missingPacks.isNotEmpty)
                      ? _downloadMissingAndRun
                      : _run,
              icon: Icon(
                (_needsOcr && _missingPacks.isNotEmpty)
                    ? Icons.download_rounded
                    : Icons.auto_fix_high_outlined,
                size: 19,
              ),
              label: Text(
                (_needsOcr && _missingPacks.isNotEmpty)
                    ? l10n.downloadOcrPackBtn(missingSizeStr)
                    : (_resultBytes == null ? _titleFor(l10n) : l10n.apply),
              ),
            ),
          ],
          if (_resultBytes != null) ...[
            const SizedBox(height: 16),
            Card(
              margin: EdgeInsets.zero,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.check_circle_outline,
                          color: cs.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '.${_resultExt!.toUpperCase()}  ·  ${PdfGenerator.formatBytes(_resultBytes!.length)}',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    if (widget.kind == ConvertToolKind.pdfToLongImage) ...[
                      const SizedBox(height: 12),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 340),
                        child: SingleChildScrollView(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.memory(_resultBytes!, fit: BoxFit.fitWidth),
                          ),
                        ),
                      ),
                    ],
                    if (_ocrTexts != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        constraints: const BoxConstraints(maxHeight: 200),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: Theme.of(context).scaffoldBackgroundColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: cs.outline),
                        ),
                        child: SingleChildScrollView(
                          child: SelectableText(
                            _ocrTexts!.join('\n\n---\n\n').trim().isEmpty
                                ? l10n.noOcrText
                                : _ocrTexts!.join('\n\n---\n\n'),
                            style: const TextStyle(fontSize: 12.5, height: 1.4),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () => _saveOrShare(share: false),
                            icon: const Icon(Icons.save_alt_outlined, size: 18),
                            label: Text(l10n.save),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () => _saveOrShare(share: true),
                            icon: const Icon(Icons.ios_share_outlined, size: 18),
                            label: Text(l10n.share),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ] else if (_savedImageCount > 0) ...[
            const SizedBox(height: 16),
            Text(
              '$_savedImageCount images exported.',
              textAlign: TextAlign.center,
              style: TextStyle(color: cs.onSurface.withAlpha(180)),
            ),
          ],
        ],
      ),
    );
  }
}
