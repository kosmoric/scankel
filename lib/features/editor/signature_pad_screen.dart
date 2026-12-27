import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import '../../core/capture/media_picker.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/signature_model.dart';
import '../../core/state/app_controller.dart';
import '../../ui/widgets/empty_state.dart';

/// Draw a smooth vector signature on screen or import a transparent PNG signature,
/// saving it strictly locally for reuse across documents.
class SignaturePadScreen extends StatefulWidget {
  /// When true, returns the created [SavedSignature] on save.
  final bool pickMode;

  const SignaturePadScreen({super.key, this.pickMode = false});

  @override
  State<SignaturePadScreen> createState() => _SignaturePadScreenState();
}

class _SignaturePadScreenState extends State<SignaturePadScreen> {
  final List<List<Offset>> _strokes = [];
  List<Offset>? _activeStroke;
  Color _inkColor = const Color(0xFF111111);
  double _strokeWidth = 3.2;
  bool _saving = false;
  Size _canvasSize = const Size(360, 200);

  static const _colors = [
    Color(0xFF111111), // Classic black
    Color(0xFF1A365D), // Dark ink blue
    Color(0xFF7F1D1D), // Dark red
  ];

  void _onPanStart(DragStartDetails d) {
    setState(() {
      _activeStroke = [d.localPosition];
      _strokes.add(_activeStroke!);
    });
  }

  void _onPanUpdate(DragUpdateDetails d) {
    if (_activeStroke == null) return;
    setState(() {
      _activeStroke!.add(d.localPosition);
    });
  }

  void _onPanEnd(DragEndDetails _) {
    _activeStroke = null;
  }

  Future<void> _saveDrawnSignature() async {
    if (_strokes.isEmpty) return;
    setState(() => _saving = true);
    try {
      // Render strokes into a crisp transparent high-res PNG trimmed to bounds.
      double minX = double.infinity, minY = double.infinity;
      double maxX = 0, maxY = 0;
      for (final s in _strokes) {
        for (final pt in s) {
          if (pt.dx < minX) minX = pt.dx;
          if (pt.dy < minY) minY = pt.dy;
          if (pt.dx > maxX) maxX = pt.dx;
          if (pt.dy > maxY) maxY = pt.dy;
        }
      }
      if (minX.isInfinite) return;

      const pad = 18.0;
      const scale = 3.0;
      final boundsW = math.max(40.0, (maxX - minX) + pad * 2);
      final boundsH = math.max(24.0, (maxY - minY) + pad * 2);

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(scale, scale);
      canvas.translate(-(minX - pad), -(minY - pad));

      final paint = Paint()
        ..color = _inkColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = _strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;

      for (final s in _strokes) {
        if (s.length == 1) {
          canvas.drawCircle(s.first, _strokeWidth * 0.5,
              Paint()..color = _inkColor);
          continue;
        }
        final path = _buildSmoothPath(s);
        canvas.drawPath(path, paint);
      }

      final picture = recorder.endRecording();
      final img = await picture.toImage(
        (boundsW * scale).round(),
        (boundsH * scale).round(),
      );
      final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
      img.dispose();
      if (byteData == null) return;

      final pngBytes = Uint8List.view(byteData.buffer);
      if (!mounted) return;
      final ctrl = context.read<AppController>();
      final sig = await ctrl.saveSignature(
        name: 'Signature ${ctrl.signatures.length + 1}',
        pngBytes: pngBytes,
        aspectRatio: boundsH / boundsW,
      );

      if (!mounted) return;
      if (widget.pickMode) {
        Navigator.of(context).pop<SavedSignature>(sig);
      } else {
        final l10n = AppLocalizations.of(context);
        setState(() => _strokes.clear());
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(l10n.signatureSaved)),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _importSignaturePng() async {
    final file = await MediaPicker.pickSingleImage();
    if (file == null) return;
    setState(() => _saving = true);
    try {
      final raw = await file.readAsBytes();
      final processed = await ImagePipeline.processSignatureImage(raw);
      if (!mounted) return;
      final ctrl = context.read<AppController>();
      final sig = await ctrl.saveSignature(
        name: p.basenameWithoutExtension(file.path),
        pngBytes: processed.pngBytes,
        aspectRatio: processed.aspectRatio,
      );
      if (!mounted) return;
      if (widget.pickMode) {
        Navigator.of(context).pop<SavedSignature>(sig);
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static Path _buildSmoothPath(List<Offset> pts) {
    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (int i = 1; i < pts.length - 1; i++) {
      final mid = Offset(
        (pts[i].dx + pts[i + 1].dx) / 2,
        (pts[i].dy + pts[i + 1].dy) / 2,
      );
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);
    return path;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final ctrl = context.watch<AppController>();

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.signature),
        actions: [
          TextButton.icon(
            onPressed: _saving ? null : _importSignaturePng,
            icon: const Icon(Icons.upload_file_outlined, size: 18),
            label: Text(l10n.importSignature),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            l10n.drawSignature,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          // Signature drawing canvas is kept crisp white so dark ink previews accurately.
          Container(
            height: 210,
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: cs.outline),
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (_, box) {
                _canvasSize = Size(box.maxWidth, box.maxHeight);
                return GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onPanStart: _onPanStart,
                  onPanUpdate: _onPanUpdate,
                  onPanEnd: _onPanEnd,
                  child: CustomPaint(
                    size: _canvasSize,
                    painter: _SignatureCanvasPainter(
                      strokes: _strokes,
                      color: _inkColor,
                      strokeWidth: _strokeWidth,
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              ..._colors.map((c) => Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: GestureDetector(
                      onTap: () => setState(() => _inkColor = c),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _inkColor == c
                                ? cs.onSurface
                                : cs.outline,
                            width: _inkColor == c ? 2.5 : 1,
                          ),
                        ),
                      ),
                    ),
                  )),
              Expanded(
                child: Slider(
                  value: _strokeWidth,
                  min: 1.5,
                  max: 7.0,
                  onChanged: (v) => setState(() => _strokeWidth = v),
                ),
              ),
              TextButton(
                onPressed: _strokes.isEmpty
                    ? null
                    : () => setState(() => _strokes.clear()),
                child: Text(l10n.clear),
              ),
            ],
          ),
          const SizedBox(height: 8),
          FilledButton.icon(
            onPressed: (_strokes.isEmpty || _saving) ? null : _saveDrawnSignature,
            icon: _saving
                ? SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: cs.onPrimary,
                    ),
                  )
                : const Icon(Icons.check),
            label: Text(l10n.save),
          ),
          const SizedBox(height: 28),
          Text(
            l10n.savedSignatures,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 10),
          if (ctrl.signatures.isEmpty)
            EmptyState(
              icon: Icons.draw_outlined,
              title: l10n.noSignatures,
            )
          else
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 2,
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.9,
              ),
              itemCount: ctrl.signatures.length,
              itemBuilder: (_, idx) {
                final sig = ctrl.signatures[idx];
                final file = File(ctrl.paths.signaturePath(sig.fileName));
                return InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: widget.pickMode
                      ? () => Navigator.of(context).pop<SavedSignature>(sig)
                      : null,
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: cs.outline),
                    ),
                    padding: const EdgeInsets.all(10),
                    child: Stack(
                      children: [
                        Center(
                          child: file.existsSync()
                              ? Image.file(file, fit: BoxFit.contain)
                              : const Icon(Icons.broken_image_outlined),
                        ),
                        PositionedDirectional(
                          top: -4,
                          end: -4,
                          child: IconButton(
                            iconSize: 18,
                            color: Colors.black54,
                            onPressed: () async {
                              final ok = await showConfirmDialog(
                                context,
                                title: l10n.delete,
                                message: l10n.deleteSignatureConfirm,
                                confirmLabel: l10n.delete,
                                cancelLabel: l10n.cancel,
                                destructive: true,
                              );
                              if (ok) {
                                await ctrl.deleteSignature(sig.id);
                              }
                            },
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

class _SignatureCanvasPainter extends CustomPainter {
  final List<List<Offset>> strokes;
  final Color color;
  final double strokeWidth;

  _SignatureCanvasPainter({
    required this.strokes,
    required this.color,
    required this.strokeWidth,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle signature baseline guide.
    final lineY = size.height * 0.74;
    canvas.drawLine(
      Offset(20, lineY),
      Offset(size.width - 20, lineY),
      Paint()
        ..color = Colors.black12
        ..strokeWidth = 1.0,
    );

    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    for (final s in strokes) {
      if (s.isEmpty) continue;
      if (s.length == 1) {
        canvas.drawCircle(s.first, strokeWidth * 0.5, Paint()..color = color);
        continue;
      }
      final path = Path()..moveTo(s.first.dx, s.first.dy);
      for (int i = 1; i < s.length - 1; i++) {
        final mid = Offset((s[i].dx + s[i + 1].dx) / 2, (s[i].dy + s[i + 1].dy) / 2);
        path.quadraticBezierTo(s[i].dx, s[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(s.last.dx, s.last.dy);
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_SignatureCanvasPainter old) => true;
}
