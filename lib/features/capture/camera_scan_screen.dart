import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../core/capture/media_picker.dart';
import '../../core/imaging/advanced_tools.dart';
import '../../core/imaging/edge_detector.dart';
import '../../core/imaging/native_fast_image.dart';
import '../../core/l10n/app_localizations.dart';
import '../../core/models/document_model.dart';
import '../../core/models/filter_params.dart';
import '../../ui/widgets/glass_surface.dart';
import 'capture_review_screen.dart';

/// Live camera capture mode in [CameraScanScreen].
enum CameraScanMode { single, batch, book }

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

  /// Initial capture mode (`single`, `batch`, or 2-page `book` spread scanner).
  final CameraScanMode initialMode;

  const CameraScanScreen({
    super.key,
    this.singleShot = false,
    this.promptLabel,
    this.initialAutoCapture = false,
    this.noticeMessage,
    this.openReviewDirectly = false,
    this.initialMode = CameraScanMode.single,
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
  late CameraScanMode _mode;
  bool _bookRtlOrder = false;
  bool _userToggledBookOrder = false;
  bool _splittingBook = false;
  final List<Uint8List> _batch = [];
  final List<QuadPoints> _batchQuads = [];
  final List<FilterParams> _batchFilters = [];
  final GlobalKey _modeStackKey = GlobalKey();
  final List<GlobalKey> _modeItemKeys = [
    GlobalKey(),
    GlobalKey(),
    GlobalKey(),
  ];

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
    _autoCapture = widget.initialAutoCapture;
    _mode = widget.singleShot ? CameraScanMode.single : widget.initialMode;
    _initCamera();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_userToggledBookOrder) {
      final code = Localizations.maybeLocaleOf(context)?.languageCode ??
          AppLocalizations.of(context).locale.languageCode;
      // Auto-default Kurdish Sorani (`ckb`) & Arabic (`ar`) books to RTL (2 | 1).
      _bookRtlOrder = code == 'ckb' || code == 'ar';
    }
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
    List<QuadPoints>? initialQuads,
    List<QuadPoints>? fallbackQuads,
    List<FilterParams>? initialFilters,
    bool autoDetectQuad = true,
    bool allowScanNext = false,
    int initialIndex = 0,
    int removeOnRetakeCount = 0,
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
            initialQuads: initialQuads ??
                List<QuadPoints>.filled(pages.length, QuadPoints.full),
            liveFallbackQuads: fallbackQuads,
            initialFilter: DocumentFilter.magicColor,
            initialFilters: initialFilters,
            autoDetectQuad: autoDetectQuad,
            allowScanNext: allowScanNext,
            initialIndex: initialIndex,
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
      if (reviewed.continueScanning) {
        // User tapped "+ Scan Next": preserve reviewed pages/edits and resume Book capture.
        setState(() {
          _batch
            ..clear()
            ..addAll(reviewed.originalPages);
          _batchQuads
            ..clear()
            ..addAll(reviewed.quads);
          _batchFilters
            ..clear()
            ..addAll(reviewed.filters);
        });
      } else {
        Navigator.of(context).pop<CaptureReviewResult>(reviewed);
        return;
      }
    } else if (removeOnRetakeCount > 0 && _batch.length >= removeOnRetakeCount) {
      // User tapped Retake after splitting a book spread -> discard the last spread cleanly.
      setState(() {
        final keep = _batch.length - removeOnRetakeCount;
        _batch.removeRange(keep, _batch.length);
        if (_batchQuads.length > keep) {
          _batchQuads.removeRange(keep, _batchQuads.length);
        }
        if (_batchFilters.length > keep) {
          _batchFilters.removeRange(keep, _batchFilters.length);
        }
      });
    }
    // Resume live camera right here with ZERO Home flash!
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

  Future<void> _handleBookSpreadBytes(
    Uint8List spreadBytes, {
    QuadPoints? fallbackQuad,
  }) async {
    setState(() => _splittingBook = true);
    try {
      final splitPages = await AdvancedTools.splitBookSpreadAuto(
        rawBytes: spreadBytes,
        splitRatio: 0.5,
        gutterTrimRatio: 0.015,
        rtlOrder: _bookRtlOrder,
        fallbackQuad: fallbackQuad,
        autoDetectQuad: true,
      );
      if (!mounted) return;

      final startIdx = _batch.length;
      setState(() {
        _batch.addAll(splitPages);
        _batchQuads.addAll(List<QuadPoints>.filled(splitPages.length, QuadPoints.full));
        _batchFilters.addAll(
          List<FilterParams>.filled(
            splitPages.length,
            const FilterParams(filter: DocumentFilter.magicColor),
          ),
        );
        _smoothedQuad = null;
        _missedFrames = 0;
        _prevLumaSample = null;
        _resetStability();
        _splittingBook = false;
      });

      if (widget.openReviewDirectly) {
        await _openReviewOverlay(
          List<Uint8List>.from(_batch),
          initialQuads: List<QuadPoints>.from(_batchQuads),
          initialFilters: List<FilterParams>.from(_batchFilters),
          autoDetectQuad: false,
          allowScanNext: true,
          initialIndex: startIdx,
          removeOnRetakeCount: splitPages.length,
        );
      } else {
        Navigator.of(context).pop<List<Uint8List>>(List<Uint8List>.from(_batch));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _splittingBook = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Book split failed: $e')),
        );
        final ctrl = _controller;
        if (ctrl != null && Platform.isAndroid && !ctrl.value.isStreamingImages) {
          _startImageStream(ctrl);
        }
      }
    }
  }

  Future<void> _capturePhoto() async {
    final ctrl = _controller;
    if (ctrl == null || _capturing || _splittingBook || !ctrl.value.isInitialized) return;
    // Snapshot the active live quad BEFORE stopping the stream.
    final liveQuad = _smoothedQuad ?? QuadPoints.full;
    setState(() => _capturing = true);
    try {
      if (ctrl.value.isStreamingImages) {
        await ctrl.stopImageStream();
      }
      final xfile = await ctrl.takePicture();
      final bytes = await xfile.readAsBytes();
      if (!mounted) return;

      if (!widget.singleShot && _mode == CameraScanMode.book) {
        setState(() => _capturing = false);
        await _handleBookSpreadBytes(bytes, fallbackQuad: liveQuad);
        return;
      }

      if (widget.singleShot || _mode == CameraScanMode.single) {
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
        _batchFilters.add(const FilterParams(filter: DocumentFilter.magicColor));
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
      }
    } finally {
      if (mounted) setState(() => _capturing = false);
    }
  }

  Future<void> _pickFromGallery() async {
    final files = await MediaPicker.pickImages(
      multiple: !widget.singleShot && _mode != CameraScanMode.book,
    );
    if (files.isEmpty) return;

    final loaded = <Uint8List>[];
    for (final f in files) {
      loaded.add(await f.readAsBytes());
    }
    if (loaded.isEmpty || !mounted) return;

    if (!widget.singleShot && _mode == CameraScanMode.book) {
      await _handleBookSpreadBytes(loaded.first);
      return;
    }

    if (widget.singleShot) {
      Navigator.of(context).pop<List<Uint8List>>([loaded.first]);
    } else {
      setState(() {
        _batch.addAll(loaded);
        _batchQuads.addAll(List<QuadPoints>.filled(loaded.length, QuadPoints.full));
        _batchFilters.addAll(
          List<FilterParams>.filled(
            loaded.length,
            const FilterParams(filter: DocumentFilter.magicColor),
          ),
        );
      });
    }
  }

  Future<void> _finishBatch() async {
    if (_batch.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    final pages = List<Uint8List>.from(_batch);
    final fallbacks = List<QuadPoints>.from(_batchQuads);
    final filters = _batchFilters.length == pages.length
        ? List<FilterParams>.from(_batchFilters)
        : null;
    if (widget.openReviewDirectly) {
      final ctrl = _controller;
      if (ctrl != null && ctrl.value.isStreamingImages) {
        await ctrl.stopImageStream();
      }
      if (!mounted) return;
      await _openReviewOverlay(
        pages,
        initialQuads: _mode == CameraScanMode.book ? fallbacks : null,
        fallbackQuads: fallbacks,
        initialFilters: filters,
        autoDetectQuad: _mode != CameraScanMode.book,
        allowScanNext: _mode == CameraScanMode.book,
      );
      return;
    }
    Navigator.of(context).pop<List<Uint8List>>(pages);
  }

  @override
  void dispose() {
    _focusTimer?.cancel();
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
        leading: IconButton(
          icon: const Icon(Icons.close_rounded, size: 26),
          onPressed: () => Navigator.of(context).pop(),
        ),
        title: Text(
          widget.promptLabel ??
              (_mode == CameraScanMode.book ? l10n.bookScan : l10n.scan),
        ),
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
                color: _autoCapture ? Colors.white : Colors.white54,
              ),
              onPressed: () {
                final next = !_autoCapture;
                setState(() {
                  _autoCapture = next;
                  _prevLumaSample = null;
                  _resetStability();
                });
                final ctrl = _controller;
                if (ctrl != null && Platform.isAndroid && !ctrl.value.isStreamingImages) {
                  _startImageStream(ctrl);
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
                    ? Stack(
                        fit: StackFit.expand,
                        children: [
                          if (!widget.singleShot &&
                              _mode == CameraScanMode.book)
                            IgnorePointer(
                              child: CustomPaint(
                                painter: _BookSpineGuidePainter(
                                  rtlOrder: _bookRtlOrder,
                                ),
                              ),
                            ),
                          Center(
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
                          ),
                          if (!widget.singleShot &&
                              _mode == CameraScanMode.book)
                            Positioned(
                              top: 14,
                              left: 0,
                              right: 0,
                              child: Center(
                                child: _buildBookOrderToggle(l10n),
                              ),
                            ),
                          if (_splittingBook) _buildSplittingOverlay(l10n),
                        ],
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
                              if (!widget.singleShot &&
                                  _mode == CameraScanMode.book)
                                IgnorePointer(
                                  child: CustomPaint(
                                    size: viewSize,
                                    painter: _BookSpineGuidePainter(
                                      rtlOrder: _bookRtlOrder,
                                    ),
                                  ),
                                ),
                              if (!widget.singleShot &&
                                  _mode == CameraScanMode.book)
                                Positioned(
                                  top: widget.noticeMessage != null ? 58 : 14,
                                  left: 0,
                                  right: 0,
                                  child: Center(
                                    child: _buildBookOrderToggle(l10n),
                                  ),
                                ),
                              if (_splittingBook) _buildSplittingOverlay(l10n),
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
                                  if (idx < _batchFilters.length) {
                                    _batchFilters.removeAt(idx);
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
                  // Floating Single | Batch | Book smoked-glass capsule with gliding active pill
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
                            selectedIndex: _mode.index,
                            axis: Axis.horizontal,
                            variant: LiquidPillVariant.solidMonochrome,
                            forceDark: true,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final (idx, modeVal, label) in [
                                (0, CameraScanMode.single, l10n.singleMode),
                                (1, CameraScanMode.batch, l10n.batchMode),
                                (2, CameraScanMode.book, l10n.bookMode),
                              ])
                                TactileScale(
                                  key: _modeItemKeys[idx],
                                  pressedScale: 0.95,
                                  child: GestureDetector(
                                    key: ValueKey<String>(
                                        'camera_mode_${modeVal.name}'),
                                    behavior: HitTestBehavior.opaque,
                                    onTap: () {
                                      if (_mode != modeVal) {
                                        HapticFeedback.selectionClick();
                                        setState(() => _mode = modeVal);
                                      }
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 15,
                                        vertical: 6.5,
                                      ),
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w600,
                                          color: _mode == modeVal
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
                            : Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: TactileScale(
                                  pressedScale: 0.93,
                                  child: GestureDetector(
                                    onTap: () {
                                      if (!Platform.isAndroid) return;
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
                                      borderRadius: BorderRadius.circular(999),
                                      fillColorOverride:
                                          (_autoCapture && Platform.isAndroid)
                                              ? Colors.white
                                              : null,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 11,
                                        vertical: 6.5,
                                      ),
                                      child: Text(
                                        _autoCapture && Platform.isAndroid
                                            ? 'AUTO'
                                            : 'MANUAL',
                                        style: TextStyle(
                                          color: _autoCapture &&
                                                  Platform.isAndroid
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
                              ),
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
  Widget _buildBookOrderToggle(AppLocalizations l10n) {
    return TactileScale(
      pressedScale: 0.94,
      child: GestureDetector(
        key: const ValueKey<String>('camera_book_order_toggle'),
        onTap: () {
          HapticFeedback.selectionClick();
          setState(() {
            _userToggledBookOrder = true;
            _bookRtlOrder = !_bookRtlOrder;
          });
        },
        child: KosmoricGlass(
          forceDark: true,
          borderRadius: BorderRadius.circular(999),
          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6.5),
          blurSigma: 14,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.menu_book_outlined,
                  size: 14.5, color: Colors.white),
              const SizedBox(width: 6),
              Text(
                _bookRtlOrder ? l10n.bookRtlOrder : l10n.bookLtrOrder,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
              const SizedBox(width: 4),
              const Icon(Icons.swap_horiz_rounded,
                  size: 15, color: Colors.white70),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSplittingOverlay(AppLocalizations l10n) {
    return Positioned.fill(
      child: ColoredBox(
        color: const Color(0x99000000),
        child: Center(
          child: KosmoricGlass(
            forceDark: true,
            borderRadius: BorderRadius.circular(18),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2.2,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(width: 12),
                Text(
                  l10n.splittingSpread,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Subtle vertical dashed center spine line + `"1"` / `"2"` page indicators
/// for 2-page open book capture (automatically mirroring for RTL Kurdish/Arabic).
class _BookSpineGuidePainter extends CustomPainter {
  final bool rtlOrder;

  const _BookSpineGuidePainter({required this.rtlOrder});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width * 0.5;
    final gutterHalf = (size.width * 0.0075).clamp(2.0, 8.0);

    // Subtle center spine gutter band indicating the ~1.5% trim zone
    canvas.drawRect(
      Rect.fromLTRB(cx - gutterHalf, 0, cx + gutterHalf, size.height),
      Paint()..color = Colors.black.withAlpha(52),
    );

    // Crisp dashed vertical spine guide line
    final dashPaint = Paint()
      ..color = Colors.white.withAlpha(205)
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round;
    const dashLen = 9.0;
    const gapLen = 7.0;
    for (double y = 52; y < size.height - 20; y += dashLen + gapLen) {
      canvas.drawLine(
        Offset(cx, y),
        Offset(cx, (y + dashLen).clamp(0, size.height - 20)),
        dashPaint,
      );
    }

    // Subtle monochrome "1" and "2" page badges centered in each half
    void drawPageIndicator(String number, double xCenter) {
      final center = Offset(xCenter, size.height * 0.5);
      canvas.drawCircle(
        center,
        18,
        Paint()..color = const Color(0xAA09090B),
      );
      canvas.drawCircle(
        center,
        18,
        Paint()
          ..color = Colors.white.withAlpha(110)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1,
      );
      final tp = TextPainter(
        text: TextSpan(
          text: number,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 14,
            fontWeight: FontWeight.w700,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    }

    drawPageIndicator(rtlOrder ? '2' : '1', size.width * 0.25);
    drawPageIndicator(rtlOrder ? '1' : '2', size.width * 0.75);
  }

  @override
  bool shouldRepaint(covariant _BookSpineGuidePainter oldDelegate) =>
      oldDelegate.rtlOrder != rtlOrder;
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
