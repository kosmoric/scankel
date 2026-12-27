import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../core/ocr/ocr_service.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/glass_surface.dart';
import '../editor/crop_screen.dart';

/// Result returned when the user approves captured page(s) in [CaptureReviewScreen]
/// or taps "+ Scan Next" to continue capturing additional book spreads / pages.
class CaptureReviewResult {
  final List<Uint8List> originalPages;
  final List<QuadPoints> quads;
  final List<FilterParams> filters;

  /// When true, the caller (`CameraScanScreen`) keeps these reviewed pages in
  /// its session queue and resumes live capture for the next spread/page.
  final bool continueScanning;

  const CaptureReviewResult({
    required this.originalPages,
    required this.quads,
    required this.filters,
    this.continueScanning = false,
  });
}

/// Instant Post-Capture Review & Enhance screen:
/// - Automatically applies a clean, natural enhancement pass off the UI thread
///   (flattens lighting/shadows and sharpens text without inventing or removing content)
/// - Press-and-hold **Compare** pill to peek at the exact un-enhanced original
/// - Live visual filter thumbnail strip (`Enhance`, `Original`, `No Shadow`, `Crisp B&W`, `Grayscale`)
/// - Multi-page `< 1 / N >` switcher for batch scans
/// - Bottom bar: `Retake` · `Rotate` · `Crop` · `OCR` · **✓ Done**
class CaptureReviewScreen extends StatefulWidget {
  final List<Uint8List> pages;
  final List<QuadPoints>? initialQuads;
  /// Optional live camera quads captured at shutter press, used as fallback if
  /// high-res DocCornerNet misses or returns low confidence on the saved JPEG.
  final List<QuadPoints>? liveFallbackQuads;
  final DocumentFilter initialFilter;
  final List<FilterParams>? initialFilters;

  /// When true, native Android DocCornerNet detects corners & perspective-warps
  /// any page whose initial quad is full-frame during the single fast pass.
  final bool autoDetectQuad;

  /// When true (e.g., Book Scan mode), exposes a "+ Scan Next" pill to snap
  /// another spread while preserving all already-reviewed pages.
  final bool allowScanNext;

  /// Optional starting page index when returning with newly added spreads.
  final int initialIndex;

  const CaptureReviewScreen({
    super.key,
    required this.pages,
    this.initialQuads,
    this.liveFallbackQuads,
    this.initialFilter = DocumentFilter.magicColor,
    this.initialFilters,
    this.autoDetectQuad = false,
    this.allowScanNext = false,
    this.initialIndex = 0,
  });

  @override
  State<CaptureReviewScreen> createState() => _CaptureReviewScreenState();
}

class _CaptureReviewScreenState extends State<CaptureReviewScreen>
    with TickerProviderStateMixin {
  static const _filterOrder = [
    DocumentFilter.magicColor,
    DocumentFilter.original,
    DocumentFilter.shadowRemoval,
    DocumentFilter.crispBw,
    DocumentFilter.grayscale,
  ];

  late final List<Uint8List> _originals;
  late final List<QuadPoints> _quads;
  late final List<QuadPoints> _fallbackQuads;
  late final List<FilterParams> _filters;
  late final AnimationController _scanSweepCtrl;
  late final AnimationController _idleScanCtrl;
  final TransformationController _zoomCtrl = TransformationController();

  final Map<int, Uint8List> _warpedBaseCache = {};
  final Map<String, Uint8List> _previewCache = {};
  final Map<int, Map<DocumentFilter, Uint8List>> _thumbCache = {};

  int _index = 0;
  bool _enhancing = false;
  bool _sweeping = false;
  bool _comparingOriginal = false;
  bool _ocrBusy = false;

  @override
  void initState() {
    super.initState();
    _scanSweepCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 620),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _sweeping = false);
        }
      });
    _idleScanCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
    _originals = List<Uint8List>.from(widget.pages);
    _quads = List<QuadPoints>.generate(
      widget.pages.length,
      (i) => (widget.initialQuads != null && i < widget.initialQuads!.length)
          ? widget.initialQuads![i]
          : QuadPoints.full,
    );
    _fallbackQuads = List<QuadPoints>.generate(
      widget.pages.length,
      (i) => (widget.liveFallbackQuads != null &&
              i < widget.liveFallbackQuads!.length)
          ? widget.liveFallbackQuads![i]
          : QuadPoints.full,
    );
    _filters = List<FilterParams>.generate(
      widget.pages.length,
      (i) => (widget.initialFilters != null && i < widget.initialFilters!.length)
          ? widget.initialFilters![i]
          : FilterParams(filter: widget.initialFilter),
    );
    _index = widget.initialIndex.clamp(0, widget.pages.length - 1);
    _loadCurrentPage(
      animateSweep: _filters[_index].filter != DocumentFilter.original,
    );
  }

  @override
  void dispose() {
    _zoomCtrl.dispose();
    _idleScanCtrl.dispose();
    _scanSweepCtrl.dispose();
    super.dispose();
  }

  String _previewKey(int idx, FilterParams fp) =>
      '${idx}_${fp.filter.name}_${fp.quarterTurns}';

  Future<void> _loadCurrentPage({bool animateSweep = false}) async {
    final idx = _index;
    final fp = _filters[idx];
    final key = _previewKey(idx, fp);
    final isOriginal =
        fp.filter == DocumentFilter.original && fp.quarterTurns % 4 == 0;

    // Stage 1 (~60–90ms): resolve/snap the 4-corner quad on the 3600px image
    // and display the sharp 2000px cropped upright Original IMMEDIATELY so the
    // user sees the clean cropped page right away while GC-Net Enhance runs.
    if (!_warpedBaseCache.containsKey(idx)) {
      if (mounted && !isOriginal) {
        setState(() {
          _enhancing = true;
          if (animateSweep) _sweeping = true;
        });
        _idleScanCtrl.repeat(reverse: true);
      }
      final baseBundle = await ImagePipeline.prepareWarpedBase(
        originalBytes: _originals[idx],
        cropQuad: _quads[idx],
        fallbackQuad: _fallbackQuads[idx],
        autoDetectQuad: widget.autoDetectQuad,
        previewMaxDim: 2000,
      );
      if (widget.autoDetectQuad &&
          _quads[idx].isFullFrame &&
          !baseBundle.detectedQuad.isFullFrame) {
        _quads[idx] = baseBundle.detectedQuad;
      }
      _warpedBaseCache[idx] = baseBundle.warpedBaseJpg;
      if (mounted && idx == _index) {
        setState(() {});
      }
    }

    // Stage 2 (~250–350ms in background while cropped Original is already visible):
    // run GC-Net Enhance + build filter thumbnails, then smoothly wipe-reveal!
    if (!_thumbCache.containsKey(idx)) {
      if (mounted && idx == _index && !isOriginal && !_enhancing) {
        setState(() {
          _enhancing = true;
          if (animateSweep) _sweeping = true;
        });
        _idleScanCtrl.repeat(reverse: true);
      }
      final enh = await ImagePipeline.enhanceReviewFromBase(
        warpedBaseJpg: _warpedBaseCache[idx]!,
        initialParams: fp,
        filterOrder: _filterOrder,
        previewMaxDim: 2000,
      );
      _previewCache[key] = enh.previewJpg;
      _thumbCache[idx] = enh.thumbnails;
      if (mounted && idx == _index) {
        _idleScanCtrl.stop();
        setState(() => _enhancing = false);
        if (animateSweep && !isOriginal) {
          _scanSweepCtrl.forward(from: 0.0);
        } else if (mounted) {
          setState(() => _sweeping = false);
        }
      }
      return;
    }

    if (!_previewCache.containsKey(key)) {
      if (mounted) {
        setState(() {
          _enhancing = true;
          if (animateSweep) _sweeping = true;
        });
        _idleScanCtrl.repeat(reverse: true);
      }
      final base = _warpedBaseCache[idx]!;
      final rendered = isOriginal
          ? base
          : await ImagePipeline.renderFilterPreview(
              croppedBaseBytes: base,
              filterParams: fp,
              maxDim: 2000,
              jpegQuality: 90,
            );
      _previewCache[key] = rendered;
      if (mounted && idx == _index) {
        _idleScanCtrl.stop();
        setState(() => _enhancing = false);
        if (animateSweep) {
          _scanSweepCtrl.forward(from: 0.0);
        }
      }
    }
  }

  void _selectFilter(DocumentFilter f) {
    final cur = _filters[_index];
    if (cur.filter == f) return;
    setState(() {
      _filters[_index] = cur.copyWith(filter: f);
      _comparingOriginal = false;
    });
    _loadCurrentPage(animateSweep: f != DocumentFilter.original);
  }

  void _rotate90() {
    final cur = _filters[_index];
    _zoomCtrl.value = Matrix4.identity();
    setState(() {
      _filters[_index] = cur.copyWith(quarterTurns: cur.quarterTurns + 1);
      _thumbCache.remove(_index);
    });
    _loadCurrentPage();
  }

  Future<void> _editCrop() async {
    final updated = await Navigator.of(context).push<QuadPoints>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imageBytes: _originals[_index],
          initialQuad: _quads[_index],
        ),
      ),
    );
    if (updated == null || !mounted) return;
    _zoomCtrl.value = Matrix4.identity();
    setState(() {
      _quads[_index] = updated;
      _warpedBaseCache.remove(_index);
      _thumbCache.remove(_index);
      _previewCache.removeWhere((k, _) => k.startsWith('${_index}_'));
    });
    await _loadCurrentPage();
  }

  Future<void> _runQuickOcr() async {
    final l10n = AppLocalizations.of(context);
    String? tessRoot;
    try {
      tessRoot =
          Provider.of<AppController>(context, listen: false).paths.root.path;
    } catch (_) {}
    setState(() => _ocrBusy = true);
    File? tmp;
    try {
      final key = _previewKey(_index, _filters[_index]);
      final bytes = _previewCache[key] ?? _originals[_index];
      final dir = await getTemporaryDirectory();
      tmp = File(p.join(dir.path, 'review_ocr_${DateTime.now().millisecondsSinceEpoch}.jpg'));
      await tmp.writeAsBytes(bytes, flush: true);
      final langHint = switch (l10n.locale.languageCode) {
        'ckb' => 'ckb',
        'ar' => 'ara',
        _ => 'eng',
      };
      final text = await OcrService.recognizeFile(
        tmp.path,
        languageHint: langHint,
        tessdataRootPath: tessRoot,
      );
      final isRtl = OcrService.isRtlText(text);
      if (!mounted) return;
      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        builder: (ctx) => SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Text(
                      l10n.extractText,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                    ),
                    const Spacer(),
                    if (text.trim().isNotEmpty)
                      TextButton.icon(
                        onPressed: () {
                          Clipboard.setData(ClipboardData(text: text));
                          Navigator.of(ctx).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text(l10n.copied)),
                          );
                        },
                        icon: const Icon(Icons.copy, size: 17),
                        label: Text(l10n.copyText),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 280),
                  child: SingleChildScrollView(
                    child: Directionality(
                      textDirection:
                          isRtl ? TextDirection.rtl : TextDirection.ltr,
                      child: SelectableText(
                        text.trim().isEmpty ? l10n.noOcrText : text,
                        textAlign: isRtl ? TextAlign.right : TextAlign.left,
                        style: const TextStyle(fontSize: 14, height: 1.45),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('OCR failed: $e')),
      );
    } finally {
      if (tmp != null && await tmp.exists()) await tmp.delete();
      if (mounted) setState(() => _ocrBusy = false);
    }
  }

  void _goPage(int next) {
    if (next < 0 || next >= _originals.length) return;
    _zoomCtrl.value = Matrix4.identity();
    setState(() {
      _index = next;
      _comparingOriginal = false;
    });
    _loadCurrentPage();
  }

  String _filterLabel(DocumentFilter f, AppLocalizations l10n) => switch (f) {
        DocumentFilter.magicColor => l10n.enhance,
        DocumentFilter.original => l10n.original,
        DocumentFilter.shadowRemoval => l10n.shadowRemoval,
        DocumentFilter.crispBw => l10n.crispBw,
        DocumentFilter.grayscale => l10n.grayscale,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final fp = _filters[_index];
    final key = _previewKey(_index, fp);
    final enhancedBytes = _previewCache[key];
    final warpedBase = _warpedBaseCache[_index];
    final waitingInitialCrop =
        warpedBase == null && widget.autoDetectQuad && _quads[_index].isFullFrame;
    final origBytes = warpedBase ?? _originals[_index];
    final thumbs = _thumbCache[_index];

    return Scaffold(
      backgroundColor: const Color(0xFF0A0A0A),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0A0A0A),
        foregroundColor: Colors.white,
        title: Text(l10n.reviewTitle),
        actions: [
          if (_originals.length > 1)
            IconButton(
              tooltip: l10n.delete,
              icon: const Icon(Icons.delete_outline, size: 22),
              onPressed: () {
                setState(() {
                  _originals.removeAt(_index);
                  _quads.removeAt(_index);
                  _fallbackQuads.removeAt(_index);
                  _filters.removeAt(_index);
                  _warpedBaseCache.clear();
                  _previewCache.clear();
                  _thumbCache.clear();
                  if (_index >= _originals.length) {
                    _index = _originals.length - 1;
                  }
                });
                _zoomCtrl.value = Matrix4.identity();
                _loadCurrentPage();
              },
            ),
          Padding(
            padding: const EdgeInsetsDirectional.only(end: 12),
            child: TactileScale(
              pressedScale: 0.94,
              child: GestureDetector(
                onTapDown: (_) => setState(() => _comparingOriginal = true),
                onTapUp: (_) => setState(() => _comparingOriginal = false),
                onTapCancel: () => setState(() => _comparingOriginal = false),
                child: KosmoricGlass(
                  forceDark: true,
                  borderRadius: BorderRadius.circular(999),
                  showShadow: false,
                  fillColorOverride: _comparingOriginal ? Colors.white : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 6.5,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.compare_outlined,
                        size: 16,
                        color:
                            _comparingOriginal ? Colors.black : Colors.white,
                      ),
                      const SizedBox(width: 5),
                      Text(
                        l10n.compareLabel,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color:
                              _comparingOriginal ? Colors.black : Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.88, end: 1.0),
                      duration: const Duration(milliseconds: 280),
                      curve: Curves.easeOutCubic,
                      builder: (context, scale, child) => Transform.scale(
                        scale: scale,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x99000000),
                                blurRadius: 28,
                                spreadRadius: 4,
                              ),
                            ],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: child,
                        ),
                      ),
                      child: waitingInitialCrop
                          ? const SizedBox(
                              width: 48,
                              height: 48,
                              child: Center(
                                child: SizedBox(
                                  width: 22,
                                  height: 22,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white54,
                                  ),
                                ),
                              ),
                            )
                          : AnimatedBuilder(
                        animation: Listenable.merge([_scanSweepCtrl, _idleScanCtrl]),
                        builder: (context, _) {
                          final hasEnhanced = enhancedBytes != null;
                          final reveal = (_sweeping && hasEnhanced && !_comparingOriginal)
                              ? Curves.easeInOut.transform(_scanSweepCtrl.value)
                              : 1.0;
                          final showBeam = (_sweeping || _enhancing) && !_comparingOriginal;
                          final showOrig = _comparingOriginal || !hasEnhanced || _sweeping;
                          return InteractiveViewer(
                            transformationController: _zoomCtrl,
                            minScale: 1.0,
                            maxScale: 5.0,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                // Base image (rotate original base to match enhanced orientation)
                                if (showOrig)
                                  RotatedBox(
                                    quarterTurns: fp.quarterTurns % 4,
                                    child: Image.memory(
                                      origBytes,
                                      fit: BoxFit.contain,
                                      gaplessPlayback: true,
                                    ),
                                  )
                                else
                                  Image.memory(
                                    enhancedBytes,
                                    fit: BoxFit.contain,
                                    gaplessPlayback: true,
                                  ),
                                // Enhanced image wiped cleanly from top-to-bottom under the beam
                                if (_sweeping && hasEnhanced && !_comparingOriginal)
                                  Positioned.fill(
                                    child: ClipRect(
                                      clipper: _ScanRevealClipper(reveal),
                                      child: Image.memory(
                                        enhancedBytes,
                                        fit: BoxFit.contain,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                  ),
                                // Live moving scanning beam + corner brackets
                                if (showBeam)
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: CustomPaint(
                                        painter: _ScanBeamPainter(
                                          progress: hasEnhanced
                                              ? reveal
                                              : Curves.easeInOut.transform(_idleScanCtrl.value),
                                          indeterminate: !hasEnhanced,
                                        ),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    if (_comparingOriginal)
                      Positioned(
                        top: 10,
                        child: KosmoricGlass(
                          forceDark: true,
                          borderRadius: BorderRadius.circular(999),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 5.5,
                          ),
                          child: Text(
                            l10n.original,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    if (_ocrBusy)
                      Positioned(
                        bottom: 12,
                        child: KosmoricGlass(
                          forceDark: true,
                          borderRadius: BorderRadius.circular(999),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 7.5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                l10n.extractText,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // Multi-page smoked-glass switcher (+ optional Scan Next pill in Book mode)
          if (_originals.length > 1 || widget.allowScanNext)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                alignment: WrapAlignment.center,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 6,
                children: [
                  if (_originals.length > 1)
                    KosmoricGlass(
                      forceDark: true,
                      borderRadius: BorderRadius.circular(999),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 4, vertical: 1),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chevron_left,
                                color: Colors.white),
                            onPressed:
                                _index > 0 ? () => _goPage(_index - 1) : null,
                          ),
                          Text(
                            '${_index + 1} / ${_originals.length}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          IconButton(
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.chevron_right,
                                color: Colors.white),
                            onPressed: _index < _originals.length - 1
                                ? () => _goPage(_index + 1)
                                : null,
                          ),
                        ],
                      ),
                    ),
                  if (widget.allowScanNext)
                    TactileScale(
                      pressedScale: 0.94,
                      child: GestureDetector(
                        key: const ValueKey<String>('review_scan_next_btn'),
                        onTap: () => Navigator.of(context).pop(
                          CaptureReviewResult(
                            originalPages: _originals,
                            quads: _quads,
                            filters: _filters,
                            continueScanning: true,
                          ),
                        ),
                        child: KosmoricGlass(
                          forceDark: true,
                          borderRadius: BorderRadius.circular(999),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 8.5,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.add_a_photo_outlined,
                                  size: 16, color: Colors.white),
                              const SizedBox(width: 6),
                              Text(
                                l10n.scanNextSpread,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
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

          // Live visual filter thumbnail strip
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              itemCount: _filterOrder.length,
              separatorBuilder: (_, _) => const SizedBox(width: 10),
              itemBuilder: (_, i) {
                final f = _filterOrder[i];
                final active = fp.filter == f;
                final thumbBytes = thumbs?[f];
                return TactileScale(
                  pressedScale: 0.94,
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      _selectFilter(f);
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 56,
                          height: 58,
                          clipBehavior: Clip.antiAlias,
                          decoration: BoxDecoration(
                            color: const Color(0xFF1C1C1F),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: active
                                  ? Colors.white
                                  : const Color(0xFF2E2E33),
                              width: active ? 2.2 : 1,
                            ),
                          ),
                          child: thumbBytes != null
                              ? Image.memory(thumbBytes, fit: BoxFit.cover)
                              : const Center(
                                  child: SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 1.5,
                                      color: Colors.white54,
                                    ),
                                  ),
                                ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _filterLabel(f, l10n),
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w400,
                            color: active ? Colors.white : Colors.white60,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),

          // Smoked-glass bottom action bar: Retake · Rotate · Crop · OCR · ✓ Done
          KosmoricGlass(
            forceDark: true,
            margin: const EdgeInsets.only(top: 6),
            borderRadius: const BorderRadius.vertical(top: Radius.circular(22)),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            child: SafeArea(
              top: false,
              child: Row(
                children: [
                  _BarAction(
                    icon: Icons.camera_alt_outlined,
                    label: l10n.retake,
                    onTap: () => Navigator.of(context).pop(null),
                  ),
                  _BarAction(
                    icon: Icons.rotate_right,
                    label: l10n.rotate,
                    onTap: _rotate90,
                  ),
                  _BarAction(
                    icon: Icons.crop_outlined,
                    label: l10n.crop,
                    onTap: _editCrop,
                  ),
                  _BarAction(
                    icon: Icons.text_fields_rounded,
                    label: l10n.ocr,
                    onTap: _ocrBusy ? null : _runQuickOcr,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TactileScale(
                      pressedScale: 0.95,
                      child: SizedBox(
                        height: 44,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                            padding: EdgeInsets.zero,
                          ),
                          onPressed: () => Navigator.of(context).pop(
                            CaptureReviewResult(
                              originalPages: _originals,
                              quads: _quads,
                              filters: _filters,
                            ),
                          ),
                          child: const Icon(Icons.check_rounded, size: 26),
                        ),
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
}

class _BarAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  const _BarAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: TactileScale(
        enabled: onTap != null,
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 21,
                  color: onTap == null ? Colors.white38 : Colors.white,
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 10.5,
                    color: onTap == null ? Colors.white38 : Colors.white70,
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

/// Reveals the enhanced document smoothly from top to bottom during the scan wipe.
class _ScanRevealClipper extends CustomClipper<Rect> {
  final double progress;
  const _ScanRevealClipper(this.progress);

  @override
  Rect getClip(Size size) =>
      Rect.fromLTRB(0, 0, size.width, size.height * progress.clamp(0.0, 1.0));

  @override
  bool shouldReclip(_ScanRevealClipper oldClipper) =>
      oldClipper.progress != progress;
}

/// Draws a crisp monochrome scanning beam sweeping down over the captured page
/// plus subtle white corner-bracket framing while enhancing.
class _ScanBeamPainter extends CustomPainter {
  final double progress;
  final bool indeterminate;

  const _ScanBeamPainter({
    required this.progress,
    required this.indeterminate,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final y = h * progress.clamp(0.0, 1.0);
    final bandHeight = indeterminate ? 56.0 : 72.0;
    final top = (y - bandHeight).clamp(0.0, h);

    // Subtle soft glow trail behind the sweeping scan bar
    final glowRect = Rect.fromLTRB(0, top, w, y);
    final glowPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withAlpha(0),
          Colors.white.withAlpha(indeterminate ? 46 : 78),
        ],
      ).createShader(glowRect);
    canvas.drawRect(glowRect, glowPaint);

    // Soft forward shimmer band when actively scanning
    final leadEnd = (y + 16.0).clamp(0.0, h);
    if (leadEnd > y) {
      final leadRect = Rect.fromLTRB(0, y, w, leadEnd);
      canvas.drawRect(
        leadRect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.white.withAlpha(indeterminate ? 26 : 36),
              Colors.white.withAlpha(0),
            ],
          ).createShader(leadRect),
      );
    }

    // Crisp leading edge line
    canvas.drawLine(
      Offset(0, y),
      Offset(w, y),
      Paint()
        ..color = Colors.white.withAlpha(indeterminate ? 200 : 250)
        ..strokeWidth = 2.6,
    );

    // Subtle crisp corner brackets framing the scanned page
    final bracketLen = (w < h ? w : h) * 0.085;
    final bp = Paint()
      ..color = Colors.white.withAlpha(220)
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    const pad = 2.0;
    // Top-left
    canvas.drawLine(const Offset(pad, pad + 0), Offset(pad + bracketLen, pad), bp);
    canvas.drawLine(const Offset(pad, pad), Offset(pad, pad + bracketLen), bp);
    // Top-right
    canvas.drawLine(Offset(w - pad - bracketLen, pad), Offset(w - pad, pad), bp);
    canvas.drawLine(Offset(w - pad, pad), Offset(w - pad, pad + bracketLen), bp);
    // Bottom-left
    canvas.drawLine(Offset(pad, h - pad), Offset(pad + bracketLen, h - pad), bp);
    canvas.drawLine(Offset(pad, h - pad - bracketLen), Offset(pad, h - pad), bp);
    // Bottom-right
    canvas.drawLine(Offset(w - pad - bracketLen, h - pad), Offset(w - pad, h - pad), bp);
    canvas.drawLine(Offset(w - pad, h - pad - bracketLen), Offset(w - pad, h - pad), bp);
  }

  @override
  bool shouldRepaint(_ScanBeamPainter old) =>
      old.progress != progress || old.indeterminate != indeterminate;
}
