import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../../core/capture/media_picker.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/qr/qr_service.dart';
import '../capture/camera_scan_screen.dart';
import 'source_picker.dart';

/// Pure-Dart on-device QR Code scanner & generator (works on Android, Windows, Linux).
class QrScannerScreen extends StatefulWidget {
  const QrScannerScreen({super.key});

  @override
  State<QrScannerScreen> createState() => _QrScannerScreenState();
}

class _QrScannerScreenState extends State<QrScannerScreen> {
  final TextEditingController _genCtrl = TextEditingController();
  String? _decodedText;
  String? _status;
  Uint8List? _previewImg;
  Uint8List? _generatedPng;
  bool _busy = false;
  int _mode = 0; // 0 = Scan, 1 = Generate

  @override
  void dispose() {
    _genCtrl.dispose();
    super.dispose();
  }

  Future<void> _scanBytes(Uint8List bytes) async {
    final l10n = AppLocalizations.of(context);
    setState(() {
      _busy = true;
      _previewImg = bytes;
      _decodedText = null;
      _status = null;
    });
    final decoded = await QrService.decodeFromBytes(bytes);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _decodedText = decoded;
      _status = decoded == null ? l10n.noQrFound : null;
    });
  }

  Future<void> _scanFromCamera() async {
    final shots = await Navigator.of(context).push<List<Uint8List>>(
      MaterialPageRoute(
        builder: (_) => const CameraScanScreen(
          singleShot: true,
          initialAutoCapture: false,
        ),
      ),
    );
    if (shots == null || shots.isEmpty || !mounted) return;
    await _scanBytes(shots.first);
  }

  Future<void> _scanFromImage() async {
    final file = await MediaPicker.pickSingleImage();
    if (file == null) return;
    await _scanBytes(await file.readAsBytes());
  }

  void _generateQr() {
    final text = _genCtrl.text.trim();
    if (text.isEmpty) return;
    setState(() => _generatedPng = QrService.generateQrPng(text));
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.scanCode)),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SegmentedButton<int>(
            segments: [
              ButtonSegment(value: 0, label: Text(l10n.scan)),
              ButtonSegment(value: 1, label: Text(l10n.createQr)),
            ],
            selected: {_mode},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _mode = s.first),
          ),
          const SizedBox(height: 16),
          if (_mode == 0) ...[
            Row(
              children: [
                if (!Platform.isLinux) ...[
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _scanFromCamera,
                      icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      label: Text(l10n.capture),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _scanFromImage,
                    icon: const Icon(Icons.image_outlined, size: 18),
                    label: Text(l10n.importImages),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            if (_busy)
              const Center(
                child: Padding(
                  padding: EdgeInsets.all(24),
                  child: CircularProgressIndicator(),
                ),
              ),
            if (_previewImg != null)
              Container(
                constraints: const BoxConstraints(maxHeight: 240),
                clipBehavior: Clip.antiAlias,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: cs.outline),
                ),
                child: Image.memory(_previewImg!, fit: BoxFit.contain),
              ),
            if (_status != null)
              Padding(
                padding: const EdgeInsets.only(top: 14),
                child: Text(
                  _status!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: cs.onSurface.withAlpha(170)),
                ),
              ),
            if (_decodedText != null) ...[
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.qr_code_2, color: cs.primary),
                          const SizedBox(width: 8),
                          const Text(
                            'QR',
                            style: TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SelectableText(
                        _decodedText!,
                        style: const TextStyle(fontSize: 14.5, height: 1.4),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: _decodedText!),
                                );
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(l10n.copied)),
                                );
                              },
                              icon: const Icon(Icons.copy, size: 17),
                              label: Text(l10n.copyLink),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: () => SharePlus.instance.share(
                                ShareParams(text: _decodedText!),
                              ),
                              icon: const Icon(Icons.ios_share_outlined, size: 17),
                              label: Text(l10n.share),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ] else ...[
            TextField(
              controller: _genCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                hintText: 'https://kynstel.pages.dev',
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              onPressed: _generateQr,
              icon: const Icon(Icons.qr_code_2),
              label: Text(l10n.createQr),
            ),
            if (_generatedPng != null) ...[
              const SizedBox(height: 20),
              Center(
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: cs.outline),
                  ),
                  child: Image.memory(
                    _generatedPng!,
                    width: 220,
                    height: 220,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => ToolSourcePicker.saveOrShareBytes(
                        context: context,
                        bytes: _generatedPng!,
                        fileName: 'ScankelQR',
                        ext: 'png',
                        mimeType: 'image/png',
                        share: false,
                      ),
                      icon: const Icon(Icons.save_alt_outlined, size: 18),
                      label: Text(l10n.save),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: () => ToolSourcePicker.saveOrShareBytes(
                        context: context,
                        bytes: _generatedPng!,
                        fileName: 'ScankelQR',
                        ext: 'png',
                        mimeType: 'image/png',
                        share: true,
                      ),
                      icon: const Icon(Icons.ios_share_outlined, size: 18),
                      label: Text(l10n.share),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ],
      ),
    );
  }
}
