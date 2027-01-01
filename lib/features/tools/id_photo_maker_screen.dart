import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/imaging/advanced_tools.dart';
import '../../core/l10n/app_localizations.dart';
import 'source_picker.dart';

class _IdPhotoPreset {
  final String label;
  final double widthMm;
  final double heightMm;
  const _IdPhotoPreset(this.label, this.widthMm, this.heightMm);
  double get aspectRatio => widthMm / heightMm;
}

/// On-device ID / Passport Photo Maker:
/// - Standard photo sizes (`35×45 mm`, `2×2 in`, `3×4 cm`, `4×6 cm`)
/// - Zoom & Pan framing
/// - Optional exterior background replacement (White, Light Blue, Light Gray)
/// - Export single JPG OR printable tiled A4 / 4×6" PDF sheet
class IdPhotoMakerScreen extends StatefulWidget {
  final Uint8List initialBytes;
  final String initialTitle;

  const IdPhotoMakerScreen({
    super.key,
    required this.initialBytes,
    required this.initialTitle,
  });

  @override
  State<IdPhotoMakerScreen> createState() => _IdPhotoMakerScreenState();
}

class _IdPhotoMakerScreenState extends State<IdPhotoMakerScreen> {
  static const _presets = [
    _IdPhotoPreset('35×45 mm', 35, 45),
    _IdPhotoPreset('2×2 in', 50.8, 50.8),
    _IdPhotoPreset('3×4 cm', 30, 40),
    _IdPhotoPreset('4×6 cm', 40, 60),
  ];

  static const _bgColors = <int?>[
    null,
    0xFFFFFFFF,
    0xFFDCEBFF,
    0xFFE5E7EB,
  ];

  String _bgLabel(int idx, AppLocalizations l10n) => switch (idx) {
        1 => l10n.colorWhite,
        2 => l10n.colorBlue,
        3 => l10n.colorGray,
        _ => l10n.original,
      };

  int _presetIdx = 0;
  int _bgIdx = 0;
  double _zoom = 1.0;
  double _panX = 0.0;
  double _panY = 0.0;
  double _tolerance = 0.16;
  double _brightness = 0.0;
  double _contrast = 0.0;
  Uint8List? _previewBytes;
  bool _rendering = false;

  @override
  void initState() {
    super.initState();
    _renderPreview();
  }

  Future<void> _renderPreview() async {
    setState(() => _rendering = true);
    try {
      final preset = _presets[_presetIdx];
      final out = await AdvancedTools.makeIdPhoto(
        rawBytes: widget.initialBytes,
        aspectRatio: preset.aspectRatio,
        zoom: _zoom,
        panX: _panX,
        panY: _panY,
        backgroundColorValue: _bgColors[_bgIdx],
        bgTolerance: _tolerance,
        brightness: _brightness,
        contrast: _contrast,
        outputWidth: 520,
      );
      if (mounted) {
        setState(() {
          _previewBytes = out;
          _rendering = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _rendering = false);
    }
  }

  Future<void> _export({
    required bool asSheet,
    required bool isA4,
    required bool share,
  }) async {
    final l10n = AppLocalizations.of(context);
    setState(() => _rendering = true);
    try {
      final preset = _presets[_presetIdx];
      final highRes = await AdvancedTools.makeIdPhoto(
        rawBytes: widget.initialBytes,
        aspectRatio: preset.aspectRatio,
        zoom: _zoom,
        panX: _panX,
        panY: _panY,
        backgroundColorValue: _bgColors[_bgIdx],
        bgTolerance: _tolerance,
        brightness: _brightness,
        contrast: _contrast,
        outputWidth: 826,
      );
      if (!mounted) return;

      if (asSheet) {
        final pdf = await AdvancedTools.makeIdPhotoSheetPdf(
          photoBytes: highRes,
          photoWidthMm: preset.widthMm,
          photoHeightMm: preset.heightMm,
          isA4: isA4,
        );
        if (!mounted) return;
        await ToolSourcePicker.saveOrShareBytes(
          context: context,
          bytes: pdf,
          fileName: '${widget.initialTitle}_id_sheet',
          ext: 'pdf',
          mimeType: 'application/pdf',
          share: share,
        );
      } else {
        await ToolSourcePicker.saveOrShareBytes(
          context: context,
          bytes: highRes,
          fileName: '${widget.initialTitle}_id_photo',
          ext: 'jpg',
          mimeType: 'image/jpeg',
          share: share,
        );
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('${l10n.export}: $e')),
      );
    } finally {
      if (mounted) setState(() => _rendering = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final preset = _presets[_presetIdx];

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.idPhotoMaker),
        actions: [
          PopupMenuButton<String>(
            tooltip: l10n.export,
            onSelected: (v) {
              if (v == 'save_jpg') {
                _export(asSheet: false, isA4: false, share: false);
              }
              if (v == 'save_a4') {
                _export(asSheet: true, isA4: true, share: false);
              }
              if (v == 'save_4x6') {
                _export(asSheet: true, isA4: false, share: false);
              }
              if (v == 'share_jpg') {
                _export(asSheet: false, isA4: false, share: true);
              }
              if (v == 'share_a4') {
                _export(asSheet: true, isA4: true, share: true);
              }
              if (v == 'share_4x6') {
                _export(asSheet: true, isA4: false, share: true);
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'save_jpg',
                child: Text('${l10n.save} — ${l10n.exportSinglePhoto}'),
              ),
              PopupMenuItem(
                value: 'save_a4',
                child: Text('${l10n.save} — ${l10n.exportSheetA4}'),
              ),
              PopupMenuItem(
                value: 'save_4x6',
                child: Text('${l10n.save} — ${l10n.exportSheet4x6}'),
              ),
              const PopupMenuDivider(),
              PopupMenuItem(
                value: 'share_jpg',
                child: Text('${l10n.share} — ${l10n.exportSinglePhoto}'),
              ),
              PopupMenuItem(
                value: 'share_a4',
                child: Text('${l10n.share} — ${l10n.exportSheetA4}'),
              ),
              PopupMenuItem(
                value: 'share_4x6',
                child: Text('${l10n.share} — ${l10n.exportSheet4x6}'),
              ),
            ],
            child: Container(
              margin: const EdgeInsets.only(right: 12),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: cs.primary,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                l10n.export,
                style: TextStyle(
                  color: cs.onPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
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
                padding: const EdgeInsets.all(20),
                child: AspectRatio(
                  aspectRatio: preset.aspectRatio,
                  child: Container(
                    decoration: BoxDecoration(
                      color: cs.surface,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cs.outline, width: 1.2),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (_previewBytes != null)
                          Image.memory(
                            _previewBytes!,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                          ),
                        if (_rendering)
                          Container(
                            color: Colors.black26,
                            child: const Center(
                              child: CircularProgressIndicator(),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
              border: Border(top: BorderSide(color: cs.outline)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Size presets
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _presets.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) => ChoiceChip(
                          label: Text(_presets[idx].label),
                          selected: _presetIdx == idx,
                          showCheckmark: false,
                          onSelected: (_) {
                            setState(() => _presetIdx = idx);
                            _renderPreview();
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    // Background swap pills
                    SizedBox(
                      height: 36,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _bgColors.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) {
                          final colorVal = _bgColors[idx];
                          final name = _bgLabel(idx, l10n);
                          return ChoiceChip(
                            avatar: colorVal == null
                                ? null
                                : Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: Color(colorVal),
                                      shape: BoxShape.circle,
                                      border: Border.all(color: Colors.grey),
                                    ),
                                  ),
                            label: Text(name),
                            selected: _bgIdx == idx,
                            showCheckmark: false,
                            onSelected: (_) {
                              setState(() => _bgIdx = idx);
                              _renderPreview();
                            },
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 8),
                    _LabeledSlider(
                      label: l10n.zoom,
                      value: _zoom,
                      min: 1.0,
                      max: 2.6,
                      onChanged: (v) => setState(() => _zoom = v),
                      onChangeEnd: (_) => _renderPreview(),
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: _LabeledSlider(
                            label: 'X',
                            value: _panX,
                            min: -1.0,
                            max: 1.0,
                            onChanged: (v) => setState(() => _panX = v),
                            onChangeEnd: (_) => _renderPreview(),
                          ),
                        ),
                        Expanded(
                          child: _LabeledSlider(
                            label: 'Y',
                            value: _panY,
                            min: -1.0,
                            max: 1.0,
                            onChanged: (v) => setState(() => _panY = v),
                            onChangeEnd: (_) => _renderPreview(),
                          ),
                        ),
                      ],
                    ),
                    if (_bgIdx != 0)
                      _LabeledSlider(
                        label: l10n.sensitivity,
                        value: _tolerance,
                        min: 0.05,
                        max: 0.42,
                        onChanged: (v) => setState(() => _tolerance = v),
                        onChangeEnd: (_) => _renderPreview(),
                      ),
                    Row(
                      children: [
                        Expanded(
                          child: _LabeledSlider(
                            label: l10n.brightness,
                            value: _brightness,
                            min: -40,
                            max: 40,
                            onChanged: (v) => setState(() => _brightness = v),
                            onChangeEnd: (_) => _renderPreview(),
                          ),
                        ),
                        Expanded(
                          child: _LabeledSlider(
                            label: l10n.contrast,
                            value: _contrast,
                            min: -40,
                            max: 40,
                            onChanged: (v) => setState(() => _contrast = v),
                            onChangeEnd: (_) => _renderPreview(),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LabeledSlider extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _LabeledSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onChangeEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12),
          ),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      ],
    );
  }
}
