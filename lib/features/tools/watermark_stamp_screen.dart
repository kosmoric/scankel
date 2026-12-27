import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/imaging/advanced_tools.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/state/app_controller.dart';
import '../document/document_detail_screen.dart';
import 'source_picker.dart';

/// User-triggered Custom Stamp / Watermark tool.
/// Defaults to NO watermark on normal exports — this screen only runs when
/// the user explicitly opens it and types their own stamp text.
class WatermarkStampScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;

  const WatermarkStampScreen({
    super.key,
    required this.imageBytes,
    required this.title,
  });

  @override
  State<WatermarkStampScreen> createState() => _WatermarkStampScreenState();
}

class _WatermarkStampScreenState extends State<WatermarkStampScreen> {
  final TextEditingController _textCtrl =
      TextEditingController(text: 'CONFIDENTIAL');
  double _opacity = 0.28;
  double _angle = -30.0;
  double _scale = 1.0;
  int _colorVal = 0xFF18181B;
  bool _tiled = true;
  Uint8List? _preview;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _render() async {
    setState(() => _working = true);
    try {
      final out = await AdvancedTools.bakeCustomStamp(
        rawBytes: widget.imageBytes,
        text: _textCtrl.text.trim(),
        colorValue: _colorVal,
        opacity: _opacity,
        angleDeg: _angle,
        sizeScale: _scale,
        tiled: _tiled,
      );
      if (mounted) {
        setState(() {
          _preview = out;
          _working = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _saveToLibrary() async {
    final out = _preview ?? widget.imageBytes;
    final ctrl = context.read<AppController>();
    final doc = await ctrl.createDocumentFromImages(
      images: [out],
      title: widget.title,
      autoDetectEdges: false,
      filters: const [FilterParams(filter: DocumentFilter.original)],
    );
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => DocumentDetailScreen(documentId: doc.id),
      ),
    );
  }

  Future<void> _share() async {
    final out = _preview ?? widget.imageBytes;
    await ToolSourcePicker.saveOrShareBytes(
      context: context,
      bytes: out,
      fileName: '${widget.title}_stamped',
      ext: 'jpg',
      mimeType: 'image/jpeg',
      share: true,
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.addWatermark),
        actions: [
          IconButton(
            tooltip: l10n.share,
            icon: const Icon(Icons.ios_share_outlined),
            onPressed: _working ? null : _share,
          ),
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _working ? null : _saveToLibrary,
              child: Text(l10n.save),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(14),
                      child: Image.memory(
                        _preview ?? widget.imageBytes,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                    ),
                    if (_working) const CircularProgressIndicator(),
                  ],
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
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _textCtrl,
                            decoration: InputDecoration(
                              labelText: l10n.stampTextLabel,
                            ),
                            onSubmitted: (_) => _render(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilledButton.tonal(
                          onPressed: _render,
                          child: Text(l10n.apply),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final preset in ['CONFIDENTIAL', 'DRAFT', 'COPY'])
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 6),
                            child: ActionChip(
                              label: Text(preset, style: const TextStyle(fontSize: 11)),
                              onPressed: () {
                                _textCtrl.text = preset;
                                _render();
                              },
                            ),
                          ),
                      ],
                    ),
                    Row(
                      children: [
                        for (final c in [
                          0xFF18181B,
                          0xFFDC2626,
                          0xFF1F2937,
                          0xFF2563EB,
                        ])
                          Padding(
                            padding: const EdgeInsets.only(right: 10),
                            child: InkWell(
                              onTap: () {
                                setState(() => _colorVal = c);
                                _render();
                              },
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: Color(c),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: _colorVal == c
                                        ? cs.primary
                                        : cs.outline,
                                    width: _colorVal == c ? 2.5 : 1,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        const Spacer(),
                        Switch(
                          value: _tiled,
                          onChanged: (v) {
                            setState(() => _tiled = v);
                            _render();
                          },
                        ),
                        Text(l10n.tiled, style: const TextStyle(fontSize: 12.5)),
                      ],
                    ),
                    _SimpleSlider(
                      label: l10n.opacity,
                      value: _opacity,
                      min: 0.08,
                      max: 0.75,
                      onChanged: (v) => setState(() => _opacity = v),
                      onChangeEnd: (_) => _render(),
                    ),
                    _SimpleSlider(
                      label: l10n.size,
                      value: _scale,
                      min: 0.6,
                      max: 1.8,
                      onChanged: (v) => setState(() => _scale = v),
                      onChangeEnd: (_) => _render(),
                    ),
                    _SimpleSlider(
                      label: l10n.angle,
                      value: _angle,
                      min: -60,
                      max: 60,
                      onChanged: (v) => setState(() => _angle = v),
                      onChangeEnd: (_) => _render(),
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

class _SimpleSlider extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _SimpleSlider({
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
          child: Text(label, style: const TextStyle(fontSize: 12)),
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
