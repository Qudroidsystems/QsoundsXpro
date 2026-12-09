import 'dart:async';

import 'package:flutter/material.dart';

import '../core/cockpit.dart';
import 'glass.dart';

/// Messages at the bottom of the console: each one rises in with a little spring, stacks above
/// the ones still showing, and slides away after a few seconds.
class Toaster {
  Toaster._();

  static final List<_Entry> _live = [];

  static void show(BuildContext context, String message, {Duration duration = const Duration(seconds: 3)}) {
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay == null) return;
    late _Entry entry;
    final o = OverlayEntry(builder: (_) => _Toast(entry: entry, message: message, duration: duration));
    entry = _Entry(o);
    _live.add(entry);
    if (_live.length > 4) _live.first.dismiss();
    overlay.insert(o);
    _relayout();
  }

  static void _relayout() {
    for (final e in _live) {
      e.overlay.markNeedsBuild();
    }
  }

  static int _slot(_Entry e) => _live.length - 1 - _live.indexOf(e);
}

class _Entry {
  _Entry(this.overlay);

  final OverlayEntry overlay;
  VoidCallback? _dismiss;

  void dismiss() => _dismiss?.call();

  void remove() {
    Toaster._live.remove(this);
    overlay.remove();
    Toaster._relayout();
  }
}

class _Toast extends StatefulWidget {
  const _Toast({required this.entry, required this.message, required this.duration});

  final _Entry entry;
  final String message;
  final Duration duration;

  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 420), reverseDuration: const Duration(milliseconds: 220));
  Timer? _t;

  @override
  void initState() {
    super.initState();
    widget.entry._dismiss = _close;
    _c.forward();
    _t = Timer(widget.duration, _close);
  }

  Future<void> _close() async {
    _t?.cancel();
    if (!mounted) return;
    await _c.reverse();
    widget.entry.remove();
  }

  @override
  void dispose() {
    _t?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = Cockpit.of(context);
    final slot = Toaster._slot(widget.entry);
    final spring = CurvedAnimation(parent: _c, curve: Curves.easeOutBack, reverseCurve: Curves.easeInCubic);
    return AnimatedPositioned(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      left: 0,
      right: 0,
      bottom: 46.0 + slot * 54,
      child: Center(
        child: AnimatedBuilder(
          animation: spring,
          builder: (_, child) => Opacity(
            opacity: _c.value.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, 24 * (1 - spring.value)),
              child: Transform.scale(scale: 0.92 + 0.08 * spring.value, child: child),
            ),
          ),
          child: GestureDetector(
            onTap: _close,
            child: Glass(
              radius: k.apple ? 14 : 10,
              color: const Color(0xFF1C2333),
              border: k.glass ? null : Colors.white.withValues(alpha: 0.08),
              child: Material(
              type: MaterialType.transparency,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 620),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.info_outline_rounded, size: 16, color: Color.lerp(k.brand, Colors.white, 0.35)),
                    const SizedBox(width: 10),
                    Flexible(child: Text(widget.message, style: const TextStyle(color: Colors.white, fontSize: 13))),
                  ]),
                ),
              ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
