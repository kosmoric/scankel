import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../core/imaging/edge_detector.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../ui/theme/app_theme.dart';

/// Live camera scanner supporting:
/// - Android: Live preview, flash toggle, real-time edge overlay, auto-capture, batch queue
/// - Windows: Webcam preview via `camera_windows` (if webcam exists) + import fallback
/// - Linux: Graceful webcam unavailable view with file import button
class CameraScanScreen extends StatefulWidget {
  /// When true, captures a single image and pops immediately with `Uint8List`.
  final bool singleShot;

  /// Optional title banner (e.g. "Front Side" / "Back Side" for ID Card mode).
  final String? promptLabel;

  /// Initial auto-capture preference (defaults to `false` for reliable manual capture).
  final bool initialAutoCapture;

  /// Optional diagnostic banner shown when falling back from Smart AI Scan.
  final String? noticeMessage;

  const CameraScanScreen({
    super.key,
    this.singleShot = false,
    this.promptLabel,
    this.initialAutoCapture = false,
    this.noticeMessage,
  });

  @override
  State<CameraScanScreen> createState() => _CameraScanScreenState();
}

class _CameraScanScreenState extends State<CameraScanScreen> {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  bool _initializing = true;
  String? _errorMessage;
  bool _capturing = false;

  FlashMode _flashMode = FlashMode.off;
  bool _autoCapture = false;
  final List<Uint8List> _batch = [];

  // Live edge detection, motion guard, EMA smoothing & auto-capture state
  QuadPoints? _smoothedQuad;
  QuadPoints? _lastStableQuad;
  DateTime? _stableSince;
  double _holdProgress = 0.0;
  int _missedFrames = 0;
  Uint8List? _prevLumaSample;
  bool _analyzingFrame = false;
  DateTime _lastFrameTime = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _lastAutoShot = DateTime.fromMillisecondsSinceEpoch(0);
  static const Duration _autoCaptureHoldDuration = Duration(milliseconds: 1200);
  static const double _autoCaptureMinConfidence = 0.62;
  static const double _autoCaptureMaxCornerDelta = 0.022;
  static const double _maxMotionDiff = 8.0;
  static const int _maxMissedGraceFrames = 2;

  @override
  void initState() {
    super.initState();
    _autoCapture = widget.initialAutoCapture;
    _initCamera();
  }

  Future<void> _initCamera() async {
    if (Platform.isLinux) {
      setState(() {
        _initializing = false;
        _errorMessage =
            'Live webcam preview is not bundled on Linux. Use Import to add photos or PDFs.';
      });
      return;
    }

    try {
      _cameras = await availableCameras();
      if (_cameras.isEmpty) {
        setState(() {
          _initializing = false;
          _errorMessage = 'No camera detected on this device.';
        });
        return;
      }

      final chosen = _cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => _cameras.first,
      );

      final ctrl = CameraController(
        chosen,
        ResolutionPreset.high,
        enableAudio: false,
        imageFormatGroup: Platform.isAndroid
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );

      await ctrl.initialize();
      if (Platform.isAndroid) {
        try {
          await ctrl.setFlashMode(_flashMode);
        } catch (_) {}
      }

      if (!mounted) {
        await ctrl.dispose();
        return;
      }

      setState(() {
        _controller = ctrl;
        _initializing = false;
      });

      // Enable live edge stream only when user enables auto-capture (off by default).
      if (Platform.isAndroid && _autoCapture) {
        _startImageStream(ctrl);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage = 'Could not access camera: $e';
      });
    }
  }

  Uint8List _sampleLumaGrid(Uint8List yBytes, int width, int height, int rowStride) {
    const grid = 16;
    final sample = Uint8List(grid * grid);
    final stepX = (width ~/ grid).clamp(1, width);
    final stepY = (height ~/ grid).clamp(1, height);
    for (int gy = 0; gy < grid; gy++) {
      final rowOff = (gy * stepY) * rowStride;
      for (int gx = 0; gx < grid; gx++) {
        final idx = rowOff + gx * stepX;
        sample[gy * grid + gx] = idx < yBytes.length ? yBytes[idx] : 0;
      }
    }
    return sample;
  }

  double _meanMotionDiff(Uint8List a, Uint8List b) {
    if (a.length != b.length || a.isEmpty) return 255.0;
    int sum = 0;
    for (int i = 0; i < a.length; i++) {
      sum += (a[i] - b[i]).abs();
    }
    return sum / a.length;
  }

  void _resetStability() {
    _stableSince = null;
    _lastStableQuad = null;
    _holdProgress = 0.0;
  }

  void _startImageStream(CameraController ctrl) {
    try {
      ctrl.startImageStream((CameraImage frame) {
        if (!_autoCapture || _capturing || _analyzingFrame) return;
        final now = DateTime.now();
        if (now.difference(_lastFrameTime).inMilliseconds < 220) return;
        if (now.difference(_lastAutoShot).inMilliseconds < 2500) return;
        _lastFrameTime = now;
        _analyzingFrame = true;

        try {
          final yPlane = frame.planes.first;
          final currSample = _sampleLumaGrid(
            yPlane.bytes,
            frame.width,
            frame.height,
            yPlane.bytesPerRow,
          );
          final prevSample = _prevLumaSample;
          _prevLumaSample = currSample;
          final isMoving =
              prevSample != null && _meanMotionDiff(prevSample, currSample) > _maxMotionDiff;

          if (isMoving) {
            _resetStability();
            _missedFrames++;
            if (_missedFrames > _maxMissedGraceFrames && _smoothedQuad != null && mounted) {
              setState(() => _smoothedQuad = null);
            }
            return;
          }

          final sensorTurns = (ctrl.description.sensorOrientation ~/ 90) % 4;
          final EdgeDetectionResult result;
          if (frame.planes.length >= 3) {
            final uPlane = frame.planes[1];
            final vPlane = frame.planes[2];
            result = EdgeDetector.detectFromYuv420(
              yBytes: yPlane.bytes,
              uBytes: uPlane.bytes,
              vBytes: vPlane.bytes,
              width: frame.width,
              height: frame.height,
              yRowStride: yPlane.bytesPerRow,
              uvRowStride: uPlane.bytesPerRow,
              uvPixelStride: uPlane.bytesPerPixel ?? 1,
              rotationQuarterTurns: sensorTurns,
            );
          } else {
            result = EdgeDetector.detectFromLumaPlane(
              yBytes: yPlane.bytes,
              width: frame.width,
              height: frame.height,
              rowStride: yPlane.bytesPerRow,
              rotationQuarterTurns: sensorTurns,
            );
          }

          if (!mounted) return;

          if (result.foundDocument && result.confidence >= _autoCaptureMinConfidence) {
            _missedFrames = 0;
            final nextSmoothed = (_smoothedQuad != null &&
                    EdgeDetector.maxCornerDistance(_smoothedQuad!, result.quad) <
                        0.16)
                ? EdgeDetector.smoothQuad(_smoothedQuad!, result.quad, alpha: 0.30)
                : result.quad;

            if (_lastStableQuad != null &&
                EdgeDetector.isQuadStable(
                  _lastStableQuad!,
                  nextSmoothed,
                  maxCornerDelta: _autoCaptureMaxCornerDelta,
                )) {
              _stableSince ??= now;
              final elapsedMs = now.difference(_stableSince!).inMilliseconds;
              _holdProgress =
                  (elapsedMs / _autoCaptureHoldDuration.inMilliseconds).clamp(0.0, 1.0);
            } else {
              _lastStableQuad = nextSmoothed;
              _stableSince = now;
              _holdProgress = 0.0;
            }

            setState(() => _smoothedQuad = nextSmoothed);

            if (_holdProgress >= 1.0) {
              _resetStability();
              _lastAutoShot = DateTime.now();
              unawaited(_capturePhoto());
            }
          } else {
            _resetStability();
            _missedFrames++;
            if (_missedFrames > _maxMissedGraceFrames && _smoothedQuad != null) {
              setState(() => _smoothedQuad = null);
            }
          }
        } catch (_) {
          // Safely ignore transient camera frame decode issues.
        } finally {
          _analyzingFrame = false;
        }
      });
    } catch (_) {}
  }

  Future<void> _toggleFlash() async {
    final ctrl = _controller;
    if (ctrl == null || !Platform.isAndroid) return;
    final next = switch (_flashMode) {
      FlashMode.off => FlashMode.auto,
      FlashMode.auto => FlashMode.torch,
      _ => FlashMode.off,
    };
    try {
      await ctrl.setFlashMode(next);
      setState(() => _flashMode = next);
    } catch (_) {}
  }

  Future<void> _capturePhoto() async {
    final ctrl = _controller;
    if (ctrl == null || _capturing || !ctrl.value.isInitialized) return;
    setState(() => _capturing = true);
    try {
      if (ctrl.value.isStreamingImages) {
        await ctrl.stopImageStream();
      }
      final xfile = await ctrl.takePicture();
      final bytes = await xfile.readAsBytes();
      if (!mounted) return;

      if (widget.singleShot) {
        Navigator.of(context).pop<List<Uint8List>>([bytes]);
        return;
      }

      setState(() {
        _batch.add(bytes);
        _smoothedQuad = null;
        _missedFrames = 0;
        _prevLumaSample = null;
        _resetStability();
      });

      if (Platform.isAndroid && _autoCapture && mounted) {
        _startImageStream(ctrl);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickFromGallery() async {
    final files = widget.singleShot
        ? [
            ?await FilePicker.pickFile(type: FileType.image),
          ]
        : await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return;

    final loaded = <Uint8List>[];
    for (final f in files) {
      final path = f.path;
      if (path != null) {
        loaded.add(await File(path).readAsBytes());
      }
    }
    if (loaded.isEmpty || !mounted) return;

    if (widget.singleShot) {
      Navigator.of(context).pop<List<Uint8List>>([loaded.first]);
    } else {
      setState(() => _batch.addAll(loaded));
    }
  }

  void _finishBatch() {
    if (_batch.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    Navigator.of(context).pop<List<Uint8List>>(List<Uint8List>.from(_batch));
  }

  @override
  void dispose() {
    final ctrl = _controller;
    if (ctrl != null) {
      if (ctrl.value.isStreamingImages) {
        ctrl.stopImageStream().catchError((_) {});
      }
      ctrl.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final flashIcon = switch (_flashMode) {
      FlashMode.auto => Icons.flash_auto,
      FlashMode.torch => Icons.flash_on,
      _ => Icons.flash_off,
    };

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text(widget.promptLabel ?? l10n.scan),
        actions: [
          if (Platform.isAndroid && _controller != null) ...[
            IconButton(
              tooltip: l10n.flash,
              icon: Icon(flashIcon),
              onPressed: _toggleFlash,
            ),
            IconButton(
              tooltip: _autoCapture ? 'Auto-capture ON (tap for Manual)' : 'Manual mode (tap for Auto)',
              icon: Icon(
                _autoCapture
                    ? Icons.center_focus_strong
                    : Icons.center_focus_weak_outlined,
                color: _autoCapture ? AppTheme.brandVioletHighlight : Colors.white54,
              ),
              onPressed: () {
                final next = !_autoCapture;
                setState(() {
                  _autoCapture = next;
                  _smoothedQuad = null;
                  _missedFrames = 0;
                  _prevLumaSample = null;
                  _resetStability();
                });
                final ctrl = _controller;
                if (ctrl != null && Platform.isAndroid) {
                  if (next && !ctrl.value.isStreamingImages) {
                    _startImageStream(ctrl);
                  } else if (!next && ctrl.value.isStreamingImages) {
                    ctrl.stopImageStream().catchError((_) {});
                  }
                }
              },
            ),
          ],
          IconButton(
            tooltip: l10n.importFiles,
            icon: const Icon(Icons.photo_library_outlined),
            onPressed: _pickFromGallery,
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: _initializing
                ? const Center(
                    child: CircularProgressIndicator(color: Colors.white),
                  )
                : _controller == null
                    ? Center(
                        child: Padding(
                          padding: const EdgeInsets.all(28),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.videocam_off_outlined,
                                  color: Colors.white70, size: 48),
                              const SizedBox(height: 16),
                              Text(
                                _errorMessage ?? 'Camera unavailable',
                                textAlign: TextAlign.center,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 20),
                              FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  foregroundColor: Colors.black,
                                ),
                                onPressed: _pickFromGallery,
                                icon: const Icon(Icons.upload_file),
                                label: Text(l10n.importFiles),
                              ),
                            ],
                          ),
                        ),
                      )
                    : LayoutBuilder(
                        builder: (context, constraints) {
                          final viewSize = Size(
                            constraints.maxWidth,
                            constraints.maxHeight,
                          );
                          final ctrl = _controller!;
                          final rawAspect = ctrl.value.aspectRatio;
                          final sensorTurns =
                              (ctrl.description.sensorOrientation ~/ 90) % 4;
                          // CameraX reports landscape aspectRatio; upright portrait swaps W/H.
                          final uprightAspect =
                              (sensorTurns == 1 || sensorTurns == 3)
                                  ? (1.0 / rawAspect)
                                  : rawAspect;

                          return Stack(
                            fit: StackFit.expand,
                            children: [
                              ClipRect(
                                child: FittedBox(
                                  fit: BoxFit.cover,
                                  child: SizedBox(
                                    width: viewSize.width,
                                    height: viewSize.width / uprightAspect,
                                    child: CameraPreview(ctrl),
                                  ),
                                ),
                              ),
                              if (_smoothedQuad != null)
                                CustomPaint(
                                  size: viewSize,
                                  painter: _LiveQuadPainter(
                                    quad: _smoothedQuad!,
                                    imageAspectRatio: uprightAspect,
                                    progress: _holdProgress,
                                  ),
                                ),
                              if (widget.noticeMessage != null)
                                Positioned(
                                  top: 12,
                                  left: 14,
                                  right: 14,
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: AppTheme.darkPanel.withAlpha(230),
                                      borderRadius: BorderRadius.circular(14),
                                      border: Border.all(
                                        color: AppTheme.brandViolet.withAlpha(140),
                                      ),
                                    ),
                                    child: Text(
                                      widget.noticeMessage!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ),
                                ),
                              if (widget.promptLabel != null && widget.noticeMessage == null)
                                Positioned(
                                  top: 14,
                                  left: 0,
                                  right: 0,
                                  child: Center(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.black.withAlpha(185),
                                        borderRadius: BorderRadius.circular(20),
                                        border: Border.all(
                                            color: Colors.white.withAlpha(60)),
                                      ),
                                      child: Text(
                                        widget.promptLabel!,
                                        style: const TextStyle(
                                            color: Colors.white, fontSize: 13),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),
          ),
          // Bottom capture controls
          SafeArea(
            top: false,
            child: Container(
              color: Colors.black,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_batch.isNotEmpty) ...[
                    SizedBox(
                      height: 60,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: _batch.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 8),
                        itemBuilder: (_, idx) => Stack(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(6),
                              child: Image.memory(
                                _batch[idx],
                                width: 46,
                                height: 60,
                                fit: BoxFit.cover,
                              ),
                            ),
                            Positioned(
                              top: 2,
                              right: 2,
                              child: GestureDetector(
                                onTap: () =>
                                    setState(() => _batch.removeAt(idx)),
                                child: Container(
                                  padding: const EdgeInsets.all(2),
                                  decoration: const BoxDecoration(
                                    color: Colors.black87,
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(Icons.close,
                                      size: 12, color: Colors.white),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      SizedBox(
                        width: 84,
                        child: Text(
                          _autoCapture && Platform.isAndroid ? 'AUTO' : 'MANUAL',
                          style: const TextStyle(
                            color: Colors.white60,
                            fontSize: 12,
                            letterSpacing: 1.0,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      GestureDetector(
                        onTap: (_controller != null && !_capturing)
                            ? _capturePhoto
                            : null,
                        child: Container(
                          width: 72,
                          height: 72,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 3.5),
                          ),
                          child: Center(
                            child: _capturing
                                ? const SizedBox(
                                    width: 24,
                                    height: 24,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  )
                                : Container(
                                    width: 56,
                                    height: 56,
                                    decoration: const BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 84,
                        child: !widget.singleShot && _batch.isNotEmpty
                            ? Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: Colors.white,
                                    foregroundColor: Colors.black,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 10),
                                  ),
                                  onPressed: _finishBatch,
                                  child: Text('${l10n.done} (${_batch.length})'),
                                ),
                              )
                            : const SizedBox.shrink(),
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

class _LiveQuadPainter extends CustomPainter {
  final QuadPoints quad;
  final double imageAspectRatio;
  final double progress;

  _LiveQuadPainter({
    required this.quad,
    required this.imageAspectRatio,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final view = SizeLike(size.width, size.height);
    final pts = quad.asList().map((p) {
      final mapped =
          EdgeDetector.mapPointToCoverViewport(p, imageAspectRatio, view);
      return Offset(mapped.x, mapped.y);
    }).toList();

    final path = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    canvas.drawPath(
      path,
      Paint()
        ..color = AppTheme.brandViolet.withAlpha((40 + progress * 55).round()),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = progress > 0.25 ? AppTheme.brandVioletHighlight : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 + progress * 1.4
        ..strokeJoin = StrokeJoin.round,
    );

    // Draw subtle corner anchor dots for crisp visual feedback.
    final dotColor =
        progress > 0.25 ? AppTheme.brandVioletHighlight : Colors.white;
    for (final pt in pts) {
      canvas.drawCircle(pt, 5.0, Paint()..color = dotColor);
    }
  }

  @override
  bool shouldRepaint(_LiveQuadPainter old) =>
      old.quad != quad ||
      old.imageAspectRatio != imageAspectRatio ||
      old.progress != progress;
}
