import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../core/cockpit.dart';

/// A surface (panel, bar, menu, card). Solid normally; in the Glass look it is frosted: what is
/// behind it shows through, blurred, under a soft sheen with a bright hairline edge.
class Glass extends StatelessWidget {
  const Glass({super.key, required this.child, this.radius, this.color, this.border, this.shadow = true, this.clip = true});

  final Widget child;
  final double? radius;

  /// Solid colour (defaults to the panel colour); glass tints with a see-through version of it.
  final Color? color;
  final Color? border;
  final bool shadow;
  final bool clip;

  @override
  Widget build(BuildContext context) {
    final k = Cockpit.of(context);
    final r = BorderRadius.circular(radius ?? k.radius);
    final shadows = shadow ? [BoxShadow(color: Colors.black.withValues(alpha: k.isDark ? (k.glass ? 0.35 : 0.28) : 0.07), blurRadius: k.glass ? 24 : 14, offset: const Offset(0, 6))] : null;
    if (!k.glass) {
      final box = Container(
        decoration: BoxDecoration(color: color ?? k.panel, borderRadius: r, border: Border.all(color: border ?? k.line), boxShadow: shadows),
        clipBehavior: clip ? Clip.antiAlias : Clip.none,
        child: child,
      );
      return box;
    }
    final base = (color ?? k.panel).withValues(alpha: k.isDark ? 0.4 : 0.55);
    return DecoratedBox(
      decoration: BoxDecoration(borderRadius: r, boxShadow: shadows),
      child: ClipRRect(
        borderRadius: r,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: k.blur, sigmaY: k.blur),
          child: Container(
            decoration: BoxDecoration(
              borderRadius: r,
              border: Border.all(color: border ?? k.edge),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color.lerp(base, Colors.white, k.isDark ? 0.06 : 0.25)!, base],
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

/// Behind the console in the Glass look: the background with large soft pools of the theme's
/// colours that drift very slowly, so the frosted panels have something to show through.
class AmbientBackdrop extends StatefulWidget {
  const AmbientBackdrop({super.key});

  @override
  State<AmbientBackdrop> createState() => _AmbientBackdropState();
}

class _AmbientBackdropState extends State<AmbientBackdrop> with SingleTickerProviderStateMixin {
  late final _drift = AnimationController(vsync: this, duration: const Duration(seconds: 40))..repeat();

  @override
  void dispose() {
    _drift.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final k = Cockpit.of(context);
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _drift,
        builder: (context, _) {
          final t = _drift.value * 2 * math.pi;
          Widget pool(Color c, Alignment at, double size, double a) => Align(
                alignment: at,
                child: Container(
                  width: size,
                  height: size,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(colors: [c.withValues(alpha: a), c.withValues(alpha: 0)]),
                  ),
                ),
              );
          final strength = k.isDark ? 1.0 : 0.7;
          return Container(
            color: k.bg,
            child: Stack(fit: StackFit.expand, children: [
              pool(k.brand, Alignment(-0.8 + 0.15 * math.sin(t), -0.7 + 0.1 * math.cos(t)), 1000, 0.6 * strength),
              pool(k.accent, Alignment(0.85 + 0.1 * math.cos(t), 0.75 + 0.12 * math.sin(t)), 860, 0.42 * strength),
              pool(k.cyan, Alignment(0.2 + 0.2 * math.sin(t + 1.5), -0.1 + 0.15 * math.cos(t + 1.5)), 700, 0.3 * strength),
            ]),
          );
        },
      ),
    );
  }
}
