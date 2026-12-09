import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../core/cockpit.dart';
import '../core/fonts.dart';

/// "SERVICE REMAINING" style label (sentence case in the Apple themes).
class CLabel extends StatelessWidget {
  const CLabel(this.text, {super.key, this.color, this.size = 12});

  final String text;
  final Color? color;
  final double size;

  @override
  Widget build(BuildContext context) {
    final k = Cockpit.of(context);
    return Text(k.apple ? text : text.toUpperCase(), style: AppFonts.label(color ?? k.muted, size: size));
  }
}

/// Fades and slides its child in the first time it appears.
class Appear extends StatelessWidget {
  const Appear({super.key, required this.child, this.delayMs = 0, this.offset = 14});

  final Widget child;
  final int delayMs;
  final double offset;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 380 + delayMs),
        curve: Interval(delayMs / (380 + delayMs), 1, curve: Curves.easeOutCubic),
        builder: (context, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, offset * (1 - v)), child: child)),
        child: child,
      );
}

/// Shrinks slightly while pressed and lifts a little under the mouse: used for chips and tiles.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final scale = !widget.enabled ? 1.0 : (_down ? 0.95 : (_hover ? 1.02 : 1.0));
    return MouseRegion(
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      child: Listener(
        onPointerDown: (_) => setState(() => _down = true),
        onPointerUp: (_) => setState(() => _down = false),
        onPointerCancel: (_) => setState(() => _down = false),
        child: AnimatedScale(scale: scale, duration: const Duration(milliseconds: 120), curve: Curves.easeOut, child: widget.child),
      ),
    );
  }
}

/// An instrument panel / card. Slides in when it first appears.
/// Marks the content of a dock place: the first [CPanel] inside drops its own frame and title.
class DockFlat extends InheritedWidget {
  const DockFlat({super.key, required this.on, required super.child});

  final bool on;

  static bool of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<DockFlat>()?.on ?? false;

  @override
  bool updateShouldNotify(DockFlat old) => old.on != on;
}

class CPanel extends StatelessWidget {
  const CPanel({super.key, required this.child, this.title, this.trailing, this.padding = const EdgeInsets.all(14), this.borderColor});

  final Widget child;
  final String? title;
  final Widget? trailing;
  final EdgeInsets padding;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    // Inside a dock place, the place draws the frame and the title: keep only the content
    // (and the panel's own buttons, on the right).
    if (DockFlat.of(context)) {
      final inner = DockFlat(on: false, child: child);
      return Padding(
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: child is Expanded ? MainAxisSize.max : MainAxisSize.min, children: [
          if (trailing != null) ...[
            Row(children: [
              Expanded(
                child: Text(title ?? '', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: c.muted, fontSize: 12, fontWeight: FontWeight.w600)),
              ),
              Flexible(flex: 3, child: Align(alignment: Alignment.centerRight, child: trailing!)),
            ]),
            const SizedBox(height: 8),
          ],
          inner,
        ]),
      );
    }
    final appleCard = c.apple && borderColor == null;
    return Appear(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        margin: const EdgeInsets.only(bottom: 12),
        padding: padding,
        decoration: BoxDecoration(
          color: c.panel,
          borderRadius: BorderRadius.circular(c.radius),
          border: appleCard ? null : Border.all(color: borderColor ?? c.line),
          boxShadow: appleCard && !c.isDark
              ? const [BoxShadow(color: Color(0x14000000), blurRadius: 14, offset: Offset(0, 3))]
              : null,
        ),
        child: title == null
            ? child
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
                Row(children: [Expanded(child: CLabel(title!)), if (trailing != null) trailing!]),
                const SizedBox(height: 10),
                child,
              ]),
      ),
    );
  }
}

/// A console button. [color] tints the border and text; [filled] fills it.
/// Presses in when clicked and lights up under the mouse.
class CButton extends StatefulWidget {
  const CButton(this.label, {super.key, this.onPressed, this.color, this.filled = false, this.icon, this.height = 44, this.tooltip, this.expand = false});

  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final bool filled;
  final IconData? icon;
  final double height;
  final String? tooltip;
  final bool expand;

  @override
  State<CButton> createState() => _CButtonState();
}

class _CButtonState extends State<CButton> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    final w = widget;
    final soft = c.apple || c.mono; // Studio and Apple: sentence-case labels, softer shapes
    final tint = w.color ?? (c.apple ? c.cyan : (c.mono ? c.brand : c.text));
    final enabled = w.onPressed != null;
    final onTint = tint.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;
    final coloured = w.color != null || (soft && w.filled);
    final fg = w.filled ? onTint : (w.color != null ? tint : c.text);
    final radius = BorderRadius.circular(c.apple ? 10 : 8);

    // Filled: a gentle top-to-bottom gradient of the colour. Coloured outline: a wash of the colour.
    // Plain: the bezel, tinted a little under the mouse.
    final lift = enabled && _hover && !_down;
    Gradient? gradient;
    Color bg;
    if (w.filled) {
      final top = Color.lerp(tint, Colors.white, lift ? 0.16 : 0.08)!;
      final bottom = Color.lerp(tint, Colors.black, 0.10)!;
      gradient = LinearGradient(colors: [top, bottom], begin: Alignment.topCenter, end: Alignment.bottomCenter);
      bg = tint;
    } else if (w.color != null && soft) {
      bg = tint.withValues(alpha: lift ? 0.18 : 0.10);
    } else {
      bg = lift ? Color.lerp(c.chip, c.text, c.isDark ? 0.07 : 0.04)! : c.chip;
    }
    final borderColor = c.apple && !coloured
        ? Colors.transparent
        : w.filled
            ? Colors.white.withValues(alpha: c.isDark ? 0.10 : 0.18)
            : (w.color != null ? tint.withValues(alpha: soft ? (lift ? 0.7 : 0.45) : 1) : (lift ? c.muted.withValues(alpha: 0.6) : c.edge));
    final shadow = <BoxShadow>[
      if (w.filled && enabled) BoxShadow(color: tint.withValues(alpha: lift ? 0.42 : 0.22), blurRadius: lift ? 16 : 8, offset: const Offset(0, 3)),
      if (!w.filled && enabled && lift) BoxShadow(color: Colors.black.withValues(alpha: c.isDark ? 0.35 : 0.10), blurRadius: 10, offset: const Offset(0, 3)),
    ];

    final labelStyle = soft
        ? TextStyle(color: fg, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: 0.1)
        : AppFonts.label(fg, size: 14);
    final child = Row(mainAxisSize: w.expand ? MainAxisSize.max : MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
      if (w.icon != null)
        AnimatedScale(
          scale: lift ? 1.1 : 1,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutBack,
          child: Icon(w.icon, size: soft ? 17 : 18, color: fg),
        ),
      if (w.icon != null && w.label.isNotEmpty) const SizedBox(width: 7),
      if (w.label.isNotEmpty) Flexible(child: Text(soft ? w.label : w.label.toUpperCase(), overflow: TextOverflow.ellipsis, style: labelStyle)),
    ]);

    final button = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      child: Listener(
        onPointerDown: enabled ? (_) => setState(() => _down = true) : null,
        onPointerUp: (_) => setState(() => _down = false),
        onPointerCancel: (_) => setState(() => _down = false),
        child: AnimatedScale(
          scale: enabled && _down ? 0.95 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: AnimatedSlide(
            offset: Offset(0, lift ? -0.03 : 0),
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
            child: AnimatedOpacity(
              opacity: enabled ? 1 : 0.4,
              duration: const Duration(milliseconds: 200),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOut,
                decoration: BoxDecoration(color: gradient == null ? bg : null, gradient: gradient, borderRadius: radius, border: Border.all(color: borderColor), boxShadow: shadow),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: radius,
                    onTap: w.onPressed,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minHeight: w.height, minWidth: 44),
                      child: Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Center(widthFactor: 1, child: child)),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    return w.tooltip == null ? button : Tooltip(message: w.tooltip!, child: button);
  }
}

/// A status light like a cockpit annunciator (a capsule in the Apple themes), optionally blinking.
/// Colour and text change smoothly.
class Annunciator extends StatefulWidget {
  const Annunciator(this.label, {super.key, required this.color, this.blink = false, this.dim = false});

  final String label;
  final Color color;
  final bool blink;
  final bool dim; // off / not active

  @override
  State<Annunciator> createState() => _AnnunciatorState();
}

class _AnnunciatorState extends State<Annunciator> with SingleTickerProviderStateMixin {
  late final AnimationController _a;

  @override
  void initState() {
    super.initState();
    _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));
    if (widget.blink) _a.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(Annunciator old) {
    super.didUpdateWidget(old);
    if (widget.blink && !_a.isAnimating) {
      _a.repeat(reverse: true);
    } else if (!widget.blink && _a.isAnimating) {
      _a.stop();
      _a.value = 0;
    }
  }

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    final col = widget.dim ? c.muted : widget.color;
    final text = c.apple ? widget.label : widget.label.toUpperCase();
    final textStyle = c.apple ? TextStyle(color: col, fontSize: 12, fontWeight: FontWeight.w600) : AppFonts.readout(col, size: 11, weight: FontWeight.w600);
    return AnimatedBuilder(
      animation: _a,
      builder: (context, _) {
        final glow = widget.dim ? 0.0 : 1 - _a.value * 0.7;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            border: c.apple ? null : Border.all(color: widget.dim ? c.line : col),
            borderRadius: BorderRadius.circular(c.apple ? 20 : 6),
            color: widget.dim ? (c.apple ? c.chip : null) : col.withValues(alpha: (c.apple ? 0.14 : 0.08) * glow),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: col.withValues(alpha: widget.dim ? 0.5 : glow),
                boxShadow: widget.dim ? null : [BoxShadow(color: col.withValues(alpha: 0.7 * glow), blurRadius: 8)],
              ),
            ),
            const SizedBox(width: 8),
            Flexible(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 250),
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SlideTransition(position: Tween(begin: const Offset(0, 0.4), end: Offset.zero).animate(anim), child: child),
                ),
                child: Text(text, key: ValueKey(text), overflow: TextOverflow.ellipsis, style: textStyle),
              ),
            ),
          ]),
        );
      },
    );
  }
}

/// A small solid tag like "PRI", "SEC", "NET".
class CTag extends StatelessWidget {
  const CTag(this.text, {super.key, required this.color, this.outline = false});

  final String text;
  final Color color;
  final bool outline;

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: outline ? null : color,
        border: outline ? Border.all(color: color) : null,
        borderRadius: BorderRadius.circular(c.apple ? 6 : 4),
      ),
      child: Text(text, style: AppFonts.readout(outline ? color : (c.apple ? Colors.white : c.bg), size: 11)),
    );
  }
}

/// The ring gauge: how much of the segment is used. Glides to each new value.
class RingGauge extends StatelessWidget {
  const RingGauge({super.key, required this.fraction, required this.color, required this.track, this.size = 260, this.stroke = 14, this.child});

  final double fraction; // 0..1 used
  final Color color;
  final Color track;
  final double size;
  final double stroke;
  final Widget? child;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size,
        height: size,
        child: TweenAnimationBuilder<double>(
          tween: Tween(end: fraction.clamp(0.0, 1.0).toDouble()),
          duration: const Duration(milliseconds: 400),
          curve: Curves.easeOutCubic,
          builder: (context, f, inner) => TweenAnimationBuilder<Color?>(
            tween: ColorTween(end: color),
            duration: const Duration(milliseconds: 500),
            builder: (context, col, inner2) => CustomPaint(
              painter: _RingPainter(f, col ?? color, track, stroke),
              child: inner2,
            ),
            child: inner,
          ),
          child: Center(child: child),
        ),
      );
}

class _RingPainter extends CustomPainter {
  _RingPainter(this.fraction, this.color, this.track, this.stroke);

  final double fraction;
  final Color color;
  final Color track;
  final double stroke;

  @override
  void paint(Canvas canvas, Size size) {
    final r = (math.min(size.width, size.height) - stroke) / 2;
    final centre = Offset(size.width / 2, size.height / 2);
    final rect = Rect.fromCircle(center: centre, radius: r);
    canvas.drawCircle(centre, r, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = track);
    // Tick marks every 5 % around the inside, like an instrument dial.
    final tick = Paint()
      ..color = track
      ..strokeWidth = 2;
    for (var i = 0; i < 20; i++) {
      final a = -math.pi / 2 + i * math.pi / 10;
      final p1 = centre + Offset(math.cos(a), math.sin(a)) * (r - stroke * 1.2);
      final p2 = centre + Offset(math.cos(a), math.sin(a)) * (r - stroke * 1.9);
      canvas.drawLine(p1, p2, tick);
    }
    if (fraction > 0) {
      canvas.drawArc(rect, -math.pi / 2, 2 * math.pi * fraction, false, Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = color);
    }
  }

  @override
  bool shouldRepaint(_RingPainter old) => old.fraction != fraction || old.color != color || old.track != track;
}

/// The small toolbar button used across the new panels (Bible toolbar, chips, mini buttons).
/// Quiet on the bezel; under the mouse it lifts and brightens; pressed it dips; when [selected]
/// it fills with a soft gradient of [color] (the brand colour, or orange for live actions) and glows.
class SoftChip extends StatefulWidget {
  const SoftChip({
    super.key,
    this.icon,
    this.label,
    this.selected = false,
    this.color,
    this.onTap,
    this.tooltip,
    this.height = 28,
    this.iconSize = 15,
    this.fontSize = 12,
    this.padding,
  });

  final IconData? icon;
  final String? label;
  final bool selected;
  final Color? color;
  final VoidCallback? onTap;
  final String? tooltip;
  final double height;
  final double iconSize;
  final double fontSize;
  final EdgeInsetsGeometry? padding;

  @override
  State<SoftChip> createState() => _SoftChipState();
}

class _SoftChipState extends State<SoftChip> {
  bool _hover = false;
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final k = Cockpit.of(context);
    final w = widget;
    final enabled = w.onTap != null;
    final tint = w.color ?? k.brand;
    final on = w.selected;
    final lift = enabled && _hover && !_down;
    final onTint = tint.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;
    final fg = !enabled ? k.muted.withValues(alpha: 0.5) : (on ? onTint : (lift ? k.text : k.text.withValues(alpha: 0.88)));
    final r = BorderRadius.circular(k.apple ? 8 : 7);
    final hasLabel = w.label != null && w.label!.isNotEmpty;

    final box = AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      height: w.height,
      constraints: BoxConstraints(minWidth: w.height + 2),
      padding: w.padding ?? EdgeInsets.symmetric(horizontal: hasLabel ? 10 : 6),
      decoration: BoxDecoration(
        borderRadius: r,
        color: on ? null : (lift ? Color.lerp(k.chip, k.text, k.isDark ? 0.08 : 0.05) : k.chip),
        gradient: on
            ? LinearGradient(
                colors: [Color.lerp(tint, Colors.white, lift ? 0.18 : 0.10)!, Color.lerp(tint, Colors.black, 0.08)!],
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
              )
            : null,
        border: Border.all(color: on ? Colors.white.withValues(alpha: k.isDark ? 0.12 : 0.2) : (lift ? k.muted.withValues(alpha: 0.5) : k.edge)),
        boxShadow: [
          if (on && enabled) BoxShadow(color: tint.withValues(alpha: lift ? 0.45 : 0.28), blurRadius: lift ? 14 : 8, offset: const Offset(0, 2)),
          if (!on && lift) BoxShadow(color: Colors.black.withValues(alpha: k.isDark ? 0.3 : 0.08), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      child: Row(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center, children: [
        if (w.icon != null)
          AnimatedScale(
            scale: lift ? 1.12 : 1,
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutBack,
            child: Icon(w.icon, size: w.iconSize, color: fg),
          ),
        if (w.icon != null && hasLabel) const SizedBox(width: 5),
        if (hasLabel)
          Flexible(
            child: AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 160),
              style: TextStyle(color: fg, fontSize: w.fontSize, fontWeight: FontWeight.w600, fontFamily: DefaultTextStyle.of(context).style.fontFamily),
              child: Text(w.label!, maxLines: 1, overflow: TextOverflow.ellipsis),
            ),
          ),
      ]),
    );

    final chip = MouseRegion(
      cursor: enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _hover = true),
      onExit: (_) => setState(() {
        _hover = false;
        _down = false;
      }),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: enabled ? (_) => setState(() => _down = true) : null,
        onTapUp: enabled ? (_) => setState(() => _down = false) : null,
        onTapCancel: () => setState(() => _down = false),
        onTap: w.onTap,
        child: AnimatedScale(
          scale: _down ? 0.93 : 1,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          child: AnimatedSlide(offset: Offset(0, lift ? -0.04 : 0), duration: const Duration(milliseconds: 160), curve: Curves.easeOut, child: box),
        ),
      ),
    );
    return w.tooltip == null ? chip : Tooltip(message: w.tooltip!, waitDuration: const Duration(milliseconds: 400), child: chip);
  }
}
