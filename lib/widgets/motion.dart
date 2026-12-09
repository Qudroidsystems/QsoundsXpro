import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// Shared animations: slide transitions on the screens, and dialogs that grow in smoothly.
class Motion {
  Motion._();

  static const transitions = {
    'cut': 'Cut',
    'fade': 'Fade',
    'blur': 'Blur in',
    'rise': 'Rise',
    'slide': 'Slide up',
    'slideLeft': 'Slide in',
    'wipe': 'Wipe',
    'reveal': 'Reveal',
    'zoom': 'Zoom',
  };
  static const speeds = {250: 'Fast', 500: 'Normal', 900: 'Slow', 1500: 'Cinematic'};

  /// The animation between one slide and the next (used by AnimatedSwitcher), and how themed words
  /// arrive (see Entrances). The outgoing slide plays the same animation backwards.
  static Widget slide(String kind, Widget child, Animation<double> a) {
    final curved = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    switch (kind) {
      case 'slide':
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.05), end: Offset.zero).animate(curved), child: child),
        );
      case 'rise':
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.12), end: Offset.zero).animate(curved), child: child),
        );
      case 'slideLeft':
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(position: Tween(begin: const Offset(0.08, 0), end: Offset.zero).animate(curved), child: child),
        );
      case 'zoom':
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(curved), child: child),
        );
      case 'reveal':
        // Settles in from slightly larger, like a camera pulling back.
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(scale: Tween(begin: 1.07, end: 1.0).animate(curved), child: child),
        );
      case 'blur':
        return AnimatedBuilder(
          animation: curved,
          child: child,
          builder: (_, c) {
            final v = curved.value.clamp(0.0, 1.0);
            final sigma = (1 - v) * 16;
            return Opacity(
              opacity: v,
              child: ImageFiltered(enabled: sigma > 0.3, imageFilter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma), child: c),
            );
          },
        );
      case 'wipe':
        // A soft edge sweeping from left to right.
        return AnimatedBuilder(
          animation: curved,
          child: child,
          builder: (_, c) {
            final v = curved.value.clamp(0.0, 1.0);
            final edge = v * 1.25;
            return ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback: (r) => LinearGradient(
                colors: const [Colors.white, Colors.white, Colors.transparent, Colors.transparent],
                stops: [0, (edge - 0.25).clamp(0.0, 1.0), edge.clamp(0.0, 1.0), 1],
              ).createShader(r),
              child: c,
            );
          },
        );
      default:
        return FadeTransition(opacity: curved, child: child);
    }
  }

  /// Old and new slide drawn on top of each other, filling the space (no jump in size).
  static Widget stack(Widget? current, List<Widget> previous) =>
      Stack(fit: StackFit.expand, children: [...previous, if (current != null) current]);
}

/// Like showDialog, but the dialog fades and grows in (and shrinks away), as on a Mac.
Future<T?> showSmoothDialog<T>({required BuildContext context, required WidgetBuilder builder, bool barrierDismissible = true}) =>
    showGeneralDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      barrierLabel: 'Close',
      barrierColor: Colors.black54,
      transitionDuration: const Duration(milliseconds: 240),
      pageBuilder: (ctx, _, __) => Builder(builder: builder),
      transitionBuilder: (ctx, a, _, child) {
        final c = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
        return FadeTransition(opacity: c, child: ScaleTransition(scale: Tween(begin: 0.94, end: 1.0).animate(c), child: child));
      },
    );
