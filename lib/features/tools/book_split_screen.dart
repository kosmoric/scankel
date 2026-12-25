import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/imaging/advanced_tools.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/state/app_controller.dart';
import '../document/document_detail_screen.dart';

/// Offline 2-page Book Spread Splitter:
/// - Adjustable draggable center divider line
/// - LTR or RTL reading order toggle (great for Arabic & Kurdish books!)
/// - Optional preset filter applied to both pages
class BookSplitScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;

  const BookSplitScreen({
    super.key,
    required this.imageBytes,
    required this.title,
  });

  @override
  State<BookSplitScreen> createState() => _BookSplitScreenState();
}

class _BookSplitScreenState extends State<BookSplitScreen> {
  double _splitRatio = 0.5;
  bool _rtlOrder = false;
  DocumentFilter _filter = DocumentFilter.magicColor;
  bool _splitting = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rtlOrder = AppLocalizations.of(context).isRtl;
  }

  Future<void> _runSplit() async {
    setState(() => _splitting = true);
    try {
      final ctrl = context.read<AppController>();
      final pages = await AdvancedTools.splitBookSpread(
        rawBytes: widget.imageBytes,
        splitRatio: _splitRatio,
        rtlOrder: _rtlOrder,
        pageFilter: FilterParams(filter: _filter),
      );
      final doc = await ctrl.createDocumentFromImages(
        images: pages,
        title: widget.title,
        autoDetectEdges: false,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => DocumentDetailScreen(documentId: doc.id),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _splitting = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Split failed: $e')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.bookMode),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: FilledButton(
              onPressed: _splitting ? null : _runSplit,
              child: Text(l10n.splitSave),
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
                child: LayoutBuilder(
                  builder: (_, constraints) {
                    return GestureDetector(
                      onHorizontalDragUpdate: (details) {
                        setState(() {
                          _splitRatio = (details.localPosition.dx /
                                  constraints.maxWidth)
                              .clamp(0.25, 0.75);
                        });
                      },
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(14),
                            child: Image.memory(
                              widget.imageBytes,
                              fit: BoxFit.contain,
                            ),
                          ),
                          Positioned.fill(
                            child: CustomPaint(
                              painter: _SplitLinePainter(
                                splitRatio: _splitRatio,
                                rtlOrder: _rtlOrder,
                                accent: cs.primary,
                                onAccent: cs.onPrimary,
                              ),
                            ),
                          ),
                          if (_splitting)
                            Container(
                              color: Colors.black54,
                              child: const Center(
                                child: CircularProgressIndicator(),
                              ),
                            ),
                        ],
                      ),
                    );
                  },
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
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text(
                        '${(_splitRatio * 100).round()}%',
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: cs.primary,
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: _splitRatio,
                          min: 0.25,
                          max: 0.75,
                          onChanged: (v) => setState(() => _splitRatio = v),
                        ),
                      ),
                    ],
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.rtlPageOrder),
                    value: _rtlOrder,
                    onChanged: (v) => setState(() => _rtlOrder = v),
                  ),
                  SizedBox(
                    height: 36,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      children: [
                        for (final f in [
                          (DocumentFilter.original, l10n.original),
                          (DocumentFilter.magicColor, l10n.magicColor),
                          (DocumentFilter.shadowRemoval, l10n.shadowRemoval),
                          (DocumentFilter.crispBw, l10n.crispBw),
                        ])
                          Padding(
                            padding: const EdgeInsetsDirectional.only(end: 8),
                            child: ChoiceChip(
                              label: Text(f.$2),
                              selected: _filter == f.$1,
                              showCheckmark: false,
                              onSelected: (_) => setState(() => _filter = f.$1),
                            ),
                          ),
                      ],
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

class _SplitLinePainter extends CustomPainter {
  final double splitRatio;
  final bool rtlOrder;
  final Color accent;
  final Color onAccent;

  const _SplitLinePainter({
    required this.splitRatio,
    required this.rtlOrder,
    required this.accent,
    required this.onAccent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final x = size.width * splitRatio;
    final linePaint = Paint()
      ..color = accent
      ..strokeWidth = 2.6;
    for (double y = 0; y < size.height; y += 14) {
      canvas.drawLine(Offset(x, y), Offset(x, (y + 8).clamp(0, size.height)), linePaint);
    }

    // Center drag handle pill
    canvas.drawCircle(
      Offset(x, size.height * 0.5),
      15,
      Paint()..color = accent,
    );
    canvas.drawCircle(
      Offset(x, size.height * 0.5),
      15,
      Paint()
        ..color = onAccent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );

    // Page order badges ("1" / "2")
    void drawBadge(String label, double cx) {
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final center = Offset(cx, 28);
      canvas.drawCircle(center, 16, Paint()..color = Colors.black87);
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    }

    drawBadge(rtlOrder ? '2' : '1', x * 0.5);
    drawBadge(rtlOrder ? '1' : '2', x + (size.width - x) * 0.5);
  }

  @override
  bool shouldRepaint(covariant _SplitLinePainter oldDelegate) =>
      oldDelegate.splitRatio != splitRatio || oldDelegate.rtlOrder != rtlOrder;
}
