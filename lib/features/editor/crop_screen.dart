import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../../core/imaging/image_pipeline.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../ui/theme/app_theme.dart';
import '../../ui/widgets/crop_overlay.dart';

/// Fullscreen manual 4-corner perspective crop screen with auto-detect and magnifier.
class CropScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final QuadPoints initialQuad;

  const CropScreen({
    super.key,
    required this.imageBytes,
    required this.initialQuad,
  });

  @override
  State<CropScreen> createState() => _CropScreenState();
}

class _CropScreenState extends State<CropScreen> {
  ui.Image? _uiImage;
  late QuadPoints _quad;
  bool _detecting = false;

  @override
  void initState() {
    super.initState();
    _quad = widget.initialQuad;
    _decodeForCanvas();
  }

  Future<void> _decodeForCanvas() async {
    final codec = await ui.instantiateImageCodec(widget.imageBytes);
    final frame = await codec.getNextFrame();
    if (!mounted) {
      frame.image.dispose();
      return;
    }
    setState(() => _uiImage = frame.image);
  }

  Future<void> _runAutoDetect() async {
    setState(() => _detecting = true);
    try {
      final res = await ImagePipeline.detectEdges(widget.imageBytes);
      if (!mounted) return;
      setState(() => _quad = res.quad);
      if (!res.foundDocument) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No strong border detected — adjust corners manually.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _detecting = false);
    }
  }

  @override
  void dispose() {
    _uiImage?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(l10n.crop),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop<QuadPoints>(_quad),
            child: Text(
              l10n.apply,
              style: const TextStyle(
                color: AppTheme.brandVioletHighlight,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: _uiImage == null
          ? const Center(child: CircularProgressIndicator(color: Colors.white))
          : CropOverlay(
              image: _uiImage!,
              quad: _quad,
              onChanged: (q) => setState(() => _quad = q),
            ),
      bottomNavigationBar: SafeArea(
        child: Container(
          decoration: const BoxDecoration(
            color: AppTheme.darkPanel,
            border: Border(top: BorderSide(color: AppTheme.darkBorder)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: _detecting ? null : _runAutoDetect,
                icon: _detecting
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.auto_fix_high_outlined, size: 18),
                label: Text(l10n.autoDetect),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                onPressed: () => setState(() => _quad = QuadPoints.full),
                icon: const Icon(Icons.fullscreen_outlined, size: 18),
                label: Text(l10n.fullFrame),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
