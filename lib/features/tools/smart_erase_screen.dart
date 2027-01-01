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

class _LiveEraseStroke {
  final List<Offset> points;
  final double radiusRatio;
  final EraseBrushMode mode;
  _LiveEraseStroke(this.points, this.radiusRatio, this.mode);
}

/// On-device Smart Erase & Erase Marks canvas:
/// - **Smart Patch** brush blends over smudges, fingers, & handwritten marks by sampling nearby paper color
/// - **Whiteout** brush paints clean crisp white
/// - **Auto-Erase Marks** removes pastel highlighter ink & faint pencil marks in one tap
class SmartEraseScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;
  final bool autoRunMarks;

  const SmartEraseScreen({
    super.key,
    required this.imageBytes,
    required this.title,
    this.autoRunMarks = false,
  });

  @override
  State<SmartEraseScreen> createState() => _SmartEraseScreenState();
}

class _SmartEraseScreenState extends State<SmartEraseScreen> {
  late Uint8List _baseBytes;
  final List<_LiveEraseStroke> _strokes = [];
  _LiveEraseStroke? _activeStroke;
  EraseBrushMode _mode = EraseBrushMode.smartPatch;
  double _brushRatio = 0.035;
  double _aspectRatio = 0.75;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _baseBytes = widget.imageBytes;
    ui.decodeImageFromList(widget.imageBytes, (ui.Image decoded) {
      final ratio = decoded.width / math.max(1, decoded.height);
      decoded.dispose();
      if (mounted && ratio.isFinite && ratio > 0) {
        setState(() => _aspectRatio = ratio);
      }
    });
    if (widget.autoRunMarks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runAutoEraseMarks());
    }
  }

  Future<void> _runAutoEraseMarks() async {
    setState(() => _working = true);
    try {
      final cleaned = await AdvancedTools.autoEraseMarks(rawBytes: _baseBytes);
      if (mounted) {
        setState(() {
          _baseBytes = cleaned;
          _strokes.clear();
          _working = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _working = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Clean failed: $e')),
        );
      }
    }
  }

  Future<Uint8List> _bakeCurrent() async {
    if (_strokes.isEmpty) return _baseBytes;
    final inputs = _strokes
        .map(
          (s) => EraseStrokeInput(
            xs: s.points.map((pt) => pt.dx).toList(),
            ys: s.points.map((pt) => pt.dy).toList(),
            radiusRatio: s.radiusRatio,
            mode: s.mode,
          ),
        )
        .toList();
    return AdvancedTools.applySmartErase(rawBytes: _baseBytes, strokes: inputs);
  }

  Future<void> _saveToLibrary() async {
    setState(() => _working = true);
    try {
      final out = await _bakeCurrent();
      if (!mounted) return;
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
    } catch (e) {
      if (!mounted) return;
      setState(() => _working = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Save failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.autoRunMarks ? l10n.eraseMarks : l10n.smartErase),
        actions: [
          IconButton(
            tooltip: l10n.undo,
            icon: const Icon(Icons.undo),
            onPressed: _strokes.isEmpty
                ? null
                : () => setState(() => _strokes.removeLast()),
          ),
          IconButton(
            tooltip: l10n.reset,
            icon: const Icon(Icons.restore),
            onPressed: () => setState(() {
              _baseBytes = widget.imageBytes;
              _strokes.clear();
            }),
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
                padding: const EdgeInsets.all(14),
                child: AspectRatio(
                  aspectRatio: _aspectRatio,
                  child: LayoutBuilder(
                    builder: (_, constraints) {
                      return _EraseCanvas(
                        canvasSize: constraints.biggest,
                        imageBytes: _baseBytes,
                        strokes: _strokes,
                        activeStroke: _activeStroke,
                        working: _working,
                        onStart: (norm) {
                          setState(() {
                            _activeStroke = _LiveEraseStroke(
                              [norm],
                              _brushRatio,
                              _mode,
                            );
                          });
                        },
                        onUpdate: (norm) {
                          if (_activeStroke == null) return;
                          setState(() => _activeStroke!.points.add(norm));
                        },
                        onEnd: () {
                          if (_activeStroke != null) {
                            setState(() {
                              _strokes.add(_activeStroke!);
                              _activeStroke = null;
                            });
                          }
                        },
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
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<EraseBrushMode>(
                          segments: [
                            ButtonSegment(
                              value: EraseBrushMode.smartPatch,
                              label: Text(l10n.smartPatch),
                            ),
                            ButtonSegment(
                              value: EraseBrushMode.whiteout,
                              label: Text(l10n.whiteout),
                            ),
                          ],
                          selected: {_mode},
                          showSelectedIcon: false,
                          onSelectionChanged: (s) =>
                              setState(() => _mode = s.first),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FilledButton.tonalIcon(
                        onPressed: _working ? null : _runAutoEraseMarks,
                        icon: const Icon(Icons.auto_fix_high, size: 17),
                        label: Text(l10n.autoClean),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Text(l10n.size, style: const TextStyle(fontSize: 12.5)),
                      Expanded(
                        child: Slider(
                          value: _brushRatio,
                          min: 0.015,
                          max: 0.09,
                          onChanged: (v) => setState(() => _brushRatio = v),
                        ),
                      ),
                    ],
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

class _EraseCanvas extends StatelessWidget {
  final Size canvasSize;
  final Uint8List imageBytes;
  final List<_LiveEraseStroke> strokes;
  final _LiveEraseStroke? activeStroke;
  final bool working;
  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onUpdate;
  final VoidCallback onEnd;

  const _EraseCanvas({
    required this.canvasSize,
    required this.imageBytes,
    required this.strokes,
    required this.activeStroke,
    required this.working,
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
  });

  Offset _norm(Offset local, Size size) => Offset(
        (local.dx / math.max(1.0, size.width)).clamp(0.0, 1.0),
        (local.dy / math.max(1.0, size.height)).clamp(0.0, 1.0),
      );

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      alignment: Alignment.center,
      children: [
        GestureDetector(
          onTapUp: (d) {
            final pt = _norm(d.localPosition, canvasSize);
            onStart(pt);
            onEnd();
          },
          onPanStart: (d) => onStart(_norm(d.localPosition, canvasSize)),
          onPanUpdate: (d) => onUpdate(_norm(d.localPosition, canvasSize)),
          onPanEnd: (_) => onEnd(),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                Image.memory(
                  imageBytes,
                  fit: BoxFit.fill,
                  gaplessPlayback: true,
                ),
                Positioned.fill(
                  child: CustomPaint(
                    painter: _EraseOverlayPainter(
                      strokes: strokes,
                      active: activeStroke,
                      smartColor: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        if (working)
          Center(
            child: Container(
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(14),
              ),
              child: const CircularProgressIndicator(color: Colors.white),
            ),
          ),
      ],
    );
  }
}

class _EraseOverlayPainter extends CustomPainter {
  final List<_LiveEraseStroke> strokes;
  final _LiveEraseStroke? active;
  final Color smartColor;

  const _EraseOverlayPainter({
    required this.strokes,
    required this.active,
    required this.smartColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final shortEdge = math.min(size.width, size.height);
    for (final s in [...strokes, ?active]) {
      if (s.points.isEmpty) continue;
      final strokeWidth = math.max(6.0, s.radiusRatio * shortEdge * 2);
      final color = s.mode == EraseBrushMode.whiteout
          ? Colors.white.withAlpha(235)
          : smartColor.withAlpha(115);

      if (s.points.length == 1) {
        canvas.drawCircle(
          Offset(s.points.first.dx * size.width, s.points.first.dy * size.height),
          strokeWidth / 2,
          Paint()..color = color,
        );
        continue;
      }

      final paint = Paint()
        ..color = color
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;

      final path = Path()
        ..moveTo(s.points.first.dx * size.width, s.points.first.dy * size.height);
      for (int i = 1; i < s.points.length; i++) {
        path.lineTo(s.points[i].dx * size.width, s.points[i].dy * size.height);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _EraseOverlayPainter oldDelegate) => true;
}
