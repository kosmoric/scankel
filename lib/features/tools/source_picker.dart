import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/capture/media_picker.dart';
import '../../core/capture/smart_scanner_service.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/pdf/pdf_tools.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/glass_surface.dart';
import '../capture/camera_scan_screen.dart';

/// Represents a resolved source chosen by any on-device tool (library doc, image, or PDF).
class ToolSource {
  final String title;
  final List<Uint8List> pageImages;
  final ScannedDocument? libraryDoc;
  final File? pdfFile;

  const ToolSource({
    required this.title,
    required this.pageImages,
    this.libraryDoc,
    this.pdfFile,
  });

  bool get isEmpty => pageImages.isEmpty;
}

/// Shared clean bottom-sheet pickers and Android/Desktop safe export helpers
/// used across all screens in the Tools hub.
class ToolSourcePicker {
  ToolSourcePicker._();

  static const int streamSaveThresholdBytes = 15 * 1024 * 1024;

  static Stream<Uint8List> _chunkBytes(Uint8List bytes, int chunkSize) async* {
    for (int off = 0; off < bytes.length; off += chunkSize) {
      final end = (off + chunkSize).clamp(0, bytes.length);
      yield Uint8List.sublistView(bytes, off, end);
    }
  }

  static String sanitizeFileName(String name) {
    final cleaned = name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_').trim();
    return cleaned.isEmpty ? 'Scankel' : cleaned;
  }

  /// Picks a single image (from Camera, Gallery/File, or an existing library doc page).
  static Future<({String title, Uint8List bytes, ScannedDocument? doc, ScannedPage? page})?>
      pickSingleImage(
    BuildContext context, {
    bool allowCamera = true,
    bool allowLibrary = true,
    String? title,
  }) async {
    final ctrl = context.read<AppController>();
    final l10n = AppLocalizations.of(context);
    final hasDocs = allowLibrary && ctrl.documents.isNotEmpty;

    final mode = await showModalBottomSheet<String>(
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
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (allowCamera && !Platform.isLinux)
                  ListTile(
                    leading: Icon(Icons.camera_alt_outlined,
                        color: Theme.of(context).colorScheme.primary),
                    title: Text(l10n.capture),
                    onTap: () => Navigator.of(ctx).pop('camera'),
                  ),
                ListTile(
                  leading: Icon(Icons.image_outlined,
                      color: Theme.of(context).colorScheme.primary),
                  title: Text(l10n.importImages),
                  onTap: () => Navigator.of(ctx).pop('image'),
                ),
                if (hasDocs)
                  ListTile(
                    leading: const Icon(Icons.description_outlined),
                    title: Text(l10n.chooseFromLibrary),
                    onTap: () => Navigator.of(ctx).pop('library'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mode == null || !context.mounted) return null;

    if (mode == 'camera') {
      final captured = await _captureOneOrMore(context, singleLimit: 1);
      if (captured == null || captured.isEmpty) return null;
      return (
        title: 'Scan_${DateTime.now().millisecondsSinceEpoch}',
        bytes: captured.first,
        doc: null,
        page: null,
      );
    }

    if (mode == 'image') {
      final file = await MediaPicker.pickSingleImage();
      if (file == null) return null;
      final bytes = await file.readAsBytes();
      return (
        title: p.basenameWithoutExtension(file.path),
        bytes: bytes,
        doc: null,
        page: null,
      );
    }

    if (mode == 'library' && context.mounted) {
      final doc = await pickLibraryDocument(context);
      if (doc == null || doc.pages.isEmpty) return null;
      final page = doc.pages.first;
      final bytes = await ctrl.repository.readProcessedBytes(page);
      return (title: doc.title, bytes: bytes, doc: doc, page: page);
    }
    return null;
  }

  /// Picks a multi-page source (library document, existing PDF, or images).
  static Future<ToolSource?> pickMultiPageSource(
    BuildContext context, {
    bool allowPdf = true,
    bool allowImages = true,
    bool allowLibrary = true,
    bool renderPdfImages = true,
    double pdfDpi = 150,
    String? title,
  }) async {
    final ctrl = context.read<AppController>();
    final l10n = AppLocalizations.of(context);
    final hasDocs = allowLibrary && ctrl.documents.isNotEmpty;

    final mode = await showModalBottomSheet<String>(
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
                if (title != null)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 8, 20, 6),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Text(
                        title,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                if (hasDocs)
                  ListTile(
                    leading: Icon(Icons.description_outlined,
                        color: Theme.of(context).colorScheme.primary),
                    title: Text(l10n.chooseFromLibrary),
                    onTap: () => Navigator.of(ctx).pop('library'),
                  ),
                if (allowPdf)
                  ListTile(
                    leading: Icon(Icons.picture_as_pdf_outlined,
                        color: Theme.of(context).colorScheme.primary),
                    title: Text(l10n.choosePdf),
                    onTap: () => Navigator.of(ctx).pop('pdf'),
                  ),
                if (allowImages)
                  ListTile(
                    leading: Icon(Icons.image_outlined,
                        color: Theme.of(context).colorScheme.primary),
                    title: Text(l10n.importImages),
                    onTap: () => Navigator.of(ctx).pop('images'),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
    if (mode == null || !context.mounted) return null;

    if (mode == 'library') {
      final doc = await pickLibraryDocument(context);
      if (doc == null || doc.pages.isEmpty) return null;
      final pages = <Uint8List>[];
      for (final pg in doc.pages) {
        pages.add(await ctrl.repository.readProcessedBytes(pg));
      }
      return ToolSource(
        title: doc.title,
        pageImages: pages,
        libraryDoc: doc,
      );
    }

    if (mode == 'pdf') {
      final picked = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['pdf'],
      );
      final path = picked?.path;
      if (path == null) return null;
      final f = File(path);
      final images = renderPdfImages
          ? await PdfTools.renderPagesToPng(
              await f.readAsBytes(),
              dpi: pdfDpi,
            )
          : <Uint8List>[];
      return ToolSource(
        title: p.basenameWithoutExtension(path),
        pageImages: images,
        pdfFile: f,
      );
    }

    if (mode == 'images') {
      final files = await MediaPicker.pickImages(multiple: true);
      if (files.isEmpty) return null;
      final images = <Uint8List>[];
      for (final f in files) {
        images.add(await f.readAsBytes());
      }
      if (images.isEmpty) return null;
      return ToolSource(
        title: p.basenameWithoutExtension(files.first.path),
        pageImages: images,
      );
    }

    return null;
  }

  /// Shows a bottom sheet listing all saved library documents.
  static Future<ScannedDocument?> pickLibraryDocument(
      BuildContext context) async {
    final ctrl = context.read<AppController>();
    final l10n = AppLocalizations.of(context);
    final docs = ctrl.documents;
    if (docs.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.noDocuments)),
      );
      return null;
    }

    return showModalBottomSheet<ScannedDocument>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.6,
        maxChildSize: 0.88,
        builder: (_, scrollCtrl) => KosmoricGlass(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 16, 8),
                child: Row(
                  children: [
                    Text(
                      l10n.chooseFromLibrary,
                      style: const TextStyle(
                        fontSize: 16.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.of(ctx).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: ListView.builder(
                  controller: scrollCtrl,
                  itemCount: docs.length,
                  itemBuilder: (_, idx) {
                    final d = docs[idx];
                    final thumb = d.pages.isNotEmpty
                        ? File(
                            ctrl.paths.thumbnailPath(
                              d.pages.first.thumbnailFile,
                            ),
                          )
                        : null;
                    return ListTile(
                      leading: Container(
                        width: 38,
                        height: 48,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(6),
                          color: Theme.of(ctx).scaffoldBackgroundColor,
                        ),
                        child: thumb != null && thumb.existsSync()
                            ? Image.file(thumb, fit: BoxFit.cover)
                            : const Icon(Icons.description_outlined, size: 18),
                      ),
                      title: Text(
                        d.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text('${d.pages.length} ${l10n.pages}'),
                      onTap: () => Navigator.of(ctx).pop(d),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Future<List<Uint8List>?> _captureOneOrMore(
    BuildContext context, {
    int singleLimit = 1,
  }) async {
    final autoCap = context.read<AppController>().settings.autoCaptureEnabled;
    if (SmartScannerService.isSupportedPlatform && singleLimit > 1) {
      final res = await SmartScannerService.scan(
        pageLimit: singleLimit,
        allowGalleryImport: true,
      );
      if (res is SmartScanSuccess) return res.pages;
      if (res is SmartScanCancelled) return null;
    }
    if (!context.mounted) return null;
    return Navigator.of(context).push<List<Uint8List>>(
      MaterialPageRoute(
        builder: (_) => CameraScanScreen(
          singleShot: singleLimit == 1,
          initialAutoCapture: autoCap,
        ),
      ),
    );
  }

  /// Saves an on-disk [file] via native dialog (streaming directly from disk
  /// without loading into RAM when `> 15 MB` and the platform supports
  /// `FilePicker.saveFileFromStream`) or shares via OS Share Sheet.
  static Future<bool> saveOrShareFile({
    required BuildContext context,
    required File file,
    required String fileName,
    required String ext,
    required String mimeType,
    required bool share,
    String? shareText,
  }) async {
    final ctrl = context.read<AppController>();
    final safeName =
        '${sanitizeFileName(p.basenameWithoutExtension(fileName))}.$ext';

    if (share) {
      final outPath = p.join(ctrl.paths.exportsDir.path, safeName);
      final File shareFile;
      if (p.equals(file.path, outPath)) {
        shareFile = file;
      } else {
        shareFile = await file.copy(outPath);
      }
      if (!context.mounted) return true;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(shareFile.path)],
          text: shareText ?? safeName,
        ),
      );
      return true;
    }

    final fileLen = await file.length();
    if (FilePicker.supportsSaveFileFromStream &&
        fileLen > streamSaveThresholdBytes) {
      final stream = file.openRead().map(
            (chunk) => chunk is Uint8List ? chunk : Uint8List.fromList(chunk),
          );
      final uri = await FilePicker.saveFileFromStream(
        dialogTitle: safeName,
        fileName: safeName,
        data: stream,
        mimeType: mimeType,
        windowsOptions: WindowsOptions(saveExtensions: [ext]),
        linuxOptions: LinuxOptions(saveExtensions: [ext]),
      );
      return uri != null;
    }

    final bytes = await file.readAsBytes();
    final uri = await FilePicker.saveFile(
      dialogTitle: safeName,
      fileName: safeName,
      bytes: bytes,
      mimeType: mimeType,
      windowsOptions: WindowsOptions(saveExtensions: [ext]),
      linuxOptions: LinuxOptions(saveExtensions: [ext]),
    );
    return uri != null;
  }

  /// Saves a single file with native dialog (chunked stream when `> 15 MB`)
  /// or shares via OS Share Sheet.
  static Future<bool> saveOrShareBytes({
    required BuildContext context,
    required Uint8List bytes,
    required String fileName,
    required String ext,
    required String mimeType,
    required bool share,
    String? shareText,
  }) async {
    final ctrl = context.read<AppController>();
    final safeName = '${sanitizeFileName(p.basenameWithoutExtension(fileName))}.$ext';

    if (share) {
      final outFile = File(p.join(ctrl.paths.exportsDir.path, safeName));
      await outFile.writeAsBytes(bytes, flush: true);
      if (!context.mounted) return true;
      await SharePlus.instance.share(
        ShareParams(
          files: [XFile(outFile.path)],
          text: shareText ?? safeName,
        ),
      );
      return true;
    }

    if (FilePicker.supportsSaveFileFromStream &&
        bytes.length > streamSaveThresholdBytes) {
      final uri = await FilePicker.saveFileFromStream(
        dialogTitle: safeName,
        fileName: safeName,
        data: _chunkBytes(bytes, 2 * 1024 * 1024),
        mimeType: mimeType,
        windowsOptions: WindowsOptions(saveExtensions: [ext]),
        linuxOptions: LinuxOptions(saveExtensions: [ext]),
      );
      return uri != null;
    }

    final uri = await FilePicker.saveFile(
      dialogTitle: safeName,
      fileName: safeName,
      bytes: bytes,
      mimeType: mimeType,
      windowsOptions: WindowsOptions(saveExtensions: [ext]),
      linuxOptions: LinuxOptions(saveExtensions: [ext]),
    );
    return uri != null;
  }

  /// Saves multiple files to a folder (Desktop) or shares them (Android SAF-safe).
  static Future<int> saveOrShareMultipleFiles({
    required BuildContext context,
    required List<({String name, Uint8List bytes})> files,
    required bool share,
    String? shareText,
  }) async {
    final ctrl = context.read<AppController>();
    final written = <File>[];
    var useShare = share || Platform.isAndroid || Platform.isIOS;

    Directory? targetDir;
    if (!useShare) {
      final uri = await FilePicker.pickDirectory();
      if (uri == null) return 0;
      if (uri.scheme == 'file') {
        targetDir = Directory.fromUri(uri);
      } else {
        useShare = true;
      }
    }

    targetDir ??= Directory(
      p.join(
        ctrl.paths.exportsDir.path,
        'batch_${DateTime.now().millisecondsSinceEpoch}',
      ),
    );
    await targetDir.create(recursive: true);

    for (final item in files) {
      final f = File(p.join(targetDir.path, item.name));
      await f.writeAsBytes(item.bytes, flush: true);
      written.add(f);
    }

    if (useShare && written.isNotEmpty && context.mounted) {
      await SharePlus.instance.share(
        ShareParams(
          files: written.map((f) => XFile(f.path)).toList(),
          text: shareText,
        ),
      );
    }
    return written.length;
  }
}
