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
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, size: 26),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(l10n.crop),
        actions: [
          IconButton(
            tooltip: l10n.apply,
            icon: const Icon(Icons.check_rounded, size: 28, color: Colors.white),
            onPressed: () => Navigator.of(context).pop<QuadPoints>(_quad),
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
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: _detecting ? null : _runAutoDetect,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _detecting
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.auto_fix_high_outlined,
                              size: 22, color: Colors.white),
                      const SizedBox(height: 4),
                      Text(
                        l10n.autoDetect,
                        style: const TextStyle(
                            fontSize: 11.5, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ),
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => setState(() => _quad = QuadPoints.full),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.fullscreen_outlined,
                          size: 22, color: Colors.white),
                      const SizedBox(height: 4),
                      Text(
                        l10n.fullFrame,
                        style: const TextStyle(
                            fontSize: 11.5, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
