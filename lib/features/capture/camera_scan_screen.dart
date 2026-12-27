import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/capture/media_picker.dart';
import '../../core/imaging/edge_detector.dart';
import '../../core/imaging/native_fast_image.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../ui/widgets/glass_surface.dart';
import 'capture_review_screen.dart';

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

  /// When true, pushes [CaptureReviewScreen] directly on top of the camera
  /// (opaque `#0A0A0A` route, zero Home-screen flash or flicker) and pops back
  /// with a [CaptureReviewResult] when the user approves.
  final bool openReviewDirectly;

  /// Whether the camera opens in Batch multi-page capture mode by default.
  final bool initialBatchMode;

  const CameraScanScreen({
    super.key,
    this.singleShot = false,
    this.promptLabel,
    this.initialAutoCapture = false,
    this.noticeMessage,
    this.openReviewDirectly = false,
    this.initialBatchMode = false,
  });

  @override
  State<CameraScanScreen> createState() => _CameraScanScreenState();
}

class _CameraScanScreenState extends State<CameraScanScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  List<CameraDescription> _cameras = const [];
  bool _initializing = true;
  bool _initInFlight = false;
  String? _errorMessage;
  bool _capturing = false;

  FlashMode _flashMode = FlashMode.off;
  bool _autoCapture = false;
  bool _batchMode = false;
  final List<Uint8List> _batch = [];
  final List<QuadPoints> _batchQuads = [];
  final GlobalKey _modeStackKey = GlobalKey();
  final List<GlobalKey> _modeItemKeys = [GlobalKey(), GlobalKey()];

  // Tap-to-focus indicator state
  Offset? _focusPoint;
  bool _focusVisible = false;
  Timer? _focusTimer;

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
  static const double _autoCaptureMaxCornerDelta = 0.022;
  static const double _maxMotionDiff = 8.0;
  static const int _maxMissedGraceFrames = 2;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _autoCapture = widget.initialAutoCapture;
    _batchMode = !widget.singleShot && widget.initialBatchMode;
    _initCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (Platform.isLinux) return;
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      _releaseController();
    } else if (state == AppLifecycleState.resumed) {
      if (_controller == null && !_initInFlight && mounted) {
        setState(() {
          _initializing = true;
          _errorMessage = null;
        });
        unawaited(_initCamera());
      }
    }
  }

  void _releaseController() {
    final ctrl = _controller;
    if (ctrl == null) return;
    _controller = null;
    if (ctrl.value.isStreamingImages) {
      ctrl.stopImageStream().then((_) => ctrl.dispose()).catchError((_) async {
        try {
          await ctrl.dispose();
        } catch (_) {}
      });
    } else {
      ctrl.dispose().catchError((_) {});
    }
  }

  Future<void> _initCamera() async {
    if (_initInFlight) return;
    if (Platform.isLinux) {
      setState(() {
        _initializing = false;
        _errorMessage =
            'Live webcam preview is not bundled on Linux. Use Import to add photos or PDFs.';
      });
      return;
    }

    _initInFlight = true;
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

      const presets = [
        ResolutionPreset.max,
        ResolutionPreset.ultraHigh,
        ResolutionPreset.veryHigh,
        ResolutionPreset.high,
      ];
      CameraController? ctrl;
      Object? lastErr;
      for (final preset in presets) {
        final candidate = CameraController(
          chosen,
          preset,
          enableAudio: false,
          imageFormatGroup: Platform.isAndroid
              ? ImageFormatGroup.yuv420
              : ImageFormatGroup.bgra8888,
        );
        try {
          await candidate.initialize();
          ctrl = candidate;
          break;
        } catch (e) {
          lastErr = e;
          try {
            await candidate.dispose();
          } catch (_) {}
        }
      }
      if (ctrl == null) {
        throw lastErr ?? StateError('Failed to initialize camera.');
      }

      if (Platform.isAndroid) {
        try {
          await ctrl.setFocusMode(FocusMode.auto);
        } catch (_) {}
        try {
          await ctrl.setExposureMode(ExposureMode.auto);
        } catch (_) {}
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

      // Always warm up native LiteRT DocCornerNet and run live corner tracking
      // on Android (~8–15ms per frame). Auto-capture stays gated on _autoCapture.
      if (Platform.isAndroid) {
        unawaited(NativeFastImage.warmupDetector());
        _startImageStream(ctrl);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _errorMessage = 'Could not access camera: $e';
      });
    } finally {
      _initInFlight = false;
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
    if (ctrl.value.isStreamingImages) return;
    try {
      ctrl.startImageStream((CameraImage frame) {
        if (_capturing || _analyzingFrame) return;
        final now = DateTime.now();
        if (now.difference(_lastFrameTime).inMilliseconds < 140) return;
        if (_autoCapture &&
            now.difference(_lastAutoShot).inMilliseconds < 2200) {
          return;
        }
        _lastFrameTime = now;
        _analyzingFrame = true;

        final yPlane = frame.planes.first;
        if (_autoCapture) {
          final currSample = _sampleLumaGrid(
            yPlane.bytes,
            frame.width,
            frame.height,
            yPlane.bytesPerRow,
          );
          final prevSample = _prevLumaSample;
          _prevLumaSample = currSample;
          final isMoving = prevSample != null &&
              _meanMotionDiff(prevSample, currSample) > _maxMotionDiff;
          if (isMoving) {
            _resetStability();
            _missedFrames++;
            if (_missedFrames > _maxMissedGraceFrames &&
                _smoothedQuad != null &&
                mounted) {
              setState(() => _smoothedQuad = null);
            }
            _analyzingFrame = false;
            return;
          }
        }

        final sensorTurns = (ctrl.description.sensorOrientation ~/ 90) % 4;
        if (frame.planes.length >= 3 && NativeFastImage.isSupported) {
          final uPlane = frame.planes[1];
          final vPlane = frame.planes[2];
          unawaited(
            NativeFastImage.detectCornersYuv(
              yBytes: yPlane.bytes,
              uBytes: uPlane.bytes,
              vBytes: vPlane.bytes,
              width: frame.width,
              height: frame.height,
              yRowStride: yPlane.bytesPerRow,
              uvRowStride: uPlane.bytesPerRow,
              uvPixelStride: uPlane.bytesPerPixel ?? 1,
              rotationQuarterTurns: sensorTurns,
            ).then((res) {
              if (!mounted || _capturing) return;
              if (res != null && res.foundDocument && res.confidence >= 0.60) {
                _missedFrames = 0;
                final nextSmoothed = (_smoothedQuad != null &&
                        EdgeDetector.maxCornerDistance(
                                _smoothedQuad!, res.quad) <
                            0.22)
                    ? EdgeDetector.smoothQuad(
                        _smoothedQuad!, res.quad, alpha: 0.42)
                    : res.quad;

                if (_autoCapture && res.confidence >= 0.76) {
                  if (_lastStableQuad != null &&
                      EdgeDetector.isQuadStable(
                        _lastStableQuad!,
                        nextSmoothed,
                        maxCornerDelta: _autoCaptureMaxCornerDelta,
                      )) {
                    _stableSince ??= DateTime.now();
                    final elapsedMs = DateTime.now()
                        .difference(_stableSince!)
                        .inMilliseconds;
                    _holdProgress =
                        (elapsedMs / 900).clamp(0.0, 1.0);
                  } else {
                    _lastStableQuad = nextSmoothed;
                    _stableSince = DateTime.now();
                    _holdProgress = 0.0;
                  }
                } else {
                  _holdProgress = 0.0;
                }

                setState(() => _smoothedQuad = nextSmoothed);
                if (_autoCapture && _holdProgress >= 1.0) {
                  _resetStability();
                  _lastAutoShot = DateTime.now();
                  unawaited(_capturePhoto());
                }
              } else {
                _resetStability();
                _missedFrames++;
                if (_missedFrames > _maxMissedGraceFrames &&
                    _smoothedQuad != null) {
                  setState(() => _smoothedQuad = null);
                }
              }
            }).whenComplete(() {
              _analyzingFrame = false;
            }),
          );
          return;
        }
        _analyzingFrame = false;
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

  Future<void> _openReviewOverlay(
    List<Uint8List> pages, {
    List<QuadPoints>? fallbackQuads,
  }) async {
    final reviewed = await Navigator.of(context).push<CaptureReviewResult>(
      PageRouteBuilder<CaptureReviewResult>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 140),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (_, _, _) => ColoredBox(
          color: const Color(0xFF0A0A0A),
          child: CaptureReviewScreen(
            pages: pages,
            initialQuads: List<QuadPoints>.filled(pages.length, QuadPoints.full),
            liveFallbackQuads: fallbackQuads,
            initialFilter: DocumentFilter.magicColor,
            autoDetectQuad: true,
          ),
        ),
        transitionsBuilder: (_, animation, _, child) => FadeTransition(
          opacity: animation,
          child: child,
        ),
      ),
    );
    if (!mounted) return;
    if (reviewed != null) {
      Navigator.of(context).pop<CaptureReviewResult>(reviewed);
      return;
    }
    // User tapped Retake -> resume live camera right here with ZERO Home flash!
    final ctrl = _controller;
    if (ctrl != null && Platform.isAndroid && !ctrl.value.isStreamingImages) {
      _startImageStream(ctrl);
    }
  }

  Future<void> _handleTapToFocus(TapDownDetails details, Size viewSize) async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    final pos = details.localPosition;
    final nx = (pos.dx / viewSize.width).clamp(0.0, 1.0);
    final ny = (pos.dy / viewSize.height).clamp(0.0, 1.0);
    _focusTimer?.cancel();
    setState(() {
      _focusPoint = pos;
      _focusVisible = true;
    });
    _focusTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) setState(() => _focusVisible = false);
    });
    try {
      await ctrl.setFocusPoint(Offset(nx, ny));
      await ctrl.setExposurePoint(Offset(nx, ny));
    } catch (_) {}
  }

  Future<void> _capturePhoto() async {
    final ctrl = _controller;
    if (ctrl == null || _capturing || !ctrl.value.isInitialized) return;
    // Snapshot the active live quad BEFORE stopping the stream.
    final liveQuad = _smoothedQuad ?? QuadPoints.full;
    setState(() => _capturing = true);
    try {
      if (ctrl.value.isStreamingImages) {
        await ctrl.stopImageStream();
      }
      final xfile = await ctrl.takePicture();
      final bytes = await xfile.readAsBytes();
      // Remove camera plugin temp file right after loading bytes into memory.
      unawaited(
        File(xfile.path).delete().catchError((_) => File(xfile.path)),
      );
      if (!mounted) return;

      if (widget.singleShot || !_batchMode) {
        if (widget.openReviewDirectly) {
          await _openReviewOverlay([bytes], fallbackQuads: [liveQuad]);
        } else {
          Navigator.of(context).pop<List<Uint8List>>([bytes]);
        }
        return;
      }

      setState(() {
        _batch.add(bytes);
        _batchQuads.add(liveQuad);
        _smoothedQuad = null;
        _missedFrames = 0;
        _prevLumaSample = null;
        _resetStability();
      });

      if (Platform.isAndroid && mounted) {
        _startImageStream(ctrl);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Capture failed: $e')),
        );
        if (Platform.isAndroid &&
            _controller == ctrl &&
            ctrl.value.isInitialized &&
            !ctrl.value.isStreamingImages) {
          _startImageStream(ctrl);
        }
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickFromGallery() async {
    final files = await MediaPicker.pickImages(multiple: !widget.singleShot);
    if (files.isEmpty) return;

    final loaded = <Uint8List>[];
    for (final f in files) {
      loaded.add(await f.readAsBytes());
    }
    if (loaded.isEmpty || !mounted) return;

    if (widget.singleShot) {
      Navigator.of(context).pop<List<Uint8List>>([loaded.first]);
      return;
    }
    if (!_batchMode) {
      if (widget.openReviewDirectly) {
        final ctrl = _controller;
        if (ctrl != null && ctrl.value.isStreamingImages) {
          try {
            await ctrl.stopImageStream();
          } catch (_) {}
        }
        if (!mounted) return;
        await _openReviewOverlay(loaded);
      } else {
        Navigator.of(context).pop<List<Uint8List>>(loaded);
      }
      return;
    }
    setState(() {
      _batch.addAll(loaded);
      _batchQuads.addAll(List<QuadPoints>.filled(loaded.length, QuadPoints.full));
    });
  }

  Future<void> _finishBatch() async {
    if (_batch.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    final pages = List<Uint8List>.from(_batch);
    final fallbacks = List<QuadPoints>.from(_batchQuads);
    if (widget.openReviewDirectly) {
      final ctrl = _controller;
      if (ctrl != null && ctrl.value.isStreamingImages) {
        await ctrl.stopImageStream();
      }
      if (!mounted) return;
      await _openReviewOverlay(pages, fallbackQuads: fallbacks);
      return;
    }
    Navigator.of(context).pop<List<Uint8List>>(pages);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _focusTimer?.cancel();
    _releaseController();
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
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, size: 26),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(widget.promptLabel ?? l10n.scan),
        actions: [
          if (Platform.isAndroid && _controller != null)
            IconButton(
              tooltip: l10n.flash,
              icon: Icon(flashIcon),
              onPressed: _toggleFlash,
            ),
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
                              GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTapDown: (d) => _handleTapToFocus(d, viewSize),
                                child: ClipRect(
                                  child: FittedBox(
                                    fit: BoxFit.cover,
                                    child: SizedBox(
                                      width: viewSize.width,
                                      height: viewSize.width / uprightAspect,
                                      child: CameraPreview(ctrl),
                                    ),
                                  ),
                                ),
                              ),
                              if (_focusPoint != null)
                                Positioned(
                                  left: _focusPoint!.dx - 28,
                                  top: _focusPoint!.dy - 28,
                                  child: IgnorePointer(
                                    child: AnimatedOpacity(
                                      opacity: _focusVisible ? 1.0 : 0.0,
                                      duration: const Duration(milliseconds: 220),
                                      child: Container(
                                        width: 56,
                                        height: 56,
                                        decoration: BoxDecoration(
                                          borderRadius: BorderRadius.circular(6),
                                          border: Border.all(
                                            color: Colors.white,
                                            width: 1.6,
                                          ),
                                        ),
                                      ),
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
                                  child: KosmoricGlass(
                                    forceDark: true,
                                    borderRadius: BorderRadius.circular(16),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 9,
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
                              if (widget.promptLabel != null &&
                                  widget.noticeMessage == null)
                                Positioned(
                                  top: 14,
                                  left: 0,
                                  right: 0,
                                  child: Center(
                                    child: KosmoricGlass(
                                      forceDark: true,
                                      borderRadius: BorderRadius.circular(999),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 7,
                                      ),
                                      child: Text(
                                        widget.promptLabel!,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 13,
                                          fontWeight: FontWeight.w500,
                                        ),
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
                                onTap: () => setState(() {
                                  _batch.removeAt(idx);
                                  if (idx < _batchQuads.length) {
                                    _batchQuads.removeAt(idx);
                                  }
                                }),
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
                  // Floating Single | Batch smoked-glass capsule with gliding active pill
                  if (!widget.singleShot) ...[
                    KosmoricGlass(
                      forceDark: true,
                      borderRadius: BorderRadius.circular(999),
                      padding: const EdgeInsets.all(3.5),
                      blurSigma: 14,
                      child: Stack(
                        key: _modeStackKey,
                        alignment: Alignment.center,
                        children: [
                          LiquidSpringPill(
                            stackKey: _modeStackKey,
                            itemKeys: _modeItemKeys,
                            selectedIndex: _batchMode ? 1 : 0,
                            axis: Axis.horizontal,
                            variant: LiquidPillVariant.solidMonochrome,
                            forceDark: true,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final (idx, isBatch, keyName, label) in [
                                (0, false, 'camera_mode_single', l10n.singleMode),
                                (1, true, 'camera_mode_batch', l10n.batchMode),
                              ])
                                TactileScale(
                                  key: _modeItemKeys[idx],
                                  pressedScale: 0.95,
                                  child: GestureDetector(
                                    key: ValueKey<String>(keyName),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      if (_batchMode != isBatch) {
                                        HapticFeedback.selectionClick();
                                        setState(() => _batchMode = isBatch);
                                      }
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 17,
                                        vertical: 6.5,
                                      ),
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: _batchMode == isBatch
                                              ? Colors.black
                                              : Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      SizedBox(
                        width: 92,
                        child: TactileScale(
                          child: TextButton.icon(
                            style: TextButton.styleFrom(
                              foregroundColor: Colors.white70,
                              padding: const EdgeInsets.symmetric(horizontal: 6),
                            ),
                            onPressed: _pickFromGallery,
                            icon: const Icon(
                              Icons.photo_library_outlined,
                              size: 20,
                            ),
                            label: Text(
                              l10n.importFiles,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 11.5),
                            ),
                          ),
                        ),
                      ),
                      TactileScale(
                        pressedScale: 0.92,
                        enabled: _controller != null && !_capturing,
                        child: GestureDetector(
                          onTap: (_controller != null && !_capturing)
                              ? _capturePhoto
                              : null,
                          child: Container(
                            width: 72,
                            height: 72,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border:
                                  Border.all(color: Colors.white, width: 3.5),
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
                      ),
                      SizedBox(
                        width: 92,
                        child: !widget.singleShot && _batch.isNotEmpty
                            ? Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TactileScale(
                                  child: FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: Colors.white,
                                      foregroundColor: Colors.black,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 10,
                                      ),
                                    ),
                                    onPressed: _finishBatch,
                                    child: Text(
                                      '${l10n.done} (${_batch.length})',
                                    ),
                                  ),
                                ),
                              )
                            : Platform.isAndroid
                                ? Align(
                                    alignment: AlignmentDirectional.centerEnd,
                                    child: TactileScale(
                                      pressedScale: 0.93,
                                      child: GestureDetector(
                                        onTap: () {
                                          HapticFeedback.selectionClick();
                                          final next = !_autoCapture;
                                          setState(() {
                                            _autoCapture = next;
                                            _prevLumaSample = null;
                                            _resetStability();
                                          });
                                          final ctrl = _controller;
                                          if (ctrl != null &&
                                              !ctrl.value.isStreamingImages) {
                                            _startImageStream(ctrl);
                                          }
                                        },
                                        child: KosmoricGlass(
                                          forceDark: true,
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          fillColorOverride:
                                              _autoCapture ? Colors.white : null,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 11,
                                            vertical: 6.5,
                                          ),
                                          child: Text(
                                            _autoCapture
                                                ? l10n.autoMode
                                                : l10n.manualMode,
                                            style: TextStyle(
                                              color: _autoCapture
                                                  ? Colors.black
                                                  : Colors.white70,
                                              fontSize: 10.5,
                                              letterSpacing: 0.6,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ),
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
        ..color = Colors.white.withAlpha((28 + progress * 48).round()),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4 + progress * 1.4
        ..strokeJoin = StrokeJoin.round,
    );

    // Draw subtle corner anchor dots for crisp visual feedback.
    const dotColor = Colors.white;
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
