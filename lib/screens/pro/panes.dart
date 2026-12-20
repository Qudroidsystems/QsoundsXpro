import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/audio_engine.dart';
import '../../audio/drum_voice.dart';
import '../../audio/pattern.dart';
import '../../audio/stem_player.dart';
import '../../controllers/nav.dart';
import '../../controllers/player.dart';
import '../../controllers/sequencer.dart';
import '../../controllers/studio.dart';
import '../../data/grooves.dart';
import '../../data/song.dart';
import '../../services/library_service.dart';
import '../../services/stems_service.dart';
import '../stems/stems_screen.dart' show confirmDeleteSong;
import '../../services/sync_service.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import '../sequencer/drum_roll.dart';

// The docked panels of the Pro window. Compact, like a desktop audio app: small type,
// tight rows, sections that fold open and closed.

// ============================================================================== shared bits

/// A panel's title strip.
class PaneHeader extends StatelessWidget {
  const PaneHeader(this.title, {super.key, this.trailing});

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: Qs.raised, border: Border(bottom: BorderSide(color: Qs.line))),
        child: Row(children: [
          Text(title, style: TextStyle(color: Qs.text, fontSize: 12, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
          const Spacer(),
          if (trailing != null) trailing!,
        ]),
      );
}

/// A section that folds open and closed with a turning triangle. Remembers its state.
class Disclosure extends StatelessWidget {
  const Disclosure({super.key, required this.id, required this.title, required this.child, this.trailing, this.byDefault = true});

  final String id;
  final String title;
  final Widget child;
  final Widget? trailing;
  final bool byDefault;

  @override
  Widget build(BuildContext context) => Obx(() {
        final open = Panels.shown(id, byDefault: byDefault);
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          InkWell(
            onTap: () => Panels.set(id, !open),
            child: Container(
              height: 26,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Qs.lineSoft))),
              child: Row(children: [
                AnimatedRotation(
                  turns: open ? 0.25 : 0,
                  duration: QsMotion.d(200),
                  curve: QsMotion.curve,
                  child: Icon(Icons.play_arrow_rounded, size: 13, color: Qs.muted),
                ),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(title,
                      overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 11.5, fontWeight: FontWeight.w600)),
                ),
                if (trailing != null) trailing!,
              ]),
            ),
          ),
          ClipRect(
            child: AnimatedSize(
              duration: QsMotion.d(260),
              curve: QsMotion.curve,
              alignment: Alignment.topCenter,
              child: open
                  ? AnimatedOpacity(opacity: 1, duration: QsMotion.d(200), child: child)
                  : const SizedBox(width: double.infinity, height: 0),
            ),
          ),
        ]);
      });
}

/// A small field-coloured search box.
class _Search extends StatelessWidget {
  const _Search({required this.hint, required this.onChanged});

  final String hint;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 6),
        child: SizedBox(
          height: 28,
          child: TextField(
            onChanged: onChanged,
            style: TextStyle(color: Qs.text, fontSize: 12),
            decoration: InputDecoration(
              isDense: true,
              hintText: hint,
              hintStyle: TextStyle(color: Qs.faint, fontSize: 12),
              prefixIcon: Icon(Icons.search, size: 15, color: Qs.faint),
              prefixIconConstraints: const BoxConstraints(minWidth: 28),
              filled: true,
              fillColor: Qs.field,
              contentPadding: const EdgeInsets.symmetric(vertical: 6),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: Qs.line)),
              enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: Qs.line)),
              focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: Qs.purple)),
            ),
          ),
        ),
      );
}

/// A two-to-four way switch with a highlight that slides between choices.
class Segmented extends StatelessWidget {
  const Segmented({super.key, required this.items, required this.index, required this.onChanged, this.itemWidth = 64});

  final List<String> items;
  final int index;
  final ValueChanged<int> onChanged;
  final double itemWidth;

  @override
  Widget build(BuildContext context) => Container(
        height: 22,
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(6), border: Border.all(color: Qs.line)),
        child: SizedBox(
          width: itemWidth * items.length,
          child: Stack(children: [
            AnimatedPositioned(
              duration: QsMotion.d(220),
              curve: QsMotion.curve,
              left: itemWidth * index,
              top: 0,
              bottom: 0,
              width: itemWidth,
              child: Container(decoration: BoxDecoration(color: Qs.purple.withValues(alpha: 0.35), borderRadius: BorderRadius.circular(4.5))),
            ),
            Row(children: [
              for (var i = 0; i < items.length; i++)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => onChanged(i),
                  child: SizedBox(
                    width: itemWidth,
                    child: Center(
                      child: Text(items[i],
                          style: TextStyle(color: i == index ? Qs.text : Qs.muted, fontSize: 11, fontWeight: i == index ? FontWeight.w600 : FontWeight.w500)),
                    ),
                  ),
                ),
            ]),
          ]),
        ),
      );
}

/// A small square toggle: M (mute), S (solo), R (record)…
class MiniToggle extends StatelessWidget {
  const MiniToggle(this.label, {super.key, required this.on, required this.onTap, required this.color});

  final String label;
  final bool on;
  final VoidCallback onTap;
  final Color color;

  @override
  Widget build(BuildContext context) => QsPressable(
        onTap: onTap,
        scale: 0.85,
        child: AnimatedContainer(
          duration: QsMotion.d(140),
          width: 22,
          height: 18,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: on ? color : Qs.field,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: on ? color : Qs.line),
          ),
          child: Text(label, style: TextStyle(color: on ? Qs.on(color) : Qs.muted, fontSize: 10, fontWeight: FontWeight.w800)),
        ),
      );
}

/// A meter level that rises quickly and falls back smoothly.
class SmoothLevel extends StatelessWidget {
  const SmoothLevel({super.key, required this.level, required this.builder});

  final double level;
  final Widget Function(double level) builder;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(end: level.clamp(0.0, 1.0)),
        duration: QsMotion.d(level > 0.05 ? 60 : 380),
        curve: Curves.easeOut,
        builder: (context, v, _) => builder(v),
      );
}

/// How loud a kit piece is right now, from what is playing.
double drumLevel(DrumVoice v) {
  final player = Player.to;
  final step = AudioEngine.to.step.value;
  if (!player.isPlaying || step == null) return 0;
  switch (player.kind.value) {
    case PlayKind.song:
      return Studio.to.hitLevel(v, step);
    case PlayKind.pattern:
      final p = player.pattern;
      if (p == null || p.totalSteps == 0) return 0;
      final vel = p.hit(v, step % p.totalSteps);
      return vel == null ? 0 : vel / 127 * p.volumeOf(v);
    default:
      return 0;
  }
}

// ============================================================================== library (Y)

/// Left: the pattern bank and the kit, like an instrument library.
class LibraryPane extends StatefulWidget {
  const LibraryPane({super.key});

  @override
  State<LibraryPane> createState() => _LibraryPaneState();
}

class _LibraryPaneState extends State<LibraryPane> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final seq = Sequencer.to;
    return Container(
      color: Qs.panel,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const PaneHeader('Library'),
        _Search(hint: 'Search patterns and kit', onChanged: (v) => setState(() => _q = v.trim().toLowerCase())),
        Expanded(
          child: Obx(() {
            seq.version.value;
            final slot = seq.slot.value;
            final rows = Sequencer.rowsOf(seq.pattern.value).toSet();
            final kitMap = LibraryService.to.kitMap;
            return ListView(padding: EdgeInsets.zero, children: [
              Disclosure(
                id: 'lib.pane.bank',
                title: 'Pattern bank',
                trailing: Text('${slot + 1}/${Sequencer.bankSize}', style: TextStyle(color: Qs.faint, fontSize: 10.5)),
                child: Column(children: [
                  for (var i = 0; i < Sequencer.bankSize; i++)
                    if (_matches(_slotName(i)))
                      QsAppear(
                        index: i,
                        child: _Row(
                          selected: i == slot,
                          leading: Container(
                            width: 20,
                            height: 16,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(color: i == slot ? Qs.purple : Qs.field, borderRadius: BorderRadius.circular(3)),
                            child: Text('${i + 1}', style: TextStyle(color: i == slot ? Colors.white : Qs.muted, fontSize: 9.5, fontWeight: FontWeight.w700)),
                          ),
                          title: _slotName(i),
                          dim: seq.bank[i] == null && i != slot,
                          onTap: () => seq.selectSlot(i),
                          onDoubleTap: () {
                            seq.selectSlot(i);
                            Nav.go(Nav.sequencer);
                          },
                        ),
                      ),
                ]),
              ),
              Disclosure(
                id: 'lib.pane.kit',
                title: 'Kit pieces',
                child: Column(children: [
                  for (final v in DrumVoice.kitVoices)
                    if (_matches(v.label))
                      _Row(
                        selected: seq.selected.value == v && rows.contains(v),
                        leading: Container(width: 9, height: 9, decoration: BoxDecoration(color: Qs.voice(v), borderRadius: BorderRadius.circular(2))),
                        title: v.label,
                        dim: !rows.contains(v),
                        trailing: kitMap.containsKey(v)
                            ? Tooltip(message: 'Plays your own sample', child: Icon(Icons.graphic_eq, size: 13, color: Qs.cyan))
                            : (rows.contains(v) ? null : Icon(Icons.add, size: 13, color: Qs.faint)),
                        onTap: () => rows.contains(v) ? seq.selectTrack(v) : seq.addRow(v),
                      ),
                ]),
              ),
              Disclosure(
                id: 'lib.pane.sounds',
                title: 'Your sounds',
                byDefault: false,
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('Put your own samples on kit pieces, from your sample folders.', style: TextStyle(color: Qs.muted, fontSize: 11)),
                    const SizedBox(height: 8),
                    QsButton('Open Sounds', icon: Icons.folder_open, height: 28, onPressed: () => Nav.go(Nav.library)),
                  ]),
                ),
              ),
            ]);
          }),
        ),
      ]),
    );
  }

  bool _matches(String s) => _q.isEmpty || s.toLowerCase().contains(_q);

  String _slotName(int i) {
    final seq = Sequencer.to;
    if (i == seq.slot.value) return seq.pattern.value.name;
    final j = seq.bank[i];
    return j == null ? 'Empty' : '${j['name'] ?? 'Pattern ${i + 1}'}';
  }
}

/// A list row: compact, with a hover and selection highlight.
class _Row extends StatefulWidget {
  const _Row({required this.title, this.leading, this.trailing, this.subtitle, this.selected = false, this.dim = false, this.onTap, this.onDoubleTap});

  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? trailing;
  final bool selected;
  final bool dim;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onDoubleTap: widget.onDoubleTap,
          child: AnimatedContainer(
            duration: QsMotion.d(120),
            height: widget.subtitle == null ? 24 : 34,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            color: widget.selected ? Qs.purple.withValues(alpha: 0.28) : (_hover ? Qs.raised : Colors.transparent),
            child: Row(children: [
              if (widget.leading != null) ...[widget.leading!, const SizedBox(width: 8)],
              Expanded(
                child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: widget.dim ? Qs.faint : Qs.text, fontSize: 12, fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w400)),
                  if (widget.subtitle != null)
                    Text(widget.subtitle!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.faint, fontSize: 10.5)),
                ]),
              ),
              if (widget.trailing != null) widget.trailing!,
            ]),
          ),
        ),
      );
}

// ============================================================================== inspector (I)

/// Left: the pattern's settings and the selected track's channel strip next to the master.
class InspectorPane extends StatelessWidget {
  const InspectorPane({super.key});

  @override
  Widget build(BuildContext context) {
    final seq = Sequencer.to;
    final st = Studio.to;
    return Container(
      color: Qs.panel,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        const PaneHeader('Inspector'),
        Expanded(
          child: Obx(() {
            seq.version.value;
            st.version.value;
            AudioEngine.to.step.value;
            final p = seq.pattern.value;
            final v = seq.selected.value;
            final ch = st.channels[v] ?? Channel(); // read without adding it while building
            return ListView(padding: EdgeInsets.zero, children: [
              Disclosure(
                id: 'insp.region',
                title: 'Pattern: ${p.name}',
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
                  child: Column(children: [
                    _Param('Tempo', '${p.bpm.round()} BPM'),
                    _Param('Signature', p.meter.label),
                    _Param('Length', '${p.bars} bar${p.bars == 1 ? '' : 's'}'),
                    _SliderParam('Swing', '${(p.swing * 100).round()}%', p.swing, seq.setSwing, max: 0.6),
                    _SliderParam('Feel', seq.slop.value == 0 ? 'Tight' : '${(seq.slop.value * 100).round()}%', seq.slop.value, seq.setSlop),
                  ]),
                ),
              ),
              Disclosure(
                id: 'insp.strips',
                title: 'Channel strips',
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ChannelStrip(
                      name: v.label,
                      color: Qs.voice(v),
                      volume: ch.volume,
                      drive: ch.drive,
                      level: drumLevel(v),
                      muted: ch.muted,
                      solo: ch.solo,
                      onVolume: (x) => st.setVolume(v, x),
                      onDrive: (x) => st.setDrive(v, x),
                      onMute: () => st.toggleMute(v),
                      onSolo: () => st.toggleSolo(v),
                      faderHeight: 150,
                    ),
                    ChannelStrip(
                      name: 'Master',
                      color: Qs.purple,
                      volume: st.masterVolume.value,
                      drive: st.masterDrive.value,
                      level: _masterLevel(),
                      onVolume: st.setMaster,
                      onDrive: st.setMasterDrive,
                      faderHeight: 150,
                    ),
                  ]),
                ),
              ),
            ]);
          }),
        ),
      ]),
    );
  }
}

double _masterLevel() {
  var m = 0.0;
  for (final v in DrumVoice.kitVoices) {
    m = max(m, drumLevel(v));
  }
  return m * Studio.to.masterVolume.value / 0.85;
}

class _Param extends StatelessWidget {
  const _Param(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 70, child: Text(label, style: TextStyle(color: Qs.muted, fontSize: 11))),
          Expanded(child: Text(value, textAlign: TextAlign.right, style: TextStyle(color: Qs.text, fontSize: 11.5, fontWeight: FontWeight.w500))),
        ]),
      );
}

class _SliderParam extends StatelessWidget {
  const _SliderParam(this.label, this.value, this.x, this.onChanged, {this.max = 1});

  final String label;
  final String value;
  final double x;
  final ValueChanged<double> onChanged;
  final double max;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(label, style: TextStyle(color: Qs.muted, fontSize: 11)),
            const Spacer(),
            Text(value, style: TextStyle(color: Qs.text, fontSize: 11)),
          ]),
          SizedBox(height: 22, child: QsSlider(value: x, max: max, onChanged: onChanged)),
        ]),
      );
}

/// A mixer channel strip: drive knob, fader with meter, value, mute and solo.
class ChannelStrip extends StatelessWidget {
  const ChannelStrip({
    super.key,
    required this.name,
    required this.color,
    required this.volume,
    required this.onVolume,
    this.drive,
    this.onDrive,
    this.level = 0,
    this.muted,
    this.solo,
    this.onMute,
    this.onSolo,
    this.faderHeight = 140,
    this.selected = false,
    this.onSelect,
  });

  final String name;
  final Color color;
  final double volume;
  final ValueChanged<double> onVolume;
  final double? drive;
  final ValueChanged<double>? onDrive;
  final double level;
  final bool? muted;
  final bool? solo;
  final VoidCallback? onMute;
  final VoidCallback? onSolo;
  final double faderHeight;
  final bool selected;
  final VoidCallback? onSelect;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        // In a short dock the fader gives up height so the whole strip still fits;
        // where the height is open (a scrolling inspector) it keeps faderHeight.
        final fit = c.hasBoundedHeight;
        final showDrive = drive != null && onDrive != null && (!fit || c.maxHeight >= 150);
        final fader = SmoothLevel(level: level, builder: (l) => QsFader(value: volume, onChanged: onVolume, level: l, color: color, height: faderHeight));
        return GestureDetector(
          onTap: onSelect,
          child: AnimatedContainer(
            duration: QsMotion.d(160),
            width: 68,
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
            decoration: BoxDecoration(
              color: selected ? Qs.raised : Qs.panel,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: selected ? color.withValues(alpha: 0.8) : Qs.lineSoft),
            ),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(height: 3, margin: const EdgeInsets.only(bottom: 6), decoration: BoxDecoration(color: color, borderRadius: const BorderRadius.vertical(bottom: Radius.circular(2)))),
              if (showDrive) ...[
                QsKnob(value: drive!, onChanged: onDrive!, size: 26, color: Qs.orange),
                Text('Drive', style: TextStyle(color: Qs.faint, fontSize: 9)),
                const SizedBox(height: 4),
              ],
              if (fit)
                Flexible(
                  child: LayoutBuilder(
                    builder: (context, f) {
                      final h = f.maxHeight.isFinite ? f.maxHeight.clamp(0.0, faderHeight) : faderHeight;
                      return h < 24
                          ? SizedBox(height: h)
                          : SmoothLevel(level: level, builder: (l) => QsFader(value: volume, onChanged: onVolume, level: l, color: color, height: h));
                    },
                  ),
                )
              else
                fader,
              const SizedBox(height: 3),
              Text(QsFader.db(volume), style: TextStyle(color: Qs.muted, fontSize: 9.5, fontFeatures: const [FontFeature.tabularFigures()])),
              if (onMute != null || onSolo != null) ...[
                const SizedBox(height: 4),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  if (onMute != null) MiniToggle('M', on: muted ?? false, onTap: onMute!, color: Qs.cyan),
                  if (onMute != null && onSolo != null) const SizedBox(width: 4),
                  if (onSolo != null) MiniToggle('S', on: solo ?? false, onTap: onSolo!, color: Qs.yellow),
                ]),
              ],
              const SizedBox(height: 4),
              Container(
                height: 18,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: color.withValues(alpha: 0.85), borderRadius: BorderRadius.circular(3)),
                child: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.on(color), fontSize: 10, fontWeight: FontWeight.w700)),
              ),
            ]),
          ),
        );
      });
}

// ============================================================================== smart controls (B)

/// Bottom: the controls that matter most right now, as knobs.
class SmartControlsPane extends StatelessWidget {
  const SmartControlsPane({super.key});

  @override
  Widget build(BuildContext context) {
    final seq = Sequencer.to;
    final st = Studio.to;
    final engine = AudioEngine.to;
    final stems = StemPlayer.to;
    return Container(
      color: Qs.panel,
      child: Obx(() {
        seq.version.value;
        final p = seq.pattern.value;
        final hasSong = stems.song.value != null;
        final knobs = <Widget>[
          _SmartKnob('Swing', '${(p.swing * 100).round()}%', p.swing / 0.6, (x) => seq.setSwing(x * 0.6), Qs.purple),
          _SmartKnob('Feel', seq.slop.value == 0 ? 'Tight' : '${(seq.slop.value * 100).round()}%', seq.slop.value, seq.setSlop, Qs.cyan),
          _SmartKnob('Tempo', '${p.bpm.round()}', (p.bpm - 40) / 200, (x) => seq.setBpm((40 + x * 200).roundToDouble()), Qs.green),
          _SmartKnob('Song tempo', '${st.bpm.value.round()}', (st.bpm.value - 40) / 200, (x) => st.setBpm((40 + x * 200).roundToDouble()), Qs.green),
          _SmartKnob('Drive', '${(st.masterDrive.value * 100).round()}%', st.masterDrive.value, st.setMasterDrive, Qs.orange),
          _SmartKnob('Output', '${(engine.masterVolume.value * 100).round()}%', engine.masterVolume.value, engine.setMasterVolume, Qs.yellow),
          if (hasSong) _SmartKnob('Song speed', '×${stems.speed.value.toStringAsFixed(2)}', (stems.speed.value - 0.5), (x) => stems.setSpeed(0.5 + x), Qs.magenta),
        ];
        return Row(children: [
          Container(
            width: 120,
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(border: Border(right: BorderSide(color: Qs.line))),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
              Text('Smart Controls', style: TextStyle(color: Qs.text, fontSize: 12, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(p.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.muted, fontSize: 11)),
              const SizedBox(height: 6),
              Row(children: [
                for (final s in Sequencer.speeds)
                  Padding(
                    padding: const EdgeInsets.only(right: 3),
                    child: MiniToggle(s == 0.5 ? '½' : '×${s.round()}', on: seq.speed.value == s, onTap: () => seq.setSpeed(s), color: Qs.purple),
                  ),
              ]),
            ]),
          ),
          Expanded(
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              children: [for (var i = 0; i < knobs.length; i++) QsAppear(index: i, child: knobs[i])],
            ),
          ),
        ]);
      }),
    );
  }
}

class _SmartKnob extends StatelessWidget {
  const _SmartKnob(this.label, this.value, this.x, this.onChanged, this.color);

  final String label;
  final String value;
  final double x;
  final ValueChanged<double> onChanged;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
        width: 84,
        margin: const EdgeInsets.symmetric(horizontal: 3, vertical: 10),
        decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.lineSoft)),
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          QsKnob(value: x.clamp(0.0, 1.0), onChanged: onChanged, size: 40, color: color),
          const SizedBox(height: 4),
          Text(label, style: TextStyle(color: Qs.muted, fontSize: 10.5)),
          Text(value, style: TextStyle(color: Qs.text, fontSize: 11, fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
      );
}

// ============================================================================== mixer (X)

/// Bottom: the kit's channels with the master, or the song's stems.
class MixerPane extends StatefulWidget {
  const MixerPane({super.key});

  @override
  State<MixerPane> createState() => _MixerPaneState();
}

class _MixerPaneState extends State<MixerPane> {
  /// null = follow the view (stems in the Stems view, the kit elsewhere).
  int? _mode;

  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    final seq = Sequencer.to;
    final stems = StemPlayer.to;
    return Container(
      color: Qs.bg,
      child: Obx(() {
        st.version.value;
        seq.version.value;
        stems.version.value;
        AudioEngine.to.step.value;
        stems.position.value;
        final song = stems.song.value;
        final mode = _mode ?? (Nav.tab.value == Nav.stems && song != null ? 1 : 0);
        final voices = st.voices.isNotEmpty && Nav.tab.value == Nav.studio ? st.voices : Sequencer.rowsOf(seq.pattern.value);

        final strips = <Widget>[];
        if (mode == 0) {
          for (final v in voices) {
            final ch = st.channels[v] ?? Channel(); // read without adding it while building
            strips.add(ChannelStrip(
              name: v.short,
              color: Qs.voice(v),
              volume: ch.volume,
              drive: ch.drive,
              level: drumLevel(v),
              muted: ch.muted,
              solo: ch.solo,
              selected: seq.selected.value == v,
              onSelect: () => seq.selectTrack(v),
              onVolume: (x) => st.setVolume(v, x),
              onDrive: (x) => st.setDrive(v, x),
              onMute: () => st.toggleMute(v),
              onSolo: () => st.toggleSolo(v),
            ));
          }
        } else if (song != null) {
          final total = stems.length.value.inMilliseconds;
          final at = total == 0 ? 0.0 : stems.position.value.inMilliseconds / total;
          for (var i = 0; i < song.stems.length; i++) {
            final s = song.stems[i];
            final peak = s.peaks.isEmpty ? 0.0 : s.peaks[(at * (s.peaks.length - 1)).round().clamp(0, s.peaks.length - 1)];
            final audible = song.stems.any((x) => x.solo) ? s.solo : !s.muted;
            strips.add(ChannelStrip(
              name: s.name[0].toUpperCase() + s.name.substring(1),
              color: Qs.stem(s.name),
              volume: s.volume,
              level: stems.playing.value && audible ? peak * s.volume / 0.8 : 0,
              muted: s.muted,
              solo: s.solo,
              onVolume: (x) => stems.setStemVolume(i, x),
              onMute: () => stems.toggleMute(i),
              onSolo: () => stems.toggleSolo(i),
            ));
          }
        }

        return Column(children: [
          PaneHeader(
            'Mixer',
            trailing: Segmented(
              items: const ['Kit', 'Stems'],
              index: mode,
              itemWidth: 56,
              onChanged: (i) => setState(() => _mode = i),
            ),
          ),
          Expanded(
            child: Row(children: [
              Expanded(
                child: strips.isEmpty
                    ? Center(
                        child: Text(mode == 1 ? 'Open a song in Stems to mix its parts.' : 'Add kit pieces to the pattern to see them here.',
                            style: TextStyle(color: Qs.faint, fontSize: 12)))
                    : ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.all(6),
                        itemCount: strips.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 4),
                        itemBuilder: (_, i) => QsAppear(index: i, child: strips[i]),
                      ),
              ),
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(border: Border(left: BorderSide(color: Qs.line))),
                child: mode == 0
                    ? ChannelStrip(
                        name: 'Stereo Out',
                        color: Qs.purple,
                        volume: st.masterVolume.value,
                        drive: st.masterDrive.value,
                        level: _masterLevel(),
                        onVolume: st.setMaster,
                        onDrive: st.setMasterDrive,
                      )
                    : ChannelStrip(
                        name: 'Output',
                        color: Qs.purple,
                        volume: AudioEngine.to.masterVolume.value * 0.8 / 0.9,
                        onVolume: (x) => AudioEngine.to.setMasterVolume((x * 0.9 / 0.8).clamp(0.0, 1.0)),
                      ),
              ),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ============================================================================== step editor (E)

/// Bottom: the current pattern as a compact step grid or as a drum roll (piano roll for drums).
class StepEditorPane extends StatefulWidget {
  const StepEditorPane({super.key});

  @override
  State<StepEditorPane> createState() => _StepEditorPaneState();
}

class _StepEditorPaneState extends State<StepEditorPane> {
  bool _roll = false;

  @override
  Widget build(BuildContext context) => Column(children: [
        Container(
          height: 26,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          color: Qs.raised,
          child: Row(children: [
            Segmented(items: const ['Steps', 'Drum roll'], index: _roll ? 1 : 0, itemWidth: 72, onChanged: (i) => setState(() => _roll = i == 1)),
          ]),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: QsMotion.d(220),
            child: _roll ? const DrumRoll(key: ValueKey('roll'), compact: true) : const _StepGrid(key: ValueKey('steps')),
          ),
        ),
      ]);
}

class _StepGrid extends StatelessWidget {
  const _StepGrid({super.key});

  @override
  Widget build(BuildContext context) {
    final seq = Sequencer.to;
    return Container(
      color: Qs.bg,
      child: Obx(() {
        seq.version.value;
        final playing = seq.playingThis;
        final step = playing ? AudioEngine.to.step.value : null;
        final p = seq.pattern.value;
        final rows = Sequencer.rowsOf(p);
        return Column(children: [
          PaneHeader(
            'Step Editor · ${p.name}',
            trailing: Row(mainAxisSize: MainAxisSize.min, children: [
              Text('${p.meter.label} · ${p.bars} bar${p.bars == 1 ? '' : 's'} · ${p.bpm.round()} BPM', style: TextStyle(color: Qs.faint, fontSize: 10.5)),
              const SizedBox(width: 8),
              QsIconButton(playing ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 22, iconSize: 15, active: playing, color: Qs.green, onPressed: seq.togglePlay),
              const SizedBox(width: 4),
              QsIconButton(Icons.open_in_full, size: 22, iconSize: 13, tooltip: 'Open in the Step Sequencer', onPressed: () => Nav.go(Nav.sequencer)),
            ]),
          ),
          Expanded(
            child: rows.isEmpty
                ? Center(child: Text('Add kit pieces from the Library.', style: TextStyle(color: Qs.faint, fontSize: 12)))
                : LayoutBuilder(builder: (context, c) {
                    const labelW = 74.0;
                    final n = max(1, p.totalSteps);
                    final cellW = (c.maxWidth - labelW - 12) / n;
                    final rowH = min(22.0, (c.maxHeight - 8) / rows.length);
                    return Padding(
                      padding: const EdgeInsets.fromLTRB(6, 4, 6, 4),
                      child: Stack(children: [
                        Column(children: [
                          for (final v in rows) _EditorRow(v: v, p: p, cellW: cellW, rowH: rowH, labelW: labelW, selected: seq.selected.value == v),
                        ]),
                        if (step != null)
                          AnimatedPositioned(
                            duration: QsMotion.d(60),
                            left: labelW + cellW * step,
                            top: 0,
                            width: max(2.0, cellW),
                            height: rowH * rows.length,
                            child: IgnorePointer(
                              child: Container(
                                decoration: BoxDecoration(
                                  color: Qs.text.withValues(alpha: 0.10),
                                  border: Border(left: BorderSide(color: Qs.yellow, width: 1.5)),
                                ),
                              ),
                            ),
                          ),
                      ]),
                    );
                  }),
          ),
        ]);
      }),
    );
  }
}

class _EditorRow extends StatelessWidget {
  const _EditorRow({required this.v, required this.p, required this.cellW, required this.rowH, required this.labelW, required this.selected});

  final DrumVoice v;
  final DrumPattern p;
  final double cellW;
  final double rowH;
  final double labelW;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final seq = Sequencer.to;
    final color = Qs.voice(v);
    return SizedBox(
      height: rowH,
      child: Row(children: [
        GestureDetector(
          onTap: () => seq.selectTrack(v),
          child: Container(
            width: labelW,
            padding: const EdgeInsets.only(left: 4, right: 6),
            color: selected ? color.withValues(alpha: 0.18) : Colors.transparent,
            child: Row(children: [
              Container(width: 3, height: rowH - 8, color: color),
              const SizedBox(width: 5),
              Expanded(
                child: Text(v.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: selected ? Qs.text : Qs.muted, fontSize: 10.5)),
              ),
            ]),
          ),
        ),
        for (var s = 0; s < p.totalSteps; s++)
          GestureDetector(
            onTap: () => seq.tap(v, s),
            child: Container(
              width: cellW,
              height: rowH,
              padding: EdgeInsets.fromLTRB(s % p.stepsPerBeat == 0 ? 1.5 : 0.5, 1, 0.5, 1),
              child: _Cell(vel: p.hit(v, s), color: color, beat: (s ~/ p.stepsPerBeat).isEven, bar: s % p.stepsPerBar == 0),
            ),
          ),
      ]),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.vel, required this.color, required this.beat, required this.bar});

  final int? vel;
  final Color color;
  final bool beat;
  final bool bar;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
        duration: QsMotion.d(140),
        curve: QsMotion.curve,
        decoration: BoxDecoration(
          color: vel == null ? (beat ? Qs.cell : Qs.cellAlt) : color.withValues(alpha: 0.35 + 0.65 * vel! / 127),
          borderRadius: BorderRadius.circular(2),
          border: bar ? Border(left: BorderSide(color: Qs.muted.withValues(alpha: 0.6))) : null,
        ),
      );
}

// ============================================================================== browser (O)

/// Right: the loop browser (grooves to audition and open) and your songs.
class BrowserPane extends StatefulWidget {
  const BrowserPane({super.key});

  @override
  State<BrowserPane> createState() => _BrowserPaneState();
}

class _BrowserPaneState extends State<BrowserPane> {
  int _tab = 0;
  String _q = '';
  String? _genre;

  List<Groove> get _grooves {
    final bySlug = <String, Groove>{for (final g in StarterGrooves.all) g.slug: g};
    for (final g in SyncService.to.grooves) {
      bySlug[g.slug] = g;
    }
    return bySlug.values.toList()..sort((a, b) => a.name.compareTo(b.name));
  }

  @override
  Widget build(BuildContext context) => Container(
        color: Qs.panel,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          PaneHeader(
            'Browser',
            trailing: Segmented(items: const ['Loops', 'Songs'], index: _tab, itemWidth: 52, onChanged: (i) => setState(() => _tab = i)),
          ),
          _Search(hint: _tab == 0 ? 'Search grooves' : 'Search songs', onChanged: (v) => setState(() => _q = v.trim().toLowerCase())),
          Expanded(
            child: AnimatedSwitcher(
              duration: QsMotion.d(220),
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(position: Tween(begin: const Offset(0.04, 0), end: Offset.zero).animate(a), child: child),
              ),
              child: _tab == 0 ? KeyedSubtree(key: const ValueKey('loops'), child: _loops()) : KeyedSubtree(key: const ValueKey('songs'), child: _songs()),
            ),
          ),
        ]),
      );

  Widget _loops() => Obx(() {
        SyncService.to.grooves.length;
        final player = Player.to;
        final playingId = player.isPlaying ? player.playingItem.value : '';
        final all = _grooves;
        final genres = {for (final g in all) g.genre}.toList()..sort();
        final list = all.where((g) => (_genre == null || g.genre == _genre) && (_q.isEmpty || '${g.name} ${g.genre}'.toLowerCase().contains(_q))).toList();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(
            height: 28,
            child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 8), children: [
              for (final g in [null, ...genres])
                Padding(
                  padding: const EdgeInsets.only(right: 4, bottom: 4),
                  child: QsPill(g ?? 'All', dense: true, selected: _genre == g, onTap: () => setState(() => _genre = g)),
                ),
            ]),
          ),
          Expanded(
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final g = list[i];
                final id = 'groove:${g.slug}';
                final on = playingId == id;
                return QsAppear(
                  index: min(i, 12),
                  child: _Row(
                    title: g.name,
                    subtitle: '${g.genre} · ${g.bpm.round()} BPM · ${g.difficulty}',
                    selected: on,
                    leading: QsPressable(
                      onTap: () => on ? player.stop() : player.playPattern(g.toPattern(), itemId: id, itemName: g.name),
                      child: SizedBox(width: 18, child: on ? const _Bars() : Icon(Icons.play_arrow_rounded, size: 17, color: Qs.muted)),
                    ),
                    trailing: Tooltip(
                      message: 'Open in the Step Sequencer',
                      child: QsPressable(
                        onTap: () {
                          Sequencer.to.open(g.toPattern());
                          Nav.go(Nav.sequencer);
                        },
                        child: Icon(Icons.north_east, size: 14, color: Qs.faint),
                      ),
                    ),
                    onTap: () => on ? player.stop() : player.playPattern(g.toPattern(), itemId: id, itemName: g.name),
                    onDoubleTap: () {
                      Sequencer.to.open(g.toPattern());
                      Nav.go(Nav.sequencer);
                    },
                  ),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('Click to audition · double-click to open', textAlign: TextAlign.center, style: TextStyle(color: Qs.faint, fontSize: 10.5)),
          ),
        ]);
      });

  Widget _songs() => Obx(() {
        final songs = StemsService.to.songs.where((s) => _q.isEmpty || s.title.toLowerCase().contains(_q)).toList();
        final current = StemPlayer.to.song.value?.id;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Expanded(
            child: songs.isEmpty
                ? Center(child: Padding(padding: const EdgeInsets.all(16), child: Text('No songs yet.', style: TextStyle(color: Qs.faint, fontSize: 12))))
                : ListView.builder(
                    itemCount: songs.length,
                    itemBuilder: (_, i) {
                      final s = songs[i];
                      return QsAppear(
                        index: min(i, 12),
                        child: _Row(
                          title: s.title,
                          subtitle: _songLine(s),
                          selected: s.id == current,
                          dim: !s.ready,
                          leading: Icon(s.status == 'failed' ? Icons.error_outline : (s.separating || !s.ready ? Icons.hourglass_top : Icons.call_split),
                              size: 15, color: s.status == 'failed' ? Qs.red : (s.separating || !s.ready ? Qs.muted : Qs.orange)),
                          onTap: s.ready ? () => _openSong(s) : null,
                          trailing: Tooltip(
                            message: 'Delete this song',
                            child: GestureDetector(
                              onTap: () async {
                                if (await confirmDeleteSong(context, s)) await StemsService.to.delete(s);
                              },
                              child: Icon(Icons.close_rounded, size: 13, color: Qs.faint),
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          Padding(
            padding: const EdgeInsets.all(8),
            child: QsButton('Separate a song', icon: Icons.add, height: 28, expand: true, onPressed: () => Nav.go(Nav.stems)),
          ),
        ]);
      });

  String _songLine(Song s) {
    if (!s.ready || s.separating || s.status == 'failed') return s.message ?? s.status;
    return [
      '${s.stems.length} stems',
      if (s.bpm != null) '${s.bpm!.round()} BPM',
      if (s.key != null && s.key!.isNotEmpty) s.key!,
    ].join(' · ');
  }

  Future<void> _openSong(Song s) async {
    await Player.to.stop();
    if (StemPlayer.to.song.value?.id != s.id) await StemPlayer.to.load(s);
    Nav.go(Nav.stems);
  }
}

/// Three little bars that dance while a loop plays.
class _Bars extends StatefulWidget {
  const _Bars();

  @override
  State<_Bars> createState() => _BarsState();
}

class _BarsState extends State<_Bars> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 900))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Row(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (var i = 0; i < 3; i++)
            Container(
              width: 3,
              height: 4 + 9 * (0.5 + 0.5 * sin((_c.value + i * 0.33) * 2 * pi)),
              margin: const EdgeInsets.symmetric(horizontal: 0.75),
              decoration: BoxDecoration(color: Qs.green, borderRadius: BorderRadius.circular(1)),
            ),
        ]),
      );
}
