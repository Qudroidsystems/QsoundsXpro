import 'package:flutter/material.dart';

import '../core/storage.dart';

/// Draws the whole app smaller (or larger) so more fits on screen, like a desktop audio app.
///
/// Everything below sees a bigger screen (size ÷ scale) and is then drawn scaled down, so
/// layouts, text, taps and the mouse all keep lining up. The scale comes from
/// Settings › Appearance › Interface size.
class QsScaled extends StatelessWidget {
  const QsScaled({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final s = Store.uiScaleFor(mq.size.shortestSide);
    if ((s - 1).abs() < 0.001) return child;

    final size = mq.size / s;
    return MediaQuery(
      data: mq.copyWith(
        size: size,
        devicePixelRatio: mq.devicePixelRatio * s,
        padding: mq.padding / s,
        viewPadding: mq.viewPadding / s,
        viewInsets: mq.viewInsets / s,
        systemGestureInsets: mq.systemGestureInsets / s,
      ),
      child: ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: size.width,
          maxWidth: size.width,
          minHeight: size.height,
          maxHeight: size.height,
          child: Transform.scale(
            scale: s,
            alignment: Alignment.topLeft,
            child: SizedBox(width: size.width, height: size.height, child: child),
          ),
        ),
      ),
    );
  }
}
