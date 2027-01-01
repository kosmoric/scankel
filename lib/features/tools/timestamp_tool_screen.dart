import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../../core/imaging/advanced_tools.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/filter_params.dart';
import '../../core/state/app_controller.dart';
import '../document/document_detail_screen.dart';
import 'source_picker.dart';

/// On-device Timestamp Camera/Photo tool: stamps local date/time (plus optional note)
/// cleanly onto a corner of the photo. Only runs when explicitly chosen by the user.
class TimestampToolScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final String title;

  const TimestampToolScreen({
    super.key,
    required this.imageBytes,
    required this.title,
  });

  @override
  State<TimestampToolScreen> createState() => _TimestampToolScreenState();
}

class _TimestampToolScreenState extends State<TimestampToolScreen> {
  final TextEditingController _noteCtrl = TextEditingController();
  TimestampCorner _corner = TimestampCorner.bottomRight;
  int _formatIdx = 0;
  int _colorVal = 0xFFFFFFFF;
  bool _darkPill = true;
  Uint8List? _preview;
  bool _working = false;

  late final DateTime _now = DateTime.now();

  String get _stampText {
    final base = switch (_formatIdx) {
      0 => DateFormat('yyyy-MM-dd  HH:mm').format(_now),
      1 => DateFormat('dd/MM/yyyy  hh:mm a').format(_now),
      _ => DateFormat('yyyy-MM-dd').format(_now),
    };
    final note = _noteCtrl.text.trim();
    return note.isEmpty ? base : '$base  |  $note';
  }

  @override
  void initState() {
    super.initState();
    _render();
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _render() async {
    setState(() => _working = true);
    try {
      final out = await AdvancedTools.bakeTimestamp(
        rawBytes: widget.imageBytes,
        text: _stampText,
        corner: _corner,
        textColorValue: _colorVal,
        darkPillBg: _darkPill,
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

  Future<void> _shareImage() async {
    final out = _preview ?? widget.imageBytes;
    await ToolSourcePicker.saveOrShareBytes(
      context: context,
      bytes: out,
      fileName: '${widget.title}_timestamp',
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
        title: Text(l10n.timestampTool),
        actions: [
          IconButton(
            tooltip: l10n.share,
            icon: const Icon(Icons.ios_share_outlined),
            onPressed: _working ? null : _shareImage,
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: _noteCtrl,
                    decoration: InputDecoration(
                      labelText: l10n.optionalNote,
                      hintText: l10n.optionalNoteHint,
                    ),
                    onSubmitted: (_) => _render(),
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in [
                        (TimestampCorner.topLeft, 'TL'),
                        (TimestampCorner.topRight, 'TR'),
                        (TimestampCorner.bottomLeft, 'BL'),
                        (TimestampCorner.bottomRight, 'BR'),
                      ])
                        ChoiceChip(
                          label: Text(c.$2),
                          selected: _corner == c.$1,
                          showCheckmark: false,
                          onSelected: (_) {
                            setState(() => _corner = c.$1);
                            _render();
                          },
                        ),
                      for (final f in [(0, '24h'), (1, '12h'), (2, 'Date')])
                        ChoiceChip(
                          label: Text(f.$2),
                          selected: _formatIdx == f.$1,
                          showCheckmark: false,
                          onSelected: (_) {
                            setState(() => _formatIdx = f.$1);
                            _render();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final col in [0xFFFFFFFF, 0xFFFFD60A, 0xFF000000])
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: InkWell(
                            onTap: () {
                              setState(() => _colorVal = col);
                              _render();
                            },
                            child: Container(
                              width: 28,
                              height: 28,
                              decoration: BoxDecoration(
                                color: Color(col),
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: _colorVal == col
                                      ? cs.primary
                                      : cs.outline,
                                  width: _colorVal == col ? 2.5 : 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      const Spacer(),
                      TextButton.icon(
                        onPressed: () {
                          setState(() => _darkPill = !_darkPill);
                          _render();
                        },
                        icon: Icon(
                          _darkPill
                              ? Icons.check_box_outlined
                              : Icons.check_box_outline_blank,
                          size: 18,
                        ),
                        label: Text(l10n.pillBg),
                      ),
                      FilledButton.tonal(
                        onPressed: _render,
                        child: Text(l10n.apply),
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
