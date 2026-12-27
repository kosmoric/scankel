import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:uuid/uuid.dart';
import '../constants/app_constants.dart';
import '../models/app_settings.dart';
import '../models/document_model.dart';
import '../models/filter_params.dart';
import '../models/signature_model.dart';
import 'local_paths.dart';

/// Pure-Dart atomic local JSON library store (zero native DB libs, zero cloud).
/// Supports folders, soft-delete trash/recycle bin, rename, reorder, OCR text search,
/// saved signatures, and user settings.
class LocalRepository {
  final LocalPaths paths;
  final Uuid _uuid = const Uuid();

  List<ScannedDocument> _documents = [];
  List<FolderItem> _folders = [];
  List<SavedSignature> _signatures = [];
  AppSettings _settings = const AppSettings();
  Future<void> _persistChain = Future<void>.value();
  int _persistSeq = 0;

  LocalRepository(this.paths);

  List<ScannedDocument> get allDocuments => List.unmodifiable(_documents);
  List<FolderItem> get folders => List.unmodifiable(_folders);
  List<SavedSignature> get signatures => List.unmodifiable(_signatures);
  AppSettings get settings => _settings;

  String newId() => _uuid.v4();

  Future<void> load() async {
    await paths.ensureCreated();
    final file = paths.indexFile;
    if (!await file.exists()) {
      await _persist();
      return;
    }
    try {
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return;
      final map = jsonDecode(raw) as Map<String, dynamic>;
      _folders = (map['folders'] as List<dynamic>? ?? const [])
          .map((e) => FolderItem.fromJson(e as Map<String, dynamic>))
          .toList();
      _documents = (map['documents'] as List<dynamic>? ?? const [])
          .map((e) => ScannedDocument.fromJson(e as Map<String, dynamic>))
          .toList();
      _signatures = (map['signatures'] as List<dynamic>? ?? const [])
          .map((e) => SavedSignature.fromJson(e as Map<String, dynamic>))
          .toList();
      _settings = AppSettings.fromJson(map['settings'] as Map<String, dynamic>?);
    } catch (_) {
      // Back up corrupted index before resetting cleanly.
      final backup = File('${file.path}.bak.${DateTime.now().millisecondsSinceEpoch}');
      try {
        await file.copy(backup.path);
      } catch (_) {}
      _folders = [];
      _documents = [];
      _signatures = [];
      _settings = const AppSettings();
      await _persist();
    }
  }

  /// Serialized atomic write: snapshots JSON immediately, writes to a unique
  /// temp file, and atomically replaces `library_index.json` without deleting
  /// the live index file first (eliminates both crash-window data loss and
  /// concurrent `.tmp` collisions).
  Future<void> _persist() {
    final payload = jsonEncode({
      'schemaVersion': AppConstants.schemaVersion,
      'folders': _folders.map((f) => f.toJson()).toList(),
      'documents': _documents.map((d) => d.toJson()).toList(),
      'signatures': _signatures.map((s) => s.toJson()).toList(),
      'settings': _settings.toJson(),
    });
    final seq = ++_persistSeq;
    final next = _persistChain.catchError((_) {}).then((_) async {
      await paths.root.create(recursive: true);
      final tmp = File(
        '${paths.indexFile.path}.${DateTime.now().microsecondsSinceEpoch}.$seq.tmp',
      );
      try {
        await tmp.writeAsString(payload, flush: true);
        await tmp.rename(paths.indexFile.path);
      } catch (_) {
        if (await tmp.exists()) {
          try {
            await tmp.delete();
          } catch (_) {}
        }
        rethrow;
      }
    });
    _persistChain = next;
    return next;
  }

  // ---- Querying ----

  List<ScannedDocument> queryDocuments({
    String? folderId,
    bool trashedOnly = false,
    String searchQuery = '',
    SortOption sort = SortOption.dateDesc,
  }) {
    final q = searchQuery.trim().toLowerCase();
    final filtered = _documents.where((doc) {
      if (trashedOnly) return doc.isTrashed;
      if (doc.isTrashed) return false;
      if (folderId != null && doc.folderId != folderId) return false;
      if (q.isNotEmpty) {
        final inTitle = doc.title.toLowerCase().contains(q);
        final inOcr = doc.combinedOcrText.toLowerCase().contains(q);
        if (!inTitle && !inOcr) return false;
      }
      return true;
    }).toList();

    filtered.sort((a, b) {
      switch (sort) {
        case SortOption.dateDesc:
          return b.updatedAt.compareTo(a.updatedAt);
        case SortOption.dateAsc:
          return a.updatedAt.compareTo(b.updatedAt);
        case SortOption.nameAsc:
          return a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case SortOption.nameDesc:
          return b.title.toLowerCase().compareTo(a.title.toLowerCase());
      }
    });
    return filtered;
  }

  ScannedDocument? getDocument(String id) {
    for (final d in _documents) {
      if (d.id == id) return d;
    }
    return null;
  }

  int countDocumentsInFolder(String folderId) =>
      _documents.where((d) => !d.isTrashed && d.folderId == folderId).length;

  int get trashedCount => _documents.where((d) => d.isTrashed).length;

  // ---- File helpers ----

  Future<String> saveOriginalBytes(String pageId, Uint8List bytes) async {
    final name = '${pageId}_orig.jpg';
    await File(paths.originalPath(name)).writeAsBytes(bytes, flush: true);
    return name;
  }

  Future<String> saveProcessedBytes(String pageId, Uint8List bytes) async {
    final name = '${pageId}_proc.jpg';
    await File(paths.processedPath(name)).writeAsBytes(bytes, flush: true);
    return name;
  }

  Future<String> saveThumbnailBytes(String pageId, Uint8List bytes) async {
    final name = '${pageId}_thumb.jpg';
    await File(paths.thumbnailPath(name)).writeAsBytes(bytes, flush: true);
    return name;
  }

  Future<Uint8List> readOriginalBytes(ScannedPage page) =>
      File(paths.originalPath(page.originalFile)).readAsBytes();

  Future<Uint8List> readProcessedBytes(ScannedPage page) =>
      File(paths.processedPath(page.processedFile)).readAsBytes();

  Future<Map<String, Uint8List>> loadSignatureBytesMap() async {
    final map = <String, Uint8List>{};
    for (final sig in _signatures) {
      final f = File(paths.signaturePath(sig.fileName));
      if (await f.exists()) {
        map[sig.id] = await f.readAsBytes();
      }
    }
    return map;
  }

  Future<void> _deletePageFiles(ScannedPage page) async {
    for (final path in [
      paths.originalPath(page.originalFile),
      paths.processedPath(page.processedFile),
      paths.thumbnailPath(page.thumbnailFile),
    ]) {
      final f = File(path);
      if (await f.exists()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    }
  }

  // ---- Document CRUD ----

  Future<void> upsertDocument(ScannedDocument doc) async {
    final idx = _documents.indexWhere((d) => d.id == doc.id);
    if (idx >= 0) {
      _documents[idx] = doc;
    } else {
      _documents.insert(0, doc);
    }
    await _persist();
  }

  Future<void> renameDocument(String id, String newTitle) async {
    final idx = _documents.indexWhere((d) => d.id == id);
    if (idx < 0) return;
    _documents[idx] = _documents[idx].copyWith(
      title: newTitle.trim().isEmpty ? _documents[idx].title : newTitle.trim(),
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  Future<void> moveDocumentToFolder(String docId, String? folderId) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    _documents[idx] = _documents[idx].copyWith(
      folderId: folderId,
      clearFolder: folderId == null,
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  Future<void> moveToTrash(String docId) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    _documents[idx] = _documents[idx].copyWith(
      deletedAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  Future<void> restoreFromTrash(String docId) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    _documents[idx] = _documents[idx].copyWith(
      clearDeletedAt: true,
      updatedAt: DateTime.now(),
    );
    await _persist();
  }

  Future<void> deletePermanently(String docId) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    final doc = _documents.removeAt(idx);
    for (final page in doc.pages) {
      await _deletePageFiles(page);
    }
    await _persist();
  }

  Future<void> emptyTrash() async {
    final trashed = _documents.where((d) => d.isTrashed).toList();
    _documents.removeWhere((d) => d.isTrashed);
    for (final doc in trashed) {
      for (final page in doc.pages) {
        await _deletePageFiles(page);
      }
    }
    await _persist();
  }

  Future<void> deletePage(String docId, String pageId) async {
    final idx = _documents.indexWhere((d) => d.id == docId);
    if (idx < 0) return;
    final doc = _documents[idx];
    final target = doc.pages.where((p) => p.id == pageId).toList();
    final remaining = doc.pages.where((p) => p.id != pageId).toList();
    for (final p in target) {
      await _deletePageFiles(p);
    }
    if (remaining.isEmpty) {
      _documents.removeAt(idx);
    } else {
      _documents[idx] = doc.copyWith(pages: remaining, updatedAt: DateTime.now());
    }
    await _persist();
  }

  // ---- Folders CRUD ----

  Future<FolderItem> createFolder(String name) async {
    final folder = FolderItem(
      id: newId(),
      name: name.trim(),
      createdAt: DateTime.now(),
    );
    _folders.add(folder);
    await _persist();
    return folder;
  }

  Future<void> renameFolder(String id, String name) async {
    final idx = _folders.indexWhere((f) => f.id == id);
    if (idx < 0 || name.trim().isEmpty) return;
    _folders[idx] = _folders[idx].copyWith(name: name.trim());
    await _persist();
  }

  Future<void> deleteFolder(String id) async {
    _folders.removeWhere((f) => f.id == id);
    // Keep documents inside the root library when a folder is removed.
    _documents = _documents
        .map((d) => d.folderId == id ? d.copyWith(clearFolder: true) : d)
        .toList();
    await _persist();
  }

  // ---- Saved Signatures ----

  Future<SavedSignature> saveSignature({
    required String name,
    required Uint8List pngBytes,
    required double aspectRatio,
  }) async {
    final id = newId();
    final fileName = 'sig_$id.png';
    await File(paths.signaturePath(fileName)).writeAsBytes(pngBytes, flush: true);
    final sig = SavedSignature(
      id: id,
      name: name.trim().isEmpty ? 'Signature ${_signatures.length + 1}' : name.trim(),
      fileName: fileName,
      aspectRatio: aspectRatio,
      createdAt: DateTime.now(),
    );
    _signatures.insert(0, sig);
    await _persist();
    return sig;
  }

  Future<void> deleteSignature(String id) async {
    final idx = _signatures.indexWhere((s) => s.id == id);
    if (idx < 0) return;
    final sig = _signatures.removeAt(idx);
    final f = File(paths.signaturePath(sig.fileName));
    if (await f.exists()) {
      try {
        await f.delete();
      } catch (_) {}
    }
    await _persist();
  }

  // ---- Settings ----

  Future<void> updateSettings(AppSettings settings) async {
    _settings = settings;
    await _persist();
  }

  /// Calculates total local storage used by all scanned files in bytes.
  Future<int> calculateStorageBytes() async {
    int total = 0;
    if (!await paths.root.exists()) return 0;
    await for (final entity in paths.root.list(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += await entity.length();
        } catch (_) {}
      }
    }
    return total;
  }

  /// Safely clears ONLY ephemeral cache files inside `temp/` and `exports/`
  /// (plus optional OS temp directories passed in [extraTempDirs]).
  ///
  /// Strictly NEVER deletes user documents (`pages/`, `processed/`, `thumbs/`),
  /// `library_index.json`, `signatures/`, or downloaded OCR packs (`tessdata/`).
  /// Returns total bytes freed.
  Future<int> clearCache({List<Directory> extraTempDirs = const []}) async {
    int freed = 0;

    Future<void> purgeDirectoryContents(Directory dir, {bool recreate = true}) async {
      if (!await dir.exists()) {
        if (recreate) await dir.create(recursive: true);
        return;
      }
      await for (final entity in dir.list(followLinks: false)) {
        try {
          if (entity is File) {
            freed += await entity.length();
            await entity.delete();
          } else if (entity is Directory) {
            await for (final sub in entity.list(recursive: true, followLinks: false)) {
              if (sub is File) {
                try {
                  freed += await sub.length();
                } catch (_) {}
              }
            }
            await entity.delete(recursive: true);
          }
        } catch (_) {}
      }
      if (recreate) await dir.create(recursive: true);
    }

    await purgeDirectoryContents(paths.tempDir, recreate: true);
    await purgeDirectoryContents(paths.exportsDir, recreate: true);

    for (final extra in extraTempDirs) {
      await purgeDirectoryContents(extra, recreate: false);
    }
    return freed;
  }
}
