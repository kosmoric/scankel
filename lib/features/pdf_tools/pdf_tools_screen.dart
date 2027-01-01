import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/pdf/pdf_tools.dart';
import '../../core/state/app_controller.dart';
import '../document/document_detail_screen.dart';
import '../tools/source_picker.dart';

/// Dedicated on-device PDF Tools screen:
/// - Merge two or more existing PDFs
/// - Split an existing PDF into separate single-page PDFs (all or selected pages)
/// - Import an existing PDF into the library for cropping, filtering, signing, and OCR
class PdfToolsScreen extends StatefulWidget {
  const PdfToolsScreen({super.key});

  @override
  State<PdfToolsScreen> createState() => _PdfToolsScreenState();
}

class _PdfToolsScreenState extends State<PdfToolsScreen> {
  final List<File> _mergeQueue = [];
  File? _splitSource;
  final TextEditingController _pageRangeCtrl = TextEditingController();
  final TextEditingController _passwordCtrl = TextEditingController();
  PdfCompression _compression = PdfCompression.medium;
  bool _working = false;
  String? _status;

  Future<void> _addMergeFiles() async {
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    if (files.isEmpty) return;
    setState(() {
      for (final f in files) {
        final path = f.path;
        if (path != null) _mergeQueue.add(File(path));
      }
    });
  }

  Future<void> _runMerge() async {
    if (_mergeQueue.length < 2) return;
    final ctrl = context.read<AppController>();
    setState(() {
      _working = true;
      _status = 'Merging PDFs…';
    });
    File? mergedFile;
    try {
      mergedFile = await PdfTools.mergePdfFilesToFile(
        files: _mergeQueue,
        outputDir: ctrl.paths.tempDir,
        title: 'Merged_${DateTime.now().millisecondsSinceEpoch}',
        compression: _compression,
        password: _passwordCtrl.text.trim().isEmpty
            ? null
            : _passwordCtrl.text.trim(),
        onProgress: (cur, total) {
          if (mounted) {
            setState(() => _status = 'Reading PDF $cur of $total…');
          }
        },
      );

      final outLen = await mergedFile.length();
      if (!mounted) return;
      final saved = await ToolSourcePicker.saveOrShareFile(
        context: context,
        file: mergedFile,
        fileName: 'ScankelMerged',
        ext: 'pdf',
        mimeType: 'application/pdf',
        share: false,
      );
      if (!saved || !mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Merged PDF saved (${PdfGenerator.formatBytes(outLen)})'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Merge failed: $e')),
      );
    } finally {
      if (mergedFile != null) {
        mergedFile.delete().catchError((_) => mergedFile!);
      }
      if (mounted) {
        setState(() {
          _working = false;
          _status = null;
        });
      }
    }
  }

  Set<int>? _parsePageSelection(String input) {
    final trimmed = input.trim();
    if (trimmed.isEmpty) return null;
    final pages = <int>{};
    for (final part in trimmed.split(',')) {
      final token = part.trim();
      if (token.isEmpty) continue;
      if (token.contains('-')) {
        final bounds = token.split('-');
        if (bounds.length == 2) {
          final start = int.tryParse(bounds[0].trim());
          final end = int.tryParse(bounds[1].trim());
          if (start != null && end != null && start >= 1 && end >= start) {
            for (int i = start; i <= end; i++) {
              pages.add(i);
            }
          }
        }
      } else {
        final n = int.tryParse(token);
        if (n != null && n >= 1) pages.add(n);
      }
    }
    return pages.isEmpty ? null : pages;
  }

  Future<void> _pickSplitSource() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    final path = picked?.path;
    if (path == null) return;
    setState(() => _splitSource = File(path));
  }

  Future<void> _runSplit() async {
    final src = _splitSource;
    if (src == null) return;
    final l10n = AppLocalizations.of(context);
    final ctrl = context.read<AppController>();

    Directory outputDir;
    var shareAfterSplit = false;
    if (Platform.isAndroid || Platform.isIOS) {
      // Android SAF pickDirectory returns content:// URIs that dart:io cannot write
      // directly. Stage split PDFs in exportsDir and launch the native Share sheet.
      outputDir = Directory(
        p.join(
          ctrl.paths.exportsDir.path,
          'split_${DateTime.now().millisecondsSinceEpoch}',
        ),
      );
      shareAfterSplit = true;
    } else {
      final outDirUri = await FilePicker.pickDirectory(
        dialogTitle: l10n.splitPdf,
      );
      if (outDirUri == null) return;
      if (outDirUri.scheme == 'file') {
        outputDir = Directory.fromUri(outDirUri);
      } else {
        outputDir = Directory(
          p.join(
            ctrl.paths.exportsDir.path,
            'split_${DateTime.now().millisecondsSinceEpoch}',
          ),
        );
        shareAfterSplit = true;
      }
    }

    setState(() {
      _working = true;
      _status = '${l10n.splitPdf}…';
    });
    try {
      final pages = _parsePageSelection(_pageRangeCtrl.text);
      final files = await PdfTools.splitPdfFile(
        pdfFile: src,
        outputDir: outputDir,
        selectedPages: pages,
        compression: _compression,
        password: _passwordCtrl.text.trim().isEmpty
            ? null
            : _passwordCtrl.text.trim(),
        scratchDir: ctrl.paths.tempDir,
        onProgress: (cur, total) {
          if (mounted) {
            setState(() => _status = l10n.pageOf(cur, total));
          }
        },
      );
      if (!mounted) return;
      if (shareAfterSplit && files.isNotEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.splitShareHint.replaceAll('{n}', '${files.length}'))),
        );
        await SharePlus.instance.share(
          ShareParams(
            files: files.map((f) => XFile(f.path)).toList(),
            text: p.basenameWithoutExtension(src.path),
          ),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.splitDone(files.length))),
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Split failed: $e')),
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

  Future<void> _importPdfIntoLibrary() async {
    final picked = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['pdf'],
    );
    final path = picked?.path;
    if (path == null || !mounted) return;
    final ctrl = context.read<AppController>();
    try {
      final doc = await ctrl.importPdfAsDocument(File(path));
      if (!mounted) return;
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => DocumentDetailScreen(documentId: doc.id),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Import failed: $e')),
      );
    }
  }

  @override
  void dispose() {
    _pageRangeCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.pdfTools)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_status != null) ...[
            Card(
              margin: const EdgeInsets.only(bottom: 14),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 12),
                    Text(_status!),
                  ],
                ),
              ),
            ),
          ],
          // Shared compression & optional password controls
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(l10n.compression,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  SegmentedButton<PdfCompression>(
                    segments: [
                      ButtonSegment(
                        value: PdfCompression.original,
                        label: Text(l10n.original),
                      ),
                      ButtonSegment(
                        value: PdfCompression.medium,
                        label: Text(l10n.medium),
                      ),
                      ButtonSegment(
                        value: PdfCompression.small,
                        label: Text(l10n.small),
                      ),
                    ],
                    selected: {_compression},
                    showSelectedIcon: false,
                    onSelectionChanged: (s) =>
                        setState(() => _compression = s.first),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passwordCtrl,
                    obscureText: true,
                    decoration: InputDecoration(
                      labelText: l10n.passwordProtect,
                      hintText: l10n.passwordHint,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Merge PDFs Card
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.call_merge_outlined, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        l10n.mergePdfs,
                        style: const TextStyle(
                            fontSize: 15.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_mergeQueue.isNotEmpty)
                    ...List.generate(_mergeQueue.length, (i) {
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: Text('${i + 1}.',
                            style: const TextStyle(fontWeight: FontWeight.w600)),
                        title: Text(
                          p.basename(_mergeQueue[i].path),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        trailing: IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          onPressed: () =>
                              setState(() => _mergeQueue.removeAt(i)),
                        ),
                      );
                    }),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _working ? null : _addMergeFiles,
                          icon: const Icon(Icons.add, size: 18),
                          label: Text(l10n.addPdf),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: (_mergeQueue.length >= 2 && !_working)
                              ? _runMerge
                              : null,
                          icon: const Icon(Icons.check, size: 18),
                          label: Text(l10n.mergePdfs),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Split PDF Card
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.call_split_outlined, size: 20),
                      const SizedBox(width: 8),
                      Text(
                        l10n.splitPdf,
                        style: const TextStyle(
                            fontSize: 15.5, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (_splitSource != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        p.basename(_splitSource!.path),
                        style: TextStyle(
                          fontSize: 13.5,
                          color: cs.onSurface.withAlpha(200),
                        ),
                      ),
                    ),
                  TextField(
                    controller: _pageRangeCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.pagesOptional,
                      hintText: l10n.pagesRangeHint,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: _working ? null : _pickSplitSource,
                          icon: const Icon(Icons.folder_open_outlined, size: 18),
                          label: Text(l10n.choosePdf),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: FilledButton.icon(
                          onPressed: (_splitSource != null && !_working)
                              ? _runSplit
                              : null,
                          icon: const Icon(Icons.content_cut, size: 18),
                          label: Text(l10n.splitPdf),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Import PDF to Editable Document
          Card(
            margin: EdgeInsets.zero,
            child: ListTile(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: Text(l10n.importPdf,
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              subtitle: Text(
                l10n.importPdfSubtitle,
                style: const TextStyle(fontSize: 12.5),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: _working ? null : _importPdfIntoLibrary,
            ),
          ),
        ],
      ),
    );
  }
}
