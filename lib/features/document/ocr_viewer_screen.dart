import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/ocr/ocr_service.dart';
import '../../core/state/app_controller.dart';

/// Displays and runs 100% offline OCR text extraction for a scanned page.
class OcrViewerScreen extends StatefulWidget {
  final String documentId;
  final String pageId;
  final String initialText;

  const OcrViewerScreen({
    super.key,
    required this.documentId,
    required this.pageId,
    required this.initialText,
  });

  @override
  State<OcrViewerScreen> createState() => _OcrViewerScreenState();
}

class _OcrViewerScreenState extends State<OcrViewerScreen> {
  late TextEditingController _textController;
  String _langHint = 'eng';
  bool _running = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _textController = TextEditingController(text: widget.initialText);
    if (widget.initialText.trim().isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _runOcr());
    }
  }

  Future<void> _runOcr() async {
    setState(() {
      _running = true;
      _error = null;
    });
    try {
      final ctrl = context.read<AppController>();
      final extracted = await ctrl.runOcrOnPage(
        docId: widget.documentId,
        pageId: widget.pageId,
        languageHint: _langHint,
      );
      if (!mounted) return;
      setState(() {
        _textController.text = extracted;
      });
    } on OcrUnavailableException catch (e) {
      if (!mounted) return;
      setState(() => _error = e.message);
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = 'OCR failed: $e');
    } finally {
      if (mounted) setState(() => _running = false);
    }
  }

  Future<void> _copyAll() async {
    final text = _textController.text.trim();
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(AppLocalizations.of(context).copied)),
    );
  }

  Future<void> _saveEdits() async {
    final l10n = AppLocalizations.of(context);
    final ctrl = context.read<AppController>();
    await ctrl.updatePage(
      docId: widget.documentId,
      pageId: widget.pageId,
      ocrText: _textController.text,
      rerender: false,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(l10n.ocrSavedLocally)),
    );
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n.ocr),
        actions: [
          IconButton(
            tooltip: l10n.copyText,
            onPressed: _textController.text.trim().isEmpty ? null : _copyAll,
            icon: const Icon(Icons.copy_outlined),
          ),
          IconButton(
            tooltip: l10n.share,
            onPressed: _textController.text.trim().isEmpty
                ? null
                : () => SharePlus.instance.share(
                      ShareParams(text: _textController.text.trim()),
                    ),
            icon: const Icon(Icons.share_outlined),
          ),
          IconButton(
            tooltip: l10n.save,
            onPressed: _saveEdits,
            icon: const Icon(Icons.check),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (Platform.isAndroid || Platform.isIOS) ...[
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: cs.outline),
                ),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 18, color: cs.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        l10n.ocrAndroidNote,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: cs.onSurface.withAlpha(200),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              FilledButton.icon(
                onPressed: _running ? null : _runOcr,
                icon: _running
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.document_scanner_outlined, size: 18),
                label: Text('${l10n.extractText} (EN / Latin)'),
              ),
            ] else
              Row(
                children: [
                  Expanded(
                    child: SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'eng', label: Text('EN')),
                        ButtonSegment(value: 'ara', label: Text('AR')),
                        ButtonSegment(value: 'ckb', label: Text('CKB')),
                        ButtonSegment(value: 'eng+ara', label: Text('EN+AR')),
                      ],
                      selected: {_langHint},
                      showSelectedIcon: false,
                      onSelectionChanged: (s) =>
                          setState(() => _langHint = s.first),
                    ),
                  ),
                  const SizedBox(width: 10),
                  FilledButton.icon(
                    onPressed: _running ? null : _runOcr,
                    icon: _running
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.document_scanner_outlined, size: 18),
                    label: Text(l10n.extractText),
                  ),
                ],
              ),
            if (_error != null) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.error.withAlpha(140)),
                ),
                child: Text(
                  _error!,
                  style: TextStyle(fontSize: 13, color: cs.error),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Expanded(
              child: TextField(
                controller: _textController,
                maxLines: null,
                expands: true,
                textAlignVertical: TextAlignVertical.top,
                decoration: InputDecoration(
                  hintText: l10n.noOcrText,
                  alignLabelWithHint: true,
                ),
                style: const TextStyle(fontSize: 14.5, height: 1.5),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
