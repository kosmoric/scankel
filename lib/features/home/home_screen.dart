import 'dart:io';
import 'dart:ui' show lerpDouble;
import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../../core/capture/media_picker.dart';
import '../../core/capture/smart_scanner_service.dart';
import '../../core/constants/app_constants.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../core/state/app_controller.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/widgets/empty_state.dart';
import '../../ui/widgets/glass_surface.dart';
import '../../ui/widgets/scankel_logo.dart';
import '../../ui/widgets/tool_icon.dart';
import '../capture/camera_scan_screen.dart';
import '../capture/capture_review_screen.dart';
import '../capture/id_card_flow_screen.dart';
import '../document/document_detail_screen.dart';
import '../document/export_sheet.dart';
import '../document/ocr_viewer_screen.dart';
import '../editor/signature_pad_screen.dart';
import '../pdf_tools/pdf_tools_screen.dart';
import '../settings/settings_screen.dart';
import 'tools_hub_screen.dart';
import 'trash_screen.dart';

/// Main Scankel shell:
/// - **Mobile (`<820px`)**: Floating smoked-glass expanding-pill bottom dock (`Home | Files | Tools | Settings`)
///   in Kosmoric monochrome branding:
///   - `Home`: Search bar + 4×2 circular Quick Tools grid + elevated rounded `Recents` sheet
///     with minimalist paper empty state, monochrome `Scan new docs` button, & glass-halo camera FAB.
///   - `Files`: Full library with folder pills, List/Grid toggle, sort, Trash, & Multi-Select batch bar.
///   - `Tools`: Categorized on-device tool hub.
///   - `Settings`: Theme, RTL languages, defaults, signatures, storage & Kosmoric About.
/// - **Desktop (`>=820px`)**: Collapsible floating smoked-glass sidebar + full library workspace with drag-and-drop import.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final TextEditingController _searchCtrl = TextEditingController();
  bool _dragging = false;
  bool _isListView = true;
  bool _sidebarCollapsed = false;
  int _tabIndex = 0; // 0=Home, 1=Files, 2=Tools, 3=Settings
  final Set<String> _selectedIds = {};

  final GlobalKey _mobileNavStackKey = GlobalKey();
  final List<GlobalKey> _mobileNavItemKeys =
      List<GlobalKey>.generate(4, (_) => GlobalKey());

  final GlobalKey _sidebarStackKey = GlobalKey();
  final List<GlobalKey> _sidebarItemKeys = <GlobalKey>[];

  bool get _inSelectionMode => _selectedIds.isNotEmpty;

  void _ensureSidebarKeys(int count) {
    while (_sidebarItemKeys.length < count) {
      _sidebarItemKeys.add(GlobalKey());
    }
    if (_sidebarItemKeys.length > count) {
      _sidebarItemKeys.removeRange(count, _sidebarItemKeys.length);
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Primary scan action:
  /// - Android & Windows: Immediately opens Scankel's own fast camera
  ///   (native LiteRT corner tracking + instant single-pass perspective crop
  ///   & Enhance in CaptureReviewScreen — zero extra "Discard / Next" screens!).
  /// - Optional Google ML Kit scanner can still be invoked via `useGoogleScanner: true`.
  Future<void> _handleScan({
    bool forceManualCamera = false,
    bool useGoogleScanner = false,
    bool initialBatchMode = false,
  }) async {
    if (Platform.isLinux && !forceManualCamera) {
      await _handleImportImages();
      return;
    }

    final ctrl = context.read<AppController>();
    final l10n = AppLocalizations.of(context);
    final autoCap = ctrl.settings.autoCaptureEnabled;
    String? fallbackNotice;

    if (useGoogleScanner && SmartScannerService.isSupportedPlatform) {
      final outcome = await SmartScannerService.scan(
        pageLimit: 50,
        allowGalleryImport: true,
      );
      if (!mounted) return;
      if (outcome is SmartScanSuccess) {
        final reviewed = await Navigator.of(context).push<CaptureReviewResult>(
          MaterialPageRoute(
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
      if (outcome is SmartScanCancelled) {
        return;
      }
      if (outcome is SmartScanUnavailable) {
        fallbackNotice =
            '${l10n.smartAiScan} unavailable (${outcome.reason}) — ${l10n.manualCamera}.';
      }
    }

    final reviewed = await Navigator.of(context).push<CaptureReviewResult>(
      SmoothFadeSlideRoute<CaptureReviewResult>(
        builder: (_) => CameraScanScreen(
          initialAutoCapture: autoCap,
          noticeMessage: fallbackNotice,
          openReviewDirectly: true,
          initialBatchMode: initialBatchMode,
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
  }

  Future<void> _handleImportImages() async {
    final files = await MediaPicker.pickImages(multiple: true);
    if (files.isEmpty || !mounted) return;
    await _importPaths(files.map((f) => f.path).toList());
  }

  Future<void> _handleImportPdf() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: AppConstants.supportedPdfExtensions,
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    await _importPaths([path]);
  }

  Future<void> _handleImportAny() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: [
        ...AppConstants.supportedImageExtensions,
        ...AppConstants.supportedPdfExtensions,
      ],
    );
    if (files.isEmpty || !mounted) return;
    await _importPaths(files.map((f) => f.path).whereType<String>().toList());
  }

  Future<void> _handleQuickExtractText() async {
    final file = await MediaPicker.pickSingleImage();
    if (file == null || !mounted) return;
    final ctrl = context.read<AppController>();
    final bytes = await file.readAsBytes();
    final doc = await ctrl.createDocumentFromImages(images: [bytes]);
    if (!mounted || doc.pages.isEmpty) return;
    Navigator.of(context).push(
      SmoothFadeSlideRoute(
        builder: (_) => OcrViewerScreen(
          documentId: doc.id,
          pageId: doc.pages.first.id,
          initialText: '',
        ),
      ),
    );
  }

  Future<void> _importPaths(List<String> filePaths) async {
    final ctrl = context.read<AppController>();
    final imageBytes = <Uint8List>[];
    final pdfFiles = <File>[];

    for (final fp in filePaths) {
      final ext = p.extension(fp).toLowerCase().replaceFirst('.', '');
      final f = File(fp);
      if (!await f.exists()) continue;
      if (ext == 'pdf') {
        pdfFiles.add(f);
      } else if (AppConstants.supportedImageExtensions.contains(ext)) {
        imageBytes.add(await f.readAsBytes());
      }
    }

    if (imageBytes.isEmpty && pdfFiles.isEmpty) return;

    ScannedDocument? lastOpened;
    try {
      if (imageBytes.isNotEmpty) {
        lastOpened = await ctrl.createDocumentFromImages(images: imageBytes);
      }
      for (final pdf in pdfFiles) {
        lastOpened = await ctrl.importPdfAsDocument(pdf);
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
      return;
    }

    if (lastOpened != null && mounted) {
      Navigator.of(context).push(
        SmoothFadeSlideRoute(
          builder: (_) => DocumentDetailScreen(documentId: lastOpened!.id),
        ),
      );
    }
  }

  Future<void> _createFolder() async {
    final l10n = AppLocalizations.of(context);
    final name = await showTextPromptDialog(
      context,
      title: l10n.newFolder,
      hintText: l10n.folderNameHint,
      confirmLabel: l10n.create,
      cancelLabel: l10n.cancel,
    );
    if (name == null || !mounted) return;
    await context.read<AppController>().createFolder(name);
  }

  Future<void> _showFolderActions(FolderItem folder) async {
    final ctrl = context.read<AppController>();
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => KosmoricGlass(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: Text(l10n.rename),
                onTap: () => Navigator.of(ctx).pop('rename'),
              ),
              ListTile(
                leading: Icon(Icons.delete_outline, color: cs.error),
                title: Text(l10n.delete, style: TextStyle(color: cs.error)),
                onTap: () => Navigator.of(ctx).pop('delete'),
              ),
            ],
          ),
        ),
      ),
    );
    if (action == 'rename' && mounted) {
      final newName = await showTextPromptDialog(
        context,
        title: l10n.rename,
        initialValue: folder.name,
        confirmLabel: l10n.save,
        cancelLabel: l10n.cancel,
      );
      if (newName != null) {
        await ctrl.renameFolder(folder.id, newName);
      }
    } else if (action == 'delete' && mounted) {
      await ctrl.deleteFolder(folder.id);
    }
  }

  Future<String?> _pickFolderDialog({String? currentFolderId}) async {
    final ctrl = context.read<AppController>();
    final l10n = AppLocalizations.of(context);
    return showModalBottomSheet<String?>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => KosmoricGlass(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.folder_off_outlined),
                title: Text(l10n.rootFolder),
                trailing: currentFolderId == null && !_inSelectionMode
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.of(ctx).pop('__ROOT__'),
              ),
              ...ctrl.folders.map((folder) => ListTile(
                    leading: const Icon(Icons.folder_outlined),
                    title: Text(folder.name),
                    trailing: currentFolderId == folder.id
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () => Navigator.of(ctx).pop(folder.id),
                  )),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showMoveFolderSheet(ScannedDocument doc) async {
    final ctrl = context.read<AppController>();
    final selected = await _pickFolderDialog(currentFolderId: doc.folderId);
    if (selected == null) return;
    await ctrl.moveDocumentToFolder(
      doc.id,
      selected == '__ROOT__' ? null : selected,
    );
  }

  void _toggleSelection(String id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  Future<void> _batchMove(AppController ctrl) async {
    final selected = await _pickFolderDialog();
    if (selected == null) return;
    await ctrl.moveDocumentsToFolder(
      Set<String>.from(_selectedIds),
      selected == '__ROOT__' ? null : selected,
    );
    if (!mounted) return;
    setState(() => _selectedIds.clear());
  }

  Future<void> _batchMerge(AppController ctrl) async {
    if (_selectedIds.length < 2) return;
    final ids = _selectedIds.toList();
    setState(() => _selectedIds.clear());
    final merged = await ctrl.mergeDocumentsIntoNew(ids);
    if (merged != null && mounted) {
      Navigator.of(context).push(
        SmoothFadeSlideRoute(
          builder: (_) => DocumentDetailScreen(documentId: merged.id),
        ),
      );
    }
  }

  Future<void> _batchTrash(AppController ctrl) async {
    final ids = Set<String>.from(_selectedIds);
    await ctrl.moveDocumentsToTrash(ids);
    if (!mounted) return;
    setState(() => _selectedIds.clear());
  }

  PopupMenuButton<String> _buildDocMenu(
      ScannedDocument doc, AppController ctrl, AppLocalizations l10n) {
    return PopupMenuButton<String>(
      iconSize: 18,
      padding: EdgeInsets.zero,
      onSelected: (value) async {
        if (value == 'export') {
          await ExportSheet.show(context, doc);
        } else if (value == 'rename') {
          final name = await showTextPromptDialog(
            context,
            title: l10n.rename,
            initialValue: doc.title,
            confirmLabel: l10n.save,
            cancelLabel: l10n.cancel,
          );
          if (name != null) {
            await ctrl.renameDocument(doc.id, name);
          }
        } else if (value == 'move') {
          await _showMoveFolderSheet(doc);
        } else if (value == 'trash') {
          await ctrl.moveToTrash(doc.id);
        }
      },
      itemBuilder: (_) => [
        PopupMenuItem(value: 'export', child: Text(l10n.export)),
        PopupMenuItem(value: 'rename', child: Text(l10n.rename)),
        PopupMenuItem(value: 'move', child: Text(l10n.moveToFolder)),
        PopupMenuItem(value: 'trash', child: Text(l10n.moveToTrash)),
      ],
    );
  }

  /// 4×2 circular quick-tools grid matching the reference scanner layout.
  Widget _buildCircularQuickToolsGrid(
    AppLocalizations l10n,
    ColorScheme cs, {
    required bool isMobile,
  }) {
    final items = [
      (
        ToolIconKind.smartScan,
        l10n.smartScan,
        () => _handleScan(),
      ),
      (
        ToolIconKind.pdfTools,
        l10n.pdfTools,
        () => Navigator.of(context).push(
              SmoothFadeSlideRoute(builder: (_) => const PdfToolsScreen()),
            ),
      ),
      (
        ToolIconKind.importImages,
        l10n.importImages,
        _handleImportImages,
      ),
      (
        ToolIconKind.importFiles,
        l10n.importPdf,
        _handleImportPdf,
      ),
      (
        ToolIconKind.idCard,
        l10n.idCardMode,
        () => Navigator.of(context).push(
              SmoothFadeSlideRoute(builder: (_) => const IdCardFlowScreen()),
            ),
      ),
      (
        ToolIconKind.extractText,
        l10n.extractTextShort,
        _handleQuickExtractText,
      ),
      (
        ToolIconKind.signature,
        l10n.signature,
        () => Navigator.of(context).push(
              SmoothFadeSlideRoute(builder: (_) => const SignaturePadScreen()),
            ),
      ),
      (
        ToolIconKind.allTools,
        l10n.allTools,
        () {
          if (isMobile) {
            HapticFeedback.selectionClick();
            setState(() => _tabIndex = 2);
          } else {
            Navigator.of(context).push(
              SmoothFadeSlideRoute(
                builder: (_) => ToolsHubScreen(
                  onSmartScan: () => _handleScan(),
                  onManualCamera: () => _handleScan(forceManualCamera: true),
                  onImportImages: _handleImportImages,
                  onImportPdf: _handleImportPdf,
                  onImportFiles: _handleImportAny,
                  onExtractText: _handleQuickExtractText,
                  onBatchScan: () => _handleScan(initialBatchMode: true),
                ),
              ),
            );
          }
        },
      ),
    ];

    if (!isMobile) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
        child: Wrap(
          spacing: 14,
          runSpacing: 10,
          children: items.map((entry) {
            final (kind, label, onTap) = entry;
            return TactileScale(
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: onTap,
                child: SizedBox(
                  width: 82,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ToolIconCircle(
                          kind: kind,
                          circleSize: 42,
                          iconSize: 21,
                        ),
                        const SizedBox(height: 5),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                            color: cs.onSurface.withAlpha(230),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
      );
    }

    Widget buildGridCell((ToolIconKind, String, VoidCallback) entry) {
      final (kind, label, onTap) = entry;
      return Expanded(
        child: TactileScale(
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ToolIconCircle(
                    kind: kind,
                    circleSize: 44,
                    iconSize: 22,
                  ),
                  const SizedBox(height: 5),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 11.2,
                      fontWeight: FontWeight.w500,
                      color: cs.onSurface.withAlpha(232),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(6, 2, 6, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(children: items.take(4).map(buildGridCell).toList()),
          const SizedBox(height: 4),
          Row(children: items.skip(4).take(4).map(buildGridCell).toList()),
        ],
      ),
    );
  }

  Widget _buildDocListTile(
    ScannedDocument doc,
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
    DateFormat dateFmt, {
    bool allowSelection = true,
  }) {
    final thumbFile = doc.pages.isNotEmpty
        ? File(ctrl.paths.thumbnailPath(doc.pages.first.thumbnailFile))
        : null;
    final isSel = allowSelection && _selectedIds.contains(doc.id);

    return TactileScale(
      pressedScale: 0.985,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: () {
          if (allowSelection && _inSelectionMode) {
            _toggleSelection(doc.id);
          } else {
            Navigator.of(context).push(
              SmoothFadeSlideRoute(
                builder: (_) => DocumentDetailScreen(documentId: doc.id),
              ),
            );
          }
        },
        onLongPress: allowSelection ? () => _toggleSelection(doc.id) : null,
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: cs.surfaceContainerLow,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: isSel ? cs.primary : cs.outline,
            width: isSel ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          children: [
            if (allowSelection && _inSelectionMode)
              Padding(
                padding: const EdgeInsetsDirectional.only(end: 10),
                child: Icon(
                  isSel ? Icons.check_circle : Icons.radio_button_unchecked,
                  color: isSel
                      ? cs.primary
                      : cs.onSurface.withAlpha(130),
                ),
              ),
            Container(
              width: 52,
              height: 68,
              decoration: BoxDecoration(
                color: Theme.of(context).scaffoldBackgroundColor,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: cs.outline),
              ),
              clipBehavior: Clip.antiAlias,
              child: (thumbFile != null && thumbFile.existsSync())
                  ? Image.file(
                      thumbFile,
                      key: ValueKey(
                          '${doc.id}_l_${doc.updatedAt.microsecondsSinceEpoch}'),
                      fit: BoxFit.cover,
                    )
                  : const Icon(Icons.description_outlined, size: 22),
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
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(
                        dateFmt.format(doc.updatedAt),
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.onSurface.withAlpha(150),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: cs.onSurface.withAlpha(22),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          doc.isIdCard
                              ? 'ID'
                              : '${doc.pages.length} ${doc.pages.length == 1 ? l10n.pageSingle : l10n.pages}',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: cs.onSurface.withAlpha(215),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            if (!(allowSelection && _inSelectionMode)) ...[
              IconButton(
                tooltip: l10n.share,
                icon: const Icon(Icons.ios_share_outlined, size: 19),
                onPressed: () => ExportSheet.show(context, doc),
              ),
              _buildDocMenu(doc, ctrl, l10n),
            ],
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildDocGrid(
    List<ScannedDocument> docs,
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
    DateFormat dateFmt, {
    required bool isWide,
  }) {
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(16, 4, 16, isWide ? 48 : 160),
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: isWide ? 220 : 195,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 0.76,
      ),
      itemCount: docs.length,
      itemBuilder: (_, idx) {
        final doc = docs[idx];
        final thumbFile = doc.pages.isNotEmpty
            ? File(ctrl.paths.thumbnailPath(doc.pages.first.thumbnailFile))
            : null;
        final isSel = _selectedIds.contains(doc.id);

        return TactileScale(
          pressedScale: 0.98,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              if (_inSelectionMode) {
                _toggleSelection(doc.id);
              } else {
                Navigator.of(context).push(
                  SmoothFadeSlideRoute(
                    builder: (_) => DocumentDetailScreen(documentId: doc.id),
                  ),
                );
              }
            },
            onLongPress: () => _toggleSelection(doc.id),
          child: Card(
            margin: EdgeInsets.zero,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(
                color: isSel ? cs.primary : cs.outline,
                width: isSel ? 2.2 : 1.0,
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    color: Theme.of(context).scaffoldBackgroundColor,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (thumbFile != null && thumbFile.existsSync())
                          Image.file(
                            thumbFile,
                            key: ValueKey(
                                '${doc.id}_${doc.updatedAt.microsecondsSinceEpoch}'),
                            fit: BoxFit.cover,
                          )
                        else
                          const Center(
                            child: Icon(Icons.description_outlined, size: 32),
                          ),
                        if (_inSelectionMode)
                          PositionedDirectional(
                            top: 8,
                            start: 8,
                            child: Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: isSel
                                    ? cs.primary
                                    : Colors.black54,
                                shape: BoxShape.circle,
                                border: Border.all(
                                    color: Colors.white, width: 1.5),
                              ),
                              child: isSel
                                  ? Icon(Icons.check,
                                      size: 14, color: cs.onPrimary)
                                  : null,
                            ),
                          ),
                        PositionedDirectional(
                          top: 8,
                          end: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.black.withAlpha(185),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              doc.isIdCard ? 'ID' : '${doc.pages.length}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(10, 8, 4, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              doc.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              dateFmt.format(doc.updatedAt),
                              style: TextStyle(
                                fontSize: 11,
                                color: cs.onSurface.withAlpha(140),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (!_inSelectionMode) _buildDocMenu(doc, ctrl, l10n),
                    ],
                  ),
                ),
              ],
            ),
          ),
          ),
        );
      },
    );
  }

  DateFormat _safeDateFormat(String localeCode) {
    final tag = switch (localeCode) {
      'ar' => 'ar',
      'ckb' => 'ar',
      _ => 'en',
    };
    try {
      return DateFormat.yMMMd(tag);
    } catch (_) {
      return DateFormat.yMMMd();
    }
  }

  /// Mobile Tab 0: Clean scanner Home matching the reference screenshot.
  Widget _buildMobileHomeTab(
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    final recentDocs = ctrl.repository.queryDocuments(
      searchQuery: _searchCtrl.text,
      sort: SortOption.dateDesc,
    );
    final dateFmt = _safeDateFormat(l10n.locale.languageCode);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return SafeArea(
      bottom: false,
      child: Column(
        children: [
          // Single compact top row: [Logo] [Search (38px)] [Trash]
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
            child: Row(
              children: [
                const ScankelLogo(size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _searchCtrl,
                      textAlignVertical: TextAlignVertical.center,
                      style: const TextStyle(fontSize: 14.5),
                      onChanged: (v) {
                        ctrl.setSearchQuery(v);
                        setState(() {});
                      },
                      decoration: InputDecoration(
                        isDense: true,
                        filled: true,
                        fillColor: isDark
                            ? const Color(0xFF1F1F23)
                            : const Color(0xFFF2F2F5),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 0),
                        hintText: l10n.searchShort,
                        hintStyle: TextStyle(
                          fontSize: 14.5,
                          color: cs.onSurface.withAlpha(140),
                        ),
                        prefixIcon: Icon(
                          Icons.search,
                          size: 19,
                          color: cs.onSurface.withAlpha(165),
                        ),
                        prefixIconConstraints: const BoxConstraints(
                          minWidth: 36,
                          minHeight: 36,
                        ),
                        suffixIcon: _searchCtrl.text.isNotEmpty
                            ? IconButton(
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(
                                  minWidth: 32,
                                  minHeight: 32,
                                ),
                                icon: const Icon(Icons.close, size: 16),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  ctrl.setSearchQuery('');
                                  setState(() {});
                                },
                              )
                            : null,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: isDark
                                ? const Color(0xFF2B2B30)
                                : cs.outline,
                            width: 0.8,
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: isDark
                                ? const Color(0xFF2B2B30)
                                : cs.outline,
                            width: 0.8,
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide(
                            color: cs.primary,
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  tooltip: l10n.trash,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(
                    minWidth: 38,
                    minHeight: 38,
                  ),
                  icon: const Icon(Icons.delete_outline, size: 22),
                  onPressed: () => Navigator.of(context).push(
                    SmoothFadeSlideRoute(builder: (_) => const TrashScreen()),
                  ),
                ),
              ],
            ),
          ),
          // 4x2 Circular Quick Tools Grid
          _buildCircularQuickToolsGrid(l10n, cs, isMobile: true),
          // Elevated rounded Recents sheet
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: isDark ? AppTheme.darkPanel : AppTheme.lightPanel,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(
                  top: BorderSide(color: cs.outline, width: 1),
                ),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 12, 6),
                    child: Row(
                      children: [
                        Text(
                          l10n.recents,
                          style: const TextStyle(
                            fontSize: 19,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.2,
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () {
                            HapticFeedback.selectionClick();
                            setState(() => _tabIndex = 1);
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                l10n.viewAll,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  color: cs.onSurface.withAlpha(175),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right,
                                size: 18,
                                color: cs.onSurface.withAlpha(175),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: recentDocs.isEmpty
                        ? Center(
                            child: SingleChildScrollView(
                              padding:
                                  EdgeInsets.only(bottom: 92 + bottomInset),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const _DashedPaperIllustration(),
                                  const SizedBox(height: 18),
                                  Text(
                                    l10n.noRecentFiles,
                                    style: TextStyle(
                                      fontSize: 15,
                                      color: cs.onSurface.withAlpha(155),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: cs.primary,
                                      backgroundColor: Colors.transparent,
                                      side: BorderSide(
                                        color: cs.primary,
                                        width: 1.3,
                                      ),
                                      shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 26,
                                        vertical: 12,
                                      ),
                                    ),
                                    onPressed: () => _handleScan(),
                                    child: Text(
                                      l10n.scanNewDocs,
                                      style: const TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 160),
                            itemCount: recentDocs.length > 15
                                ? 15
                                : recentDocs.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(height: 10),
                            itemBuilder: (_, idx) => _buildDocListTile(
                              recentDocs[idx],
                              ctrl,
                              l10n,
                              cs,
                              dateFmt,
                              allowSelection: false,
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

  /// Mobile Tab 1: Full Files manager with folder pills, search, List/Grid, sort & multi-select.
  Widget _buildMobileFilesTab(
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    final docs = ctrl.visibleDocuments;
    final dateFmt = _safeDateFormat(l10n.locale.languageCode);
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      appBar: _inSelectionMode
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _selectedIds.clear()),
              ),
              title: Text(l10n.selectedCount(_selectedIds.length)),
              actions: [
                TextButton(
                  onPressed: () => setState(() {
                    if (_selectedIds.length == docs.length) {
                      _selectedIds.clear();
                    } else {
                      _selectedIds
                        ..clear()
                        ..addAll(docs.map((d) => d.id));
                    }
                  }),
                  child: Text(l10n.selectAll),
                ),
              ],
            )
          : AppBar(
              title: Text(l10n.tabFiles),
              actions: [
                IconButton(
                  tooltip: l10n.newFolder,
                  icon: const Icon(Icons.create_new_folder_outlined),
                  onPressed: _createFolder,
                ),
                IconButton(
                  tooltip: l10n.trash,
                  icon: const Icon(Icons.delete_outline),
                  onPressed: () => Navigator.of(context).push(
                    SmoothFadeSlideRoute(builder: (_) => const TrashScreen()),
                  ),
                ),
              ],
            ),
      body: Column(
        children: [
          // Compact search bar matching Home (fixes "Search documents o..." truncation)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SizedBox(
              height: 38,
              child: TextField(
                controller: _searchCtrl,
                textAlignVertical: TextAlignVertical.center,
                style: const TextStyle(fontSize: 14.5),
                onChanged: (v) {
                  ctrl.setSearchQuery(v);
                  setState(() {});
                },
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: Theme.of(context).brightness == Brightness.dark
                      ? const Color(0xFF1F1F23)
                      : const Color(0xFFF2F2F5),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
                  hintText: l10n.searchShort,
                  hintStyle: TextStyle(
                    fontSize: 14.5,
                    color: cs.onSurface.withAlpha(140),
                  ),
                  prefixIcon: Icon(
                    Icons.search,
                    size: 19,
                    color: cs.onSurface.withAlpha(165),
                  ),
                  prefixIconConstraints: const BoxConstraints(
                    minWidth: 36,
                    minHeight: 36,
                  ),
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(
                            minWidth: 32,
                            minHeight: 32,
                          ),
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () {
                            _searchCtrl.clear();
                            ctrl.setSearchQuery('');
                            setState(() {});
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF2B2B30)
                          : cs.outline,
                      width: 0.8,
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: Theme.of(context).brightness == Brightness.dark
                          ? const Color(0xFF2B2B30)
                          : cs.outline,
                      width: 0.8,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: cs.primary,
                      width: 1.2,
                    ),
                  ),
                ),
              ),
            ),
          ),
          // 3 quick-action cards: Import Files | Import Images | Create Folder
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Row(
              children: [
                Expanded(
                  child: _FilesActionTile(
                    icon: const ToolIcon(
                        kind: ToolIconKind.importFiles, size: 24),
                    label: l10n.importAllFiles,
                    onTap: _handleImportAny,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _FilesActionTile(
                    icon: const ToolIcon(
                        kind: ToolIconKind.importImages, size: 24),
                    label: l10n.importImages,
                    onTap: _handleImportImages,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: _FilesActionTile(
                    icon: Icon(
                      Icons.create_new_folder_rounded,
                      size: 25,
                      color: cs.primary,
                    ),
                    label: l10n.newFolder,
                    onTap: _createFolder,
                  ),
                ),
              ],
            ),
          ),
          // Folder pills row + clean inline Sort & Grid/List icons
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        Padding(
                          padding: const EdgeInsetsDirectional.only(end: 8),
                          child: ChoiceChip(
                            label: Text(l10n.allDocuments),
                            selected: ctrl.activeFolderId == null,
                            showCheckmark: false,
                            onSelected: (_) => ctrl.setActiveFolder(null),
                          ),
                        ),
                        ...ctrl.folders.map((folder) => Padding(
                              padding: const EdgeInsetsDirectional.only(end: 8),
                              child: GestureDetector(
                                onLongPress: () => _showFolderActions(folder),
                                child: ChoiceChip(
                                  avatar: const Icon(Icons.folder_outlined,
                                      size: 15),
                                  label: Text(
                                    '${folder.name} (${ctrl.countInFolder(folder.id)})',
                                  ),
                                  selected: ctrl.activeFolderId == folder.id,
                                  showCheckmark: false,
                                  onSelected: (_) =>
                                      ctrl.setActiveFolder(folder.id),
                                ),
                              ),
                            )),
                      ],
                    ),
                  ),
                ),
                PopupMenuButton<SortOption>(
                  tooltip: l10n.sort,
                  initialValue: ctrl.settings.sortOption,
                  onSelected: ctrl.setSortOption,
                  icon: const Icon(Icons.sort, size: 21),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                        value: SortOption.dateDesc,
                        child: Text(l10n.sortNewest)),
                    PopupMenuItem(
                        value: SortOption.dateAsc,
                        child: Text(l10n.sortOldest)),
                    PopupMenuItem(
                        value: SortOption.nameAsc,
                        child: Text(l10n.sortNameAsc)),
                    PopupMenuItem(
                        value: SortOption.nameDesc,
                        child: Text(l10n.sortNameDesc)),
                  ],
                ),
                IconButton(
                  tooltip: _isListView ? l10n.gridView : l10n.listView,
                  onPressed: () => setState(() => _isListView = !_isListView),
                  icon: Icon(
                    _isListView
                        ? Icons.grid_view_outlined
                        : Icons.view_list_outlined,
                    size: 21,
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: docs.isEmpty
                ? Padding(
                    padding: EdgeInsets.only(bottom: 112 + bottomInset),
                    child: EmptyState(
                      icon: Icons.folder_open_outlined,
                      title: l10n.noDocuments,
                      subtitle: l10n.noDocumentsSub,
                      action: OutlinedButton(
                        onPressed: () => _handleScan(),
                        child: Text(l10n.scanNewDocs),
                      ),
                    ),
                  )
                : _isListView
                    ? ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 160),
                        itemCount: docs.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 10),
                        itemBuilder: (_, idx) => _buildDocListTile(
                          docs[idx],
                          ctrl,
                          l10n,
                          cs,
                          dateFmt,
                        ),
                      )
                    : _buildDocGrid(
                        docs,
                        ctrl,
                        l10n,
                        cs,
                        dateFmt,
                        isWide: false,
                      ),
          ),
          if (_inSelectionMode)
            _buildBatchActionBar(ctrl, l10n, cs),
        ],
      ),
    );
  }

  Widget _buildBatchActionBar(
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    return KosmoricGlass(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _batchMove(ctrl),
                icon: const Icon(Icons.drive_file_move_outlined, size: 18),
                label: Text(l10n.move),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed:
                    _selectedIds.length >= 2 ? () => _batchMerge(ctrl) : null,
                icon: const Icon(Icons.call_merge_outlined, size: 18),
                label: Text(l10n.merge),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              tooltip: l10n.moveToTrash,
              icon: Icon(Icons.delete_outline, color: cs.error),
              onPressed: () => _batchTrash(ctrl),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCircularCameraFab(AppLocalizations l10n) {
    final cs = Theme.of(context).colorScheme;
    final onTap =
        Platform.isLinux ? _handleImportAny : () => _handleScan();
    final tip = Platform.isLinux ? l10n.importFiles : l10n.smartScan;

    return Tooltip(
      message: tip,
      child: TactileScale(
        pressedScale: 0.93,
        child: KosmoricGlass(
          borderRadius: BorderRadius.circular(999),
          padding: const EdgeInsets.all(4.5),
          blurSigma: 12,
          child: Material(
            color: cs.primary,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: SizedBox(
                width: 54,
                height: 54,
                child: Icon(
                  Platform.isLinux
                      ? Icons.upload_file_outlined
                      : Icons.camera_alt_rounded,
                  size: 25,
                  color: cs.onPrimary,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCollapsibleSidebar(
    BuildContext context,
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    _ensureSidebarKeys(1 + ctrl.folders.length);
    int activeIdx = 0;
    if (ctrl.activeFolderId != null) {
      final fIdx =
          ctrl.folders.indexWhere((f) => f.id == ctrl.activeFolderId);
      if (fIdx >= 0) activeIdx = 1 + fIdx;
    }

    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final expandForward = isRtl ? !_sidebarCollapsed : _sidebarCollapsed;
    final toggleIcon = expandForward
        ? Icons.chevron_right_rounded
        : Icons.chevron_left_rounded;

    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: _sidebarCollapsed ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      builder: (context, t, _) {
        final width = lerpDouble(236.0, 72.0, t)!;
        final radius = lerpDouble(18.0, 28.0, t)!;
        final compact = t > 0.45;
        final textOpacity = (1.0 - (t / 0.45)).clamp(0.0, 1.0);

        return SizedBox(
          width: width + 24,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned.fill(
                child: Padding(
                  padding: const EdgeInsetsDirectional.fromSTEB(10, 10, 14, 10),
                  child: KosmoricGlass(
                    borderRadius: BorderRadius.circular(radius),
                    child: ListView(
                      padding: EdgeInsets.symmetric(
                        vertical: 12,
                        horizontal: compact ? 8 : 10,
                      ),
                      children: [
                        Padding(
                          padding: EdgeInsets.fromLTRB(
                            compact ? 0 : 8,
                            8,
                            compact ? 0 : 14,
                            18,
                          ),
                          child: compact
                              ? const Center(child: ScankelLogo(size: 32))
                              : Row(
                                  children: [
                                    const ScankelLogo(size: 32),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Opacity(
                                        opacity: textOpacity,
                                        child: const Text(
                                          AppConstants.appName,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 17.5,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: -0.3,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                        ),
                        Stack(
                          key: _sidebarStackKey,
                          children: [
                            LiquidSpringPill(
                              stackKey: _sidebarStackKey,
                              itemKeys: _sidebarItemKeys,
                              selectedIndex: activeIdx,
                              axis: Axis.vertical,
                              borderRadius: BorderRadius.circular(14),
                              layoutSignature:
                                  '${_sidebarCollapsed}_${ctrl.folders.length}',
                            ),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _NavItem(
                                  key: _sidebarItemKeys[0],
                                  icon: Icons.description_outlined,
                                  label: l10n.allDocuments,
                                  selected: ctrl.activeFolderId == null,
                                  useSharedPill: true,
                                  compact: compact,
                                  textOpacity: textOpacity,
                                  showFloatingTooltip: _sidebarCollapsed,
                                  onTap: () => ctrl.setActiveFolder(null),
                                ),
                                const SizedBox(height: 12),
                                if (compact)
                                  _NavItem(
                                    icon: Icons.create_new_folder_outlined,
                                    label: l10n.newFolder,
                                    compact: true,
                                    textOpacity: 0,
                                    showFloatingTooltip: _sidebarCollapsed,
                                    onTap: _createFolder,
                                  )
                                else
                                  Opacity(
                                    opacity: textOpacity,
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              l10n.folders.toUpperCase(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                                letterSpacing: 0.7,
                                                color:
                                                    cs.onSurface.withAlpha(135),
                                              ),
                                            ),
                                          ),
                                          InkWell(
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            onTap: _createFolder,
                                            child: const Padding(
                                              padding: EdgeInsets.all(2),
                                              child: Icon(Icons.add, size: 18),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                for (int i = 0;
                                    i < ctrl.folders.length;
                                    i++) ...[
                                  _NavItem(
                                    key: _sidebarItemKeys[1 + i],
                                    icon: Icons.folder_outlined,
                                    label: ctrl.folders[i].name,
                                    trailingCount: ctrl
                                        .countInFolder(ctrl.folders[i].id),
                                    selected: ctrl.activeFolderId ==
                                        ctrl.folders[i].id,
                                    useSharedPill: true,
                                    compact: compact,
                                    textOpacity: textOpacity,
                                    showFloatingTooltip: _sidebarCollapsed,
                                    onTap: () => ctrl
                                        .setActiveFolder(ctrl.folders[i].id),
                                    onLongPress: () =>
                                        _showFolderActions(ctrl.folders[i]),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                        const Divider(height: 24),
                        if (Platform.isAndroid)
                          _NavItem(
                            icon: Icons.camera_alt_outlined,
                            label: l10n.manualCamera,
                            compact: compact,
                            textOpacity: textOpacity,
                            showFloatingTooltip: _sidebarCollapsed,
                            onTap: () => _handleScan(forceManualCamera: true),
                          ),
                        _NavItem(
                          icon: Icons.badge_outlined,
                          label: l10n.idCardMode,
                          compact: compact,
                          textOpacity: textOpacity,
                          showFloatingTooltip: _sidebarCollapsed,
                          onTap: () => Navigator.of(context).push(
                            SmoothFadeSlideRoute(
                              builder: (_) => const IdCardFlowScreen(),
                            ),
                          ),
                        ),
                        _NavItem(
                          icon: Icons.picture_as_pdf_outlined,
                          label: l10n.pdfTools,
                          compact: compact,
                          textOpacity: textOpacity,
                          showFloatingTooltip: _sidebarCollapsed,
                          onTap: () => Navigator.of(context).push(
                            SmoothFadeSlideRoute(
                              builder: (_) => const PdfToolsScreen(),
                            ),
                          ),
                        ),
                        _NavItem(
                          icon: Icons.draw_outlined,
                          label: l10n.signature,
                          compact: compact,
                          textOpacity: textOpacity,
                          showFloatingTooltip: _sidebarCollapsed,
                          onTap: () => Navigator.of(context).push(
                            SmoothFadeSlideRoute(
                              builder: (_) => const SignaturePadScreen(),
                            ),
                          ),
                        ),
                        _NavItem(
                          icon: Icons.delete_outline,
                          label: l10n.trash,
                          trailingCount:
                              ctrl.trashedCount > 0 ? ctrl.trashedCount : null,
                          compact: compact,
                          textOpacity: textOpacity,
                          showFloatingTooltip: _sidebarCollapsed,
                          onTap: () => Navigator.of(context).push(
                            SmoothFadeSlideRoute(
                              builder: (_) => const TrashScreen(),
                            ),
                          ),
                        ),
                        _NavItem(
                          icon: Icons.settings_outlined,
                          label: l10n.settings,
                          compact: compact,
                          textOpacity: textOpacity,
                          showFloatingTooltip: _sidebarCollapsed,
                          onTap: () => Navigator.of(context).push(
                            SmoothFadeSlideRoute(
                              builder: (_) => const SettingsScreen(),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              PositionedDirectional(
                top: 25,
                end: 1,
                child: TactileScale(
                  pressedScale: 0.90,
                  child: KosmoricGlass(
                    borderRadius: BorderRadius.circular(999),
                    blurSigma: 12,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        customBorder: const CircleBorder(),
                        onTap: () => setState(
                          () => _sidebarCollapsed = !_sidebarCollapsed,
                        ),
                        child: SizedBox(
                          width: 26,
                          height: 26,
                          child: Icon(
                            toggleIcon,
                            size: 16,
                            color: cs.onSurface,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildDesktopScaffold(
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    final docs = ctrl.visibleDocuments;
    final dateFmt = _safeDateFormat(l10n.locale.languageCode);

    String activeHeading = l10n.allDocuments;
    if (ctrl.activeFolderId != null) {
      for (final f in ctrl.folders) {
        if (f.id == ctrl.activeFolderId) activeHeading = f.name;
      }
    }

    return Scaffold(
      appBar: _inSelectionMode
          ? AppBar(
              leading: IconButton(
                icon: const Icon(Icons.close),
                onPressed: () => setState(() => _selectedIds.clear()),
              ),
              title: Text(l10n.selectedCount(_selectedIds.length)),
              actions: [
                TextButton(
                  onPressed: () => setState(() {
                    if (_selectedIds.length == docs.length) {
                      _selectedIds.clear();
                    } else {
                      _selectedIds
                        ..clear()
                        ..addAll(docs.map((d) => d.id));
                    }
                  }),
                  child: Text(l10n.selectAll),
                ),
              ],
            )
          : AppBar(
              title: Text(activeHeading),
              actions: [
                OutlinedButton.icon(
                  onPressed: _handleImportAny,
                  icon: const Icon(Icons.upload_file_outlined, size: 18),
                  label: Text(l10n.importFiles),
                ),
                const SizedBox(width: 8),
                if (!Platform.isLinux)
                  Padding(
                    padding: const EdgeInsets.only(right: 12),
                    child: FilledButton.icon(
                      onPressed: () => _handleScan(),
                      icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      label: Text(l10n.scan),
                    ),
                  ),
              ],
            ),
      body: Row(
        children: [
          _buildCollapsibleSidebar(context, ctrl, l10n, cs),
          Expanded(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _searchCtrl,
                          onChanged: (v) {
                            ctrl.setSearchQuery(v);
                            setState(() {});
                          },
                          decoration: InputDecoration(
                            hintText: l10n.searchHint,
                            prefixIcon: const Icon(Icons.search, size: 20),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: _isListView ? l10n.gridView : l10n.listView,
                        onPressed: () =>
                            setState(() => _isListView = !_isListView),
                        icon: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: cs.outline),
                          ),
                          child: Icon(
                            _isListView
                                ? Icons.grid_view_outlined
                                : Icons.view_list_outlined,
                            size: 20,
                          ),
                        ),
                      ),
                      PopupMenuButton<SortOption>(
                        tooltip: l10n.sort,
                        initialValue: ctrl.settings.sortOption,
                        onSelected: ctrl.setSortOption,
                        icon: Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: cs.surfaceContainerLow,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(color: cs.outline),
                          ),
                          child: const Icon(Icons.sort, size: 20),
                        ),
                        itemBuilder: (_) => [
                          PopupMenuItem(
                              value: SortOption.dateDesc,
                              child: Text(l10n.sortNewest)),
                          PopupMenuItem(
                              value: SortOption.dateAsc,
                              child: Text(l10n.sortOldest)),
                          PopupMenuItem(
                              value: SortOption.nameAsc,
                              child: Text(l10n.sortNameAsc)),
                          PopupMenuItem(
                              value: SortOption.nameDesc,
                              child: Text(l10n.sortNameDesc)),
                        ],
                      ),
                    ],
                  ),
                ),
                if (!_inSelectionMode)
                  _buildCircularQuickToolsGrid(l10n, cs, isMobile: false),
                Expanded(
                  child: docs.isEmpty
                      ? EmptyState(
                          icon: Icons.document_scanner_outlined,
                          title: l10n.noDocuments,
                          subtitle: l10n.noDocumentsSub,
                          action: OutlinedButton(
                            onPressed: () => _handleScan(),
                            child: Text(l10n.scanNewDocs),
                          ),
                        )
                      : _isListView
                          ? ListView.separated(
                              padding:
                                  const EdgeInsets.fromLTRB(16, 4, 16, 32),
                              itemCount: docs.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (_, idx) => _buildDocListTile(
                                docs[idx],
                                ctrl,
                                l10n,
                                cs,
                                dateFmt,
                              ),
                            )
                          : _buildDocGrid(
                              docs,
                              ctrl,
                              l10n,
                              cs,
                              dateFmt,
                              isWide: true,
                            ),
                ),
                if (_inSelectionMode) _buildBatchActionBar(ctrl, l10n, cs),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAnimatedMobileTabs(
    AppController ctrl,
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    final tabs = <Widget>[
      _buildMobileHomeTab(ctrl, l10n, cs),
      _buildMobileFilesTab(ctrl, l10n, cs),
      ToolsHubScreen(
        onSmartScan: () => _handleScan(),
        onManualCamera: () => _handleScan(forceManualCamera: true),
        onImportImages: _handleImportImages,
        onImportPdf: _handleImportPdf,
        onImportFiles: _handleImportAny,
        onExtractText: _handleQuickExtractText,
        onBatchScan: () => _handleScan(initialBatchMode: true),
      ),
      const SettingsScreen(),
    ];

    return Stack(
      fit: StackFit.expand,
      children: List<Widget>.generate(tabs.length, (i) {
        final active = _tabIndex == i;
        return IgnorePointer(
          key: ValueKey<String>('mobile_tab_slot_$i'),
          ignoring: !active,
          child: ExcludeSemantics(
            excluding: !active,
            child: AnimatedOpacity(
              opacity: active ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              child: AnimatedScale(
                scale: active ? 1.0 : 0.988,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: TickerMode(
                  enabled: active,
                  child: tabs[i],
                ),
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _buildMobileFloatingDock(
    AppLocalizations l10n,
    ColorScheme cs,
  ) {
    final inactiveColor = cs.onSurface.withValues(alpha: 0.58);
    final activeColor = cs.onSurface;

    final items = <(Widget, String)>[
      (
        Icon(
          _tabIndex == 0 ? Icons.home_rounded : Icons.home_outlined,
          size: 22,
          color: _tabIndex == 0 ? activeColor : inactiveColor,
        ),
        l10n.tabHome,
      ),
      (
        Icon(
          _tabIndex == 1
              ? Icons.description_rounded
              : Icons.description_outlined,
          size: 22,
          color: _tabIndex == 1 ? activeColor : inactiveColor,
        ),
        l10n.tabFiles,
      ),
      (
        ToolIcon(
          kind: ToolIconKind.allTools,
          size: 21,
          colorOverride: _tabIndex == 2 ? activeColor : inactiveColor,
        ),
        l10n.tabTools,
      ),
      (
        Icon(
          _tabIndex == 3 ? Icons.settings_rounded : Icons.settings_outlined,
          size: 22,
          color: _tabIndex == 3 ? activeColor : inactiveColor,
        ),
        l10n.settings,
      ),
    ];

    return SafeArea(
      top: false,
      child: KosmoricGlass(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        borderRadius: BorderRadius.circular(999),
        blurSigma: 14,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
        child: SizedBox(
          height: 48,
          child: LayoutBuilder(
            builder: (context, constraints) {
              // Guarantee zero overflow even on narrow 320px displays.
              final maxLabelWidth =
                  (constraints.maxWidth - 138 - 58).clamp(46.0, 118.0);

              return Stack(
                key: _mobileNavStackKey,
                alignment: Alignment.center,
                children: [
                  LiquidSpringPill(
                    stackKey: _mobileNavStackKey,
                    itemKeys: _mobileNavItemKeys,
                    selectedIndex: _tabIndex,
                    axis: Axis.horizontal,
                    borderRadius: BorderRadius.circular(999),
                    pillInset: const EdgeInsets.symmetric(vertical: 1),
                  ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: List<Widget>.generate(items.length, (i) {
                      final selected = _tabIndex == i;
                      final (iconWidget, label) = items[i];
                      return TactileScale(
                        key: _mobileNavItemKeys[i],
                        pressedScale: 0.94,
                        child: GestureDetector(
                          key: ValueKey<String>('mobile_dock_tab_$i'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            FocusScope.of(context).unfocus();
                            if (_tabIndex != i) {
                              HapticFeedback.selectionClick();
                              setState(() => _tabIndex = i);
                            }
                          },
                          child: AnimatedPadding(
                            duration: const Duration(milliseconds: 210),
                            curve: Curves.easeOutCubic,
                            padding: EdgeInsets.symmetric(
                              horizontal: selected ? 14 : 12,
                            ),
                            child: SizedBox(
                              height: 46,
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  iconWidget,
                                  _ExpandingDockLabel(
                                    expanded: selected,
                                    label: label,
                                    maxWidth: maxLabelWidth,
                                    color: activeColor,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      );
                    }),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();
    final isWide = MediaQuery.of(context).size.width >= 820;

    final Widget content = isWide
        ? _buildDesktopScaffold(ctrl, l10n, cs)
        : Scaffold(
            extendBody: !_inSelectionMode,
            body: _buildAnimatedMobileTabs(ctrl, l10n, cs),
            floatingActionButton: (_tabIndex == 0 || _tabIndex == 1) &&
                    !_inSelectionMode
                ? _buildCircularCameraFab(l10n)
                : null,
            bottomNavigationBar: _inSelectionMode
                ? null
                : _buildMobileFloatingDock(l10n, cs),
          );

    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: (details) async {
        setState(() => _dragging = false);
        final paths = details.files.map((x) => x.path).toList();
        await _importPaths(paths);
      },
      child: Stack(
        children: [
          content,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  color: Colors.black.withAlpha(190),
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 32, vertical: 24),
                      decoration: BoxDecoration(
                        color: AppTheme.darkPanel,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                          color: Colors.white,
                          width: 1.5,
                        ),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.file_download_outlined,
                              color: Colors.white, size: 42),
                          const SizedBox(height: 12),
                          Text(
                            l10n.dropHint,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (ctrl.isBusy)
            Positioned.fill(
              child: Container(
                color: Colors.black54,
              child: Center(
                child: KosmoricGlass(
                  borderRadius: BorderRadius.circular(22),
                  padding: const EdgeInsets.all(22),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(),
                      const SizedBox(height: 12),
                      Text(ctrl.busyMessage ?? 'Processing…'),
                    ],
                  ),
                ),
              ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Minimalist clean paper document illustration for the empty Recents state.
class _DashedPaperIllustration extends StatelessWidget {
  const _DashedPaperIllustration();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: 112,
      height: 132,
      child: CustomPaint(painter: _DashedPaperPainter(isDark: isDark)),
    );
  }
}

class _DashedPaperPainter extends CustomPainter {
  final bool isDark;
  const _DashedPaperPainter({required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Back tilted page silhouette
    canvas.save();
    canvas.translate(w * 0.52, h * 0.5);
    canvas.rotate(0.08);
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset.zero, width: w * 0.78, height: h * 0.84),
        const Radius.circular(6),
      ),
      Paint()..color = isDark ? const Color(0xFF2A2A2D) : const Color(0xFFDDDDE4),
    );
    canvas.restore();

    // Front crisp paper page
    final rect = Rect.fromLTWH(w * 0.08, h * 0.06, w * 0.78, h * 0.84);
    final frontRRect = RRect.fromRectAndRadius(rect, const Radius.circular(6));
    canvas.drawRRect(
      frontRRect,
      Paint()..color = isDark ? const Color(0xFFF5F5F7) : Colors.white,
    );
    if (!isDark) {
      canvas.drawRRect(
        frontRRect,
        Paint()
          ..color = const Color(0xFFE0E0E6)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }

    // Subtle monochrome dashed border around bottom/left edges
    final dashPaint = Paint()
      ..color = (isDark ? Colors.white : const Color(0xFF09090B)).withAlpha(140)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    for (double x = rect.left + 2; x < rect.right - 6; x += 9) {
      canvas.drawLine(
        Offset(x, rect.bottom),
        Offset(x + 5, rect.bottom),
        dashPaint,
      );
    }
    for (double y = rect.top + 8; y < rect.bottom - 4; y += 9) {
      canvas.drawLine(
        Offset(rect.left, y),
        Offset(rect.left, y + 5),
        dashPaint,
      );
    }

    // Minimalist document text lines inside page
    final linePaint = Paint()
      ..color = const Color(0xFFB4B4BD)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    final yPositions = [0.24, 0.36, 0.48, 0.60, 0.72];
    final widthFracs = [0.58, 0.50, 0.58, 0.58, 0.36];
    for (int i = 0; i < yPositions.length; i++) {
      final y = rect.top + rect.height * yPositions[i];
      canvas.drawLine(
        Offset(rect.left + rect.width * 0.16, y),
        Offset(rect.left + rect.width * (0.16 + widthFracs[i]), y),
        linePaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _DashedPaperPainter oldDelegate) =>
      oldDelegate.isDark != isDark;
}

class _FilesActionTile extends StatelessWidget {
  final Widget icon;
  final String label;
  final VoidCallback onTap;

  const _FilesActionTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return TactileScale(
      child: Material(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 6),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outline, width: 0.9),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                icon,
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatefulWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final bool useSharedPill;
  final bool compact;
  final double textOpacity;
  final bool showFloatingTooltip;
  final int? trailingCount;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _NavItem({
    super.key,
    required this.icon,
    required this.label,
    this.selected = false,
    this.useSharedPill = false,
    this.compact = false,
    this.textOpacity = 1.0,
    this.showFloatingTooltip = false,
    this.trailingCount,
    required this.onTap,
    this.onLongPress,
  });

  @override
  State<_NavItem> createState() => _NavItemState();
}

class _NavItemState extends State<_NavItem> {
  final LayerLink _layerLink = LayerLink();
  final OverlayPortalController _tooltipCtrl = OverlayPortalController();
  bool _hovered = false;

  void _setHover(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
    if (value && widget.showFloatingTooltip) {
      _tooltipCtrl.show();
    } else if (_tooltipCtrl.isShowing) {
      _tooltipCtrl.hide();
    }
  }

  @override
  void didUpdateWidget(covariant _NavItem oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.showFloatingTooltip && _tooltipCtrl.isShowing) {
      _tooltipCtrl.hide();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final inactiveColor =
        isDark ? AppTheme.darkTextSecondary : AppTheme.lightTextSecondary;

    final showOwnSelection = widget.selected && !widget.useSharedPill;
    final hoverBg = (_hovered && !widget.selected)
        ? cs.onSurface.withValues(alpha: isDark ? 0.07 : 0.055)
        : Colors.transparent;

    final tooltipText = (widget.trailingCount != null &&
            widget.trailingCount! > 0)
        ? '${widget.label} (${widget.trailingCount})'
        : widget.label;

    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: CompositedTransformTarget(
        link: _layerLink,
        child: OverlayPortal(
          controller: _tooltipCtrl,
          overlayChildBuilder: (overlayCtx) {
            return Positioned(
              left: 0,
              top: 0,
              child: CompositedTransformFollower(
                link: _layerLink,
                showWhenUnlinked: false,
                targetAnchor:
                    isRtl ? Alignment.centerLeft : Alignment.centerRight,
                followerAnchor:
                    isRtl ? Alignment.centerRight : Alignment.centerLeft,
                offset: Offset(isRtl ? -12 : 12, 0),
                child: IgnorePointer(
                  child: KosmoricGlass(
                    borderRadius: BorderRadius.circular(11),
                    blurSigma: 14,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    child: Text(
                      tooltipText,
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: cs.onSurface,
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
          child: MouseRegion(
            onEnter: (_) => _setHover(true),
            onExit: (_) => _setHover(false),
            child: Material(
              color: showOwnSelection
                  ? cs.primary.withAlpha(isDark ? 32 : 18)
                  : hoverBg,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                child: Container(
                  height: 40,
                  padding: EdgeInsets.symmetric(
                    horizontal: widget.compact ? 0 : 12,
                  ),
                  child: widget.compact
                      ? Center(
                          child: Icon(
                            widget.icon,
                            size: 20,
                            color:
                                widget.selected ? cs.onSurface : inactiveColor,
                          ),
                        )
                      : Row(
                          children: [
                            Icon(
                              widget.icon,
                              size: 19,
                              color: widget.selected
                                  ? cs.onSurface
                                  : inactiveColor,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Opacity(
                                opacity: widget.textOpacity,
                                child: Text(
                                  widget.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    color: widget.selected
                                        ? cs.onSurface
                                        : inactiveColor,
                                    fontWeight: widget.selected
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                            ),
                            if (widget.trailingCount != null &&
                                widget.trailingCount! > 0)
                              Opacity(
                                opacity: widget.textOpacity,
                                child: Text(
                                  '${widget.trailingCount}',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: widget.selected
                                        ? cs.primary
                                        : inactiveColor,
                                    fontWeight: widget.selected
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                  ),
                                ),
                              ),
                          ],
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Smoothly expands/collapses the active floating-dock label with [ClipRect],
/// RTL-aware horizontal [Align.widthFactor], and a staged [FadeTransition] so
/// labels never show clipped partial letters (e.g., "Hom") mid-transition.
class _ExpandingDockLabel extends StatefulWidget {
  final bool expanded;
  final String label;
  final double maxWidth;
  final Color color;

  const _ExpandingDockLabel({
    required this.expanded,
    required this.label,
    required this.maxWidth,
    required this.color,
  });

  @override
  State<_ExpandingDockLabel> createState() => _ExpandingDockLabelState();
}

class _ExpandingDockLabelState extends State<_ExpandingDockLabel>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _sizeFactor;
  late final Animation<double> _fadeFactor;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
      reverseDuration: const Duration(milliseconds: 150),
      value: widget.expanded ? 1.0 : 0.0,
    );
    _sizeFactor = CurvedAnimation(
      parent: _ctrl,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _fadeFactor = CurvedAnimation(
      parent: _ctrl,
      curve: const Interval(0.38, 1.0, curve: Curves.easeOut),
      reverseCurve: const Interval(0.0, 0.45, curve: Curves.easeOut),
    );
  }

  @override
  void didUpdateWidget(covariant _ExpandingDockLabel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.expanded != widget.expanded) {
      if (widget.expanded) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _sizeFactor,
      builder: (context, child) {
        final factor = _sizeFactor.value.clamp(0.0, 1.0);
        if (factor == 0.0) return const SizedBox.shrink();
        return ClipRect(
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            widthFactor: factor,
            child: child,
          ),
        );
      },
      child: FadeTransition(
        opacity: _fadeFactor,
        child: Padding(
          padding: const EdgeInsetsDirectional.only(start: 6),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: widget.maxWidth),
            child: Text(
              widget.label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.clip,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
                color: widget.color,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
