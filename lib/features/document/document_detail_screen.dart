import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/capture/media_picker.dart';
import '../../core/capture/smart_scanner_service.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/empty_state.dart';
import '../capture/camera_scan_screen.dart';
import '../capture/capture_review_screen.dart';
import '../editor/annotate_screen.dart';
import '../editor/crop_screen.dart';
import '../editor/filter_screen.dart';
import 'export_sheet.dart';
import 'ocr_viewer_screen.dart';

/// Multi-page document viewer & editor:
/// - Swipeable `PageView.builder` with pinch-zoom (`InteractiveViewer`) per page
/// - Synchronized reorderable bottom thumbnail strip
/// - Prominent one-tap **PDF** export pill button in the top AppBar
/// - Toggleable **Manage Pages** grid view with multi-select delete & reorder controls
/// - Crop, Enhance (with Apply to All), Sign & Annotate, OCR Text, Rotate, Export
class DocumentDetailScreen extends StatefulWidget {
  final String documentId;
  final bool initialManageGrid;

  const DocumentDetailScreen({
    super.key,
    required this.documentId,
    this.initialManageGrid = false,
  });

  @override
  State<DocumentDetailScreen> createState() => _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends State<DocumentDetailScreen> {
  int _selectedIndex = 0;
  late final PageController _pageController;
  late bool _manageGridMode = widget.initialManageGrid;
  final Set<String> _selectedPageIds = {};

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: 0);
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  ScannedDocument? _doc(AppController ctrl) =>
      ctrl.getDocument(widget.documentId);

  ScannedPage? _currentPage(ScannedDocument doc) {
    if (doc.pages.isEmpty) return null;
    final idx = _selectedIndex.clamp(0, doc.pages.length - 1);
    if (idx != _selectedIndex) _selectedIndex = idx;
    return doc.pages[idx];
  }

  void _jumpToPage(int idx) {
    setState(() => _selectedIndex = idx);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        idx,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _editCrop(
      AppController ctrl, ScannedDocument doc, ScannedPage page) async {
    final origBytes = await ctrl.repository.readOriginalBytes(page);
    if (!mounted) return;
    final updated = await Navigator.of(context).push<QuadPoints>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imageBytes: origBytes,
          initialQuad: page.cropQuad,
        ),
      ),
    );
    if (updated == null) return;
    await ctrl.updatePage(docId: doc.id, pageId: page.id, cropQuad: updated);
  }

  Future<void> _editFilter(
      AppController ctrl, ScannedDocument doc, ScannedPage page) async {
    final origBytes = await ctrl.repository.readOriginalBytes(page);
    if (!mounted) return;
    final idx = doc.pages.indexOf(page);
    final idRatio = doc.isIdCard && idx < 2
        ? (AppConstants.idCardWidthMm / AppConstants.idCardHeightMm)
        : null;
    final result = await Navigator.of(context).push<FilterApplyResult>(
      MaterialPageRoute(
        builder: (_) => FilterScreen(
          originalBytes: origBytes,
          cropQuad: page.cropQuad,
          initialParams: page.filterParams,
          forcedAspectRatio: idRatio,
          showApplyToAll: doc.pages.length > 1,
        ),
      ),
    );
    if (result == null) return;
    if (result.applyToAll && doc.pages.length > 1) {
      await ctrl.applyFilterToAllPages(
        docId: doc.id,
        filterParams: result.params,
        primaryPageId: page.id,
      );
    } else {
      await ctrl.updatePage(
        docId: doc.id,
        pageId: page.id,
        filterParams: result.params,
      );
    }
  }

  Future<void> _editAnnotations(
      AppController ctrl, ScannedDocument doc, ScannedPage page) async {
    final origBytes = await ctrl.repository.readOriginalBytes(page);
    if (!mounted) return;
    final updated = await Navigator.of(context).push<PageAnnotations>(
      MaterialPageRoute(
        builder: (_) => AnnotateScreen(
          originalBytes: origBytes,
          cropQuad: page.cropQuad,
          filterParams: page.filterParams,
          initialAnnotations: page.annotations,
        ),
      ),
    );
    if (updated == null) return;
    await ctrl.updatePage(docId: doc.id, pageId: page.id, annotations: updated);
  }

  Future<void> _rotate90(
      AppController ctrl, ScannedDocument doc, ScannedPage page) async {
    final next = page.filterParams.copyWith(
      quarterTurns: page.filterParams.quarterTurns + 1,
    );
    await ctrl.updatePage(docId: doc.id, pageId: page.id, filterParams: next);
  }

  Future<void> _addPages(AppController ctrl, ScannedDocument doc) async {
    final l10n = AppLocalizations.of(context);
    final source = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (Platform.isAndroid)
              ListTile(
                leading: const Icon(Icons.auto_awesome_outlined),
                title: Text(l10n.smartAiScan),
                subtitle: Text(l10n.smartScanSubtitle),
                onTap: () => Navigator.of(ctx).pop('smart_scan'),
              ),
            if (!Platform.isLinux)
              ListTile(
                leading: const Icon(Icons.camera_alt_outlined),
                title: Text(
                  Platform.isAndroid ? l10n.manualCamera : l10n.scan,
                ),
                onTap: () => Navigator.of(ctx).pop('camera'),
              ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(l10n.importFiles),
              onTap: () => Navigator.of(ctx).pop('file'),
            ),
          ],
        ),
      ),
    );
    if (source == null || !mounted) return;

    List<Uint8List>? images;
    List<QuadPoints?>? quads;
    List<FilterParams?>? filters;
    var skipAutoCrop = false;
    final autoCap = ctrl.settings.autoCaptureEnabled;

    if (source == 'smart_scan') {
      final outcome = await SmartScannerService.scan(
        pageLimit: 50,
        allowGalleryImport: true,
      );
      if (!mounted) return;
      if (outcome is SmartScanSuccess) {
        images = outcome.pages;
        skipAutoCrop = true;
      } else if (outcome is SmartScanCancelled) {
        return;
      } else if (outcome is SmartScanUnavailable) {
        final reviewed = await Navigator.of(context).push<CaptureReviewResult>(
          MaterialPageRoute(
            builder: (_) => CameraScanScreen(
              initialAutoCapture: autoCap,
              openReviewDirectly: true,
              noticeMessage:
                  '${l10n.smartAiScan} unavailable (${outcome.reason}) — ${l10n.manualCamera}.',
            ),
          ),
        );
        if (reviewed != null) {
          images = reviewed.originalPages;
          quads = reviewed.quads;
          filters = reviewed.filters;
          skipAutoCrop = true;
        }
      }
    } else if (source == 'camera') {
      final reviewed = await Navigator.of(context).push<CaptureReviewResult>(
        MaterialPageRoute(
          builder: (_) => CameraScanScreen(
            initialAutoCapture: autoCap,
            openReviewDirectly: true,
          ),
        ),
      );
      if (reviewed != null) {
        images = reviewed.originalPages;
        quads = reviewed.quads;
        filters = reviewed.filters;
        skipAutoCrop = true;
      }
    } else {
      final files = await MediaPicker.pickImages(multiple: true);
      if (files.isNotEmpty) {
        images = [];
        for (final f in files) {
          images.add(await f.readAsBytes());
        }
      }
    }

    if (images != null && images.isNotEmpty) {
      await ctrl.addPagesToDocument(
        doc.id,
        images,
        quads: quads,
        filters: filters,
        autoDetectEdges: !skipAutoCrop,
      );
      if (!mounted) return;
      final refreshed = _doc(ctrl);
      if (refreshed != null) {
        _jumpToPage(refreshed.pages.length - 1);
      }
    }
  }

  Future<void> _showDocMoreSheet(
    AppController ctrl,
    ScannedDocument doc,
    ScannedPage page,
    AppLocalizations l10n,
  ) async {
    final cs = Theme.of(context).colorScheme;
    final thumbFile = File(ctrl.paths.thumbnailPath(doc.pages.first.thumbnailFile));
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Document header card with thumbnail & inline rename icon
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: thumbFile.existsSync()
                        ? Image.file(thumbFile, width: 48, height: 60, fit: BoxFit.cover)
                        : Container(
                            width: 48,
                            height: 60,
                            color: cs.surfaceContainerHighest,
                            child: const Icon(Icons.description_outlined),
                          ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          '${doc.pages.length} ${l10n.pages}',
                          style: TextStyle(
                            fontSize: 12,
                            color: cs.onSurface.withAlpha(155),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: l10n.rename,
                    icon: const Icon(Icons.edit_outlined, size: 20),
                    onPressed: () => Navigator.of(ctx).pop('rename'),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Quick circle actions
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _SheetCircleAction(
                    icon: Icons.add_a_photo_outlined,
                    label: l10n.addPage,
                    onTap: () => Navigator.of(ctx).pop('add'),
                  ),
                  _SheetCircleAction(
                    icon: Icons.grid_view_outlined,
                    label: l10n.managePages,
                    onTap: () => Navigator.of(ctx).pop('grid'),
                  ),
                  _SheetCircleAction(
                    icon: Icons.picture_as_pdf_outlined,
                    label: l10n.pdf,
                    onTap: () => Navigator.of(ctx).pop('export'),
                  ),
                  _SheetCircleAction(
                    icon: Icons.delete_outline,
                    label: l10n.moveToTrash,
                    destructive: true,
                    onTap: () => Navigator.of(ctx).pop('trash'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Divider(color: cs.outline.withAlpha(80)),
              const SizedBox(height: 8),
              // Secondary page actions grid
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
                  _ActionChipButton(
                    icon: Icons.crop_outlined,
                    label: l10n.crop,
                    onTap: () => Navigator.of(ctx).pop('crop'),
                  ),
                  _ActionChipButton(
                    icon: Icons.tune,
                    label: l10n.enhance,
                    onTap: () => Navigator.of(ctx).pop('filter'),
                  ),
                  _ActionChipButton(
                    icon: Icons.text_snippet_outlined,
                    label: l10n.ocr,
                    onTap: () => Navigator.of(ctx).pop('ocr'),
                  ),
                  _ActionChipButton(
                    icon: Icons.rotate_right,
                    label: l10n.rotate,
                    onTap: () => Navigator.of(ctx).pop('rotate'),
                  ),
                  _ActionChipButton(
                    icon: Icons.delete_sweep_outlined,
                    label: l10n.delete,
                    onTap: () => Navigator.of(ctx).pop('deletePage'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'add':
        await _addPages(ctrl, doc);
      case 'grid':
        setState(() {
          _manageGridMode = !_manageGridMode;
          _selectedPageIds.clear();
        });
      case 'export':
        if (mounted) ExportSheet.show(context, doc);
      case 'rename':
        final name = await showTextPromptDialog(
          context,
          title: l10n.rename,
          initialValue: doc.title,
          confirmLabel: l10n.save,
          cancelLabel: l10n.cancel,
        );
        if (name != null) await ctrl.renameDocument(doc.id, name);
      case 'crop':
        await _editCrop(ctrl, doc, page);
      case 'filter':
        await _editFilter(ctrl, doc, page);
      case 'ocr':
        if (mounted) {
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => OcrViewerScreen(
                documentId: doc.id,
                pageId: page.id,
                initialText: page.ocrText,
              ),
            ),
          );
        }
      case 'rotate':
        await _rotate90(ctrl, doc, page);
      case 'deletePage':
        await _deleteCurrentPage(ctrl, doc, page);
      case 'trash':
        await ctrl.moveToTrash(doc.id);
        if (mounted) Navigator.of(context).pop();
    }
  }

  Future<void> _showPageEditSheet(
    AppController ctrl,
    ScannedDocument doc,
    ScannedPage page,
    AppLocalizations l10n,
  ) async {
    final cs = Theme.of(context).colorScheme;
    final choice = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  _ActionChipButton(
                    icon: Icons.crop_outlined,
                    label: l10n.crop,
                    onTap: () => Navigator.of(ctx).pop('crop'),
                  ),
                  _ActionChipButton(
                    icon: Icons.tune,
                    label: l10n.enhance,
                    onTap: () => Navigator.of(ctx).pop('filter'),
                  ),
                  _ActionChipButton(
                    icon: Icons.rotate_right,
                    label: l10n.rotate,
                    onTap: () => Navigator.of(ctx).pop('rotate'),
                  ),
                  _ActionChipButton(
                    icon: Icons.draw_outlined,
                    label: l10n.annotate,
                    onTap: () => Navigator.of(ctx).pop('annotate'),
                  ),
                  _ActionChipButton(
                    icon: Icons.delete_outline,
                    label: l10n.delete,
                    onTap: () => Navigator.of(ctx).pop('delete'),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Divider(color: cs.outline.withAlpha(80)),
              ListTile(
                leading: const Icon(Icons.picture_as_pdf_outlined),
                title: Text(l10n.export),
                onTap: () => Navigator.of(ctx).pop('export'),
              ),
            ],
          ),
        ),
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case 'crop':
        await _editCrop(ctrl, doc, page);
      case 'filter':
        await _editFilter(ctrl, doc, page);
      case 'rotate':
        await _rotate90(ctrl, doc, page);
      case 'annotate':
        await _editAnnotations(ctrl, doc, page);
      case 'delete':
        await _deleteCurrentPage(ctrl, doc, page);
      case 'export':
        if (mounted) ExportSheet.show(context, doc);
    }
  }

  Future<void> _deleteCurrentPage(
      AppController ctrl, ScannedDocument doc, ScannedPage page) async {
    final l10n = AppLocalizations.of(context);
    final ok = await showConfirmDialog(
      context,
      title: l10n.delete,
      message: doc.pages.length == 1
          ? l10n.deleteLastPageConfirm
          : l10n.deletePageConfirm(_selectedIndex + 1),
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ctrl.deletePage(doc.id, page.id);
    if (!mounted) return;
    if (_doc(ctrl) == null) {
      Navigator.of(context).pop();
    } else if (_selectedIndex > 0) {
      _jumpToPage(_selectedIndex - 1);
    }
  }

  Future<void> _deleteSelectedPages(
      AppController ctrl, ScannedDocument doc) async {
    if (_selectedPageIds.isEmpty) return;
    final l10n = AppLocalizations.of(context);
    final removingAll = _selectedPageIds.length >= doc.pages.length;
    final ok = await showConfirmDialog(
      context,
      title: l10n.deleteSelected,
      message: removingAll
          ? l10n.deleteLastPageConfirm
          : '${l10n.selectedCount(_selectedPageIds.length)} — ${l10n.delete}?',
      confirmLabel: l10n.delete,
      cancelLabel: l10n.cancel,
      destructive: true,
    );
    if (!ok || !mounted) return;
    await ctrl.deletePages(doc.id, Set<String>.from(_selectedPageIds));
    if (!mounted) return;
    _selectedPageIds.clear();
    if (_doc(ctrl) == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _selectedIndex = 0;
        _manageGridMode = false;
      });
    }
  }

  Widget _buildManagePagesGrid(
      AppController ctrl, ScannedDocument doc, AppLocalizations l10n, ColorScheme cs) {
    return Column(
      children: [
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.all(16),
            gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 170,
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              childAspectRatio: 0.72,
            ),
            itemCount: doc.pages.length,
            itemBuilder: (_, idx) {
              final p = doc.pages[idx];
              final thumb = File(ctrl.paths.thumbnailPath(p.thumbnailFile));
              final checked = _selectedPageIds.contains(p.id);
              return GestureDetector(
                onTap: () {
                  if (_selectedPageIds.isNotEmpty) {
                    setState(() {
                      if (checked) {
                        _selectedPageIds.remove(p.id);
                      } else {
                        _selectedPageIds.add(p.id);
                      }
                    });
                  } else {
                    setState(() => _manageGridMode = false);
                    WidgetsBinding.instance
                        .addPostFrameCallback((_) => _jumpToPage(idx));
                  }
                },
                onLongPress: () => setState(() {
                  if (checked) {
                    _selectedPageIds.remove(p.id);
                  } else {
                    _selectedPageIds.add(p.id);
                  }
                }),
                child: Container(
                  decoration: BoxDecoration(
                    color: cs.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: checked ? cs.primary : cs.outline,
                      width: checked ? 2.4 : 1,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (thumb.existsSync())
                              Image.file(
                                thumb,
                                key: ValueKey('${p.id}_${doc.updatedAt.microsecondsSinceEpoch}'),
                                fit: BoxFit.cover,
                              )
                            else
                              const Center(
                                child: Icon(Icons.description_outlined),
                              ),
                            PositionedDirectional(
                              top: 6,
                              start: 6,
                              child: GestureDetector(
                                onTap: () => setState(() {
                                  if (checked) {
                                    _selectedPageIds.remove(p.id);
                                  } else {
                                    _selectedPageIds.add(p.id);
                                  }
                                }),
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    color: checked
                                        ? cs.primary
                                        : Colors.black54,
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                        color: Colors.white, width: 1.4),
                                  ),
                                  child: checked
                                      ? Icon(Icons.check,
                                          size: 14, color: cs.onPrimary)
                                      : null,
                                ),
                              ),
                            ),
                            PositionedDirectional(
                              top: 6,
                              end: 6,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.black87,
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '${idx + 1}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (doc.pages.length > 1)
                        Container(
                          color: cs.surface,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 4, vertical: 2),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 18,
                                onPressed: idx > 0
                                    ? () => ctrl.reorderPages(
                                        doc.id, idx, idx - 1)
                                    : null,
                                icon: const Icon(Icons.arrow_back),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                iconSize: 18,
                                onPressed: idx < doc.pages.length - 1
                                    ? () => ctrl.reorderPages(
                                        doc.id, idx, idx + 2)
                                    : null,
                                icon: const Icon(Icons.arrow_forward),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (_selectedPageIds.isNotEmpty)
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(top: BorderSide(color: cs.outline)),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Text(
                    l10n.selectedCount(_selectedPageIds.length),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => setState(() => _selectedPageIds.clear()),
                    child: Text(l10n.cancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: cs.error,
                      foregroundColor: cs.onError,
                    ),
                    onPressed: () => _deleteSelectedPages(ctrl, doc),
                    icon: const Icon(Icons.delete_outline, size: 18),
                    label: Text(l10n.deleteSelected),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();
    final doc = _doc(ctrl);

    if (doc == null) {
      return Scaffold(
        appBar: AppBar(),
        body: EmptyState(
          icon: Icons.description_outlined,
          title: l10n.documentNotFound,
        ),
      );
    }

    final page = _currentPage(doc)!;

    return Stack(
      children: [
        Scaffold(
          appBar: AppBar(
            title: GestureDetector(
              onTap: () async {
                final newName = await showTextPromptDialog(
                  context,
                  title: l10n.rename,
                  initialValue: doc.title,
                  confirmLabel: l10n.save,
                  cancelLabel: l10n.cancel,
                );
                if (newName != null) {
                  await ctrl.renameDocument(doc.id, newName);
                }
              },
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          doc.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 16),
                        ),
                        if (doc.isIdCard)
                          Text(
                            '${l10n.idCardLabel} · ${doc.pages.length} ${l10n.pages}',
                            style: TextStyle(
                              fontSize: 11,
                              color: cs.onSurface.withAlpha(155),
                              fontWeight: FontWeight.w400,
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 5),
                  Icon(
                    Icons.edit_outlined,
                    size: 15,
                    color: cs.onSurface.withAlpha(160),
                  ),
                ],
              ),
            ),
            actions: [
              // Prominent 1-tap PDF button
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    minimumSize: const Size(0, 34),
                  ),
                  onPressed: () => ExportSheet.show(context, doc),
                  icon: const Icon(Icons.picture_as_pdf_outlined, size: 16),
                  label: Text(
                    l10n.pdf,
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              IconButton(
                tooltip: l10n.managePages,
                icon: Icon(
                  _manageGridMode
                      ? Icons.view_carousel_outlined
                      : Icons.grid_view_outlined,
                ),
                onPressed: () => setState(() {
                  _manageGridMode = !_manageGridMode;
                  _selectedPageIds.clear();
                }),
              ),
              IconButton(
                tooltip: 'More',
                icon: const Icon(Icons.more_vert),
                onPressed: () => _showDocMoreSheet(ctrl, doc, page, l10n),
              ),
            ],
          ),
          body: _manageGridMode
              ? _buildManagePagesGrid(ctrl, doc, l10n, cs)
              : Column(
                  children: [
                    // Smooth swipeable PageView.builder with floating 1/N badge
                    Expanded(
                      child: Stack(
                        children: [
                          Container(
                            width: double.infinity,
                            color: Theme.of(context).scaffoldBackgroundColor,
                            child: PageView.builder(
                              controller: _pageController,
                              itemCount: doc.pages.length,
                              onPageChanged: (idx) =>
                                  setState(() => _selectedIndex = idx),
                              itemBuilder: (_, idx) {
                                final pg = doc.pages[idx];
                                final file = File(
                                    ctrl.paths.processedPath(pg.processedFile));
                                return Padding(
                                  padding: const EdgeInsets.all(12),
                                  child: InteractiveViewer(
                                    minScale: 1.0,
                                    maxScale: 5.0,
                                    child: Center(
                                      child: file.existsSync()
                                          ? Image.file(
                                              file,
                                              key: ValueKey(
                                                '${pg.id}_${pg.processedFile}_${doc.updatedAt.microsecondsSinceEpoch}',
                                              ),
                                              fit: BoxFit.contain,
                                            )
                                          : const Icon(
                                              Icons.broken_image_outlined,
                                              size: 48,
                                            ),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          PositionedDirectional(
                            top: 12,
                            start: 14,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.black.withAlpha(175),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '${_selectedIndex + 1}/${doc.pages.length}',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Drag-and-drop reorderable thumbnail strip synced with PageView
                    if (doc.pages.length > 1)
                      Container(
                        height: 82,
                        decoration: BoxDecoration(
                          color: cs.surface,
                          border: Border(top: BorderSide(color: cs.outline)),
                        ),
                        child: ReorderableListView.builder(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 8),
                          itemCount: doc.pages.length,
                          buildDefaultDragHandles: true,
                          onReorderItem: (oldIdx, newIdx) async {
                            final rawIdx = newIdx > oldIdx ? newIdx + 1 : newIdx;
                            await ctrl.reorderPages(doc.id, oldIdx, rawIdx);
                            _jumpToPage(newIdx);
                          },
                          itemBuilder: (_, idx) {
                            final p = doc.pages[idx];
                            final thumb =
                                File(ctrl.paths.thumbnailPath(p.thumbnailFile));
                            final isSel = idx == _selectedIndex;
                            return GestureDetector(
                              key: ValueKey(p.id),
                              onTap: () => _jumpToPage(idx),
                              child: Container(
                                width: 52,
                                margin: const EdgeInsets.only(right: 8),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: isSel ? cs.primary : cs.outline,
                                    width: isSel ? 2.2 : 1,
                                  ),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    if (thumb.existsSync())
                                      Image.file(
                                        thumb,
                                        key: ValueKey(
                                            '${p.id}_t_${doc.updatedAt.microsecondsSinceEpoch}'),
                                        fit: BoxFit.cover,
                                      )
                                    else
                                      const Icon(
                                          Icons.insert_drive_file_outlined,
                                          size: 18),
                                    PositionedDirectional(
                                      bottom: 2,
                                      end: 2,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 4, vertical: 1),
                                        decoration: BoxDecoration(
                                          color: Colors.black87,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          '${idx + 1}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 9.5,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    // Clean 5-button fixed bottom bar (Add · Edit · Share · OCR · Sign)
                    Container(
                      decoration: BoxDecoration(
                        color: cs.surface,
                        border: Border(top: BorderSide(color: cs.outline)),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 6),
                          child: Row(
                            children: [
                              Expanded(
                                child: _ActionChipButton(
                                  icon: Icons.add_a_photo_outlined,
                                  label: l10n.addPage,
                                  onTap: () => _addPages(ctrl, doc),
                                ),
                              ),
                              Expanded(
                                child: _ActionChipButton(
                                  icon: Icons.edit_note_outlined,
                                  label: l10n.edit,
                                  onTap: () => _showPageEditSheet(ctrl, doc, page, l10n),
                                ),
                              ),
                              Expanded(
                                child: _ActionChipButton(
                                  icon: Icons.ios_share_outlined,
                                  label: l10n.share,
                                  onTap: () => ExportSheet.show(context, doc),
                                ),
                              ),
                              Expanded(
                                child: _ActionChipButton(
                                  icon: Icons.text_snippet_outlined,
                                  label: l10n.ocr,
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => OcrViewerScreen(
                                        documentId: doc.id,
                                        pageId: page.id,
                                        initialText: page.ocrText,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              Expanded(
                                child: _ActionChipButton(
                                  icon: Icons.draw_outlined,
                                  label: l10n.signTool,
                                  onTap: () => _editAnnotations(ctrl, doc, page),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
        ),
        if (ctrl.isBusy)
          Container(
            color: Colors.black54,
            child: Center(
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(ctrl.busyMessage ?? 'Working…'),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _SheetCircleAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  const _SheetCircleAction({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = destructive ? cs.error : cs.onSurface;
    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: SizedBox(
        width: 72,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: cs.surfaceContainerHighest,
                border: Border.all(color: cs.outline.withAlpha(110)),
              ),
              child: Icon(icon, size: 21, color: fg),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11, color: fg),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ActionChipButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 21, color: cs.onSurface),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(fontSize: 11.5, color: cs.onSurface),
            ),
          ],
        ),
      ),
    );
  }
}
