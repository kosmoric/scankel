import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/capture/smart_scanner_service.dart';
import '../../core/constants/app_constants.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../core/state/app_controller.dart';
import '../document/document_detail_screen.dart';
import '../editor/crop_screen.dart';
import 'camera_scan_screen.dart';

/// Guided two-side ID Card mode: captures or imports Front & Back, lets the user
/// refine perspective crop on either side, then lays out both sides cleanly on
/// a single A4 PDF page at standard ISO/IEC 7810 ID-1 proportions.
class IdCardFlowScreen extends StatefulWidget {
  const IdCardFlowScreen({super.key});

  @override
  State<IdCardFlowScreen> createState() => _IdCardFlowScreenState();
}

class _IdCardFlowScreenState extends State<IdCardFlowScreen> {
  Uint8List? _frontRaw;
  Uint8List? _backRaw;
  QuadPoints _frontQuad = QuadPoints.defaultInset;
  QuadPoints _backQuad = QuadPoints.defaultInset;
  bool _creating = false;

  Future<void> _captureSide({required bool isFront}) async {
    String? fallbackNotice;
    if (SmartScannerService.isSupportedPlatform) {
      final outcome = await SmartScannerService.scan(
        pageLimit: 1,
        allowGalleryImport: true,
      );
      if (!mounted) return;
      if (outcome is SmartScanSuccess) {
        final normalized =
            await ImagePipeline.normalizeImportedImage(outcome.pages.first);
        if (!mounted) return;
        setState(() {
          if (isFront) {
            _frontRaw = normalized;
            _frontQuad = QuadPoints.full;
          } else {
            _backRaw = normalized;
            _backQuad = QuadPoints.full;
          }
        });
        return;
      }
      if (outcome is SmartScanCancelled) return;
      if (outcome is SmartScanUnavailable) {
        fallbackNotice =
            'Smart AI Scan unavailable (${outcome.reason}) — using Manual Camera.';
      }
    }

    final l10n = AppLocalizations.of(context);
    final autoCap = context.read<AppController>().settings.autoCaptureEnabled;
    final result = await Navigator.of(context).push<List<Uint8List>>(
      MaterialPageRoute(
        builder: (_) => CameraScanScreen(
          singleShot: true,
          promptLabel: isFront ? l10n.frontSide : l10n.backSide,
          initialAutoCapture: autoCap,
          noticeMessage: fallbackNotice,
        ),
      ),
    );
    if (result == null || result.isEmpty) return;
    await _setSideBytes(result.first, isFront: isFront);
  }

  Future<void> _importSide({required bool isFront}) async {
    final picked = await FilePicker.pickFile(type: FileType.image);
    final path = picked?.path;
    if (path == null) return;
    final raw = await File(path).readAsBytes();
    await _setSideBytes(raw, isFront: isFront);
  }

  Future<void> _setSideBytes(Uint8List bytes, {required bool isFront}) async {
    final normalized = await ImagePipeline.normalizeImportedImage(bytes);
    final detected = await ImagePipeline.detectEdges(normalized);
    if (!mounted) return;
    setState(() {
      if (isFront) {
        _frontRaw = normalized;
        _frontQuad = detected.foundDocument ? detected.quad : QuadPoints.full;
      } else {
        _backRaw = normalized;
        _backQuad = detected.foundDocument ? detected.quad : QuadPoints.full;
      }
    });
  }

  Future<void> _cropSide({required bool isFront}) async {
    final raw = isFront ? _frontRaw : _backRaw;
    if (raw == null) return;
    final updated = await Navigator.of(context).push<QuadPoints>(
      MaterialPageRoute(
        builder: (_) => CropScreen(
          imageBytes: raw,
          initialQuad: isFront ? _frontQuad : _backQuad,
        ),
      ),
    );
    if (updated == null || !mounted) return;
    setState(() {
      if (isFront) {
        _frontQuad = updated;
      } else {
        _backQuad = updated;
      }
    });
  }

  Future<void> _createIdDocument() async {
    if (_frontRaw == null || _backRaw == null) return;
    setState(() => _creating = true);
    try {
      final ctrl = context.read<AppController>();
      final doc = await ctrl.createDocumentFromImages(
        images: [_frontRaw!, _backRaw!],
        quads: [_frontQuad, _backQuad],
        filters: const [
          FilterParams(filter: DocumentFilter.magicColor),
          FilterParams(filter: DocumentFilter.magicColor),
        ],
        isIdCard: true,
        autoDetectEdges: false,
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => DocumentDetailScreen(documentId: doc.id),
        ),
      );
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    final canCreate = _frontRaw != null && _backRaw != null && !_creating;

    return Scaffold(
      appBar: AppBar(title: Text(l10n.idCardMode)),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(
              'Scan or import both sides of an ID card. ArgonScanner automatically '
              'places front and back onto a single A4 PDF page at true ID-1 scale '
              '(${AppConstants.idCardWidthMm} × ${AppConstants.idCardHeightMm} mm).',
              style: TextStyle(
                fontSize: 13.5,
                color: cs.onSurface.withAlpha(170),
                height: 1.4,
              ),
            ),
            const SizedBox(height: 20),
            _SideCard(
              label: l10n.frontSide,
              imageBytes: _frontRaw,
              onCapture: () => _captureSide(isFront: true),
              onImport: () => _importSide(isFront: true),
              onCrop: _frontRaw != null ? () => _cropSide(isFront: true) : null,
            ),
            const SizedBox(height: 16),
            _SideCard(
              label: l10n.backSide,
              imageBytes: _backRaw,
              onCapture: () => _captureSide(isFront: false),
              onImport: () => _importSide(isFront: false),
              onCrop: _backRaw != null ? () => _cropSide(isFront: false) : null,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: canCreate ? _createIdDocument : null,
              icon: _creating
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.picture_as_pdf_outlined),
              label: Text(l10n.createIdPdf),
            ),
          ],
        ),
      ),
    );
  }
}

class _SideCard extends StatelessWidget {
  final String label;
  final Uint8List? imageBytes;
  final VoidCallback onCapture;
  final VoidCallback onImport;
  final VoidCallback? onCrop;

  const _SideCard({
    required this.label,
    required this.imageBytes,
    required this.onCapture,
    required this.onImport,
    this.onCrop,
  });

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final cs = Theme.of(context).colorScheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text(label,
                    style: const TextStyle(
                        fontSize: 15, fontWeight: FontWeight.w600)),
                const Spacer(),
                if (onCrop != null)
                  TextButton.icon(
                    onPressed: onCrop,
                    icon: const Icon(Icons.crop, size: 18),
                    label: Text(l10n.crop),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            AspectRatio(
              aspectRatio:
                  AppConstants.idCardWidthMm / AppConstants.idCardHeightMm,
              child: Container(
                decoration: BoxDecoration(
                  color: Theme.of(context).scaffoldBackgroundColor,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: cs.outline),
                ),
                clipBehavior: Clip.antiAlias,
                child: imageBytes != null
                    ? Image.memory(imageBytes!, fit: BoxFit.cover)
                    : Center(
                        child: Icon(
                          Icons.badge_outlined,
                          size: 42,
                          color: cs.onSurface.withAlpha(80),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (!Platform.isLinux) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: onCapture,
                      icon: const Icon(Icons.camera_alt_outlined, size: 18),
                      label: Text(l10n.capture),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: onImport,
                    icon: const Icon(Icons.upload_file_outlined, size: 18),
                    label: Text(l10n.importFiles),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
