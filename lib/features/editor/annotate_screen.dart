import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../core/models/signature_model.dart';
import '../../core/state/app_controller.dart';
import 'signature_pad_screen.dart';

enum _EditMode { pen, highlighter, signature }

/// Non-destructive page annotation editor supporting:
/// - Freehand pen (colors + width)
/// - Translucent highlighter (multiply blend on export!)
/// - Saved signature placement, drag, resize, rotate, delete
/// - Undo / Redo / Clear
class AnnotateScreen extends StatefulWidget {
  final Uint8List originalBytes;
  final QuadPoints cropQuad;
  final FilterParams filterParams;
  final PageAnnotations initialAnnotations;

  const AnnotateScreen({
    super.key,
    required this.originalBytes,
    required this.cropQuad,
    required this.filterParams,
    required this.initialAnnotations,
  });

  @override
  State<AnnotateScreen> createState() => _AnnotateScreenState();
}

class _AnnotateScreenState extends State<AnnotateScreen> {
  final Uuid _uuid = const Uuid();
  Uint8List? _baseImageBytes;
  int _imgW = 1;
  int _imgH = 1;

  _EditMode _mode = _EditMode.pen;
  Color _penColor = const Color(0xFF111111);
  Color _highlightColor = const Color(0xFFFFEB3B);
  double _penWidthRatio = 0.0045;
  double _highlightWidthRatio = 0.028;

  late List<StrokeAnnotation> _strokes;
  final List<StrokeAnnotation> _redoStack = [];
  late List<SignaturePlacement> _signatures;
  List<PointF>? _activePoints;
  String? _selectedSigId;

  static const _penPalette = [
    Color(0xFF111111),
    Color(0xFF1A365D),
    Color(0xFFB91C1C),
    Color(0xFF15803D),
  ];

  static const _highlightPalette = [
    Color(0xFFFFEB3B),
    Color(0xFF86EFAC),
    Color(0xFF93C5FD),
    Color(0xFFF9A8D4),
  ];

  @override
  void initState() {
    super.initState();
    _strokes = List<StrokeAnnotation>.from(widget.initialAnnotations.strokes);
    _signatures =
        List<SignaturePlacement>.from(widget.initialAnnotations.signatures);
    _renderCleanBase();
  }

  Future<void> _renderCleanBase() async {
    final rendered = await ImagePipeline.renderPage(
      originalBytes: widget.originalBytes,
      cropQuad: widget.cropQuad,
      filterParams: widget.filterParams,
      annotations: const PageAnnotations(),
      maxOutputDim: 1600,
      jpegQuality: 88,
    );
    if (!mounted) return;
    setState(() {
      _baseImageBytes = rendered.jpegBytes;
      _imgW = rendered.width;
      _imgH = rendered.height;
    });
  }

  Future<void> _addOrPickSignature() async {
    final sig = await Navigator.of(context).push<SavedSignature>(
      MaterialPageRoute(
        builder: (_) => const SignaturePadScreen(pickMode: true),
      ),
    );
    if (sig == null || !mounted) return;
    final placement = SignaturePlacement(
      id: _uuid.v4(),
      signatureId: sig.id,
      centerX: 0.5,
      centerY: 0.72,
      widthRatio: 0.34,
      aspectRatio: sig.aspectRatio,
    );
    setState(() {
      _mode = _EditMode.signature;
      _signatures.add(placement);
      _selectedSigId = placement.id;
    });
  }

  void _undo() {
    if (_strokes.isEmpty) return;
    setState(() {
      _redoStack.add(_strokes.removeLast());
    });
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    setState(() {
      _strokes.add(_redoStack.removeLast());
    });
  }

  Rect _fitRect(Size box) {
    final scale = math.min(box.width / _imgW, box.height / _imgH);
    final w = _imgW * scale;
    final h = _imgH * scale;
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }

  void _handleDrawStart(DragStartDetails d, Rect imgRect) {
    if (_mode == _EditMode.signature) return;
    final nx = ((d.localPosition.dx - imgRect.left) / imgRect.width).clamp(0.0, 1.0);
    final ny = ((d.localPosition.dy - imgRect.top) / imgRect.height).clamp(0.0, 1.0);
    setState(() {
      _activePoints = [PointF(nx, ny)];
      _redoStack.clear();
    });
  }

  void _handleDrawUpdate(DragUpdateDetails d, Rect imgRect) {
    if (_activePoints == null || _mode == _EditMode.signature) return;
    final nx = ((d.localPosition.dx - imgRect.left) / imgRect.width).clamp(0.0, 1.0);
    final ny = ((d.localPosition.dy - imgRect.top) / imgRect.height).clamp(0.0, 1.0);
    setState(() => _activePoints!.add(PointF(nx, ny)));
  }

  void _handleDrawEnd(DragEndDetails _) {
    final pts = _activePoints;
    if (pts == null || pts.isEmpty) return;
    final isHl = _mode == _EditMode.highlighter;
    setState(() {
      _strokes.add(StrokeAnnotation(
        id: _uuid.v4(),
        tool: isHl ? AnnotationTool.highlighter : AnnotationTool.pen,
        colorValue: (isHl ? _highlightColor : _penColor).toARGB32(),
        strokeWidthRatio: isHl ? _highlightWidthRatio : _penWidthRatio,
        points: pts,
      ));
      _activePoints = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();

    SignaturePlacement? selectedSig;
    if (_selectedSigId != null) {
      for (final s in _signatures) {
        if (s.id == _selectedSigId) selectedSig = s;
      }
    }

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.annotate),
        actions: [
          IconButton(
            tooltip: l10n.undo,
            onPressed: _strokes.isEmpty ? null : _undo,
            icon: const Icon(Icons.undo),
          ),
          IconButton(
            tooltip: l10n.redo,
            onPressed: _redoStack.isEmpty ? null : _redo,
            icon: const Icon(Icons.redo),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop<PageAnnotations>(
              PageAnnotations(
                strokes: _strokes,
                signatures: _signatures,
              ),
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
            child: _baseImageBytes == null
                ? const Center(child: CircularProgressIndicator())
                : Padding(
                    padding: const EdgeInsets.all(12),
                    child: LayoutBuilder(
                      builder: (_, box) {
                        final imgRect = _fitRect(Size(box.maxWidth, box.maxHeight));
                        return Stack(
                          children: [
                            Positioned.fromRect(
                              rect: imgRect,
                              child: GestureDetector(
                                onPanStart: (d) =>
                                    _handleDrawStart(d, Rect.fromLTWH(0, 0, imgRect.width, imgRect.height)),
                                onPanUpdate: (d) =>
                                    _handleDrawUpdate(d, Rect.fromLTWH(0, 0, imgRect.width, imgRect.height)),
                                onPanEnd: _handleDrawEnd,
                                onTap: () {
                                  if (_mode == _EditMode.signature) {
                                    setState(() => _selectedSigId = null);
                                  }
                                },
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    Image.memory(
                                      _baseImageBytes!,
                                      fit: BoxFit.fill,
                                      gaplessPlayback: true,
                                    ),
                                    CustomPaint(
                                      painter: _StrokeOverlayPainter(
                                        strokes: _strokes,
                                        activePoints: _activePoints,
                                        activeMode: _mode,
                                        activeColor: _mode == _EditMode.highlighter
                                            ? _highlightColor
                                            : _penColor,
                                        activeWidthRatio: _mode == _EditMode.highlighter
                                            ? _highlightWidthRatio
                                            : _penWidthRatio,
                                      ),
                                    ),
                                    ..._signatures.map((placement) {
                                      SavedSignature? meta;
                                      for (final s in ctrl.signatures) {
                                        if (s.id == placement.signatureId) meta = s;
                                      }
                                      if (meta == null) return const SizedBox.shrink();
                                      final sigFile = File(
                                          ctrl.paths.signaturePath(meta.fileName));
                                      if (!sigFile.existsSync()) {
                                        return const SizedBox.shrink();
                                      }
                                      final w = placement.widthRatio * imgRect.width;
                                      final h = w * placement.aspectRatio;
                                      final left = placement.centerX * imgRect.width - w / 2;
                                      final top = placement.centerY * imgRect.height - h / 2;
                                      final isSel = _selectedSigId == placement.id;

                                      return Positioned(
                                        left: left,
                                        top: top,
                                        width: w,
                                        height: h,
                                        child: GestureDetector(
                                          onTap: () => setState(() {
                                            _mode = _EditMode.signature;
                                            _selectedSigId = placement.id;
                                          }),
                                          onPanUpdate: (d) {
                                            final idx = _signatures.indexWhere(
                                                (s) => s.id == placement.id);
                                            if (idx < 0) return;
                                            setState(() {
                                              _selectedSigId = placement.id;
                                              _signatures[idx] = _signatures[idx].copyWith(
                                                centerX: placement.centerX +
                                                    d.delta.dx / imgRect.width,
                                                centerY: placement.centerY +
                                                    d.delta.dy / imgRect.height,
                                              );
                                            });
                                          },
                                          child: Transform.rotate(
                                            angle: placement.rotation,
                                            child: Container(
                                              decoration: isSel
                                                  ? BoxDecoration(
                                                      border: Border.all(
                                                        color: Colors.white,
                                                        width: 2.0,
                                                      ),
                                                      boxShadow: const [
                                                        BoxShadow(
                                                          color: Colors.black87,
                                                          blurRadius: 0,
                                                          spreadRadius: 1.0,
                                                        ),
                                                      ],
                                                    )
                                                  : null,
                                              child: Container(
                                                decoration: isSel
                                                    ? BoxDecoration(
                                                        border: Border.all(
                                                          color: Colors.black87,
                                                          width: 1.2,
                                                        ),
                                                      )
                                                    : null,
                                                child: Image.file(
                                                  sigFile,
                                                  fit: BoxFit.contain,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      );
                                    }),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
          ),
          // Bottom toolbar
          Container(
            decoration: BoxDecoration(
              color: cs.surface,
              border: Border(top: BorderSide(color: cs.outline)),
            ),
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 14),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_mode == _EditMode.pen || _mode == _EditMode.highlighter)
                    Row(
                      children: [
                        ...(_mode == _EditMode.pen
                                ? _penPalette
                                : _highlightPalette)
                            .map((c) {
                          final active = _mode == _EditMode.pen
                              ? _penColor == c
                              : _highlightColor == c;
                          return Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: GestureDetector(
                              onTap: () => setState(() {
                                if (_mode == _EditMode.pen) {
                                  _penColor = c;
                                } else {
                                  _highlightColor = c;
                                }
                              }),
                              child: Container(
                                width: 26,
                                height: 26,
                                decoration: BoxDecoration(
                                  color: c,
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: active ? cs.onSurface : cs.outline,
                                    width: active ? 2.5 : 1,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }),
                        Expanded(
                          child: Slider(
                            value: _mode == _EditMode.pen
                                ? _penWidthRatio
                                : _highlightWidthRatio,
                            min: _mode == _EditMode.pen ? 0.002 : 0.015,
                            max: _mode == _EditMode.pen ? 0.016 : 0.06,
                            onChanged: (v) => setState(() {
                              if (_mode == _EditMode.pen) {
                                _penWidthRatio = v;
                              } else {
                                _highlightWidthRatio = v;
                              }
                            }),
                          ),
                        ),
                      ],
                    ),
                  if (_mode == _EditMode.signature && selectedSig != null)
                    Row(
                      children: [
                        Text(l10n.size, style: const TextStyle(fontSize: 12.5)),
                        Expanded(
                          child: Slider(
                            value: selectedSig.widthRatio,
                            min: 0.10,
                            max: 0.85,
                            onChanged: (v) {
                              final idx = _signatures
                                  .indexWhere((s) => s.id == selectedSig!.id);
                              if (idx < 0) return;
                              setState(() {
                                _signatures[idx] =
                                    _signatures[idx].copyWith(widthRatio: v);
                              });
                            },
                          ),
                        ),
                        IconButton(
                          tooltip: l10n.rotate,
                          icon: const Icon(Icons.rotate_right, size: 20),
                          onPressed: () {
                            final idx = _signatures
                                .indexWhere((s) => s.id == selectedSig!.id);
                            if (idx < 0) return;
                            setState(() {
                              _signatures[idx] = _signatures[idx].copyWith(
                                rotation: selectedSig!.rotation + math.pi / 12,
                              );
                            });
                          },
                        ),
                        IconButton(
                          tooltip: l10n.delete,
                          icon: const Icon(Icons.delete_outline, size: 20),
                          onPressed: () => setState(() {
                            _signatures.removeWhere((s) => s.id == selectedSig!.id);
                            _selectedSigId = null;
                          }),
                        ),
                      ],
                    ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _ToolButton(
                        icon: Icons.edit_outlined,
                        label: l10n.pen,
                        selected: _mode == _EditMode.pen,
                        onTap: () => setState(() => _mode = _EditMode.pen),
                      ),
                      _ToolButton(
                        icon: Icons.border_color_outlined,
                        label: l10n.highlighter,
                        selected: _mode == _EditMode.highlighter,
                        onTap: () =>
                            setState(() => _mode = _EditMode.highlighter),
                      ),
                      _ToolButton(
                        icon: Icons.draw_outlined,
                        label: l10n.signature,
                        selected: _mode == _EditMode.signature,
                        onTap: _addOrPickSignature,
                      ),
                      _ToolButton(
                        icon: Icons.delete_sweep_outlined,
                        label: l10n.clear,
                        selected: false,
                        onTap: () => setState(() {
                          _strokes.clear();
                          _redoStack.clear();
                          _signatures.clear();
                          _selectedSigId = null;
                        }),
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

class _ToolButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _ToolButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? cs.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                size: 20, color: selected ? cs.onPrimary : cs.onSurface),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: selected ? cs.onPrimary : cs.onSurface,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StrokeOverlayPainter extends CustomPainter {
  final List<StrokeAnnotation> strokes;
  final List<PointF>? activePoints;
  final _EditMode activeMode;
  final Color activeColor;
  final double activeWidthRatio;

  _StrokeOverlayPainter({
    required this.strokes,
    required this.activePoints,
    required this.activeMode,
    required this.activeColor,
    required this.activeWidthRatio,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final shortEdge = math.min(size.width, size.height);

    void drawOne(List<PointF> pts, Color color, double widthRatio, bool isHl) {
      if (pts.isEmpty) return;
      final paint = Paint()
        ..color = isHl ? color.withAlpha(95) : color
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(1.5, widthRatio * shortEdge)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..blendMode = isHl ? BlendMode.multiply : BlendMode.srcOver;

      if (pts.length == 1) {
        canvas.drawCircle(
          Offset(pts.first.x * size.width, pts.first.y * size.height),
          paint.strokeWidth * 0.5,
          Paint()
            ..color = paint.color
            ..blendMode = paint.blendMode,
        );
        return;
      }
      final path = Path()
        ..moveTo(pts.first.dx(size), pts.first.dy(size));
      for (int i = 1; i < pts.length; i++) {
        path.lineTo(pts[i].dx(size), pts[i].dy(size));
      }
      canvas.drawPath(path, paint);
    }

    for (final s in strokes) {
      if (s.tool == AnnotationTool.highlighter) {
        drawOne(s.points, Color(s.colorValue), s.strokeWidthRatio, true);
      }
    }
    for (final s in strokes) {
      if (s.tool == AnnotationTool.pen) {
        drawOne(s.points, Color(s.colorValue), s.strokeWidthRatio, false);
      }
    }
    if (activePoints != null && activeMode != _EditMode.signature) {
      drawOne(
        activePoints!,
        activeColor,
        activeWidthRatio,
        activeMode == _EditMode.highlighter,
      );
    }
  }

  @override
  bool shouldRepaint(_StrokeOverlayPainter old) => true;
}

extension on PointF {
  double dx(Size s) => x * s.width;
  double dy(Size s) => y * s.height;
}
