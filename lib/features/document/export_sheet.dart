import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../core/pdf/pdf_encryptor.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/glass_surface.dart';
import '../tools/pdf_quick_action_screen.dart';
import '../tools/source_picker.dart';

/// Modal bottom sheet for exporting documents as PDF, JPG, or PNG with ZERO watermarks,
/// optional PDF compression profiles, and optional ISO 32000-1 password encryption.
class ExportSheet extends StatefulWidget {
  final ScannedDocument document;

  const ExportSheet({super.key, required this.document});

  static Future<void> show(BuildContext context, ScannedDocument doc) {
    return showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => ExportSheet(document: doc),
    );
  }

  @override
  State<ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<ExportSheet> {
  ExportFormat _format = ExportFormat.pdf;
  /// `null` represents true full-resolution Original (zero downscaling).
  PdfCompressTier? _tier;
  bool _enablePassword = false;
  final TextEditingController _passwordCtrl = TextEditingController();
  final TextEditingController _confirmCtrl = TextEditingController();
  bool _obscure = true;
  bool _obscureConfirm = true;
  String? _passwordError;
  bool _exporting = false;
  String? _status;

  @override
  void initState() {
    super.initState();
    final def = context.read<AppController>().settings.defaultCompression;
    _tier = switch (def) {
      PdfCompression.original => null,
      PdfCompression.medium => PdfCompressTier.balanced,
      PdfCompression.small => PdfCompressTier.high,
    };
  }

  Future<void> _openDedicatedPdfTool(PdfQuickActionKind kind) async {
    final ctrl = context.read<AppController>();
    final nav = Navigator.of(context);
    final pages = <Uint8List>[];
    for (final page in widget.document.pages) {
      pages.add(await ctrl.repository.readProcessedBytes(page));
    }
    if (!mounted || pages.isEmpty) return;
    nav.pop();
    nav.push(
      SmoothFadeSlideRoute(
        builder: (_) => PdfQuickActionScreen(
          kind: kind,
          source: ToolSource(
            title: widget.document.title,
            pageImages: pages,
            libraryDoc: widget.document,
          ),
        ),
      ),
    );
  }

  String _sanitizeName(String name) =>
      name.replaceAll(RegExp(r'[\\/:*?"<>|]+'), '_').trim();

  Future<void> _export({required bool shareAfter}) async {
    final l10n = AppLocalizations.of(context);
    if (_format == ExportFormat.pdf && _enablePassword) {
      if (_passwordCtrl.text.isEmpty) {
        setState(() => _passwordError = l10n.enterPasswordOrDisable);
        return;
      }
      if (_passwordCtrl.text != _confirmCtrl.text) {
        setState(() => _passwordError = l10n.passwordsDoNotMatch);
        return;
      }
      setState(() => _passwordError = null);
    }

    setState(() {
      _exporting = true;
      _status = 'Preparing ${_format.name.toUpperCase()}…';
    });

    try {
      final ctrl = context.read<AppController>();
      final baseName = _sanitizeName(widget.document.title);
      final safeBase = baseName.isEmpty ? 'ScankelScan' : baseName;

      if (_format == ExportFormat.pdf) {
        final pageBytes = <Uint8List>[];
        for (final page in widget.document.pages) {
          pageBytes.add(await ctrl.repository.readProcessedBytes(page));
        }

        final pdfBytes = await PdfGenerator.buildPdf(
          pageImages: pageBytes,
          title: widget.document.title,
          compression: PdfCompression.original,
          tier: _tier,
          isIdCard: widget.document.isIdCard,
          idCardCutBorder: ctrl.settings.idCardCutBorder,
          password: _enablePassword ? _passwordCtrl.text : null,
          scratchDir: ctrl.paths.tempDir,
        );

        final sizeStr = PdfGenerator.formatBytes(pdfBytes.length);

        if (shareAfter) {
          final tmp = File(p.join(ctrl.paths.exportsDir.path, '$safeBase.pdf'));
          await tmp.writeAsBytes(pdfBytes, flush: true);
          if (!mounted) return;
          Navigator.of(context).pop();
          await SharePlus.instance.share(
            ShareParams(files: [XFile(tmp.path)], text: widget.document.title),
          );
          return;
        }

        if (!mounted) return;
        final saved = await ToolSourcePicker.saveOrShareBytes(
          context: context,
          bytes: pdfBytes,
          fileName: safeBase,
          ext: 'pdf',
          mimeType: 'application/pdf',
          share: false,
        );

        if (!saved) {
          if (mounted) setState(() => _exporting = false);
          return;
        }

        if (!mounted) return;
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Saved PDF ($sizeStr)')),
        );
      } else {
        // Export JPG or PNG (single file if 1 page, folder or share list if multiple).
        final ext = _format == ExportFormat.png ? 'png' : 'jpg';
        final mime = _format == ExportFormat.png ? 'image/png' : 'image/jpeg';
        final asPng = _format == ExportFormat.png;
        final exportedFiles = <File>[];

        Directory? targetDir;
        var openShareAfter = shareAfter;
        if (shareAfter) {
          targetDir = ctrl.paths.exportsDir;
        } else if (widget.document.pages.length > 1) {
          if (Platform.isAndroid || Platform.isIOS) {
            // Android SAF returns content:// URIs that dart:io cannot write directly.
            // Stage images in exportsDir and launch the native Share/Save sheet.
            targetDir = ctrl.paths.exportsDir;
            openShareAfter = true;
          } else {
            final dirUri = await FilePicker.pickDirectory(
              dialogTitle: l10n.export,
            );
            if (dirUri == null) {
              if (mounted) setState(() => _exporting = false);
              return;
            }
            if (dirUri.scheme == 'file') {
              targetDir = Directory.fromUri(dirUri);
            } else {
              targetDir = ctrl.paths.exportsDir;
              openShareAfter = true;
            }
          }
        }

        int totalBytes = 0;
        final maxEdge = _tier?.maxLongEdge ?? 0;
        final quality = _tier?.jpegQuality ?? 95;
        for (int i = 0; i < widget.document.pages.length; i++) {
          final page = widget.document.pages[i];
          final raw = await ctrl.repository.readProcessedBytes(page);
          final outBytes = await ImagePipeline.encodeForExport(
            sourceBytes: raw,
            maxLongEdge: maxEdge,
            jpegQuality: quality,
            asPng: asPng,
          );
          totalBytes += outBytes.length;

          final fileName = widget.document.pages.length == 1
              ? '$safeBase.$ext'
              : '${safeBase}_page_${(i + 1).toString().padLeft(2, '0')}.$ext';

          if (openShareAfter || targetDir != null) {
            final f = File(p.join((targetDir ?? ctrl.paths.exportsDir).path, fileName));
            await f.writeAsBytes(outBytes, flush: true);
            exportedFiles.add(f);
          } else {
            if (!mounted) return;
            final saved = await ToolSourcePicker.saveOrShareBytes(
              context: context,
              bytes: outBytes,
              fileName: p.basenameWithoutExtension(fileName),
              ext: ext,
              mimeType: mime,
              share: false,
            );
            if (!saved) {
              if (mounted) setState(() => _exporting = false);
              return;
            }
          }
        }

        if (!mounted) return;
        Navigator.of(context).pop();

        if (openShareAfter && exportedFiles.isNotEmpty) {
          await SharePlus.instance.share(
            ShareParams(
              files: exportedFiles.map((f) => XFile(f.path)).toList(),
              text: widget.document.title,
            ),
          );
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                l10n.exportedImages(
                  widget.document.pages.length,
                  ext.toUpperCase(),
                  PdfGenerator.formatBytes(totalBytes),
                ),
              ),
            ),
          );
        }
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
      setState(() {
        _exporting = false;
        _status = null;
      });
    }
  }

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return KosmoricGlass(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Text(
                    l10n.export,
                    style: const TextStyle(
                        fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      l10n.noWatermark,
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              Text(l10n.format,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SegmentedButton<ExportFormat>(
                segments: const [
                  ButtonSegment(value: ExportFormat.pdf, label: Text('PDF')),
                  ButtonSegment(value: ExportFormat.jpg, label: Text('JPG')),
                  ButtonSegment(value: ExportFormat.png, label: Text('PNG')),
                ],
                selected: {_format},
                showSelectedIcon: false,
                onSelectionChanged: (s) => setState(() => _format = s.first),
              ),
              const SizedBox(height: 16),
              Text(l10n.compression,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final entry in <(PdfCompressTier?, String)>[
                      (null, l10n.tierOriginal),
                      (PdfCompressTier.light, l10n.tierLight),
                      (PdfCompressTier.balanced, l10n.tierBalanced),
                      (PdfCompressTier.high, l10n.tierHigh),
                      (PdfCompressTier.maximum, l10n.tierMaximum),
                    ])
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 8),
                        child: ChoiceChip(
                          label: Text(entry.$2),
                          selected: _tier == entry.$1,
                          showCheckmark: false,
                          onSelected: (_) => setState(() => _tier = entry.$1),
                        ),
                      ),
                  ],
                ),
              ),
              if (_format == ExportFormat.pdf) ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    ActionChip(
                      avatar: const Icon(Icons.compress_rounded, size: 16),
                      label: Text(l10n.compressPdf),
                      onPressed: _exporting
                          ? null
                          : () => _openDedicatedPdfTool(
                              PdfQuickActionKind.compressPdf),
                    ),
                    ActionChip(
                      avatar: const Icon(Icons.lock_outline_rounded, size: 16),
                      label: Text(l10n.protectPdf),
                      onPressed: _exporting
                          ? null
                          : () =>
                              _openDedicatedPdfTool(PdfQuickActionKind.lockPdf),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(l10n.passwordProtect,
                      style: const TextStyle(fontSize: 14)),
                  value: _enablePassword,
                  onChanged: (v) => setState(() {
                    _enablePassword = v;
                    _passwordError = null;
                  }),
                ),
                if (_enablePassword) ...[
                  TextField(
                    controller: _passwordCtrl,
                    obscureText: _obscure,
                    onChanged: (_) => setState(() => _passwordError = null),
                    decoration: InputDecoration(
                      hintText: l10n.passwordHint,
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () => setState(() => _obscure = !_obscure),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: _confirmCtrl,
                    obscureText: _obscureConfirm,
                    onChanged: (_) {
                      if (_passwordError != null) {
                        setState(() => _passwordError = null);
                      }
                    },
                    decoration: InputDecoration(
                      hintText: l10n.confirmPassword,
                      errorText: _passwordError,
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscureConfirm
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                        onPressed: () =>
                            setState(() => _obscureConfirm = !_obscureConfirm),
                      ),
                    ),
                  ),
                  if (!Platform.isAndroid &&
                      PdfEncryptor.hasNonLatin1Chars(_passwordCtrl.text))
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        l10n.rc4AsciiPasswordHint,
                        style: TextStyle(
                          fontSize: 12,
                          color: cs.error,
                          height: 1.35,
                        ),
                      ),
                    ),
                ],
              ],
              if (_status != null) ...[
                const SizedBox(height: 12),
                Row(
                  children: [
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: 10),
                    Text(_status!, style: const TextStyle(fontSize: 13)),
                  ],
                ),
              ],
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed:
                          _exporting ? null : () => _export(shareAfter: true),
                      icon: const Icon(Icons.share_outlined, size: 18),
                      label: Text(l10n.share),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed:
                          _exporting ? null : () => _export(shareAfter: false),
                      icon: const Icon(Icons.save_alt_outlined, size: 18),
                      label: Text(l10n.save),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
