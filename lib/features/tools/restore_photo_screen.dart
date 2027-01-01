import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/imaging/advanced_tools.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/state/app_controller.dart';
import '../document/document_detail_screen.dart';

/// On-device Photo Restoration tool with interactive Before/After split slider:
/// - Auto-levels + gray-world white balance
/// - Gentle denoise smoothing
/// - Unsharp mask sharpness & warmth tint
class RestorePhotoScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;

  const RestorePhotoScreen({
    super.key,
    required this.imageBytes,
    required this.title,
  });

  @override
  State<RestorePhotoScreen> createState() => _RestorePhotoScreenState();
}

class _RestorePhotoScreenState extends State<RestorePhotoScreen> {
  double _autoLevel = 0.85;
  double _denoise = 0.35;
  double _sharpness = 0.45;
  double _warmth = 0.0;
  double _divider = 0.5;
  double _aspectRatio = 0.75;
  Uint8List? _preview;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    ui.decodeImageFromList(widget.imageBytes, (ui.Image decoded) {
      final ratio = decoded.width / math.max(1, decoded.height);
      decoded.dispose();
      if (mounted && ratio.isFinite && ratio > 0) {
        setState(() => _aspectRatio = ratio);
      }
    });
    _renderPreview();
  }

  Future<void> _renderPreview() async {
    setState(() => _working = true);
    try {
      final out = await AdvancedTools.restorePhoto(
        rawBytes: widget.imageBytes,
        autoLevel: _autoLevel,
        denoise: _denoise,
        sharpness: _sharpness,
        warmth: _warmth,
        maxPreviewDim: 960,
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
    setState(() => _working = true);
    try {
      final full = await AdvancedTools.restorePhoto(
        rawBytes: widget.imageBytes,
        autoLevel: _autoLevel,
        denoise: _denoise,
        sharpness: _sharpness,
        warmth: _warmth,
      );
      if (!mounted) return;
      final ctrl = context.read<AppController>();
      final doc = await ctrl.createDocumentFromImages(
        images: [full],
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
    } catch (e) {
      if (!mounted) return;
      setState(() => _working = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restore failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.restorePhoto),
        actions: [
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
                child: AspectRatio(
                  aspectRatio: _aspectRatio,
                  child: LayoutBuilder(
                    builder: (_, constraints) {
                      return GestureDetector(
                        onHorizontalDragUpdate: (d) {
                          setState(() {
                            _divider = (d.localPosition.dx /
                                    math.max(1.0, constraints.maxWidth))
                                .clamp(0.05, 0.95);
                          });
                        },
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  Image.memory(
                                    _preview ?? widget.imageBytes,
                                    fit: BoxFit.fill,
                                    gaplessPlayback: true,
                                  ),
                                  Positioned.fill(
                                    child: ClipRect(
                                      clipper: _LeftClipper(_divider),
                                      child: Image.memory(
                                        widget.imageBytes,
                                        fit: BoxFit.fill,
                                        gaplessPlayback: true,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Positioned.fill(
                              child: IgnorePointer(
                                child: CustomPaint(
                                  painter: _CompareLinePainter(
                                    _divider,
                                    accent: cs.primary,
                                    onAccent: cs.onPrimary,
                                  ),
                                ),
                              ),
                            ),
                            if (_working)
                              const Center(child: CircularProgressIndicator()),
                          ],
                        ),
                      );
                    },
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _RestoreSlider(
                    label: l10n.autoLevels,
                    value: _autoLevel,
                    min: 0,
                    max: 1,
                    onChanged: (v) => setState(() => _autoLevel = v),
                    onChangeEnd: (_) => _renderPreview(),
                  ),
                  _RestoreSlider(
                    label: l10n.denoise,
                    value: _denoise,
                    min: 0,
                    max: 1,
                    onChanged: (v) => setState(() => _denoise = v),
                    onChangeEnd: (_) => _renderPreview(),
                  ),
                  _RestoreSlider(
                    label: l10n.sharpness,
                    value: _sharpness,
                    min: 0,
                    max: 1,
                    onChanged: (v) => setState(() => _sharpness = v),
                    onChangeEnd: (_) => _renderPreview(),
                  ),
                  _RestoreSlider(
                    label: l10n.warmth,
                    value: _warmth,
                    min: -1,
                    max: 1,
                    onChanged: (v) => setState(() => _warmth = v),
                    onChangeEnd: (_) => _renderPreview(),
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

class _LeftClipper extends CustomClipper<Rect> {
  final double fraction;
  const _LeftClipper(this.fraction);
  @override
  Rect getClip(Size size) => Rect.fromLTWH(0, 0, size.width * fraction, size.height);
  @override
  bool shouldReclip(covariant _LeftClipper oldClipper) =>
      oldClipper.fraction != fraction;
}

class _CompareLinePainter extends CustomPainter {
  final double fraction;
  final Color accent;
  final Color onAccent;
  const _CompareLinePainter(
    this.fraction, {
    required this.accent,
    required this.onAccent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width * fraction;
    canvas.drawLine(
      Offset(x, 0),
      Offset(x, size.height),
      Paint()
        ..color = accent
        ..strokeWidth = 2.2,
    );
    canvas.drawCircle(
      Offset(x, size.height * 0.5),
      14,
      Paint()..color = accent,
    );
    canvas.drawCircle(
      Offset(x, size.height * 0.5),
      14,
      Paint()
        ..color = onAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8,
    );
  }

  @override
  bool shouldRepaint(covariant _CompareLinePainter oldDelegate) =>
      oldDelegate.fraction != fraction;
}

class _RestoreSlider extends StatelessWidget {
  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;
  final ValueChanged<double> onChangeEnd;

  const _RestoreSlider({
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
          width: 78,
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
