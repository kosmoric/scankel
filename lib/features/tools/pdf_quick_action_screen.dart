import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/pdf/pdf_encryptor.dart';
import '../../core/pdf/pdf_generator.dart';
import '../../core/pdf/pdf_tools.dart';
import '../../core/state/app_controller.dart';
import 'source_picker.dart';

enum PdfQuickActionKind { extractPages, lockPdf, compressPdf }

/// Focused private on-device PDF utility screen for:
/// - **Extract PDF Pages**: Tap page thumbnails to pick & export a subset PDF
/// - **Protect PDF (Lock)**: Password-protect any library doc or PDF with
///   confirm-password check (`AES-256` on Android via Apache-2.0 `pdfbox-android`
///   / ISO 32000-1 `RC4-128` on Desktop)
/// - **Compress PDF**: 4 graduated monochrome tiers (`Light` 180 DPI q=86,
///   `Balanced` 150 DPI q=74, `High` 120 DPI q=60, `Maximum` 96 DPI q=45) with
///   streaming page-by-page progress bar and exact `Before -> After` savings badge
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
  final TextEditingController _confirmCtrl = TextEditingController();

  bool _obscurePassword = true;
  bool _obscureConfirm = true;
  String? _passwordError;

  PdfCompressTier _tier = PdfCompressTier.balanced;
  bool _working = false;
  double _progress = 0.0;
  int _progressPage = 0;
  int _progressTotal = 0;
  int _workToken = 0;

  Uint8List? _resultPdf;
  File? _resultFile;
  int? _originalSize;
  int? _compressedSize;
  String? _encryptionAlgo;

  @override
  void initState() {
    super.initState();
    if (widget.kind == PdfQuickActionKind.extractPages) {
      for (int i = 0; i < widget.source.pageImages.length; i++) {
        _selectedIndices.add(i);
      }
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _measureOriginalAndInit();
    });
  }

  @override
  void dispose() {
    _passwordCtrl.dispose();
    _confirmCtrl.dispose();
    _cleanupTempOutput();
    super.dispose();
  }

  void _cleanupTempOutput() {
    final f = _resultFile;
    _resultFile = null;
    if (f != null) {
      f.delete().catchError((_) => f);
    }
  }

  Future<void> _measureOriginalAndInit() async {
    int orig = 0;
    if (widget.source.pdfFile != null) {
      orig = await widget.source.pdfFile!.length();
    } else {
      for (final img in widget.source.pageImages) {
        orig += img.length;
      }
    }
    if (!mounted) return;
    setState(() => _originalSize = orig);

    if (widget.kind == PdfQuickActionKind.compressPdf) {
      await _buildOutput();
    }
  }

  bool _validatePasswords(AppLocalizations l10n) {
    final pwd = _passwordCtrl.text;
    final confirm = _confirmCtrl.text;
    if (pwd.isEmpty) {
      setState(() => _passwordError = l10n.enterPassword);
      return false;
    }
    if (pwd != confirm) {
      setState(() => _passwordError = l10n.passwordsDoNotMatch);
      return false;
    }
    if (_passwordError != null) {
      setState(() => _passwordError = null);
    }
    return true;
  }

  Future<Uint8List?> _buildOutput() async {
    if (widget.kind == PdfQuickActionKind.extractPages &&
        _selectedIndices.isEmpty) {
      return null;
    }
    if (widget.kind == PdfQuickActionKind.lockPdf &&
        !_validatePasswords(AppLocalizations.of(context))) {
      return null;
    }

    final token = ++_workToken;
    setState(() {
      _working = true;
      _progress = 0.0;
      _progressPage = 0;
      _progressTotal = 0;
    });

    try {
      final ctrl = context.read<AppController>();
      Uint8List pdfBytes;
      File? writtenFile;
      String? algo;

      if (widget.kind == PdfQuickActionKind.compressPdf) {
        final res = await PdfGenerator.compressPdf(
          title: widget.source.title,
          tier: _tier,
          pdfFile: widget.source.pdfFile,
          pageImages: widget.source.pdfFile == null
              ? widget.source.pageImages
              : null,
          originalSizeOverride: _originalSize,
          outputDir: ctrl.paths.tempDir,
          onProgress: (p, curr, tot) {
            if (!mounted || _workToken != token) return;
            setState(() {
              _progress = p;
              _progressPage = curr;
              _progressTotal = tot;
            });
          },
        );
        pdfBytes = res.pdfBytes;
        writtenFile = res.outputFile;
        if (mounted && _workToken == token) {
          _cleanupTempOutput();
          setState(() {
            _originalSize = res.originalBytes;
            _compressedSize = res.compressedBytes;
            _resultPdf = pdfBytes;
            _resultFile = writtenFile;
            _working = false;
            _progress = 1.0;
          });
        } else if (writtenFile != null) {
          // Stale compression job superseded by a newer tier tap — remove temp file.
          writtenFile.delete().catchError((_) => writtenFile!);
        }
        return pdfBytes;
      }

      if (widget.kind == PdfQuickActionKind.lockPdf) {
        if (widget.source.pdfFile != null) {
          try {
            final res = await PdfEncryptor.protectPdfFile(
              inputFile: widget.source.pdfFile!,
              outputDir: ctrl.paths.tempDir,
              userPassword: _passwordCtrl.text,
            );
            writtenFile = res.outputFile;
            algo = res.algorithm;
            pdfBytes = await writtenFile.readAsBytes();
          } catch (_) {
            // Desktop fallback when an external PDF uses compressed /ObjStm streams:
            // rasterize cleanly at 180 DPI and rebuild + encrypt in pure Dart.
            final raw = await widget.source.pdfFile!.readAsBytes();
            final rendered = await PdfTools.renderPagesToPng(raw, dpi: 180);
            pdfBytes = await PdfGenerator.buildPdf(
              pageImages: rendered,
              title: widget.source.title,
              tier: PdfCompressTier.light,
              password: _passwordCtrl.text,
              fitToImage: true,
              scratchDir: ctrl.paths.tempDir,
            );
            algo = Platform.isAndroid ? 'AES-256' : 'RC4-128';
          }
        } else {
          pdfBytes = await PdfGenerator.buildPdf(
            pageImages: widget.source.pageImages,
            title: widget.source.title,
            tier: PdfCompressTier.light,
            password: _passwordCtrl.text,
            fitToImage: true,
            scratchDir: ctrl.paths.tempDir,
          );
          algo = Platform.isAndroid ? 'AES-256' : 'RC4-128';
        }
      } else {
        final pages = (_selectedIndices.toList()..sort())
            .map((i) => widget.source.pageImages[i])
            .toList();
        pdfBytes = await PdfGenerator.buildPdf(
          pageImages: pages,
          title: widget.source.title,
          compression: PdfCompression.original,
          fitToImage: true,
        );
      }

      if (mounted && _workToken == token) {
        _cleanupTempOutput();
        setState(() {
          _resultPdf = pdfBytes;
          _resultFile = writtenFile;
          _compressedSize = pdfBytes.length;
          _encryptionAlgo = algo;
          _working = false;
          _progress = 1.0;
        });
      } else if (writtenFile != null) {
        writtenFile.delete().catchError((_) => writtenFile!);
      }
      return pdfBytes;
    } catch (e) {
      if (!mounted || _workToken != token) return null;
      setState(() => _working = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Failed: $e')),
      );
      return null;
    }
  }

  Future<void> _export({required bool share}) async {
    File? readyFile = _resultFile;
    Uint8List? bytes = _resultPdf;

    if (widget.kind != PdfQuickActionKind.compressPdf ||
        (readyFile == null && bytes == null)) {
      bytes = await _buildOutput();
      readyFile = _resultFile;
    }
    if (!mounted) return;
    if (readyFile == null && bytes == null) return;

    final suffix = switch (widget.kind) {
      PdfQuickActionKind.extractPages => '_extracted',
      PdfQuickActionKind.lockPdf => '_protected',
      PdfQuickActionKind.compressPdf => '_compressed_${_tier.name}',
    };
    final outName = '${widget.source.title}$suffix';

    bool ok;
    int savedLen;
    final hasFile = readyFile != null && await readyFile.exists();
    if (!mounted) return;
    if (hasFile) {
      savedLen = await readyFile.length();
      if (!mounted) return;
      ok = await ToolSourcePicker.saveOrShareFile(
        context: context,
        file: readyFile,
        fileName: outName,
        ext: 'pdf',
        mimeType: 'application/pdf',
        share: share,
        shareText: widget.source.title,
      );
    } else {
      final data = bytes!;
      savedLen = data.length;
      ok = await ToolSourcePicker.saveOrShareBytes(
        context: context,
        bytes: data,
        fileName: outName,
        ext: 'pdf',
        mimeType: 'application/pdf',
        share: share,
        shareText: widget.source.title,
      );
    }
    if (ok && !share && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Saved PDF (${PdfGenerator.formatBytes(savedLen)})'),
        ),
      );
    }
  }

  (String title, String subtitle) _tierCopy(
      PdfCompressTier tier, AppLocalizations l10n) {
    return switch (tier) {
      PdfCompressTier.light => (l10n.tierLight, l10n.tierLightDesc),
      PdfCompressTier.balanced => (l10n.tierBalanced, l10n.tierBalancedDesc),
      PdfCompressTier.high => (l10n.tierHigh, l10n.tierHighDesc),
      PdfCompressTier.maximum => (l10n.tierMaximum, l10n.tierMaximumDesc),
    };
  }

  Widget _buildSavingsBadge(ColorScheme cs, AppLocalizations l10n) {
    final orig = _originalSize;
    final out = _compressedSize;
    if (orig == null || orig <= 0 || out == null) {
      return const SizedBox.shrink();
    }
    final deltaPct = (((orig - out) / orig) * 100.0).round();
    final pctLabel = deltaPct >= 0 ? '-$deltaPct%' : '+${deltaPct.abs()}%';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          key: const ValueKey<String>('compress_savings_badge'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: cs.outline),
          ),
          child: Row(
            children: [
              Icon(Icons.compress_rounded, size: 18, color: cs.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${PdfGenerator.formatBytes(orig)} → ${PdfGenerator.formatBytes(out)}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                decoration: BoxDecoration(
                  color: cs.primary,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  pctLabel,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    color: cs.onPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (out >= orig)
          Padding(
            padding: const EdgeInsets.only(top: 6, left: 2, right: 2),
            child: Text(
              l10n.compressedNotSmaller,
              style: TextStyle(
                fontSize: 12,
                color: cs.onSurface.withAlpha(170),
                height: 1.35,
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
    final title = switch (widget.kind) {
      PdfQuickActionKind.extractPages => l10n.extractPdfPages,
      PdfQuickActionKind.lockPdf => l10n.protectPdf,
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
                          color: sel ? cs.primary : cs.outline,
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
                          PositionedDirectional(
                            top: 6,
                            end: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: sel ? cs.primary : Colors.black54,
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
                          Row(
                            children: [
                              Icon(
                                widget.kind == PdfQuickActionKind.lockPdf
                                    ? Icons.lock_outline_rounded
                                    : Icons.picture_as_pdf_outlined,
                                size: 20,
                                color: cs.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  widget.source.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 15.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          if (_originalSize != null) ...[
                            const SizedBox(height: 6),
                            Text(
                              '${l10n.original}: ${PdfGenerator.formatBytes(_originalSize!)}',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: cs.onSurface.withAlpha(165),
                              ),
                            ),
                          ],

                          // ---- COMPRESS PDF (4 GRADUATED TIERS) ----
                          if (widget.kind ==
                              PdfQuickActionKind.compressPdf) ...[
                            const SizedBox(height: 14),
                            if (_working) ...[
                              Text(
                                _progressTotal > 0
                                    ? '${l10n.compressingPdf} ($_progressPage / $_progressTotal)'
                                    : l10n.compressingPdf,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cs.onSurface.withAlpha(185),
                                ),
                              ),
                              const SizedBox(height: 6),
                              LinearProgressIndicator(
                                value: _progress > 0 ? _progress : null,
                                minHeight: 5,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              const SizedBox(height: 12),
                            ] else if (_compressedSize != null) ...[
                              _buildSavingsBadge(cs, l10n),
                              const SizedBox(height: 14),
                            ],
                            for (final tier in PdfCompressTier.values) ...[
                              Builder(
                                builder: (_) {
                                  final selected = _tier == tier;
                                  final (tTitle, tDesc) = _tierCopy(tier, l10n);
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: InkWell(
                                      key: ValueKey<String>(
                                          'compress_tier_${tier.name}'),
                                      borderRadius: BorderRadius.circular(12),
                                      onTap: () {
                                        if (_tier == tier && _resultPdf != null) {
                                          return;
                                        }
                                        setState(() => _tier = tier);
                                        _buildOutput();
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 12,
                                        ),
                                        decoration: BoxDecoration(
                                          color: selected
                                              ? cs.surfaceContainerHighest
                                              : cs.surfaceContainerLow,
                                          borderRadius:
                                              BorderRadius.circular(12),
                                          border: Border.all(
                                            color: selected
                                                ? cs.primary
                                                : cs.outline,
                                            width: selected ? 1.8 : 1.0,
                                          ),
                                        ),
                                        child: Row(
                                          children: [
                                            Icon(
                                              selected
                                                  ? Icons.radio_button_checked
                                                  : Icons.radio_button_off,
                                              size: 19,
                                              color: selected
                                                  ? cs.primary
                                                  : cs.onSurface.withAlpha(135),
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Row(
                                                    children: [
                                                      Text(
                                                        tTitle,
                                                        style: const TextStyle(
                                                          fontSize: 14,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                      if (tier ==
                                                          PdfCompressTier
                                                              .balanced) ...[
                                                        const SizedBox(width: 8),
                                                        Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                            horizontal: 7,
                                                            vertical: 2,
                                                          ),
                                                          decoration:
                                                              BoxDecoration(
                                                            color: cs.primary,
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                                        999),
                                                          ),
                                                          child: Text(
                                                            l10n.recommended,
                                                            style: TextStyle(
                                                              fontSize: 10,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w700,
                                                              color:
                                                                  cs.onPrimary,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                  const SizedBox(height: 2),
                                                  Text(
                                                    '$tDesc · q=${tier.jpegQuality}',
                                                    style: TextStyle(
                                                      fontSize: 12,
                                                      color: cs.onSurface
                                                          .withAlpha(165),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                            ],
                          ],

                          // ---- PROTECT PDF (PASSWORD + CONFIRM PASSWORD) ----
                          if (widget.kind == PdfQuickActionKind.lockPdf) ...[
                            const SizedBox(height: 14),
                            Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 3.5),
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHighest,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(color: cs.outline),
                                ),
                                child: Text(
                                  _encryptionAlgo != null
                                      ? l10n.pdfProtectedWith(_encryptionAlgo!)
                                      : (Platform.isAndroid
                                          ? 'AES-256 · On-Device'
                                          : 'RC4-128 · ISO 32000-1'),
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              key: const ValueKey<String>('protect_pdf_password'),
                              controller: _passwordCtrl,
                              obscureText: _obscurePassword,
                              onChanged: (_) =>
                                  setState(() => _passwordError = null),
                              decoration: InputDecoration(
                                labelText: l10n.passwordProtect,
                                hintText: l10n.passwordHint,
                                suffixIcon: IconButton(
                                  icon: Icon(_obscurePassword
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined),
                                  onPressed: () => setState(
                                      () => _obscurePassword = !_obscurePassword),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            TextField(
                              key: const ValueKey<String>(
                                  'protect_pdf_confirm_password'),
                              controller: _confirmCtrl,
                              obscureText: _obscureConfirm,
                              onChanged: (_) {
                                if (_passwordError != null) {
                                  setState(() => _passwordError = null);
                                }
                              },
                              decoration: InputDecoration(
                                labelText: l10n.confirmPassword,
                                hintText: l10n.confirmPassword,
                                errorText: _passwordError,
                                suffixIcon: IconButton(
                                  icon: Icon(_obscureConfirm
                                      ? Icons.visibility_off_outlined
                                      : Icons.visibility_outlined),
                                  onPressed: () => setState(
                                      () => _obscureConfirm = !_obscureConfirm),
                                ),
                              ),
                            ),
                            if (!Platform.isAndroid &&
                                PdfEncryptor.hasNonLatin1Chars(
                                    _passwordCtrl.text)) ...[
                              const SizedBox(height: 8),
                              Text(
                                l10n.rc4AsciiPasswordHint,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: cs.error,
                                  height: 1.35,
                                ),
                              ),
                            ],
                            if (_working) ...[
                              const SizedBox(height: 14),
                              Text(
                                l10n.encryptingPdf,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: cs.onSurface.withAlpha(185),
                                ),
                              ),
                              const SizedBox(height: 6),
                              const LinearProgressIndicator(minHeight: 4),
                            ],
                          ],
                        ],
                      ),
                    ),
                  ),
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
                      key: const ValueKey<String>('pdf_quick_save_btn'),
                      onPressed: _working ? null : () => _export(share: false),
                      icon: const Icon(Icons.save_alt_outlined, size: 18),
                      label: Text(l10n.save),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      key: const ValueKey<String>('pdf_quick_share_btn'),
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
