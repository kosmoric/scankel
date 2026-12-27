import 'dart:async';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';

/// Returned by [FilterScreen] when the user taps Apply.
class FilterApplyResult {
  final FilterParams params;
  final bool applyToAll;

  const FilterApplyResult({
    required this.params,
    this.applyToAll = false,
  });
}

/// Document enhancement editor with visual filter thumbnails:
/// - Presets: Original, Magic Color, Crisp B&W, Grayscale, Shadow Removal
/// - Manual sliders: Brightness, Contrast, Sharpness
/// - 90-degree rotate
/// - Optional "Apply to all pages" toggle for multi-page documents
class FilterScreen extends StatefulWidget {
  final Uint8List originalBytes;
  final QuadPoints cropQuad;
  final FilterParams initialParams;
  final double? forcedAspectRatio;
  final bool showApplyToAll;

  const FilterScreen({
    super.key,
    required this.originalBytes,
    required this.cropQuad,
    required this.initialParams,
    this.forcedAspectRatio,
    this.showApplyToAll = false,
  });

  @override
  State<FilterScreen> createState() => _FilterScreenState();
}

class _FilterScreenState extends State<FilterScreen> {
  late FilterParams _params;
  Uint8List? _croppedBase;
  Uint8List? _previewBytes;
  final Map<DocumentFilter, Uint8List> _filterThumbs = {};
  bool _rendering = true;
  bool _showSliders = false;
  bool _applyToAll = false;
  Timer? _debounce;
  int _renderSeq = 0;
  int _thumbSeq = 0;

  @override
  void initState() {
    super.initState();
    _params = widget.initialParams;
    _prepareBase();
  }

  Future<void> _prepareBase() async {
    final base = await ImagePipeline.warpPreviewBase(
      originalBytes: widget.originalBytes,
      cropQuad: widget.cropQuad,
      forcedAspectRatio: widget.forcedAspectRatio,
    );
    if (!mounted) return;
    _croppedBase = base;
    await _renderPreviewNow();
    unawaited(_generateFilterThumbnails(base));
  }

  Future<void> _generateFilterThumbnails(Uint8List base) async {
    final seq = ++_thumbSeq;
    final turns = _params.quarterTurns;
    for (final filter in DocumentFilter.values) {
      if (!mounted || seq != _thumbSeq) return;
      final thumb = await ImagePipeline.renderFilterPreview(
        croppedBaseBytes: base,
        filterParams: FilterParams(
          filter: filter,
          quarterTurns: turns,
        ),
        maxDim: 160,
      );
      if (!mounted || seq != _thumbSeq) return;
      setState(() => _filterThumbs[filter] = thumb);
    }
  }

  void _schedulePreview() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 90), _renderPreviewNow);
  }

  Future<void> _renderPreviewNow() async {
    final base = _croppedBase;
    if (base == null) return;
    final seq = ++_renderSeq;
    setState(() => _rendering = true);
    final bytes = await ImagePipeline.renderFilterPreview(
      croppedBaseBytes: base,
      filterParams: _params,
    );
    if (!mounted || seq != _renderSeq) return;
    setState(() {
      _previewBytes = bytes;
      _rendering = false;
    });
  }

  void _updateParams(FilterParams next, {bool immediate = false, bool refreshThumbs = false}) {
    setState(() => _params = next);
    if (immediate) {
      _debounce?.cancel();
      _renderPreviewNow();
    } else {
      _schedulePreview();
    }
    if (refreshThumbs && _croppedBase != null) {
      unawaited(_generateFilterThumbnails(_croppedBase!));
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    final filters = [
      (DocumentFilter.original, l10n.original),
      (DocumentFilter.magicColor, l10n.magicColor),
      (DocumentFilter.crispBw, l10n.crispBw),
      (DocumentFilter.grayscale, l10n.grayscale),
      (DocumentFilter.shadowRemoval, l10n.shadowRemoval),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.enhance),
        actions: [
          IconButton(
            tooltip: l10n.rotate,
            icon: const Icon(Icons.rotate_right),
            onPressed: () => _updateParams(
              _params.copyWith(quarterTurns: _params.quarterTurns + 1),
              immediate: true,
              refreshThumbs: true,
            ),
          ),
          IconButton(
            tooltip: l10n.sliders,
            icon: Icon(_showSliders ? Icons.tune : Icons.tune_outlined),
            onPressed: () => setState(() => _showSliders = !_showSliders),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop<FilterApplyResult>(
              FilterApplyResult(params: _params, applyToAll: _applyToAll),
            ),
            child: Text(
              l10n.apply,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Container(
              color: Theme.of(context).scaffoldBackgroundColor,
              padding: const EdgeInsets.all(14),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (_previewBytes != null)
                    InteractiveViewer(
                      minScale: 1.0,
                      maxScale: 4.0,
                      child: Image.memory(
                        _previewBytes!,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                  if (_rendering)
                    PositionedDirectional(
                      top: 12,
                      end: 12,
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: cs.surface.withAlpha(220),
                          shape: BoxShape.circle,
                          border: Border.all(color: cs.outline),
                        ),
                        child: const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(top: BorderSide(color: cs.outline)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_showSliders) ...[
                    _SliderRow(
                      label: l10n.brightness,
                      value: _params.brightness,
                      min: -100,
                      max: 100,
                      onChanged: (v) =>
                          _updateParams(_params.copyWith(brightness: v)),
                    ),
                    _SliderRow(
                      label: l10n.contrast,
                      value: _params.contrast,
                      min: -100,
                      max: 100,
                      onChanged: (v) =>
                          _updateParams(_params.copyWith(contrast: v)),
                    ),
                    _SliderRow(
                      label: l10n.sharpness,
                      value: _params.sharpness,
                      min: 0,
                      max: 100,
                      onChanged: (v) =>
                          _updateParams(_params.copyWith(sharpness: v)),
                    ),
                    Align(
                      alignment: AlignmentDirectional.centerEnd,
                      child: TextButton(
                        onPressed: () => _updateParams(
                          _params.copyWith(
                            brightness: 0,
                            contrast: 0,
                            sharpness: 0,
                          ),
                          immediate: true,
                        ),
                        child: Text(l10n.reset),
                      ),
                    ),
                    const Divider(height: 12),
                  ],
                  // Visual filter preview cards
                  SizedBox(
                    height: 100,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: filters.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 10),
                      itemBuilder: (_, idx) {
                        final (filter, label) = filters[idx];
                        final selected = _params.filter == filter;
                        final thumb = _filterThumbs[filter];

                        return GestureDetector(
                          onTap: () => _updateParams(
                            _params.copyWith(filter: filter),
                            immediate: true,
                          ),
                          child: SizedBox(
                            width: 72,
                            child: Column(
                              children: [
                                Expanded(
                                  child: Container(
                                    width: 64,
                                    decoration: BoxDecoration(
                                      color: cs.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: selected
                                            ? cs.primary
                                            : cs.outline,
                                        width: selected ? 2.4 : 1.0,
                                      ),
                                    ),
                                    clipBehavior: Clip.antiAlias,
                                    child: thumb != null
                                        ? Image.memory(
                                            thumb,
                                            fit: BoxFit.cover,
                                            gaplessPlayback: true,
                                          )
                                        : Center(
                                            child: SizedBox(
                                              width: 14,
                                              height: 14,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 1.8,
                                                color: cs.onSurface.withAlpha(120),
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: selected
                                        ? FontWeight.w700
                                        : FontWeight.w400,
                                    color: selected
                                        ? cs.primary
                                        : cs.onSurface.withAlpha(180),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  if (widget.showApplyToAll) ...[
                    const SizedBox(height: 6),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => setState(() => _applyToAll = !_applyToAll),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 4, vertical: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: _applyToAll,
                              activeColor: cs.primary,
                              onChanged: (v) =>
                                  setState(() => _applyToAll = v ?? false),
                              visualDensity: VisualDensity.compact,
                            ),
                            Text(
                              l10n.applyToAllPages,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 82,
          child: Text(label, style: const TextStyle(fontSize: 12.5)),
        ),
        Expanded(
          child: Slider(
            value: value,
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 36,
          child: Text(
            value.round().toString(),
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }
}
