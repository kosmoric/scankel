import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/ocr/ocr_pack_manager.dart';
import '../../core/ocr/ocr_service.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/glass_surface.dart';
import '../tools/source_picker.dart';

/// Private on-device OCR text extractor & editor supporting **English (`eng`)**,
/// **Arabic (`ara`)**, and **Kurdish Sorani (`ckb`)** via on-demand persistent
/// `tessdata_fast` packs (outside `cache/`), single-page & all-pages extraction,
/// automatic RTL direction detection, Copy All, Edit, Share, and Export `.txt`.
class OcrViewerScreen extends StatefulWidget {
  final String documentId;
  final String pageId;
  final String initialText;

  const OcrViewerScreen({
    super.key,
    required this.documentId,
    required this.pageId,
    required this.initialText,
  });

  @override
  State<OcrViewerScreen> createState() => _OcrViewerScreenState();
}

class _OcrViewerScreenState extends State<OcrViewerScreen> {
  static const List<(String code, String label)> _languages = [
    ('eng', 'EN'),
    ('ara', 'AR'),
    ('ckb', 'CKB'),
    ('eng+ara', 'EN+AR'),
    ('eng+ckb', 'EN+CKB'),
  ];

  late final TextEditingController _textController;
  final FocusNode _editorFocus = FocusNode();

  String _langHint = 'eng';
  bool _userPickedLang = false;
  bool _didInitialPackCheck = false;
  bool _allPagesMode = false;
  bool _editing = false;
  bool _running = false;
  int _progressCurrent = 0;
  int _progressTotal = 0;
  String? _error;

  Map<String, int> _installedPackSizes = {};
  List<OcrLanguagePack> _missingPacks = [];
  bool _hasTesseractEngine = true;
  String? _downloadingPackId;
  OcrDownloadCancelToken? _downloadCancelToken;
  double _downloadProgress = 0.0;
  int _downloadReceived = 0;
  int _downloadTotal = 0;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialText);
    _textController.addListener(() {
      if (mounted) setState(() {});
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final localeCode = Localizations.maybeLocaleOf(context)?.languageCode ??
        AppLocalizations.of(context).locale.languageCode;
    final defaultHint = switch (localeCode) {
      'ckb' => 'ckb',
      'ar' => 'ara',
      _ => 'eng',
    };
    if (!_userPickedLang && (!_didInitialPackCheck || _langHint != defaultHint)) {
      _langHint = defaultHint;
      final autoRun =
          !_didInitialPackCheck && widget.initialText.trim().isEmpty;
      _didInitialPackCheck = true;
      _refreshPackState(autoRunIfEmpty: autoRun);
    }
  }

  @override
  void dispose() {
    _downloadCancelToken?.cancel();
    _textController.dispose();
    _editorFocus.dispose();
    super.dispose();
  }

  Future<void> _refreshPackState({bool autoRunIfEmpty = false}) async {
    final tessDir = context.read<AppController>().paths.tessdataDir;
    final hasTess = await OcrService.hasTesseractEngine();
    final installed = await OcrPackManager.installedPackSizes(tessDir);
    final missing = await OcrPackManager.missingPacks(tessDir, _langHint);
    if (!mounted) return;
    setState(() {
      _hasTesseractEngine = hasTess;
      _installedPackSizes = installed;
      _missingPacks = missing;
    });
    if (autoRunIfEmpty && !_needsPackDownloadForCurrentHint()) {
      await _runOcr();
    }
  }

  /// On Android, English-only (`eng`) works with zero download via ML Kit Latin,
  /// whereas Arabic / Kurdish Sorani (`ara`, `ckb`, `eng+ara`, `eng+ckb`) use
  /// downloaded `tessdata_fast` packs. On Desktop without Tesseract installed,
  /// avoid prompting 9 MB downloads that Windows Media OCR / missing CLI cannot use.
  bool _needsPackDownloadForCurrentHint() {
    if (_missingPacks.isEmpty) return false;
    if (_langHint == 'eng') return false;
    if (!Platform.isAndroid && !_hasTesseractEngine) return false;
    return true;
  }

  bool _showDesktopTesseractMissingBanner() {
    if (Platform.isAndroid || Platform.isIOS) return false;
    if (_hasTesseractEngine) return false;
    return _langHint != 'eng';
  }

  void _cancelActiveDownload() {
    _downloadCancelToken?.cancel();
  }

  String _packDisplayName(OcrLanguagePack pack, AppLocalizations l10n) =>
      switch (pack.id) {
        'ckb' => l10n.packKurdish,
        'ara' => l10n.packArabic,
        _ => l10n.packEnglish,
      };

  Future<void> _downloadMissingPacksForCurrentHint() async {
    final l10n = AppLocalizations.of(context);
    final packs = List<OcrLanguagePack>.from(_missingPacks);
    if (packs.isEmpty) return;
    final tessDir = context.read<AppController>().paths.tessdataDir;
    final token = OcrDownloadCancelToken();
    _downloadCancelToken = token;
    setState(() {
      _error = null;
    });
    try {
      for (final pack in packs) {
        if (!mounted || token.isCancelled) return;
        setState(() {
          _downloadingPackId = pack.id;
          _downloadProgress = 0.0;
          _downloadReceived = 0;
          _downloadTotal = pack.approxBytes;
        });
        await OcrPackManager.downloadPack(
          tessdataDir: tessDir,
          pack: pack,
          cancelToken: token,
          onProgress: (received, total) {
            if (!mounted) return;
            setState(() {
              _downloadReceived = received;
              _downloadTotal = total;
              _downloadProgress =
                  total > 0 ? (received / total).clamp(0.0, 1.0) : 0.0;
            });
          },
        );
      }
      if (!mounted) return;
      setState(() {
        _downloadingPackId = null;
        _downloadCancelToken = null;
        _downloadProgress = 0.0;
      });
      await _refreshPackState();
      if (mounted && !_needsPackDownloadForCurrentHint()) {
        await _runOcr();
      }
    } on OcrDownloadCancelledException {
      if (!mounted) return;
      setState(() {
        _downloadingPackId = null;
        _downloadCancelToken = null;
        _downloadProgress = 0.0;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.downloadCancelled)),
      );
    } on OcrNetworkException {
      if (!mounted) return;
      setState(() {
        _downloadingPackId = null;
        _downloadCancelToken = null;
        _downloadProgress = 0.0;
        _error = l10n.ocrDownloadNetworkError;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _downloadingPackId = null;
        _downloadCancelToken = null;
        _downloadProgress = 0.0;
        _error = 'Download failed: $e';
      });
    }
  }

  Future<void> _runOcr() async {
    if (_running) return;
    setState(() {
      _running = true;
      _error = null;
      _progressCurrent = 0;
      _progressTotal = 0;
    });
    try {
      final ctrl = context.read<AppController>();
      final doc = ctrl.getDocument(widget.documentId);
      if (_allPagesMode && doc != null && doc.pages.length > 1) {
        final perPage = await ctrl.runOcrOnDocument(
          docId: widget.documentId,
          languageHint: _langHint,
          onProgress: (curr, total) {
            if (!mounted) return;
            setState(() {
              _progressCurrent = curr;
              _progressTotal = total;
            });
          },
        );
        if (!mounted) return;
        final combined = StringBuffer();
        for (int i = 0; i < perPage.length; i++) {
          if (i > 0) combined.writeln('\n');
          combined.writeln('--- Page ${i + 1} ---');
          combined.write(perPage[i].trim());
        }
        setState(() {
          _textController.text = combined.toString().trim();
        });
      } else {
        final extracted = await ctrl.runOcrOnPage(
          docId: widget.documentId,
          pageId: widget.pageId,
          languageHint: _langHint,
        );
        if (!mounted) return;
        setState(() {
          _textController.text = extracted;
        });
      }
    } on OcrPackMissingException catch (e) {
      if (!mounted) return;
      setState(() {
        _missingPacks = e.missingPacks;
        _error = null;
      });
    } on OcrUnavailableException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'OCR failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          _progressCurrent = 0;
          _progressTotal = 0;
        });
      }
    }
  }

  Future<void> _copyAll() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).copied)),
    );
  }

  Future<void> _saveEdits() async {
    final l10n = AppLocalizations.of(context);
    final ctrl = context.read<AppController>();
    final doc = ctrl.getDocument(widget.documentId);
    final fullText = _textController.text;

    if (_allPagesMode && doc != null && doc.pages.length > 1) {
      // Parse `--- Page N ---` sections back to their respective pages so saving
      // never overwrites Page 1 with all pages concatenated together.
      final headerRe = RegExp(r'^--- Page (\d+) ---\r?$', multiLine: true);
      final matches = headerRe.allMatches(fullText).toList();
      if (matches.isNotEmpty) {
        for (int m = 0; m < matches.length; m++) {
          final pageNum = int.tryParse(matches[m].group(1) ?? '');
          if (pageNum == null || pageNum < 1 || pageNum > doc.pages.length) {
            continue;
          }
          final contentStart = matches[m].end;
          final contentEnd =
              m + 1 < matches.length ? matches[m + 1].start : fullText.length;
          final pageText = fullText.substring(contentStart, contentEnd).trim();
          await ctrl.updatePage(
            docId: widget.documentId,
            pageId: doc.pages[pageNum - 1].id,
            ocrText: pageText,
            rerender: false,
          );
        }
      } else {
        await ctrl.updatePage(
          docId: widget.documentId,
          pageId: widget.pageId,
          ocrText: fullText,
          rerender: false,
        );
      }
    } else {
      await ctrl.updatePage(
        docId: widget.documentId,
        pageId: widget.pageId,
        ocrText: fullText,
        rerender: false,
      );
    }
    if (!mounted) return;
    setState(() => _editing = false);
    _editorFocus.unfocus();
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.ocrSavedLocally)),
    );
  }

  Future<void> _exportTxt() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    final ctrl = context.read<AppController>();
    final doc = ctrl.getDocument(widget.documentId);
    final base = doc?.title ?? 'Scankel_OCR';
    final bytes = Uint8List.fromList(utf8.encode(text));
    final ok = await ToolSourcePicker.saveOrShareBytes(
      context: context,
      bytes: bytes,
      fileName: base,
      ext: 'txt',
      mimeType: 'text/plain',
      share: false,
      shareText: base,
    );
    if (ok && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved .txt (${PdfGenerator.formatBytes(bytes.length)})'),
        ),
      );
    }
  }

  Future<void> _openPackManagerSheet() async {
    final l10n = AppLocalizations.of(context);
    final tessDir = context.read<AppController>().paths.tessdataDir;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final cs = Theme.of(ctx).colorScheme;

            Future<void> downloadSingle(OcrLanguagePack pack) async {
              final token = OcrDownloadCancelToken();
              _downloadCancelToken = token;
              setSheetState(() {
                _downloadingPackId = pack.id;
                _downloadProgress = 0.0;
                _downloadReceived = 0;
                _downloadTotal = pack.approxBytes;
              });
              if (mounted) setState(() {});
              try {
                await OcrPackManager.downloadPack(
                  tessdataDir: tessDir,
                  pack: pack,
                  cancelToken: token,
                  onProgress: (rec, tot) {
                    if (!ctx.mounted) return;
                    setSheetState(() {
                      _downloadReceived = rec;
                      _downloadTotal = tot;
                      _downloadProgress =
                          tot > 0 ? (rec / tot).clamp(0.0, 1.0) : 0.0;
                    });
                  },
                );
                await _refreshPackState();
              } on OcrDownloadCancelledException {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(l10n.downloadCancelled)),
                  );
                }
              } on OcrNetworkException {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text(l10n.ocrDownloadNetworkError)),
                  );
                }
              } catch (e) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Download failed: $e')),
                  );
                }
              } finally {
                _downloadingPackId = null;
                _downloadCancelToken = null;
                _downloadProgress = 0.0;
                if (ctx.mounted) setSheetState(() {});
                if (mounted) setState(() {});
              }
            }

            Future<void> confirmAndDelete(OcrLanguagePack pack) async {
              final name = _packDisplayName(pack, l10n);
              final bytes = _installedPackSizes[pack.id] ?? pack.approxBytes;
              final sizeStr = PdfGenerator.formatBytes(bytes);
              final confirmed = await showDialog<bool>(
                context: ctx,
                builder: (dlgCtx) => AlertDialog(
                  title: Text(l10n.delete),
                  content: Text(l10n.deletePackConfirm(name, sizeStr)),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.of(dlgCtx).pop(false),
                      child: Text(l10n.cancel),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.of(dlgCtx).pop(true),
                      child: Text(l10n.delete),
                    ),
                  ],
                ),
              );
              if (confirmed != true) return;
              await OcrPackManager.deletePack(tessDir, pack);
              await _refreshPackState();
              if (ctx.mounted) setSheetState(() {});
            }

            return KosmoricGlass(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(24)),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.translate_rounded, size: 20),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              l10n.manageOcrPacks,
                              style: const TextStyle(
                                fontSize: 16.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          IconButton(
                            icon: const Icon(Icons.close),
                            onPressed: () => Navigator.of(ctx).pop(),
                          ),
                        ],
                      ),
                      Text(
                        l10n.ocrOnDeviceReadyNote,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: cs.onSurface.withAlpha(165),
                        ),
                      ),
                      const SizedBox(height: 14),
                      for (final pack in OcrPackManager.allPacks) ...[
                        Builder(
                          builder: (_) {
                            final installedBytes = _installedPackSizes[pack.id];
                            final isInstalled = installedBytes != null;
                            final isDownloading = _downloadingPackId == pack.id;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 12,
                              ),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: isInstalled
                                      ? cs.primary.withAlpha(140)
                                      : cs.outline,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              _packDisplayName(pack, l10n),
                                              style: const TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            const SizedBox(height: 2),
                                            Text(
                                              isInstalled
                                                  ? '${l10n.downloaded} · ${PdfGenerator.formatBytes(installedBytes)}'
                                                  : '${l10n.notDownloaded} · ~${pack.approxSizeLabel}',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color:
                                                    cs.onSurface.withAlpha(160),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (isDownloading)
                                        Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '${(_downloadProgress * 100).round()}%',
                                              style: const TextStyle(
                                                fontSize: 12.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            const SizedBox(width: 4),
                                            IconButton(
                                              tooltip: l10n.cancel,
                                              visualDensity:
                                                  VisualDensity.compact,
                                              icon: const Icon(
                                                Icons.close_rounded,
                                                size: 18,
                                              ),
                                              onPressed: _cancelActiveDownload,
                                            ),
                                          ],
                                        )
                                      else if (isInstalled)
                                        IconButton(
                                          tooltip: l10n.delete,
                                          icon: const Icon(
                                            Icons.delete_outline,
                                            size: 20,
                                          ),
                                          onPressed: _downloadingPackId != null
                                              ? null
                                              : () => confirmAndDelete(pack),
                                        )
                                      else
                                        FilledButton.icon(
                                          onPressed: _downloadingPackId != null
                                              ? null
                                              : () => downloadSingle(pack),
                                          icon: const Icon(
                                            Icons.download_outlined,
                                            size: 16,
                                          ),
                                          label: Text(l10n.downloadPack),
                                        ),
                                    ],
                                  ),
                                  if (isDownloading) ...[
                                    const SizedBox(height: 8),
                                    LinearProgressIndicator(
                                      value: _downloadProgress > 0
                                          ? _downloadProgress
                                          : null,
                                      minHeight: 4,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ],
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();
    final doc = ctrl.getDocument(widget.documentId);
    final pageCount = doc?.pages.length ?? 1;

    final hasText = _textController.text.trim().isNotEmpty;
    final isRtlEditor = hasText
        ? OcrService.isRtlText(_textController.text)
        : OcrService.isRtlLanguageHint(_langHint);

    final needsDownload = _needsPackDownloadForCurrentHint();
    final missingTotalBytes =
        _missingPacks.fold<int>(0, (s, p) => s + p.approxBytes);
    final missingSizeStr = missingTotalBytes > 0
        ? '~${(missingTotalBytes / (1024 * 1024)).toStringAsFixed(1)} MB'
        : '~9.3 MB';

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.ocr),
        actions: [
          IconButton(
            key: const ValueKey<String>('ocr_manage_packs_btn'),
            tooltip: l10n.manageOcrPacks,
            onPressed: _openPackManagerSheet,
            icon: const Icon(Icons.translate_rounded),
          ),
          IconButton(
            tooltip: _editing ? l10n.save : l10n.edit,
            onPressed: _editing
                ? _saveEdits
                : () {
                    setState(() => _editing = true);
                    _editorFocus.requestFocus();
                  },
            icon: Icon(_editing ? Icons.check_rounded : Icons.edit_outlined),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Language selector strip: EN | AR | CKB | EN+AR | EN+CKB
                  SizedBox(
                    height: 38,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _languages.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final (code, label) = _languages[idx];
                        final selected = _langHint == code;
                        return ChoiceChip(
                          key: ValueKey<String>('ocr_lang_$code'),
                          label: Text(label),
                          selected: selected,
                          showCheckmark: false,
                          onSelected: _running || _downloadingPackId != null
                              ? null
                              : (_) {
                                  setState(() {
                                    _userPickedLang = true;
                                    _langHint = code;
                                    _error = null;
                                  });
                                  _refreshPackState();
                                },
                        );
                      },
                    ),
                  ),

                  // Multi-page scope toggle (This Page vs All Pages) + Run OCR button
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      if (pageCount > 1) ...[
                        Expanded(
                          child: SegmentedButton<bool>(
                            segments: [
                              ButtonSegment(
                                value: false,
                                label: Text(
                                  l10n.thisPage,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              ButtonSegment(
                                value: true,
                                label: Text(
                                  l10n.allPagesCount(pageCount),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                            selected: {_allPagesMode},
                            showSelectedIcon: false,
                            onSelectionChanged: _running
                                ? null
                                : (s) => setState(() => _allPagesMode = s.first),
                          ),
                        ),
                        const SizedBox(width: 10),
                      ],
                      if (pageCount <= 1)
                        Expanded(
                          child: FilledButton.icon(
                            key: const ValueKey<String>('ocr_extract_btn'),
                            onPressed: (_running || _downloadingPackId != null)
                                ? null
                                : (needsDownload
                                    ? _downloadMissingPacksForCurrentHint
                                    : _runOcr),
                            icon: _running
                                ? SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: cs.onPrimary,
                                    ),
                                  )
                                : Icon(
                                    needsDownload
                                        ? Icons.download_outlined
                                        : Icons.document_scanner_outlined,
                                    size: 18,
                                  ),
                            label: Text(
                              needsDownload
                                  ? l10n.downloadOcrPackBtn(missingSizeStr)
                                  : l10n.extractText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                      else
                        FilledButton.icon(
                          key: const ValueKey<String>('ocr_extract_btn'),
                          onPressed: (_running || _downloadingPackId != null)
                              ? null
                              : (needsDownload
                                  ? _downloadMissingPacksForCurrentHint
                                  : _runOcr),
                          icon: _running
                              ? SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: cs.onPrimary,
                                  ),
                                )
                              : Icon(
                                  needsDownload
                                      ? Icons.download_outlined
                                      : Icons.document_scanner_outlined,
                                  size: 18,
                                ),
                          label: Text(l10n.extractText),
                        ),
                    ],
                  ),

                  if (_showDesktopTesseractMissingBanner()) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: cs.outline),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.info_outline, size: 18, color: cs.primary),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              l10n.desktopTesseractHint,
                              style: TextStyle(
                                fontSize: 12.5,
                                color: cs.onSurface.withAlpha(205),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],

                  // Crisp one-tap Kurdish / Arabic on-device OCR pack download pill
                  if (needsDownload || _downloadingPackId != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      key: const ValueKey<String>('ocr_download_pack_banner'),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: cs.outline),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.translate_rounded,
                                  size: 18, color: cs.primary),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _downloadingPackId != null
                                      ? '${l10n.downloading} ${PdfGenerator.formatBytes(_downloadReceived)} / ${PdfGenerator.formatBytes(_downloadTotal)}'
                                      : l10n.ocrPackMissingHint,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    color: cs.onSurface.withAlpha(205),
                                  ),
                                ),
                              ),
                              if (_downloadingPackId != null)
                                TextButton(
                                  key: const ValueKey<String>(
                                      'ocr_cancel_download_btn'),
                                  onPressed: _cancelActiveDownload,
                                  child: Text(l10n.cancel),
                                ),
                            ],
                          ),
                          const SizedBox(height: 10),
                          if (_downloadingPackId != null)
                            LinearProgressIndicator(
                              value: _downloadProgress > 0
                                  ? _downloadProgress
                                  : null,
                              minHeight: 5,
                              borderRadius: BorderRadius.circular(4),
                            )
                          else
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: FilledButton.icon(
                                key: const ValueKey<String>(
                                    'ocr_one_tap_download_pill'),
                                onPressed: _downloadMissingPacksForCurrentHint,
                                icon: const Icon(Icons.download_rounded,
                                    size: 17),
                                label: Text(
                                  l10n.downloadOcrPackBtn(missingSizeStr),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ],

                  // Multi-page OCR extraction progress bar
                  if (_running && _progressTotal > 1) ...[
                    const SizedBox(height: 10),
                    Text(
                      l10n.extractingPageOf(_progressCurrent, _progressTotal),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: cs.onSurface.withAlpha(185),
                      ),
                    ),
                    const SizedBox(height: 5),
                    LinearProgressIndicator(
                      value: _progressCurrent / _progressTotal,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ],

                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: cs.error.withAlpha(140)),
                      ),
                      child: Text(
                        _error!,
                        style: TextStyle(fontSize: 13, color: cs.error),
                      ),
                    ),
                  ],

                  const SizedBox(height: 12),
                  Expanded(
                    child: Directionality(
                      textDirection:
                          isRtlEditor ? TextDirection.rtl : TextDirection.ltr,
                      child: TextField(
                        key: const ValueKey<String>('ocr_text_editor'),
                        controller: _textController,
                        focusNode: _editorFocus,
                        readOnly: !_editing && hasText,
                        onTap: () {
                          if (!_editing) {
                            setState(() => _editing = true);
                          }
                        },
                        maxLines: null,
                        expands: true,
                        textAlign:
                            isRtlEditor ? TextAlign.right : TextAlign.left,
                        textAlignVertical: TextAlignVertical.top,
                        decoration: InputDecoration(
                          hintText: l10n.noOcrText,
                          alignLabelWithHint: true,
                        ),
                        style: const TextStyle(fontSize: 14.5, height: 1.55),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // Monochrome bottom action bar: Copy All · Edit/Save · Share · Export .txt
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(top: BorderSide(color: cs.outline)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                      ),
                      onPressed: hasText ? _copyAll : null,
                      icon: const Icon(Icons.copy_outlined, size: 17),
                      label: Text(
                        l10n.copyText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                      ),
                      onPressed: hasText
                          ? () => SharePlus.instance.share(
                                ShareParams(text: _textController.text.trim()),
                              )
                          : null,
                      icon: const Icon(Icons.share_outlined, size: 17),
                      label: Text(
                        l10n.share,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey<String>('ocr_export_txt_btn'),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                      ),
                      onPressed: hasText ? _exportTxt : null,
                      icon: const Icon(Icons.description_outlined, size: 17),
                      label: Text(
                        l10n.exportTxt,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
