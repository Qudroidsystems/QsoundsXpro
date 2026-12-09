import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/fonts.dart';

/// Makes the countdown blink or pulse once time is almost up (the admin's "time-up alert" setting).
///
/// [style]: blink (on/off), pulse (grows and glows), flash (handled by [TimeUpOverlay]; the numbers
/// stay steady), none.
class AlertPulse extends StatefulWidget {
  const AlertPulse({super.key, required this.active, required this.style, required this.child, this.urgent = false});

  final bool active;
  final String style;
  final Widget child;

  /// Over time: animate faster.
  final bool urgent;

  @override
  State<AlertPulse> createState() => _AlertPulseState();
}

class _AlertPulseState extends State<AlertPulse> with SingleTickerProviderStateMixin {
  late final AnimationController _a;

  Duration get _period => Duration(milliseconds: widget.urgent ? 450 : 800);
  bool get _animating => widget.active && (widget.style == 'blink' || widget.style == 'pulse');

  @override
  void initState() {
    super.initState();
    _a = AnimationController(vsync: this, duration: _period);
    if (_animating) _a.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(AlertPulse old) {
    super.didUpdateWidget(old);
    _a.duration = _period;
    if (_animating && !_a.isAnimating) {
      _a.repeat(reverse: true);
    } else if (!_animating && _a.isAnimating) {
      _a
        ..stop()
        ..value = 0;
    } else if (_animating && old.urgent != widget.urgent) {
      _a.repeat(reverse: true); // pick up the new speed
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_animating) return widget.child;
    return AnimatedBuilder(
      animation: _a,
      child: widget.child,
      builder: (context, child) {
        final v = Curves.easeInOut.transform(_a.value);
        if (widget.style == 'blink') {
          return Opacity(opacity: 1 - 0.85 * v, child: child);
        }
        return Transform.scale(scale: 1 + 0.06 * v, child: Opacity(opacity: 1 - 0.25 * v, child: child));
      },
    );
  }
}

/// Over the whole display when time is up: a pulsing red frame and a flashing "TIME UP".
/// With the "flash" style, the screen itself flashes red once time is almost up.
class TimeUpOverlay extends StatefulWidget {
  const TimeUpOverlay({super.key, required this.almostUp, required this.timeUp, required this.style, required this.showBanner});

  final bool almostUp;
  final bool timeUp;
  final String style;
  final bool showBanner;

  @override
  State<TimeUpOverlay> createState() => _TimeUpOverlayState();
}

class _TimeUpOverlayState extends State<TimeUpOverlay> with SingleTickerProviderStateMixin {
  late final AnimationController _a;

  bool get _on => widget.style != 'none' && (widget.timeUp || (widget.almostUp && widget.style == 'flash'));

  @override
  void initState() {
    super.initState();
    _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 650));
    if (_on) _a.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(TimeUpOverlay old) {
    super.didUpdateWidget(old);
    if (_on && !_a.isAnimating) {
      _a.repeat(reverse: true);
    } else if (!_on && _a.isAnimating) {
      _a
        ..stop()
        ..value = 0;
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_on && !(widget.timeUp && widget.showBanner)) return const SizedBox.shrink();
    const red = Color(0xFFFF3B30);
    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _a,
        builder: (context, _) {
          final v = Curves.easeInOut.transform(_a.value);
          return LayoutBuilder(builder: (context, box) {
            final h = box.maxHeight;
            final frame = math.max(6.0, h * 0.014);
            return Stack(children: [
              // Red wash: strong when time is up, gentle while it is almost up (flash style).
              if (widget.style == 'flash')
                Positioned.fill(child: ColoredBox(color: red.withValues(alpha: (widget.timeUp ? 0.28 : 0.14) * v))),
              if (widget.timeUp)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(border: Border.all(color: red.withValues(alpha: 0.35 + 0.65 * v), width: frame)),
                  ),
                ),
              if (widget.timeUp && widget.showBanner)
                Positioned(
                  top: h * 0.035,
                  left: 0,
                  right: 0,
                  child: Center(
                    child: Opacity(
                      opacity: 0.45 + 0.55 * v,
                      child: Container(
                        padding: EdgeInsets.symmetric(horizontal: h * 0.04, vertical: h * 0.012),
                        decoration: BoxDecoration(color: red, borderRadius: BorderRadius.circular(h * 0.02)),
                        child: Text('TIME UP', style: AppFonts.readout(Colors.white, size: h * 0.06)),
                      ),
                    ),
                  ),
                ),
            ]);
          });
        },
      ),
    );
  }
}
