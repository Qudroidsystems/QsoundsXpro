import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import 'tokens.dart';
import 'widgets.dart';

/// Which docked panels are shown (library sidebar, inspector, mixer…), remembered on the device.
class Panels {
  Panels._();

  static final _box = GetStorage();
  static final RxMap<String, bool> _shown = <String, bool>{}.obs;
  static bool _loaded = false;

  static void _load() {
    if (_loaded) return;
    _loaded = true;
    final m = _box.read<Map>('panels');
    if (m != null) {
      m.forEach((k, v) {
        if (v is bool) _shown['$k'] = v;
      });
    }
  }

  /// Whether panel [id] is shown (reactive: read inside Obx).
  static bool shown(String id, {bool byDefault = true}) {
    _load();
    return _shown[id] ?? byDefault;
  }

  static void set(String id, bool v) {
    _load();
    _shown[id] = v;
    _box.write('panels', Map<String, bool>.from(_shown));
  }

  /// Whether the user has chosen for panel [id] (rather than it using its default).
  static bool has(String id) {
    _load();
    return _shown.containsKey(id);
  }

  static void toggle(String id, {bool byDefault = true}) => set(id, !shown(id, byDefault: byDefault));

  static void reset(Iterable<String> ids) {
    for (final id in ids) {
      _shown.remove(id);
    }
    _box.write('panels', Map<String, bool>.from(_shown));
  }
}

/// A docked panel that slides open and closed when it is shown or hidden.
class QsDock extends StatelessWidget {
  const QsDock({super.key, required this.id, required this.child, this.axis = Axis.horizontal, this.byDefault = true, this.divider = true, this.end = false});

  final String id;
  final Widget child;

  /// horizontal: a side panel (its width animates); vertical: a top or bottom panel.
  final Axis axis;
  final bool byDefault;
  final bool divider;

  /// The panel sits on the right (or bottom): its divider goes before it.
  final bool end;

  @override
  Widget build(BuildContext context) => Obx(() {
        final on = Panels.shown(id, byDefault: byDefault);
        final line = axis == Axis.horizontal ? VerticalDivider(width: 1, color: Qs.line) : Divider(height: 1, color: Qs.line);
        final from = axis == Axis.horizontal ? Offset(end ? 0.06 : -0.06, 0) : Offset(0, end ? 0.08 : -0.08);
        return ClipRect(
          child: AnimatedSize(
            duration: QsMotion.d(320),
            curve: QsMotion.curve,
            alignment: end ? (axis == Axis.horizontal ? Alignment.centerRight : Alignment.bottomCenter) : Alignment.topLeft,
            child: on
                ? TweenAnimationBuilder<double>(
                    // The panel's content fades and slides in as the panel opens.
                    tween: Tween(begin: 0, end: 1),
                    duration: QsMotion.d(360),
                    curve: QsMotion.curve,
                    builder: (context, t, c) => Opacity(
                      opacity: t,
                      child: FractionalTranslation(translation: Offset.lerp(from, Offset.zero, t)!, child: c),
                    ),
                    child: Flex(direction: axis, mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      if (divider && end) line,
                      child,
                      if (divider && !end) line,
                    ]),
                  )
                : SizedBox(width: axis == Axis.horizontal ? 0 : null, height: axis == Axis.vertical ? 0 : null),
          ),
        );
      });
}

/// One entry of a panels menu.
class PanelItem {
  const PanelItem(this.id, this.label, this.icon, {this.byDefault = true});

  final String id;
  final String label;
  final IconData icon;
  final bool byDefault;
}

/// A "Panels ▾" button: a list drops down (and rolls back up) to show or hide docked panels.
class QsPanelMenu extends StatefulWidget {
  const QsPanelMenu({super.key, required this.items, this.label = 'Panels', this.compact = false, this.onReset});

  final List<PanelItem> items;
  final String label;

  /// Only the icon, for a narrow window (the label shows as a tooltip).
  final bool compact;

  /// What Reset does; by default the listed panels go back to how they first were.
  final VoidCallback? onReset;

  @override
  State<QsPanelMenu> createState() => _QsPanelMenuState();
}

class _QsPanelMenuState extends State<QsPanelMenu> with SingleTickerProviderStateMixin {
  final _link = LayerLink();
  OverlayEntry? _entry;
  late final AnimationController _ac = AnimationController(vsync: this, duration: QsMotion.d(260), reverseDuration: QsMotion.d(200));

  bool get _open => _entry != null;

  void _toggle() => _open ? _close() : _show();

  void _show() {
    _ac.duration = QsMotion.d(260);
    _ac.reverseDuration = QsMotion.d(200);
    _entry = OverlayEntry(builder: (context) {
      final roll = CurvedAnimation(parent: _ac, curve: QsMotion.curve, reverseCurve: Curves.easeInCubic);
      return Stack(children: [
        // Tap anywhere else to close.
        Positioned.fill(child: GestureDetector(behavior: HitTestBehavior.translucent, onTap: _close)),
        CompositedTransformFollower(
          link: _link,
          targetAnchor: Alignment.bottomRight,
          followerAnchor: Alignment.topRight,
          offset: const Offset(0, 6),
          // A fixed width: the SizeTransition below would otherwise stretch the follower to the
          // whole window, and its top-right corner (pinned under the button) would carry the
          // list off to the left edge of the window.
          child: SizedBox(
            width: 260,
            child: Material(
            color: Colors.transparent,
            child: FadeTransition(
              opacity: roll,
              child: SizeTransition(
                sizeFactor: roll,
                axisAlignment: -1, // unrolls from the top
                child: Container(
                  width: 260,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(
                    color: Qs.raised,
                    borderRadius: BorderRadius.circular(Qs.radius),
                    border: Border.all(color: Qs.line),
                    boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 24, offset: Offset(0, 10))],
                  ),
                  child: Obx(() => Column(mainAxisSize: MainAxisSize.min, children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(14, 4, 14, 8),
                          child: Row(children: [
                            QsCaps('Show panels'),
                            const Spacer(),
                            QsPressable(
                              onTap: widget.onReset ?? () => Panels.reset(widget.items.map((e) => e.id)),
                              child: Text('Reset', style: TextStyle(color: Qs.purple, fontSize: 12, fontWeight: FontWeight.w600)),
                            ),
                          ]),
                        ),
                        for (var i = 0; i < widget.items.length; i++)
                          _row(widget.items[i], i),
                      ])),
                ),
              ),
            ),
          ),
          ),
        ),
      ]);
    });
    Overlay.of(context).insert(_entry!);
    _ac.forward(from: 0);
    setState(() {});
  }

  Widget _row(PanelItem it, int i) {
    final on = Panels.shown(it.id, byDefault: it.byDefault);
    return QsAppear(
      index: i,
      child: InkWell(
        onTap: () => Panels.set(it.id, !on),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(children: [
            Icon(it.icon, size: 18, color: on ? Qs.text : Qs.faint),
            const SizedBox(width: 12),
            Expanded(child: Text(it.label, style: TextStyle(color: on ? Qs.text : Qs.muted, fontSize: 14))),
            AnimatedContainer(
              duration: QsMotion.d(180),
              width: 36,
              height: 20,
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(color: on ? Qs.purple : Qs.field, borderRadius: BorderRadius.circular(10)),
              child: AnimatedAlign(
                duration: QsMotion.d(180),
                curve: QsMotion.curve,
                alignment: on ? Alignment.centerRight : Alignment.centerLeft,
                child: Container(width: 16, height: 16, decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle)),
              ),
            ),
          ]),
        ),
      ),
    );
  }

  Future<void> _close() async {
    if (_entry == null) return;
    await _ac.reverse();
    _entry?.remove();
    _entry = null;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _entry?.remove();
    _ac.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => CompositedTransformTarget(
        link: _link,
        child: QsPressable(
          onTap: _toggle,
          child: AnimatedContainer(
            duration: QsMotion.d(180),
            height: 38,
            padding: EdgeInsets.symmetric(horizontal: widget.compact ? 8 : 12),
            decoration: BoxDecoration(
              color: _open ? Qs.purpleWash : Qs.raised,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: _open ? Qs.purple : Qs.line),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Tooltip(
                message: widget.compact ? widget.label : '',
                child: Icon(Icons.dashboard_customize_outlined, size: 17, color: Qs.text),
              ),
              if (!widget.compact) ...[
                const SizedBox(width: 8),
                Text(widget.label, style: TextStyle(color: Qs.text, fontSize: 13.5, fontWeight: FontWeight.w500)),
              ],
              const SizedBox(width: 4),
              AnimatedRotation(turns: _open ? 0.5 : 0, duration: QsMotion.d(220), child: Icon(Icons.expand_more, size: 18, color: Qs.muted)),
            ]),
          ),
        ),
      );
}
