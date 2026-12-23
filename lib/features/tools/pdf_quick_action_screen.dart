import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/pdf/pdf_encryptor.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../ui/theme/app_theme.dart';
import 'source_picker.dart';

enum PdfQuickActionKind { extractPages, lockPdf, compressPdf }

/// Focused offline PDF utility screen for:
/// - **Extract PDF Pages**: Tap page thumbnails to pick & export a subset PDF
/// - **Lock**: Password-protect any library document or PDF (ISO RC4-128)
/// - **Compress**: Re-encode with Original / Medium / Small profiles & real size readout
class PdfQuickActionScreen extends StatefulWidget {
  final PdfQuickActionKind kind;
  final ToolSource source;

  const PdfQuickActionScreen({
    super.key,
    required this.kind,
    required this.source,
  });

  @override
  State<PdfQuickActionScreen> createState() => _PdfQuickActionScreenState();
}

class _PdfQuickActionScreenState extends State<PdfQuickActionScreen> {
  final Set<int> _selectedIndices = {};
  final TextEditingController _passwordCtrl = TextEditingController();
  bool _obscure = true;
  PdfCompression _compression = PdfCompression.medium;
  bool _working = false;
  Uint8List? _resultPdf;
  int? _originalSize;

  @override
  void initState() {
    super.initState();
    if (widget.kind == PdfQuickActionKind.extractPages) {
      for (int i = 0; i < widget.source.pageImages.length; i++) {
        _selectedIndices.add(i);
      }
    }
    _measureOriginal();
  }

  @override
  void dispose() {
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _measureOriginal() async {
    if (widget.source.pdfFile != null) {
      final len = await widget.source.pdfFile!.length();
      if (mounted) setState(() => _originalSize = len);
    } else {
      int sum = 0;
      for (final img in widget.source.pageImages) {
        sum += img.length;
      }
      if (mounted) setState(() => _originalSize = sum);
    }
    if (widget.kind == PdfQuickActionKind.compressPdf) {
      await _buildOutput();
    }
  }

  Future<Uint8List?> _buildOutput() async {
    final l10n = AppLocalizations.of(context);
    if (widget.kind == PdfQuickActionKind.extractPages &&
        _selectedIndices.isEmpty) {
      return null;
    }
    if (widget.kind == PdfQuickActionKind.lockPdf &&
        _passwordCtrl.text.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(l10n.enterPasswordOrDisable)),
      );
      return null;
    }

    setState(() => _working = true);
    try {
      Uint8List pdfBytes;
      if (widget.kind == PdfQuickActionKind.lockPdf &&
          widget.source.pdfFile != null) {
        // Fast native encryption directly on existing PDF bytes without re-rasterizing!
        final raw = await widget.source.pdfFile!.readAsBytes();
        pdfBytes = PdfEncryptor.encrypt(raw, userPassword: _passwordCtrl.text);
      } else {
        final pages = widget.kind == PdfQuickActionKind.extractPages
            ? (_selectedIndices.toList()..sort())
                .map((i) => widget.source.pageImages[i])
                .toList()
            : widget.source.pageImages;
        pdfBytes = await PdfGenerator.buildPdf(
          pageImages: pages,
          title: widget.source.title,
          compression: _compression,
          password: widget.kind == PdfQuickActionKind.lockPdf
              ? _passwordCtrl.text
              : null,
          fitToImage: true,
        );
      }
      if (mounted) {
        setState(() {
          _resultPdf = pdfBytes;
          _working = false;
        });
      }
      return pdfBytes;
    } catch (e) {
      if (!mounted) return null;
      setState(() => _working = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
      return null;
    }
  }

  Future<void> _export({required bool share}) async {
    final bytes =
        (widget.kind == PdfQuickActionKind.compressPdf && _resultPdf != null)
            ? _resultPdf
            : await _buildOutput();
    if (bytes == null || !mounted) return;
    final suffix = switch (widget.kind) {
      PdfQuickActionKind.extractPages => '_extracted',
      PdfQuickActionKind.lockPdf => '_locked',
      PdfQuickActionKind.compressPdf => '_compressed',
    };
    final ok = await ToolSourcePicker.saveOrShareBytes(
      context: context,
      bytes: bytes,
      fileName: '${widget.source.title}$suffix',
      ext: 'pdf',
      mimeType: 'application/pdf',
      share: share,
      shareText: widget.source.title,
    );
    if (ok && !share && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved PDF (${PdfGenerator.formatBytes(bytes.length)})'),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final title = switch (widget.kind) {
      PdfQuickActionKind.extractPages => l10n.extractPdfPages,
      PdfQuickActionKind.lockPdf => l10n.lockPdf,
      PdfQuickActionKind.compressPdf => l10n.compressPdf,
    };

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: Column(
        children: [
          if (widget.kind == PdfQuickActionKind.extractPages) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
              child: Row(
                children: [
                  Text(
                    l10n.selectedCount(_selectedIndices.length),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => setState(() {
                      if (_selectedIndices.length ==
                          widget.source.pageImages.length) {
                        _selectedIndices.clear();
                      } else {
                        for (int i = 0;
                            i < widget.source.pageImages.length;
                            i++) {
                          _selectedIndices.add(i);
                        }
                      }
                    }),
                    child: Text(l10n.selectAll),
                  ),
                ],
              ),
            ),
            Expanded(
              child: GridView.builder(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 10,
                  childAspectRatio: 0.72,
                ),
                itemCount: widget.source.pageImages.length,
                itemBuilder: (_, idx) {
                  final sel = _selectedIndices.contains(idx);
                  return InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => setState(() {
                      if (sel) {
                        _selectedIndices.remove(idx);
                      } else {
                        _selectedIndices.add(idx);
                      }
                    }),
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: sel ? AppTheme.brandViolet : cs.outline,
                          width: sel ? 2.4 : 1,
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(
                            widget.source.pageImages[idx],
                            fit: BoxFit.cover,
                          ),
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: sel
                                    ? cs.primary
                                    : Colors.black54,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                '${idx + 1}',
                                style: TextStyle(
                                  color: sel ? cs.onPrimary : Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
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
          ] else
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Card(
                    margin: EdgeInsets.zero,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            widget.source.title,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(height: 6),
                          if (_originalSize != null)
                            Text(
                              'Original: ${PdfGenerator.formatBytes(_originalSize!)}',
                              style: TextStyle(
                                color: cs.onSurface.withAlpha(165),
                              ),
                            ),
                          if (_resultPdf != null &&
                              widget.kind == PdfQuickActionKind.compressPdf) ...[
                            const SizedBox(height: 4),
                            Text(
                              'Output: ${PdfGenerator.formatBytes(_resultPdf!.length)}',
                              style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppTheme.brandVioletHighlight,
                              ),
                            ),
                          ],
                          if (widget.kind == PdfQuickActionKind.lockPdf) ...[
                            const SizedBox(height: 16),
                            TextField(
                              controller: _passwordCtrl,
                              obscureText: _obscure,
                              decoration: InputDecoration(
                                labelText: l10n.passwordProtect,
                                hintText: l10n.passwordHint,
                                suffixIcon: IconButton(
                                  icon: Icon(_obscure
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined),
                                  onPressed: () =>
                                      setState(() => _obscure = !_obscure),
                                ),
                              ),
                            ),
                          ],
                          if (widget.kind == PdfQuickActionKind.compressPdf) ...[
                            const SizedBox(height: 16),
                            Text(
                              l10n.compression,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600),
                            ),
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
                              onSelectionChanged: (s) {
                                setState(() => _compression = s.first);
                                _buildOutput();
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_working) ...[
                    const SizedBox(height: 16),
                    const Center(child: CircularProgressIndicator()),
                  ],
                ],
              ),
            ),
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(top: BorderSide(color: cs.outline)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _working ? null : () => _export(share: false),
                      icon: const Icon(Icons.save_alt_outlined, size: 18),
                      label: Text(l10n.save),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _working ? null : () => _export(share: true),
                      icon: const Icon(Icons.ios_share_outlined, size: 18),
                      label: Text(l10n.share),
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
