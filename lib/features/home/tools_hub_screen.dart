import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:printing/printing.dart';
import 'package:provider/provider.dart';
import '../../core/capture/smart_scanner_service.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/glass_surface.dart';
import '../../ui/widgets/tool_icon.dart';
import '../capture/capture_review_screen.dart';
import '../capture/id_card_flow_screen.dart';
import '../document/document_detail_screen.dart';
import '../editor/annotate_screen.dart';
import '../editor/signature_pad_screen.dart';
import '../pdf_tools/pdf_tools_screen.dart';
import '../tools/book_split_screen.dart';
import '../tools/convert_export_screen.dart';
import '../tools/count_objects_screen.dart';
import '../tools/id_photo_maker_screen.dart';
import '../tools/pdf_quick_action_screen.dart';
import '../tools/qr_scanner_screen.dart';
import '../tools/restore_photo_screen.dart';
import '../tools/smart_erase_screen.dart';
import '../tools/source_picker.dart';
import '../tools/timestamp_tool_screen.dart';
import '../tools/watermark_stamp_screen.dart';

/// Complete categorized **Tools** hub mirroring the 5-tab reference layout:
/// **Scan | Import | Convert | Edit | Utilities**
///
/// Every tool listed here is 100% real, free, open-source, offline, and watermark-free.
/// Cloud-only / server-AI features (AI Chat, Solver AI, Formula OCR, Photo Translation)
/// are intentionally excluded to uphold Scankel's zero-cloud guarantee.
class ToolsHubScreen extends StatefulWidget {
  final VoidCallback onSmartScan;
  final VoidCallback onManualCamera;
  final VoidCallback onImportImages;
  final VoidCallback onImportPdf;
  final VoidCallback onExtractText;
  final VoidCallback? onImportFiles;

  const ToolsHubScreen({
    super.key,
    required this.onSmartScan,
    required this.onManualCamera,
    required this.onImportImages,
    required this.onImportPdf,
    required this.onExtractText,
    this.onImportFiles,
  });

  @override
  State<ToolsHubScreen> createState() => _ToolsHubScreenState();
}

class _ToolsHubScreenState extends State<ToolsHubScreen> {
  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();
  final List<GlobalKey> _sectionKeys = List.generate(5, (_) => GlobalKey());
  final GlobalKey _tabStackKey = GlobalKey();
  final List<GlobalKey> _tabItemKeys = List.generate(5, (_) => GlobalKey());

  int _activeTab = 0;
  bool _searching = false;
  bool _programmaticScroll = false;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_syncTabFromScroll);
  }

  @override
  void dispose() {
    _scrollCtrl.removeListener(_syncTabFromScroll);
    _scrollCtrl.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _syncTabFromScroll() {
    if (_programmaticScroll || _searchCtrl.text.trim().isNotEmpty) return;
    if (_scrollCtrl.hasClients &&
        _scrollCtrl.position.maxScrollExtent > 0 &&
        _scrollCtrl.position.pixels >=
            _scrollCtrl.position.maxScrollExtent - 24) {
      final last = _sectionKeys.length - 1;
      if (_activeTab != last && mounted) setState(() => _activeTab = last);
      return;
    }
    int closestIdx = 0;
    double bestDist = double.infinity;
    const anchorTop = 140.0;
    for (int i = 0; i < _sectionKeys.length; i++) {
      final ctx = _sectionKeys[i].currentContext;
      if (ctx == null) continue;
      final box = ctx.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final top = box.localToGlobal(Offset.zero).dy;
      final dist = (top - anchorTop).abs();
      if (top <= anchorTop + 80 && dist < bestDist) {
        bestDist = dist;
        closestIdx = i;
      }
    }
    if (closestIdx != _activeTab && mounted) {
      setState(() => _activeTab = closestIdx);
    }
  }

  Future<void> _jumpToTab(int idx) async {
    setState(() => _activeTab = idx);
    final ctx = _sectionKeys[idx].currentContext;
    if (ctx == null) return;
    _programmaticScroll = true;
    await Scrollable.ensureVisible(
      ctx,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: 0.0,
    );
    await Future<void>.delayed(const Duration(milliseconds: 80));
    _programmaticScroll = false;
  }

  Future<void> _openPresetScan(DocumentFilter filter) async {
    final picked = await ToolSourcePicker.pickSingleImage(context);
    if (picked == null || !mounted) return;
    final ctrl = context.read<AppController>();
    final doc = await ctrl.createDocumentFromImages(
      images: [picked.bytes],
      title: picked.title,
      filters: [FilterParams(filter: filter)],
    );
    if (!mounted) return;
    Navigator.of(context).push(
      SmoothFadeSlideRoute(
        builder: (_) => DocumentDetailScreen(documentId: doc.id),
      ),
    );
  }

  Future<void> _openBatchScan() async {
    if (SmartScannerService.isSupportedPlatform) {
      final ctrl = context.read<AppController>();
      final outcome = await SmartScannerService.scan(
        pageLimit: 100,
        allowGalleryImport: true,
      );
      if (!mounted) return;
      if (outcome is SmartScanSuccess) {
        final reviewed = await Navigator.of(context).push<CaptureReviewResult>(
          SmoothFadeSlideRoute<CaptureReviewResult>(
            builder: (_) => CaptureReviewScreen(
              pages: outcome.pages,
              initialQuads: List<QuadPoints>.filled(
                outcome.pages.length,
                QuadPoints.full,
              ),
              initialFilter: DocumentFilter.magicColor,
            ),
          ),
        );
        if (reviewed == null || !mounted) return;
        final doc = await ctrl.createDocumentFromImages(
          images: reviewed.originalPages,
          quads: reviewed.quads,
          filters: reviewed.filters,
          autoDetectEdges: false,
        );
        if (!mounted) return;
        Navigator.of(context).push(
          SmoothFadeSlideRoute(
            builder: (_) => DocumentDetailScreen(documentId: doc.id),
          ),
        );
        return;
      }
      if (outcome is SmartScanCancelled) return;
    }
    widget.onSmartScan();
  }

  Future<void> _openSignMenu() async {
    final l10n = AppLocalizations.of(context);
    final ctrl = context.read<AppController>();
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => KosmoricGlass(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (ctrl.documents.isNotEmpty)
                  ListTile(
                    leading: Icon(Icons.draw_outlined,
                        color: Theme.of(context).colorScheme.primary),
                    title: Text(l10n.signDocument),
                    onTap: () => Navigator.of(ctx).pop('doc'),
                  ),
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: Text(l10n.savedSignatures),
                  onTap: () => Navigator.of(ctx).pop('manage'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    if (choice == 'manage') {
      Navigator.of(context).push(
        SmoothFadeSlideRoute(builder: (_) => const SignaturePadScreen()),
      );
      return;
    }
    final doc = await ToolSourcePicker.pickLibraryDocument(context);
    if (doc == null || doc.pages.isEmpty || !mounted) return;
    final page = doc.pages.first;
    final origBytes = await ctrl.repository.readOriginalBytes(page);
    if (!mounted) return;
    final updated = await Navigator.of(context).push<PageAnnotations>(
      SmoothFadeSlideRoute<PageAnnotations>(
        builder: (_) => AnnotateScreen(
          originalBytes: origBytes,
          cropQuad: page.cropQuad,
          filterParams: page.filterParams,
          initialAnnotations: page.annotations,
        ),
      ),
    );
    if (updated != null) {
      await ctrl.updatePage(
        docId: doc.id,
        pageId: page.id,
        annotations: updated,
      );
    }
  }

  Future<void> _openConvert(ConvertToolKind kind, String title) async {
    final src = await ToolSourcePicker.pickMultiPageSource(
      context,
      title: title,
      pdfDpi: kind == ConvertToolKind.pdfToLongImage ? 140 : 170,
    );
    if (src == null || src.isEmpty || !mounted) return;
    Navigator.of(context).push(
      SmoothFadeSlideRoute(
        builder: (_) => ConvertExportScreen(kind: kind, source: src),
      ),
    );
  }

  Future<void> _openPdfQuickAction(
    PdfQuickActionKind kind,
    String title,
  ) async {
    final src = await ToolSourcePicker.pickMultiPageSource(
      context,
      title: title,
      renderPdfImages: kind != PdfQuickActionKind.lockPdf,
      pdfDpi: kind == PdfQuickActionKind.extractPages ? 120 : 160,
    );
    if (src == null || !mounted) return;
    if (kind != PdfQuickActionKind.lockPdf && src.isEmpty) return;
    Navigator.of(context).push(
      SmoothFadeSlideRoute(
        builder: (_) => PdfQuickActionScreen(kind: kind, source: src),
      ),
    );
  }

  Future<void> _openReorderPages() async {
    final doc = await ToolSourcePicker.pickLibraryDocument(context);
    if (doc == null || !mounted) return;
    Navigator.of(context).push(
      SmoothFadeSlideRoute(
        builder: (_) => DocumentDetailScreen(
          documentId: doc.id,
          initialManageGrid: true,
        ),
      ),
    );
  }

  Future<void> _openPrint() async {
    final l10n = AppLocalizations.of(context);
    final src = await ToolSourcePicker.pickMultiPageSource(
      context,
      title: l10n.printTool,
      renderPdfImages: false,
    );
    if (src == null || !mounted) return;
    try {
      Uint8List pdfBytes;
      if (src.pdfFile != null) {
        pdfBytes = await src.pdfFile!.readAsBytes();
      } else {
        pdfBytes = await PdfGenerator.buildPdf(
          pageImages: src.pageImages,
          title: src.title,
          compression: PdfCompression.original,
        );
      }
      await Printing.layoutPdf(
        name: src.title,
        onLayout: (_) async => pdfBytes,
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Print failed: $e')),
      );
    }
  }

  List<_ToolSection> _buildSections(
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    return [
      _ToolSection(
        tabLabel: l10n.tabScan,
        title: l10n.tabScan,
        items: [
          _ToolItem(
            kind: ToolIconKind.idCard,
            label: l10n.idCardMode,
            onTap: () => Navigator.of(context).push(
              SmoothFadeSlideRoute(builder: (_) => const IdCardFlowScreen()),
            ),
          ),
          _ToolItem(
            kind: ToolIconKind.extractText,
            label: l10n.extractTextShort,
            onTap: widget.onExtractText,
          ),
          _ToolItem(
            kind: ToolIconKind.idPhotoMaker,
            label: l10n.idPhotoMaker,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.idPhotoMaker,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => IdPhotoMakerScreen(
                    initialBytes: img.bytes,
                    initialTitle: img.title,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.bookMode,
            label: l10n.bookMode,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.bookMode,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => BookSplitScreen(
                    imageBytes: img.bytes,
                    title: img.title,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.slidesMode,
            label: l10n.slidesMode,
            onTap: () => _openPresetScan(DocumentFilter.magicColor),
          ),
          _ToolItem(
            kind: ToolIconKind.whiteboardMode,
            label: l10n.whiteboardMode,
            onTap: () => _openPresetScan(DocumentFilter.shadowRemoval),
          ),
          _ToolItem(
            kind: ToolIconKind.timestampTool,
            label: l10n.timestampTool,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.timestampTool,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => TimestampToolScreen(
                    imageBytes: img.bytes,
                    title: img.title,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.batchScan,
            label: l10n.batchScan,
            onTap: _openBatchScan,
          ),
          if (Platform.isAndroid)
            _ToolItem(
              kind: ToolIconKind.manualCamera,
              label: l10n.manualCamera,
              onTap: widget.onManualCamera,
            ),
        ],
      ),
      _ToolSection(
        tabLabel: l10n.tabImport,
        title: l10n.catImport,
        items: [
          _ToolItem(
            kind: ToolIconKind.importImages,
            label: l10n.importImages,
            onTap: widget.onImportImages,
          ),
          _ToolItem(
            kind: ToolIconKind.importFiles,
            label: l10n.importAllFiles,
            onTap: widget.onImportFiles ?? widget.onImportPdf,
          ),
        ],
      ),
      _ToolSection(
        tabLabel: l10n.tabConvert,
        title: l10n.catConvert,
        items: [
          _ToolItem(
            kind: ToolIconKind.toWord,
            label: l10n.toWord,
            onTap: () => _openConvert(ConvertToolKind.toWord, l10n.toWord),
          ),
          _ToolItem(
            kind: ToolIconKind.toExcel,
            label: l10n.toExcel,
            onTap: () => _openConvert(ConvertToolKind.toExcel, l10n.toExcel),
          ),
          _ToolItem(
            kind: ToolIconKind.toPpt,
            label: l10n.toPpt,
            onTap: () => _openConvert(ConvertToolKind.toPpt, l10n.toPpt),
          ),
          _ToolItem(
            kind: ToolIconKind.pdfToImages,
            label: l10n.pdfToImages,
            onTap: () =>
                _openConvert(ConvertToolKind.pdfToImages, l10n.pdfToImages),
          ),
          _ToolItem(
            kind: ToolIconKind.pdfToLongImage,
            label: l10n.pdfToLongImage,
            onTap: () => _openConvert(
              ConvertToolKind.pdfToLongImage,
              l10n.pdfToLongImage,
            ),
          ),
        ],
      ),
      _ToolSection(
        tabLabel: l10n.tabEdit,
        title: l10n.tabEdit,
        items: [
          _ToolItem(
            kind: ToolIconKind.signature,
            label: l10n.signTool,
            onTap: _openSignMenu,
          ),
          _ToolItem(
            kind: ToolIconKind.addWatermark,
            label: l10n.addWatermark,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.addWatermark,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => WatermarkStampScreen(
                    imageBytes: img.bytes,
                    title: img.title,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.smartErase,
            label: l10n.smartErase,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.smartErase,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => SmartEraseScreen(
                    imageBytes: img.bytes,
                    title: img.title,
                    autoRunMarks: false,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.eraseMarks,
            label: l10n.eraseMarks,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.eraseMarks,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => SmartEraseScreen(
                    imageBytes: img.bytes,
                    title: img.title,
                    autoRunMarks: true,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.restorePhoto,
            label: l10n.restorePhoto,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.restorePhoto,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => RestorePhotoScreen(
                    imageBytes: img.bytes,
                    title: img.title,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.mergeFiles,
            label: l10n.mergeFiles,
            onTap: () => Navigator.of(context).push(
              SmoothFadeSlideRoute(builder: (_) => const PdfToolsScreen()),
            ),
          ),
          _ToolItem(
            kind: ToolIconKind.extractPdfPages,
            label: l10n.extractPdfPages,
            onTap: () => _openPdfQuickAction(
              PdfQuickActionKind.extractPages,
              l10n.extractPdfPages,
            ),
          ),
          _ToolItem(
            kind: ToolIconKind.reorderPages,
            label: l10n.reorderPages,
            onTap: _openReorderPages,
          ),
          _ToolItem(
            kind: ToolIconKind.lockPdf,
            label: l10n.lockPdf,
            onTap: () => _openPdfQuickAction(
              PdfQuickActionKind.lockPdf,
              l10n.lockPdf,
            ),
          ),
          _ToolItem(
            kind: ToolIconKind.compressPdf,
            label: l10n.compressPdf,
            onTap: () => _openPdfQuickAction(
              PdfQuickActionKind.compressPdf,
              l10n.compressPdf,
            ),
          ),
        ],
      ),
      _ToolSection(
        tabLabel: l10n.tabUtilities,
        title: l10n.catUtilities,
        items: [
          _ToolItem(
            kind: ToolIconKind.countCam,
            label: l10n.countCam,
            onTap: () async {
              final img = await ToolSourcePicker.pickSingleImage(
                context,
                title: l10n.countCam,
              );
              if (img == null || !mounted) return;
              Navigator.of(context).push(
                SmoothFadeSlideRoute(
                  builder: (_) => CountObjectsScreen(
                    imageBytes: img.bytes,
                    title: img.title,
                  ),
                ),
              );
            },
          ),
          _ToolItem(
            kind: ToolIconKind.printTool,
            label: l10n.printTool,
            onTap: _openPrint,
          ),
          _ToolItem(
            kind: ToolIconKind.scanCode,
            label: l10n.scanCode,
            onTap: () => Navigator.of(context).push(
              SmoothFadeSlideRoute(builder: (_) => const QrScannerScreen()),
            ),
          ),
        ],
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final sections = _buildSections(l10n, cs);
    final q = _searchCtrl.text.trim().toLowerCase();

    final visibleSections = q.isEmpty
        ? sections
        : sections
            .map(
              (s) => _ToolSection(
                tabLabel: s.tabLabel,
                title: s.title,
                items: s.items
                    .where((it) => it.label.toLowerCase().contains(q))
                    .toList(),
              ),
            )
            .where((s) => s.items.isNotEmpty)
            .toList();

    return Scaffold(
      appBar: AppBar(
        title: _searching
            ? TextField(
                controller: _searchCtrl,
                autofocus: true,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: l10n.searchToolsHint,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  filled: false,
                  contentPadding: EdgeInsets.zero,
                ),
              )
            : Text(
                l10n.tabTools,
                style: const TextStyle(
                  fontSize: 22,
                  fontWeight: FontWeight.w700,
                ),
              ),
        actions: [
          IconButton(
            tooltip: _searching ? l10n.cancel : l10n.searchHint,
            icon: Icon(_searching ? Icons.close : Icons.search),
            onPressed: () {
              setState(() {
                if (_searching) {
                  _searchCtrl.clear();
                }
                _searching = !_searching;
              });
            },
          ),
        ],
      ),
      body: Column(
        children: [
          // Sticky horizontal category tab bar with gliding subtle smoked-glass pill
          if (q.isEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 2, 12, 6),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: KosmoricGlass(
                  borderRadius: BorderRadius.circular(999),
                  padding: const EdgeInsets.all(4),
                  blurSigma: 12,
                  showShadow: false,
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Stack(
                      key: _tabStackKey,
                      alignment: Alignment.center,
                      children: [
                        LiquidSpringPill(
                          stackKey: _tabStackKey,
                          itemKeys: _tabItemKeys,
                          selectedIndex: _activeTab,
                          axis: Axis.horizontal,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: List<Widget>.generate(
                            sections.length,
                            (idx) {
                              final active = _activeTab == idx;
                              return TactileScale(
                                key: _tabItemKeys[idx],
                                pressedScale: 0.95,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    _jumpToTab(idx);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 15,
                                      vertical: 8,
                                    ),
                                    child: Text(
                                      sections[idx].tabLabel,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: active
                                            ? FontWeight.w600
                                            : FontWeight.w500,
                                        color: active
                                            ? cs.onSurface
                                            : cs.onSurface.withAlpha(155),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          Expanded(
            child: ListView.builder(
              controller: _scrollCtrl,
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 118),
              itemCount: visibleSections.length,
              itemBuilder: (_, sIdx) {
                final section = visibleSections[sIdx];
                final key = q.isEmpty ? _sectionKeys[sIdx] : null;
                return Padding(
                  key: key,
                  padding: const EdgeInsets.only(bottom: 22),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(6, 0, 6, 12),
                        child: Text(
                          section.title,
                          style: const TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      GridView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 4,
                          mainAxisSpacing: 10,
                          crossAxisSpacing: 4,
                          childAspectRatio: 0.94,
                        ),
                        itemCount: section.items.length,
                        itemBuilder: (_, iIdx) {
                          final item = section.items[iIdx];
                          return TactileScale(
                            child: InkWell(
                              borderRadius: BorderRadius.circular(12),
                              onTap: item.onTap,
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.start,
                                children: [
                                  ToolIconCircle(
                                    kind: item.kind,
                                    circleSize: 44,
                                    iconSize: 22,
                                  ),
                                  const SizedBox(height: 5),
                                  Text(
                                    item.label,
                                    maxLines: 2,
                                    textAlign: TextAlign.center,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 10.8,
                                      fontWeight: FontWeight.w500,
                                      height: 1.15,
                                      color: cs.onSurface.withAlpha(235),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _ToolSection {
  final String tabLabel;
  final String title;
  final List<_ToolItem> items;

  const _ToolSection({
    required this.tabLabel,
    required this.title,
    required this.items,
  });
}

class _ToolItem {
  final ToolIconKind kind;
  final String label;
  final VoidCallback onTap;

  const _ToolItem({
    required this.kind,
    required this.label,
    required this.onTap,
  });
}
