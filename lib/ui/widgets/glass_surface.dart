import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// Subtle Smoked Liquid Glass surface strictly inside Kosmoric's monochrome
/// black-and-white palette.
///
/// - **Dark mode** (or [forceDark]): smoked obsidian fill (`#141417` at ~0.81 alpha),
///   1px top-to-bottom specular rim border (`white 16%` -> `white 5%`), soft shadow.
/// - **Light mode**: frosted alabaster fill (`#FFFFFF` at ~0.84 alpha),
///   1px specular rim border (`black 10%` -> `black 4%`), crisp soft shadow.
///
/// **Performance rule:** Use ONLY on floating navigation bars, sidebars,
/// floating pills, modals, and bottom sheets — never inside scrolling list/grid items.
class KosmoricGlass extends StatelessWidget {
  final Widget child;
  final BorderRadiusGeometry borderRadius;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double blurSigma;
  final bool forceDark;
  final double? fillAlpha;
  final Color? fillColorOverride;
  final bool showShadow;
  final bool showRim;

  const KosmoricGlass({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.padding,
    this.margin,
    this.blurSigma = 14.0,
    this.forceDark = false,
    this.fillAlpha,
    this.fillColorOverride,
    this.showShadow = true,
    this.showRim = true,
  });

  @override
  Widget build(BuildContext context) {
    final isDark =
        forceDark || Theme.of(context).brightness == Brightness.dark;
    final textDir = Directionality.maybeOf(context) ?? TextDirection.ltr;
    final resolvedRadius = borderRadius.resolve(textDir);

    final effectiveFill = fillColorOverride ??
        (isDark
            ? const Color(0xFF141417)
                .withValues(alpha: fillAlpha ?? 0.81)
            : const Color(0xFFFFFFFF)
                .withValues(alpha: fillAlpha ?? 0.84));

    final topRim = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.black.withValues(alpha: 0.10);
    final bottomRim = isDark
        ? Colors.white.withValues(alpha: 0.05)
        : Colors.black.withValues(alpha: 0.04);

    Widget inner = Container(
      padding: padding,
      color: effectiveFill,
      child: child,
    );

    if (showRim) {
      inner = CustomPaint(
        foregroundPainter: _SpecularRimPainter(
          borderRadius: resolvedRadius,
          topColor: topRim,
          bottomColor: bottomRim,
        ),
        child: inner,
      );
    }

    if (blurSigma > 0) {
      inner = BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: inner,
      );
    }

    return Container(
      margin: margin,
      decoration: showShadow
          ? BoxDecoration(
              borderRadius: resolvedRadius,
              boxShadow: [
                BoxShadow(
                  color: isDark
                      ? const Color(0x52000000)
                      : const Color(0x16000000),
                  blurRadius: isDark ? 22 : 18,
                  offset: const Offset(0, 8),
                ),
              ],
            )
          : null,
      child: ClipRRect(
        borderRadius: resolvedRadius,
        child: inner,
      ),
    );
  }
}

class _SpecularRimPainter extends CustomPainter {
  final BorderRadius borderRadius;
  final Color topColor;
  final Color bottomColor;

  const _SpecularRimPainter({
    required this.borderRadius,
    required this.topColor,
    required this.bottomColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final rrect = borderRadius.toRRect(rect).deflate(0.5);
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [topColor, bottomColor],
      ).createShader(rect);
    canvas.drawRRect(rrect, paint);
  }

  @override
  bool shouldRepaint(covariant _SpecularRimPainter oldDelegate) {
    return oldDelegate.borderRadius != borderRadius ||
        oldDelegate.topColor != topColor ||
        oldDelegate.bottomColor != bottomColor;
  }
}

/// Visual style for [LiquidSpringPill].
enum LiquidPillVariant {
  /// Subtle smoked-glass indicator with top specular sheen & 1px gradient rim.
  frosted,

  /// High-contrast monochrome solid pill (`#FFFFFF` on dark / `#09090B` on light).
  solidMonochrome,
}

/// Reusable gliding active-indicator pill using spring/overshoot physics
/// (`Curves.easeOutBack`, ~310ms) that physically slides from the previous
/// item's measured [RenderBox] rect to the newly selected item's rect inside
/// [stackKey], with a subtle directional stretch during travel and a faint
/// top specular highlight.
///
/// Works identically in English (LTR), Kurdish Sorani (`ckb`, RTL), and
/// Arabic (`ar`, RTL) because item rects are measured in physical parent
/// coordinates.
class LiquidSpringPill extends StatefulWidget {
  final GlobalKey stackKey;
  final List<GlobalKey> itemKeys;
  final int selectedIndex;
  final Axis axis;
  final BorderRadius borderRadius;
  final EdgeInsets pillInset;
  final LiquidPillVariant variant;
  final bool forceDark;
  final Object? layoutSignature;
  final Duration duration;

  const LiquidSpringPill({
    super.key,
    required this.stackKey,
    required this.itemKeys,
    required this.selectedIndex,
    this.axis = Axis.horizontal,
    this.borderRadius = const BorderRadius.all(Radius.circular(999)),
    this.pillInset = EdgeInsets.zero,
    this.variant = LiquidPillVariant.frosted,
    this.forceDark = false,
    this.layoutSignature,
    this.duration = const Duration(milliseconds: 310),
  });

  @override
  State<LiquidSpringPill> createState() => _LiquidSpringPillState();
}

class _LiquidSpringPillState extends State<LiquidSpringPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  Rect? _fromRect;
  Rect? _targetRect;
  Rect? _displayRect;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: widget.duration)
      ..addListener(_onTick);
    _scheduleInitialMeasure();
  }

  void _scheduleInitialMeasure() {
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final measured = _measureSelectedRect();
      if (measured != null) {
        setState(() {
          _fromRect = measured;
          _targetRect = measured;
          _displayRect = measured;
        });
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Re-sync when Directionality (LTR <-> RTL) or MediaQuery changes.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _ctrl.isAnimating) return;
      final measured = _measureSelectedRect();
      if (measured != null && measured != _displayRect) {
        setState(() {
          _fromRect = measured;
          _targetRect = measured;
          _displayRect = measured;
        });
      }
    });
  }

  @override
  void didUpdateWidget(covariant LiquidSpringPill oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.duration != widget.duration) {
      _ctrl.duration = widget.duration;
    }
    final indexChanged = oldWidget.selectedIndex != widget.selectedIndex;
    final layoutChanged = oldWidget.layoutSignature != widget.layoutSignature ||
        oldWidget.itemKeys.length != widget.itemKeys.length;

    if (indexChanged || layoutChanged) {
      _fromRect = _displayRect ?? _measureSelectedRect();
      _ctrl.forward(from: 0.0);
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final measured = _measureSelectedRect();
        if (measured != null) {
          _targetRect = measured;
          _updateDisplayRect();
        }
      });
    } else {
      // Keep synced if parent size changed without index change.
      SchedulerBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _ctrl.isAnimating) return;
        final measured = _measureSelectedRect();
        if (measured != null &&
            (_displayRect == null || !_rectsClose(measured, _displayRect!))) {
          setState(() {
            _fromRect = measured;
            _targetRect = measured;
            _displayRect = measured;
          });
        }
      });
    }
  }

  bool _rectsClose(Rect a, Rect b) {
    return (a.left - b.left).abs() < 0.5 &&
        (a.top - b.top).abs() < 0.5 &&
        (a.width - b.width).abs() < 0.5 &&
        (a.height - b.height).abs() < 0.5;
  }

  Rect? _measureSelectedRect() {
    if (widget.selectedIndex < 0 ||
        widget.selectedIndex >= widget.itemKeys.length) {
      return null;
    }
    final stackCtx = widget.stackKey.currentContext;
    final itemCtx = widget.itemKeys[widget.selectedIndex].currentContext;
    if (stackCtx == null || itemCtx == null) return null;

    final stackBox = stackCtx.findRenderObject();
    final itemBox = itemCtx.findRenderObject();
    if (stackBox is! RenderBox ||
        itemBox is! RenderBox ||
        !stackBox.hasSize ||
        !itemBox.hasSize) {
      return null;
    }

    final offset = itemBox.localToGlobal(Offset.zero, ancestor: stackBox);
    final raw = offset & itemBox.size;
    final inset = widget.pillInset;
    return Rect.fromLTWH(
      raw.left + inset.left,
      raw.top + inset.top,
      math.max(0.0, raw.width - inset.horizontal),
      math.max(0.0, raw.height - inset.vertical),
    );
  }

  bool _postFrameMeasureScheduled = false;

  void _onTick() {
    if (!mounted) return;
    // Sample the live target RenderBox once per frame so expanding tabs or
    // collapsing sidebars are tracked cleanly with a single setState per frame.
    final live = _measureSelectedRect();
    if (live != null) {
      _targetRect = live;
    } else if (!_postFrameMeasureScheduled) {
      _postFrameMeasureScheduled = true;
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _postFrameMeasureScheduled = false;
        if (!mounted) return;
        final measured = _measureSelectedRect();
        if (measured != null) {
          _targetRect = measured;
          _updateDisplayRect();
        }
      });
    }
    _updateDisplayRect();
  }

  void _updateDisplayRect() {
    final target = _targetRect ?? _measureSelectedRect();
    if (target == null) return;
    final from = _fromRect ?? target;

    final rawT = _ctrl.value.clamp(0.0, 1.0);
    if (rawT >= 1.0) {
      if (_displayRect != target) {
        setState(() {
          _fromRect = target;
          _displayRect = target;
        });
      }
      return;
    }

    final curvedT = Curves.easeOutBack.transform(rawT);
    final lerped = Rect.lerp(from, target, curvedT) ?? target;

    // Subtle liquid stretch along the axis of motion during mid-flight.
    final bell = math.sin(math.pi * rawT);
    Rect stretched;
    if (widget.axis == Axis.horizontal) {
      final dx = (target.center.dx - from.center.dx).abs();
      final extraW = (dx * 0.13).clamp(0.0, 16.0) * bell;
      final shrinkH = (extraW * 0.08).clamp(0.0, 1.8);
      stretched = Rect.fromCenter(
        center: lerped.center,
        width: math.max(0.0, lerped.width + extraW),
        height: math.max(0.0, lerped.height - shrinkH),
      );
    } else {
      final dy = (target.center.dy - from.center.dy).abs();
      final extraH = (dy * 0.12).clamp(0.0, 14.0) * bell;
      final shrinkW = (extraH * 0.08).clamp(0.0, 2.0);
      stretched = Rect.fromCenter(
        center: lerped.center,
        width: math.max(0.0, lerped.width - shrinkW),
        height: math.max(0.0, lerped.height + extraH),
      );
    }

    setState(() {
      _displayRect = stretched;
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final rect = _displayRect;
    if (rect == null || rect.width <= 0 || rect.height <= 0) {
      return const SizedBox.shrink();
    }

    final isDark =
        widget.forceDark || Theme.of(context).brightness == Brightness.dark;
    final solid = widget.variant == LiquidPillVariant.solidMonochrome;

    final Color baseFill;
    final Color topHighlight;
    final Color topRim;
    final Color bottomRim;

    if (solid) {
      baseFill = isDark ? Colors.white : const Color(0xFF09090B);
      topHighlight = isDark
          ? Colors.white.withValues(alpha: 0.25)
          : Colors.white.withValues(alpha: 0.14);
      topRim = isDark
          ? Colors.white
          : const Color(0xFF27272A);
      bottomRim = isDark
          ? const Color(0xFFD4D4D8)
          : const Color(0xFF09090B);
    } else {
      baseFill = isDark
          ? Colors.white.withValues(alpha: 0.13)
          : const Color(0xFF09090B).withValues(alpha: 0.085);
      topHighlight = isDark
          ? Colors.white.withValues(alpha: 0.09)
          : Colors.white.withValues(alpha: 0.45);
      topRim = isDark
          ? Colors.white.withValues(alpha: 0.26)
          : Colors.black.withValues(alpha: 0.15);
      bottomRim = isDark
          ? Colors.white.withValues(alpha: 0.07)
          : Colors.black.withValues(alpha: 0.05);
    }

    return Positioned(
      left: rect.left,
      top: rect.top,
      width: rect.width,
      height: rect.height,
      child: IgnorePointer(
        child: CustomPaint(
          foregroundPainter: _SpecularRimPainter(
            borderRadius: widget.borderRadius,
            topColor: topRim,
            bottomColor: bottomRim,
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: baseFill,
              borderRadius: widget.borderRadius,
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                stops: const [0.0, 0.55, 1.0],
                colors: [
                  Color.alphaBlend(topHighlight, baseFill),
                  baseFill,
                  baseFill,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Subtle tactile press micro-interaction (`scale: 0.96` on pointer down,
/// snappy `140ms` spring release). Uses a non-blocking [Listener] so child
/// [InkWell], [GestureDetector], and scrollable containers continue working
/// without gesture arena conflicts.
class TactileScale extends StatefulWidget {
  final Widget child;
  final double pressedScale;
  final bool enabled;

  const TactileScale({
    super.key,
    required this.child,
    this.pressedScale = 0.96,
    this.enabled = true,
  });

  @override
  State<TactileScale> createState() => _TactileScaleState();
}

class _TactileScaleState extends State<TactileScale> {
  bool _pressed = false;
  Offset? _downPos;

  void _handleDown(PointerDownEvent e) {
    if (!widget.enabled) return;
    _downPos = e.position;
    if (!_pressed) {
      setState(() => _pressed = true);
    }
  }

  void _handleMove(PointerMoveEvent e) {
    if (!_pressed || _downPos == null) return;
    if ((e.position - _downPos!).distance > 12.0) {
      setState(() => _pressed = false);
    }
  }

  void _handleRelease(PointerEvent _) {
    _downPos = null;
    if (_pressed) {
      setState(() => _pressed = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: _handleDown,
      onPointerMove: _handleMove,
      onPointerUp: _handleRelease,
      onPointerCancel: _handleRelease,
      child: AnimatedScale(
        scale: (_pressed && widget.enabled) ? widget.pressedScale : 1.0,
        duration: Duration(milliseconds: _pressed ? 105 : 140),
        curve: _pressed ? Curves.easeOut : Curves.easeOutBack,
        child: widget.child,
      ),
    );
  }
}

/// Clean, quick (`220ms`) fade + subtle `14px` directional/vertical slide
/// page route for smooth screen transitions (RTL-aware when horizontal).
class SmoothFadeSlideRoute<T> extends PageRouteBuilder<T> {
  final WidgetBuilder builder;
  final Axis axis;
  final double slideOffsetPx;

  SmoothFadeSlideRoute({
    required this.builder,
    this.axis = Axis.vertical,
    this.slideOffsetPx = 14.0,
    super.settings,
  }) : super(
          transitionDuration: const Duration(milliseconds: 220),
          reverseTransitionDuration: const Duration(milliseconds: 180),
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            final isRtl = Directionality.of(context) == TextDirection.rtl;

            return AnimatedBuilder(
              animation: curved,
              builder: (context, fadeChild) {
                final rem = 1.0 - curved.value;
                final ox = axis == Axis.horizontal
                    ? (isRtl ? -slideOffsetPx : slideOffsetPx) * rem
                    : 0.0;
                final oy = axis == Axis.vertical ? slideOffsetPx * rem : 0.0;
                return Opacity(
                  opacity: curved.value.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(ox, oy),
                    child: fadeChild,
                  ),
                );
              },
              child: child,
            );
          },
        );
}
