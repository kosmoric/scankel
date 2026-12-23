import 'dart:math' as math;
import 'dart:typed_data';
import 'package:flutter/material.dart';
import '../../core/imaging/advanced_tools.dart';
import '../../core/l10n/app_localizations.dart';
import '../../ui/theme/app_theme.dart';
import 'source_picker.dart';

/// Offline CountCam / Object Counter:
/// - Connected-components auto-detection for high-contrast objects (dark or light)
/// - Tap anywhere on the photo to add a numbered pin; tap near an existing pin to remove it
/// - Export/share annotated image with numbered badges
class CountObjectsScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;

  const CountObjectsScreen({
    super.key,
    required this.imageBytes,
    required this.title,
  });

  @override
  State<CountObjectsScreen> createState() => _CountObjectsScreenState();
}

class _CountObjectsScreenState extends State<CountObjectsScreen> {
  final List<NormPoint> _points = [];
  bool _detectDark = true;
  double _sensitivity = 0.5;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    _autoDetect();
  }

  Future<void> _autoDetect() async {
    setState(() => _working = true);
    try {
      final found = await AdvancedTools.countBlobs(
        rawBytes: widget.imageBytes,
        detectDark: _detectDark,
        sensitivity: _sensitivity,
      );
      if (mounted) {
        setState(() {
          _points
            ..clear()
            ..addAll(found);
          _working = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _working = false);
    }
  }

  void _handleTap(Offset local, Size size) {
    final nx = (local.dx / math.max(1.0, size.width)).clamp(0.0, 1.0);
    final ny = (local.dy / math.max(1.0, size.height)).clamp(0.0, 1.0);
    // Remove nearest pin if tapped within ~4.5% of image width.
    int? hit;
    double best = 0.045;
    for (int i = 0; i < _points.length; i++) {
      final dx = _points[i].x - nx;
      final dy = _points[i].y - ny;
      final d = math.sqrt(dx * dx + dy * dy);
      if (d < best) {
        best = d;
        hit = i;
      }
    }
    setState(() {
      if (hit != null) {
        _points.removeAt(hit);
      } else {
        _points.add(NormPoint(nx, ny));
      }
    });
  }

  Future<void> _exportAnnotated() async {
    setState(() => _working = true);
    try {
      final out = await AdvancedTools.bakeCountMarkers(
        rawBytes: widget.imageBytes,
        points: _points,
      );
      if (!mounted) return;
      await ToolSourcePicker.saveOrShareBytes(
        context: context,
        bytes: out,
        fileName: '${widget.title}_count_${_points.length}',
        ext: 'jpg',
        mimeType: 'image/jpeg',
        share: true,
        shareText: 'Count: ${_points.length}',
      );
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.countCam),
        actions: [
          Container(
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: AppTheme.brandViolet.withAlpha(42),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: AppTheme.brandViolet),
            ),
            child: Text(
              '${_points.length}',
              style: const TextStyle(
                color: AppTheme.brandVioletHighlight,
                fontSize: 16,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          IconButton(
            tooltip: l10n.share,
            icon: const Icon(Icons.ios_share_outlined),
            onPressed: _working ? null : _exportAnnotated,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: Builder(
                    builder: (boxCtx) => GestureDetector(
                      onTapUp: (d) {
                        final box = boxCtx.findRenderObject() as RenderBox?;
                        if (box != null) _handleTap(d.localPosition, box.size);
                      },
                      child: Stack(
                        children: [
                          Image.memory(widget.imageBytes, gaplessPlayback: true),
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _CountOverlayPainter(_points),
                            ),
                          ),
                        ],
                      ),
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
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 18),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: SegmentedButton<bool>(
                          segments: [
                            ButtonSegment(value: true, label: Text(l10n.darkItems)),
                            ButtonSegment(value: false, label: Text(l10n.lightItems)),
                          ],
                          selected: {_detectDark},
                          showSelectedIcon: false,
                          onSelectionChanged: (s) {
                            setState(() => _detectDark = s.first);
                            _autoDetect();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        tooltip: l10n.clear,
                        onPressed: () => setState(() => _points.clear()),
                        icon: const Icon(Icons.clear_all),
                      ),
                    ],
                  ),
                  Row(
                    children: [
                      Text(l10n.sensitivity, style: const TextStyle(fontSize: 12)),
                      Expanded(
                        child: Slider(
                          value: _sensitivity,
                          min: 0.1,
                          max: 0.95,
                          onChanged: (v) => setState(() => _sensitivity = v),
                          onChangeEnd: (_) => _autoDetect(),
                        ),
                      ),
                      FilledButton.tonal(
                        onPressed: _working ? null : _autoDetect,
                        child: Text(l10n.autoDetect),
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

class _CountOverlayPainter extends CustomPainter {
  final List<NormPoint> points;
  const _CountOverlayPainter(this.points);

  @override
  void paint(Canvas canvas, Size size) {
    final radius = (math.min(size.width, size.height) * 0.024).clamp(10.0, 22.0);
    for (int i = 0; i < points.length; i++) {
      final center = Offset(points[i].x * size.width, points[i].y * size.height);
      canvas.drawCircle(center, radius, Paint()..color = AppTheme.brandViolet.withAlpha(235));
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.6,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: Colors.white,
            fontSize: (radius * 0.9).clamp(9.0, 14.0),
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _CountOverlayPainter oldDelegate) => true;
}
