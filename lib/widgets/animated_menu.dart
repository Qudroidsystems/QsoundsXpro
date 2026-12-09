import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/cockpit.dart';
import 'glass.dart';

/// A dropdown that drops from its button: it unfolds downwards while it scales and fades in,
/// and its rows arrive one after another (a short stagger). Closing runs it backwards, faster.
///
/// [builder] gets a `close` callback; rows can rebuild themselves (Obx) while the menu is open.
Future<T?> showAnimatedMenu<T>({
  required BuildContext anchor,
  required Widget Function(BuildContext context, void Function([T? value]) close) builder,
  double width = 300,
  double maxHeight = 520,
  bool alignRight = false,
}) {
  final box = anchor.findRenderObject() as RenderBox?;
  final overlay = Overlay.of(anchor).context.findRenderObject() as RenderBox?;
  if (box == null || overlay == null) return Future.value(null);
  final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
  final rect = topLeft & box.size;
  return Navigator.of(anchor).push<T>(_MenuRoute<T>(
    anchorRect: rect,
    screen: overlay.size,
    width: width,
    maxHeight: maxHeight,
    alignRight: alignRight,
    builder: builder,
    barrierLabel: MaterialLocalizations.of(anchor).modalBarrierDismissLabel,
  ));
}

class _MenuRoute<T> extends PopupRoute<T> {
  _MenuRoute({
    required this.anchorRect,
    required this.screen,
    required this.width,
    required this.maxHeight,
    required this.alignRight,
    required this.builder,
    required this.barrierLabel,
  });

  final Rect anchorRect;
  final Size screen;
  final double width;
  final double maxHeight;
  final bool alignRight;
  final Widget Function(BuildContext, void Function([T?])) builder;

  @override
  final String barrierLabel;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration => const Duration(milliseconds: 340);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 170);

  @override
  Widget buildPage(BuildContext context, Animation<double> animation, Animation<double> secondaryAnimation) {
    final k = Cockpit.of(context);
    final below = screen.height - anchorRect.bottom - 12;
    final h = math.min(maxHeight, math.max(160.0, below));
    var left = alignRight ? anchorRect.right - width : anchorRect.left;
    left = left.clamp(8.0, math.max(8.0, screen.width - width - 8));
    final origin = Alignment(((anchorRect.center.dx - left) / width) * 2 - 1, -1);
    void close([T? v]) => Navigator.of(context).pop(v);

    final open = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    final drop = CurvedAnimation(parent: animation, curve: const Cubic(0.2, 0.9, 0.25, 1.08), reverseCurve: Curves.easeIn);
    return Stack(children: [
      Positioned(
        left: left,
        top: anchorRect.bottom + 6,
        width: width,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: h),
          child: FadeTransition(
            opacity: open,
            child: AnimatedBuilder(
              animation: drop,
              builder: (_, child) => Transform(
                alignment: origin,
                transform: Matrix4.identity()
                  ..translateByDouble(0.0, -10 * (1 - drop.value), 0.0, 1.0)
                  ..scaleByDouble(0.94 + 0.06 * drop.value, 0.86 + 0.14 * drop.value, 1.0, 1.0),
                child: ClipRect(child: Align(alignment: Alignment.topCenter, heightFactor: open.value.clamp(0.0, 1.0), child: child)),
              ),
              child: Glass(
                radius: k.apple ? 14 : 10,
                color: k.glass ? k.panel : null,
                child: Material(
                  type: MaterialType.transparency,
                  child: MenuStagger(animation: animation, child: Builder(builder: (c) => builder(c, close))),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }
}

/// Lets [MenuItemRow]s below find the menu's opening animation, for their stagger.
class MenuStagger extends InheritedWidget {
  const MenuStagger({super.key, required this.animation, required super.child});

  final Animation<double> animation;

  static Animation<double>? of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<MenuStagger>()?.animation;

  @override
  bool updateShouldNotify(MenuStagger old) => old.animation != animation;
}

/// Wraps a row so it slides and fades in after the rows before it.
class Staggered extends StatelessWidget {
  const Staggered({super.key, required this.index, required this.child});

  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final a = MenuStagger.of(context);
    if (a == null) return child;
    final start = (0.12 + index * 0.045).clamp(0.0, 0.7);
    final c = CurvedAnimation(parent: a, curve: Interval(start, (start + 0.4).clamp(0.0, 1.0), curve: Curves.easeOutCubic));
    return AnimatedBuilder(
      animation: c,
      builder: (_, child) => Opacity(
        opacity: c.value,
        child: Transform.translate(offset: Offset(-8 * (1 - c.value), 4 * (1 - c.value)), child: child),
      ),
      child: child,
    );
  }
}

/// One row of an animated menu: icon, title, description and a tick that pops in and out.
class MenuItemRow extends StatefulWidget {
  const MenuItemRow({
    super.key,
    required this.index,
    required this.title,
    this.subtitle,
    this.icon,
    this.leading,
    this.checked,
    this.onTap,
    this.trailing,
  });

  final int index;
  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? leading;

  /// null: no tick column.
  final bool? checked;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  State<MenuItemRow> createState() => _MenuItemRowState();
}

class _MenuItemRowState extends State<MenuItemRow> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final k = Cockpit.of(context);
    final w = widget;
    final enabled = w.onTap != null;
    return Staggered(
      index: w.index,
      child: MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
        child: GestureDetector(
          onTap: w.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            padding: EdgeInsets.fromLTRB(_hover && enabled ? 12 : 10, 8, 10, 8),
            decoration: BoxDecoration(
              color: _hover && enabled ? k.text.withValues(alpha: 0.07) : Colors.transparent,
              borderRadius: BorderRadius.circular(7),
            ),
            child: Opacity(
              opacity: enabled ? 1 : 0.45,
              child: Row(children: [
                if (w.checked != null) ...[
                  SizedBox(
                    width: 20,
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 220),
                      switchInCurve: Curves.easeOutBack,
                      transitionBuilder: (c, a) => ScaleTransition(scale: a, child: FadeTransition(opacity: a, child: c)),
                      child: w.checked!
                          ? Icon(Icons.check_rounded, key: const ValueKey(true), size: 16, color: k.brand)
                          : const SizedBox(key: ValueKey(false), width: 16),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                if (w.leading != null) ...[w.leading!, const SizedBox(width: 10)] else if (w.icon != null) ...[
                  Icon(w.icon, size: 17, color: k.muted),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(w.title, style: TextStyle(color: k.text, fontSize: 13, fontWeight: FontWeight.w500)),
                    if (w.subtitle != null && w.subtitle!.isNotEmpty) Text(w.subtitle!, style: TextStyle(color: k.muted, fontSize: 11)),
                  ]),
                ),
                if (w.trailing != null) w.trailing!,
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

/// A small heading inside an animated menu.
class MenuHeading extends StatelessWidget {
  const MenuHeading(this.text, {super.key, this.index = 0});

  final String text;
  final int index;

  @override
  Widget build(BuildContext context) {
    final k = Cockpit.of(context);
    return Staggered(
      index: index,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
        child: Text(text.toUpperCase(), style: TextStyle(color: k.muted, fontSize: 10.5, letterSpacing: 1, fontWeight: FontWeight.w700)),
      ),
    );
  }
}
