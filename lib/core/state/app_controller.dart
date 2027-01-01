import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:printing/printing.dart';
import '../constants/app_constants.dart';
import '../imaging/image_pipeline.dart';
import '../imaging/native_fast_image.dart';
import '../models/app_settings.dart';
import '../models/document_model.dart';
import '../models/filter_params.dart';
import '../models/signature_model.dart';
import '../ocr/ocr_service.dart';
import '../storage/local_paths.dart';
import '../storage/local_repository.dart';

/// Central application state orchestrator backed solely by [LocalRepository].
class AppController extends ChangeNotifier {
  final LocalRepository repository;

  bool _isBusy = false;
  String? _busyMessage;
  String? _activeFolderId; // null = All Documents
  String _searchQuery = '';
  int _storageBytes = 0;

  AppController(this.repository);

  LocalPaths get paths => repository.paths;
  AppSettings get settings => repository.settings;
  List<FolderItem> get folders => repository.folders;
  List<SavedSignature> get signatures => repository.signatures;
  int get trashedCount => repository.trashedCount;
  bool get isBusy => _isBusy;
  String? get busyMessage => _busyMessage;
  String? get activeFolderId => _activeFolderId;
  String get searchQuery => _searchQuery;
  int get storageBytes => _storageBytes;

  Locale? get resolvedLocale =>
      settings.localeCode == 'system' ? null : Locale(settings.localeCode);

  List<ScannedDocument> get documents => repository.queryDocuments(
        trashedOnly: false,
        sort: settings.sortOption,
      );

  List<ScannedDocument> get visibleDocuments => repository.queryDocuments(
        folderId: _activeFolderId,
        trashedOnly: false,
        searchQuery: _searchQuery,
        sort: settings.sortOption,
      );

  List<ScannedDocument> get trashedDocuments => repository.queryDocuments(
        trashedOnly: true,
        sort: SortOption.dateDesc,
      );

  ScannedDocument? getDocument(String id) => repository.getDocument(id);

  int countInFolder(String folderId) =>
      repository.countDocumentsInFolder(folderId);

  Future<void> init() async {
    await repository.load();
    await refreshStorageUsage();
    notifyListeners();
  }

  Future<void> refreshStorageUsage() async {
    _storageBytes = await repository.calculateStorageBytes();
    notifyListeners();
  }

  /// Safely clears ephemeral `temp/`, `exports/`, and app OS cache files
  /// without ever touching user documents, folders, signatures, or OCR packs.
  Future<int> clearCache({bool includeOsTemp = true}) async {
    final extraDirs = <Directory>[];
    if (includeOsTemp) {
      try {
        final osTemp = await getTemporaryDirectory();
        // Guard against system-wide desktop temp dirs — only sweep app-scoped cache dirs.
        if (Platform.isAndroid || Platform.isIOS) {
          extraDirs.add(osTemp);
        }
      } catch (_) {}
    }
    final freed = await repository.clearCache(extraTempDirs: extraDirs);
    await refreshStorageUsage();
    return freed;
  }

  void setActiveFolder(String? folderId) {
    _activeFolderId = folderId;
    notifyListeners();
  }

  void setSearchQuery(String query) {
    _searchQuery = query;
    notifyListeners();
  }

  Future<void> _runBusy(String message, Future<void> Function() task) async {
    _isBusy = true;
    _busyMessage = message;
    notifyListeners();
    try {
      await task();
    } finally {
      _isBusy = false;
      _busyMessage = null;
      notifyListeners();
    }
  }

  // ---- Settings ----

  Future<void> updateSettings(AppSettings updated) async {
    await repository.updateSettings(updated);
    notifyListeners();
  }

  Future<void> setSortOption(SortOption sort) =>
      updateSettings(settings.copyWith(sortOption: sort));

  Future<void> setThemeMode(ThemeMode mode) =>
      updateSettings(settings.copyWith(themeMode: mode));

  Future<void> setLocaleCode(String code) =>
      updateSettings(settings.copyWith(localeCode: code));

  // ---- Folders ----

  Future<FolderItem> createFolder(String name) async {
    final folder = await repository.createFolder(name);
    notifyListeners();
    return folder;
  }

  Future<void> renameFolder(String id, String name) async {
    await repository.renameFolder(id, name);
    notifyListeners();
  }

  Future<void> deleteFolder(String id) async {
    if (_activeFolderId == id) _activeFolderId = null;
    await repository.deleteFolder(id);
    notifyListeners();
  }

  // ---- Document Management ----

  String _defaultDocumentTitle({bool isIdCard = false}) {
    final now = DateTime.now();
    final stamp =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')} '
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    return isIdCard ? 'ID Card $stamp' : 'Scan $stamp';
  }

  Future<ScannedPage> _buildAndPersistPage({
    required Uint8List rawImageBytes,
    QuadPoints? cropQuad,
    FilterParams? filterParams,
    double? forcedAspectRatio,
    bool autoDetectEdges = true,
  }) async {
    final pageId = repository.newId();
    final effectiveQuad = cropQuad ?? QuadPoints.full;
    final effectiveFilter =
        filterParams ?? FilterParams(filter: settings.defaultFilter);

    // Ultra-fast single-pass Android native path (~250ms instead of 25+ sec):
    // handles both full-frame AND 4-corner perspective warp via Matrix.setPolyToPoly.
    if (forcedAspectRatio == null &&
        !autoDetectEdges &&
        effectiveFilter.brightness.abs() < 0.01 &&
        effectiveFilter.contrast.abs() < 0.01 &&
        effectiveFilter.sharpness < 0.5) {
      final native = await NativeFastImage.renderAndSplitThumb(
        bytes: rawImageBytes,
        filter: effectiveFilter.filter,
        quarterTurns: effectiveFilter.quarterTurns,
        quad: effectiveQuad.isFullFrame ? null : effectiveQuad,
        maxDim: 2400,
        jpegQuality: 92,
        thumbMaxDim: AppConstants.thumbnailMaxDim,
      );
      if (native != null) {
        final origFile = await repository.saveOriginalBytes(pageId, native.originalJpg);
        final procFile = await repository.saveProcessedBytes(pageId, native.jpegBytes);
        final thumbFile =
            await repository.saveThumbnailBytes(pageId, native.thumbnailBytes);
        return ScannedPage(
          id: pageId,
          originalFile: origFile,
          processedFile: procFile,
          thumbnailFile: thumbFile,
          cropQuad: effectiveQuad,
          filterParams: effectiveFilter,
          width: native.width,
          height: native.height,
          createdAt: DateTime.now(),
        );
      }
    }

    final normalized = await ImagePipeline.normalizeImportedImage(rawImageBytes);
    final origFile = await repository.saveOriginalBytes(pageId, normalized);

    QuadPoints resolvedQuad = cropQuad ?? QuadPoints.full;
    if (cropQuad == null && autoDetectEdges) {
      final detected = await ImagePipeline.detectEdges(normalized);
      resolvedQuad = detected.foundDocument ? detected.quad : QuadPoints.full;
    }

    final rendered = await ImagePipeline.renderPage(
      originalBytes: normalized,
      cropQuad: resolvedQuad,
      filterParams: effectiveFilter,
      forcedAspectRatio: forcedAspectRatio,
    );

    final procFile = await repository.saveProcessedBytes(pageId, rendered.jpegBytes);
    final thumbFile =
        await repository.saveThumbnailBytes(pageId, rendered.thumbnailBytes);

    return ScannedPage(
      id: pageId,
      originalFile: origFile,
      processedFile: procFile,
      thumbnailFile: thumbFile,
      cropQuad: resolvedQuad,
      filterParams: effectiveFilter,
      width: rendered.width,
      height: rendered.height,
      createdAt: DateTime.now(),
    );
  }

  /// Creates a new document from one or more raw captured/imported image buffers.
  Future<ScannedDocument> createDocumentFromImages({
    required List<Uint8List> images,
    List<QuadPoints?>? quads,
    List<FilterParams?>? filters,
    String? title,
    String? folderId,
    bool isIdCard = false,
    bool autoDetectEdges = true,
  }) async {
    late ScannedDocument created;
    await _runBusy('Processing ${images.length} page(s)…', () async {
      final pages = <ScannedPage>[];
      final idRatio =
          isIdCard ? (AppConstants.idCardWidthMm / AppConstants.idCardHeightMm) : null;
      for (int i = 0; i < images.length; i++) {
        final q = (quads != null && i < quads.length) ? quads[i] : null;
        final f = (filters != null && i < filters.length) ? filters[i] : null;
        pages.add(await _buildAndPersistPage(
          rawImageBytes: images[i],
          cropQuad: q,
          filterParams: f,
          forcedAspectRatio: isIdCard && i < 2 ? idRatio : null,
          autoDetectEdges: autoDetectEdges,
        ));
      }

      final now = DateTime.now();
      created = ScannedDocument(
        id: repository.newId(),
        title: title?.trim().isNotEmpty == true
            ? title!.trim()
            : _defaultDocumentTitle(isIdCard: isIdCard),
        folderId: folderId ?? _activeFolderId,
        pages: pages,
        isIdCard: isIdCard,
        createdAt: now,
        updatedAt: now,
      );
      await repository.upsertDocument(created);
      _storageBytes = await repository.calculateStorageBytes();
    });
    return created;
  }

  /// Imports an existing PDF file as editable scanned pages inside a new document,
  /// streaming one rasterized page at a time to avoid Android OOM on large PDFs.
  Future<ScannedDocument> importPdfAsDocument(
    File pdfFile, {
    String? title,
    String? folderId,
  }) async {
    late ScannedDocument created;
    await _runBusy('Importing PDF pages…', () async {
      final bytes = await pdfFile.readAsBytes();
      final pages = <ScannedPage>[];
      await for (final raster in Printing.raster(bytes, dpi: 180)) {
        final png = await raster.toPng();
        pages.add(await _buildAndPersistPage(
          rawImageBytes: png,
          cropQuad: QuadPoints.full,
          filterParams: const FilterParams(filter: DocumentFilter.original),
          autoDetectEdges: false,
        ));
      }
      if (pages.isEmpty) {
        throw const FormatException('No pages found in PDF.');
      }

      final fileBase = pdfFile.uri.pathSegments.isNotEmpty
          ? pdfFile.uri.pathSegments.last.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '')
          : _defaultDocumentTitle();
      final now = DateTime.now();
      created = ScannedDocument(
        id: repository.newId(),
        title: title ?? fileBase,
        folderId: folderId ?? _activeFolderId,
        pages: pages,
        createdAt: now,
        updatedAt: now,
      );
      await repository.upsertDocument(created);
      _storageBytes = await repository.calculateStorageBytes();
    });
    return created;
  }

  /// Adds one or more new pages to an existing document.
  Future<void> addPagesToDocument(
    String docId,
    List<Uint8List> rawImages, {
    List<QuadPoints?>? quads,
    List<FilterParams?>? filters,
    bool autoDetectEdges = true,
  }) async {
    await _runBusy('Adding pages…', () async {
      final doc = repository.getDocument(docId);
      if (doc == null) return;
      final newPages = <ScannedPage>[];
      for (int i = 0; i < rawImages.length; i++) {
        final q = (quads != null && i < quads.length) ? quads[i] : null;
        final f = (filters != null && i < filters.length) ? filters[i] : null;
        newPages.add(await _buildAndPersistPage(
          rawImageBytes: rawImages[i],
          cropQuad: q,
          filterParams: f,
          autoDetectEdges: autoDetectEdges,
        ));
      }
      await repository.upsertDocument(doc.copyWith(
        pages: [...doc.pages, ...newPages],
        updatedAt: DateTime.now(),
      ));
      _storageBytes = await repository.calculateStorageBytes();
    });
  }

  Future<void> _evictPageCache(ScannedPage page) async {
    try {
      await FileImage(File(paths.processedPath(page.processedFile))).evict();
      await FileImage(File(paths.thumbnailPath(page.thumbnailFile))).evict();
    } catch (_) {}
  }

  bool _canUseNativeFastRender(
    FilterParams fp,
    PageAnnotations annotations,
    double? forcedAspectRatio,
  ) {
    return forcedAspectRatio == null &&
        annotations.isEmpty &&
        fp.brightness.abs() < 0.01 &&
        fp.contrast.abs() < 0.01 &&
        fp.sharpness < 0.5;
  }

  /// Updates a single page's crop quad, filter params, or annotations and re-renders.
  Future<ScannedPage?> updatePage({
    required String docId,
    required String pageId,
    QuadPoints? cropQuad,
    FilterParams? filterParams,
    PageAnnotations? annotations,
    String? ocrText,
    bool rerender = true,
  }) async {
    final doc = repository.getDocument(docId);
    if (doc == null) return null;
    final idx = doc.pages.indexWhere((p) => p.id == pageId);
    if (idx < 0) return null;

    var page = doc.pages[idx].copyWith(
      cropQuad: cropQuad,
      filterParams: filterParams,
      annotations: annotations,
      ocrText: ocrText,
    );

    if (rerender) {
      await _runBusy('Rendering page…', () async {
        final origBytes = await repository.readOriginalBytes(page);
        final idRatio = doc.isIdCard && idx < 2
            ? (AppConstants.idCardWidthMm / AppConstants.idCardHeightMm)
            : null;
        Uint8List outJpg;
        Uint8List outThumb;
        int outW;
        int outH;

        final native = _canUseNativeFastRender(
                page.filterParams, page.annotations, idRatio)
            ? await NativeFastImage.renderAndSplitThumb(
                bytes: origBytes,
                filter: page.filterParams.filter,
                quarterTurns: page.filterParams.quarterTurns,
                quad: page.cropQuad.isFullFrame ? null : page.cropQuad,
                maxDim: 2400,
                jpegQuality: 92,
                thumbMaxDim: AppConstants.thumbnailMaxDim,
              )
            : null;

        if (native != null) {
          outJpg = native.jpegBytes;
          outThumb = native.thumbnailBytes;
          outW = native.width;
          outH = native.height;
        } else {
          final sigMap = await repository.loadSignatureBytesMap();
          final rendered = await ImagePipeline.renderPage(
            originalBytes: origBytes,
            cropQuad: page.cropQuad,
            filterParams: page.filterParams,
            annotations: page.annotations,
            signaturePngBytes: sigMap,
            forcedAspectRatio: idRatio,
          );
          outJpg = rendered.jpegBytes;
          outThumb = rendered.thumbnailBytes;
          outW = rendered.width;
          outH = rendered.height;
        }

        final procFile =
            await repository.saveProcessedBytes(page.id, outJpg);
        final thumbFile =
            await repository.saveThumbnailBytes(page.id, outThumb);
        page = page.copyWith(
          processedFile: procFile,
          thumbnailFile: thumbFile,
          width: outW,
          height: outH,
        );
        // Evict stale cached FileImage bitmaps so UI updates immediately.
        await _evictPageCache(page);

        final updatedPages = List<ScannedPage>.from(doc.pages);
        updatedPages[idx] = page;
        await repository.upsertDocument(doc.copyWith(
          pages: updatedPages,
          updatedAt: DateTime.now(),
        ));
      });
    } else {
      final updatedPages = List<ScannedPage>.from(doc.pages);
      updatedPages[idx] = page;
      await repository.upsertDocument(doc.copyWith(
        pages: updatedPages,
        updatedAt: DateTime.now(),
      ));
      notifyListeners();
    }

    return page;
  }

  /// Applies the filter & manual slider adjustments (preserving each page's own
  /// rotation, crop quad, and annotations) across every page in a document.
  Future<void> applyFilterToAllPages({
    required String docId,
    required FilterParams filterParams,
    required String primaryPageId,
  }) async {
    final doc = repository.getDocument(docId);
    if (doc == null) return;
    await _runBusy('Applying filter to ${doc.pages.length} page(s)…', () async {
      final sigMap = await repository.loadSignatureBytesMap();
      final updatedPages = <ScannedPage>[];
      for (int i = 0; i < doc.pages.length; i++) {
        final origPage = doc.pages[i];
        final isPrimary = origPage.id == primaryPageId;
        final targetParams = isPrimary
            ? filterParams
            : origPage.filterParams.copyWith(
                filter: filterParams.filter,
                brightness: filterParams.brightness,
                contrast: filterParams.contrast,
                sharpness: filterParams.sharpness,
              );
        final origBytes = await repository.readOriginalBytes(origPage);
        final idRatio = doc.isIdCard && i < 2
            ? (AppConstants.idCardWidthMm / AppConstants.idCardHeightMm)
            : null;
        Uint8List outJpg;
        Uint8List outThumb;
        int outW;
        int outH;

        final native = _canUseNativeFastRender(
                targetParams, origPage.annotations, idRatio)
            ? await NativeFastImage.renderAndSplitThumb(
                bytes: origBytes,
                filter: targetParams.filter,
                quarterTurns: targetParams.quarterTurns,
                quad: origPage.cropQuad.isFullFrame ? null : origPage.cropQuad,
                maxDim: 2400,
                jpegQuality: 92,
                thumbMaxDim: AppConstants.thumbnailMaxDim,
              )
            : null;

        if (native != null) {
          outJpg = native.jpegBytes;
          outThumb = native.thumbnailBytes;
          outW = native.width;
          outH = native.height;
        } else {
          final rendered = await ImagePipeline.renderPage(
            originalBytes: origBytes,
            cropQuad: origPage.cropQuad,
            filterParams: targetParams,
            annotations: origPage.annotations,
            signaturePngBytes: sigMap,
            forcedAspectRatio: idRatio,
          );
          outJpg = rendered.jpegBytes;
          outThumb = rendered.thumbnailBytes;
          outW = rendered.width;
          outH = rendered.height;
        }

        final procFile =
            await repository.saveProcessedBytes(origPage.id, outJpg);
        final thumbFile =
            await repository.saveThumbnailBytes(origPage.id, outThumb);
        final nextPage = origPage.copyWith(
          processedFile: procFile,
          thumbnailFile: thumbFile,
          filterParams: targetParams,
          width: outW,
          height: outH,
        );
        await _evictPageCache(nextPage);
        updatedPages.add(nextPage);
      }
      await repository.upsertDocument(doc.copyWith(
        pages: updatedPages,
        updatedAt: DateTime.now(),
      ));
    });
  }

  Future<void> reorderPages(String docId, int oldIndex, int newIndex) async {
    final doc = repository.getDocument(docId);
    if (doc == null) return;
    final list = List<ScannedPage>.from(doc.pages);
    if (oldIndex < 0 || oldIndex >= list.length) return;
    if (newIndex > oldIndex) newIndex--;
    if (newIndex < 0 || newIndex >= list.length) return;
    final item = list.removeAt(oldIndex);
    list.insert(newIndex, item);
    await repository.upsertDocument(doc.copyWith(
      pages: list,
      updatedAt: DateTime.now(),
    ));
    notifyListeners();
  }

  Future<void> deletePage(String docId, String pageId) async {
    final doc = repository.getDocument(docId);
    if (doc != null) {
      for (final p in doc.pages) {
        if (p.id == pageId) await _evictPageCache(p);
      }
    }
    await repository.deletePage(docId, pageId);
    await refreshStorageUsage();
  }

  Future<void> deletePages(String docId, Set<String> pageIds) async {
    if (pageIds.isEmpty) return;
    final doc = repository.getDocument(docId);
    if (doc != null) {
      for (final p in doc.pages) {
        if (pageIds.contains(p.id)) await _evictPageCache(p);
      }
    }
    for (final pid in pageIds) {
      await repository.deletePage(docId, pid);
    }
    await refreshStorageUsage();
  }

  Future<void> moveDocumentsToFolder(
      Iterable<String> docIds, String? folderId) async {
    for (final id in docIds) {
      await repository.moveDocumentToFolder(id, folderId);
    }
    notifyListeners();
  }

  Future<void> moveDocumentsToTrash(Iterable<String> docIds) async {
    for (final id in docIds) {
      await repository.moveToTrash(id);
    }
    notifyListeners();
  }

  /// Combines pages from 2+ documents into one new merged document (keeping originals).
  Future<ScannedDocument?> mergeDocumentsIntoNew(List<String> docIds) async {
    if (docIds.length < 2) return null;
    ScannedDocument? merged;
    await _runBusy('Merging documents…', () async {
      final combinedPages = <ScannedPage>[];
      final titles = <String>[];
      for (final id in docIds) {
        final d = repository.getDocument(id);
        if (d == null) continue;
        titles.add(d.title);
        for (final srcPage in d.pages) {
          final newPageId = repository.newId();
          final origBytes = await repository.readOriginalBytes(srcPage);
          final procBytes = await repository.readProcessedBytes(srcPage);
          final thumbFile = File(paths.thumbnailPath(srcPage.thumbnailFile));
          final thumbBytes = await thumbFile.exists()
              ? await thumbFile.readAsBytes()
              : procBytes;
          final newOrig = await repository.saveOriginalBytes(newPageId, origBytes);
          final newProc = await repository.saveProcessedBytes(newPageId, procBytes);
          final newThumb =
              await repository.saveThumbnailBytes(newPageId, thumbBytes);
          combinedPages.add(ScannedPage(
            id: newPageId,
            originalFile: newOrig,
            processedFile: newProc,
            thumbnailFile: newThumb,
            cropQuad: srcPage.cropQuad,
            filterParams: srcPage.filterParams,
            annotations: srcPage.annotations,
            ocrText: srcPage.ocrText,
            width: srcPage.width,
            height: srcPage.height,
            createdAt: DateTime.now(),
          ));
        }
      }
      if (combinedPages.isEmpty) return;
      final now = DateTime.now();
      merged = ScannedDocument(
        id: repository.newId(),
        title: '${titles.first} + ${titles.length - 1}',
        folderId: _activeFolderId,
        pages: combinedPages,
        createdAt: now,
        updatedAt: now,
      );
      await repository.upsertDocument(merged!);
      _storageBytes = await repository.calculateStorageBytes();
    });
    return merged;
  }

  Future<void> renameDocument(String id, String title) async {
    await repository.renameDocument(id, title);
    notifyListeners();
  }

  Future<void> moveDocumentToFolder(String docId, String? folderId) async {
    await repository.moveDocumentToFolder(docId, folderId);
    notifyListeners();
  }

  Future<void> moveToTrash(String docId) async {
    await repository.moveToTrash(docId);
    notifyListeners();
  }

  Future<void> restoreFromTrash(String docId) async {
    await repository.restoreFromTrash(docId);
    notifyListeners();
  }

  Future<void> deletePermanently(String docId) async {
    await repository.deletePermanently(docId);
    await refreshStorageUsage();
  }

  Future<void> emptyTrash() async {
    await repository.emptyTrash();
    await refreshStorageUsage();
  }

  // ---- On-Device OCR ----

  Future<String> runOcrOnPage({
    required String docId,
    required String pageId,
    String languageHint = 'eng',
  }) async {
    final doc = repository.getDocument(docId);
    if (doc == null) return '';
    final page = doc.pages.firstWhere((p) => p.id == pageId);
    final imgPath = paths.processedPath(page.processedFile);
    final text = await OcrService.recognizeFile(
      imgPath,
      languageHint: languageHint,
      tessdataRootPath: paths.root.path,
    );
    await updatePage(
      docId: docId,
      pageId: pageId,
      ocrText: text,
      rerender: false,
    );
    return text;
  }

  /// Extracts text across every page of a document, saves each page's OCR text
  /// locally for on-device search, and returns the per-page list of extracted strings.
  Future<List<String>> runOcrOnDocument({
    required String docId,
    String languageHint = 'eng',
    void Function(int currentPage, int totalPages)? onProgress,
  }) async {
    final doc = repository.getDocument(docId);
    if (doc == null || doc.pages.isEmpty) return const [];
    final results = <String>[];
    final total = doc.pages.length;
    for (int i = 0; i < total; i++) {
      onProgress?.call(i + 1, total);
      final page = doc.pages[i];
      final imgPath = paths.processedPath(page.processedFile);
      final text = await OcrService.recognizeFile(
        imgPath,
        languageHint: languageHint,
        tessdataRootPath: paths.root.path,
      );
      await updatePage(
        docId: docId,
        pageId: page.id,
        ocrText: text,
        rerender: false,
      );
      results.add(text);
    }
    return results;
  }

  // ---- Signatures ----

  Future<SavedSignature> saveSignature({
    required String name,
    required Uint8List pngBytes,
    required double aspectRatio,
  }) async {
    final sig = await repository.saveSignature(
      name: name,
      pngBytes: pngBytes,
      aspectRatio: aspectRatio,
    );
    notifyListeners();
    return sig;
  }

  Future<void> deleteSignature(String id) async {
    await repository.deleteSignature(id);
    notifyListeners();
  }
}
