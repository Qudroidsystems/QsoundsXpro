import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/audio_engine.dart';
import '../../audio/drum_voice.dart';
import '../../audio/pattern.dart';
import '../../controllers/sequencer.dart';
import '../../data/local_db.dart';
import '../../services/ai_service.dart';
import '../../services/cloud_api.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import '../../widgets/toast.dart';
import 'drum_roll.dart';

/// The step sequencer: coloured track tabs, edit modes, a grid of bars (height = velocity,
/// repeats, chance or pitch), the global bar with the pattern bank, and the transport with
/// the step buttons of the selected track.
class SequencerScreen extends StatelessWidget {
  const SequencerScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Qs.bg,
      padding: EdgeInsets.all(12),
      child: Container(
        decoration: BoxDecoration(color: Qs.panel, borderRadius: BorderRadius.circular(14), border: Border.all(color: Qs.line)),
        clipBehavior: Clip.antiAlias,
        child: Obx(() {
          Sequencer.to.version.value; // redraw on every edit
          // Not const: the parts must rebuild on every edit.
          return Column(children: [
            _Header(),
            _TrackTabs(),
            QsDock(id: 'seq.modes', axis: Axis.vertical, divider: false, child: _ModeTabs()),
            Expanded(child: _Grid()),
            QsDock(id: 'seq.global', axis: Axis.vertical, divider: false, end: true, child: _GlobalBar()),
            QsDock(id: 'seq.transport', axis: Axis.vertical, divider: false, end: true, child: _TransportBar()),
          ]);
        }),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------- header

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        // Sized by the room the header really has (inside the Pro window that is less than the window).
        final w = c.maxWidth;
        return _row(context, title: w >= 1120, volume: w >= 900, paging: w >= 700);
      });

  Widget _row(BuildContext context, {required bool title, required bool volume, required bool paging}) {
    final s = Sequencer.to;
    final p = s.pattern.value;
    return Container(
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(children: [
        if (title) ...[
          Text('SOUND ', style: TextStyle(color: Qs.text, fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
          Text('SEQUENCER', style: TextStyle(color: Qs.muted, fontSize: 20, fontWeight: FontWeight.w800, letterSpacing: 1.5)),
          SizedBox(width: 20),
        ],
        QsIconButton(Icons.undo, tooltip: 'Undo', onPressed: s.canUndo ? s.undo : null),
        SizedBox(width: 6),
        QsIconButton(Icons.redo, tooltip: 'Redo', onPressed: s.canRedo ? s.redo : null),
        SizedBox(width: 6),
        QsIconButton(Icons.piano_outlined, tooltip: 'Drum roll (piano roll for drums)', onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const DrumRollPage()))),
        SizedBox(width: 6),
        Obx(() => QsIconButton(Icons.fiber_manual_record, tooltip: 'Record from your kit or pads into this pattern', active: s.midiRec.value, color: Qs.red, onPressed: s.toggleMidiRec)),
        if (paging) ...[
          SizedBox(width: 12),
          QsIconButton(Icons.chevron_left, tooltip: 'Previous pattern', onPressed: () => s.selectSlot((s.slot.value + Sequencer.bankSize - 1) % Sequencer.bankSize)),
          SizedBox(width: 6),
          QsIconButton(Icons.chevron_right, tooltip: 'Next pattern', onPressed: () => s.selectSlot((s.slot.value + 1) % Sequencer.bankSize)),
        ],
        SizedBox(width: 8),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _rename(context),
            child: Container(
              height: 36,
              padding: EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.line)),
              child: Row(children: [
                Icon(Icons.edit, size: 15, color: Qs.muted),
                SizedBox(width: 10),
                Expanded(child: Text(p.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 15))),
                if (s.dirty.value) Icon(Icons.circle, size: 8, color: Qs.orange),
              ]),
            ),
          ),
        ),
        SizedBox(width: 8),
        QsIconButton(Icons.folder_open, tooltip: 'My patterns', onPressed: () => _openList(context)),
        SizedBox(width: 6),
        QsIconButton(Icons.casino_outlined, tooltip: 'Randomize all', onPressed: s.randomizeAll),
        SizedBox(width: 6),
        QsIconButton(Icons.auto_awesome, tooltip: 'AI groove: describe it, get a pattern', color: Qs.magenta, active: true, onPressed: () => _aiGroove(context)),
        SizedBox(width: 6),
        QsButton('Save', height: 36, onPressed: () async {
          await s.save();
          if (context.mounted) Toaster.show(context, 'Saved on this device');
        }),
        if (volume) ...[
          SizedBox(width: 16),
          Icon(Icons.volume_up, size: 18, color: Qs.muted),
          Obx(() => QsSlider(width: 130, value: AudioEngine.to.masterVolume.value, onChanged: AudioEngine.to.setMasterVolume)),
        ],
      ]),
    );
  }

  /// AI groove: "laid-back Afrobeat with ghost notes" → a new pattern in the next free bank slot.
  Future<void> _aiGroove(BuildContext context) async {
    final s = Sequencer.to;
    final prompt = TextEditingController();
    var bpm = s.pattern.value.bpm;
    var bars = 2;
    var busy = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (c) => StatefulBuilder(builder: (c, set) {
        Future<void> go() async {
          if (prompt.text.trim().length < 3) return;
          set(() {
            busy = true;
            error = null;
          });
          try {
            final p = await AiService.groove(prompt.text.trim(), bpm: bpm, bars: bars);
            final free = s.bank.indexWhere((x) => x == null);
            if (free >= 0) s.selectSlot(free);
            s.open(p);
            if (c.mounted) Navigator.pop(c);
          } on CloudError catch (e) {
            set(() => error = e.message);
          } finally {
            if (c.mounted) set(() => busy = false);
          }
        }

        return AlertDialog(
          title: Row(children: [Icon(Icons.auto_awesome, color: Qs.magenta), SizedBox(width: 10), Text('AI groove')]),
          content: SizedBox(
            width: 440,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              TextField(
                controller: prompt,
                autofocus: true,
                minLines: 2,
                maxLines: 4,
                decoration: InputDecoration(hintText: 'e.g. Laid-back Afrobeat with ghost notes on the snare and an open hat on the "and" of 4'),
              ),
              SizedBox(height: 14),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final idea in const ['Gospel 12/8 shuffle', 'Amapiano with log drum', 'Funk with ghost notes', 'Highlife with cowbell', 'Fast praise groove', 'Reggae one drop'])
                  QsPill(idea, dense: true, onTap: () => set(() => prompt.text = idea)),
              ]),
              SizedBox(height: 14),
              Row(children: [
                Text('Tempo', style: Qs.small),
                Expanded(child: QsSlider(value: bpm, min: 50, max: 200, onChanged: (v) => set(() => bpm = v.roundToDouble()))),
                Text('${bpm.round()} BPM', style: Qs.body),
              ]),
              Row(children: [
                Text('Length', style: Qs.small),
                SizedBox(width: 12),
                for (final b in const [1, 2, 4])
                  Padding(padding: EdgeInsets.only(right: 6), child: QsPill('$b bar${b == 1 ? '' : 's'}', dense: true, selected: bars == b, onTap: () => set(() => bars = b))),
              ]),
              if (error != null) Padding(padding: EdgeInsets.only(top: 10), child: Text(error!, style: TextStyle(color: Qs.red))),
            ]),
          ),
          actions: [
            TextButton(onPressed: busy ? null : () => Navigator.pop(c), child: Text('Cancel')),
            QsButton(busy ? 'Composing…' : 'Generate', icon: Icons.auto_awesome, color: Qs.magenta, onPressed: busy ? null : go),
          ],
        );
      }),
    );
  }

  Future<void> _rename(BuildContext context) async {
    final s = Sequencer.to;
    final t = TextEditingController(text: s.pattern.value.name);
    final name = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Pattern name'),
        content: TextField(controller: t, autofocus: true, onSubmitted: (v) => Navigator.pop(c, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, t.text), child: Text('Save')),
        ],
      ),
    );
    if (name != null) s.rename(name);
  }

  Future<void> _openList(BuildContext context) async {
    final s = Sequencer.to;
    final list = await LocalDb.instance.patterns();
    if (!context.mounted) return;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Qs.panel,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(c).height * 0.6,
          child: list.isEmpty
              ? Center(child: Text('No saved patterns yet. Press Save to keep one.', style: Qs.small))
              : ListView(children: [
                  Padding(padding: EdgeInsets.all(16), child: QsCaps('My patterns')),
                  for (final p in list)
                    ListTile(
                      title: Text(p.name, style: Qs.body),
                      subtitle: Text('${p.meter.label} · ${p.bpm.round()} BPM · ${p.bars} bar${p.bars == 1 ? '' : 's'}', style: Qs.small),
                      onTap: () {
                        Navigator.pop(c);
                        s.open(p);
                      },
                      trailing: IconButton(
                        icon: Icon(Icons.delete_outline, color: Qs.muted),
                        onPressed: () async {
                          Navigator.pop(c);
                          await s.delete(p.id);
                        },
                      ),
                    ),
                ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------- track tabs

class _TrackTabs extends StatelessWidget {
  const _TrackTabs();

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    final rows = Sequencer.rowsOf(s.pattern.value);
    return SizedBox(
      height: 46,
      child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.symmetric(horizontal: 12), children: [
        for (final v in rows)
          Padding(
            padding: EdgeInsets.only(right: 4),
            child: Obx(() {
              final on = s.selected.value == v;
              final c = Qs.voice(v);
              return Material(
                color: on ? c : Qs.raised,
                borderRadius: BorderRadius.circular(6),
                child: InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: () => s.selectTrack(v),
                  child: Container(
                    constraints: BoxConstraints(minWidth: 96),
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    alignment: Alignment.center,
                    child: Text(v.label.toUpperCase(),
                        style: TextStyle(color: on ? Color(0xFF16141F) : c, fontWeight: FontWeight.w700, letterSpacing: 1, fontSize: 13)),
                  ),
                ),
              );
            }),
          ),
        Padding(
          padding: EdgeInsets.only(right: 4),
          child: QsIconButton(Icons.add, size: 46, tooltip: 'Add a kit piece', onPressed: () => _addRow(context)),
        ),
      ]),
    );
  }

  Future<void> _addRow(BuildContext context) async {
    final s = Sequencer.to;
    final free = [for (final v in DrumVoice.kitVoices) if (!s.pattern.value.tracks.containsKey(v)) v];
    final v = await showModalBottomSheet<DrumVoice>(
      context: context,
      backgroundColor: Qs.panel,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(padding: EdgeInsets.all(16), child: QsCaps('Add a kit piece')),
          for (final f in free)
            ListTile(
              leading: Container(width: 14, height: 14, decoration: BoxDecoration(color: Qs.voice(f), borderRadius: BorderRadius.circular(3))),
              title: Text(f.label, style: Qs.body),
              onTap: () => Navigator.pop(c, f),
            ),
        ]),
      ),
    );
    if (v != null) s.addRow(v);
  }
}

// ---------------------------------------------------------------------------------------- modes

class _ModeTabs extends StatelessWidget {
  const _ModeTabs();

  static const _icons = {
    SeqMode.velocity: Icons.bar_chart,
    SeqMode.repeat: Icons.view_week_outlined,
    SeqMode.chance: Icons.casino_outlined,
    SeqMode.pitch: Icons.music_note,
  };

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    final wide = MediaQuery.sizeOf(context).width > 760;
    return Container(
      margin: EdgeInsets.fromLTRB(12, 8, 12, 0),
      height: 52,
      decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(8)),
      child: Row(children: [
        for (final m in SeqMode.values)
          Expanded(
            child: Obx(() {
              final on = s.mode.value == m;
              return InkWell(
                onTap: () {
                  s.mode.value = m;
                  s.version.value++;
                },
                child: Container(
                  decoration: BoxDecoration(
                    color: on ? Qs.field : Colors.transparent,
                    border: Border(bottom: BorderSide(color: on ? Qs.purple : Colors.transparent, width: 2)),
                  ),
                  alignment: Alignment.center,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(_icons[m], size: 20, color: on ? Qs.text : Qs.faint),
                    if (wide) ...[
                      SizedBox(width: 10),
                      Text(m.label.toUpperCase(), style: Qs.caps(color: on ? Qs.text : Qs.faint, size: 13)),
                    ],
                  ]),
                ),
              );
            }),
          ),
        if (wide)
          SizedBox(
            width: 260,
            child: Row(children: [
              SizedBox(width: 16),
              Text('Slop', style: Qs.caps(color: Qs.text, size: 12)),
              Expanded(child: Obx(() => QsSlider(value: s.slop.value, onChanged: s.setSlop, color: Qs.text))),
            ]),
          ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------- grid

class _Grid extends StatelessWidget {
  const _Grid();

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    final p = s.pattern.value;
    final rows = Sequencer.rowsOf(p);
    final wide = MediaQuery.sizeOf(context).width > 760;
    final headW = wide ? 300.0 : 150.0;

    return LayoutBuilder(builder: (context, box) {
      final avail = box.maxWidth - headW - 24;
      final cellW = (avail / p.totalSteps).clamp(26.0, 64.0);
      final gridW = cellW * p.totalSteps;
      final rowH = rows.isEmpty ? 60.0 : ((box.maxHeight - 16) / rows.length).clamp(44.0, 92.0);

      final cells = SizedBox(
        width: gridW,
        child: Stack(children: [
          Column(children: [
            for (final v in rows)
              SizedBox(
                height: rowH,
                child: Row(children: [
                  for (var st = 0; st < p.totalSteps; st++)
                    _Cell(voice: v, step: st, width: cellW, height: rowH, beatGap: st % p.stepsPerBeat == 0 && st > 0, barGap: st % p.stepsPerBar == 0 && st > 0),
                ]),
              ),
          ]),
          // The playhead: its own layer, so the grid is not rebuilt 60 times a second.
          Positioned.fill(
            child: IgnorePointer(
              child: Obx(() {
                final step = AudioEngine.to.step.value;
                if (!s.playingThis || step == null) return SizedBox.shrink();
                return Align(
                  alignment: Alignment.topLeft,
                  child: Container(
                    margin: EdgeInsets.only(left: step * cellW),
                    width: cellW,
                    color: Qs.text.withValues(alpha: 0.08),
                  ),
                );
              }),
            ),
          ),
        ]),
      );

      return SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: headW,
            child: Column(children: [for (final v in rows) _RowHead(voice: v, height: rowH, wide: wide)]),
          ),
          Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: cells)),
        ]),
      );
    });
  }
}

class _RowHead extends StatelessWidget {
  const _RowHead({required this.voice, required this.height, required this.wide});

  final DrumVoice voice;
  final double height;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    final p = s.pattern.value;
    final c = Qs.voice(voice);
    return GestureDetector(
      onTap: () => s.selectTrack(voice),
      onLongPress: () => _menu(context),
      child: Container(
        height: height,
        margin: EdgeInsets.only(bottom: 2),
        decoration: BoxDecoration(
          color: Qs.raised,
          border: Border(right: BorderSide(color: c, width: 3), bottom: BorderSide(color: Qs.bg, width: 2)),
        ),
        padding: EdgeInsets.symmetric(horizontal: 12),
        child: Row(children: [
          Expanded(
            child: Text(voice.label.toUpperCase(), overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontWeight: FontWeight.w600, letterSpacing: 0.8, fontSize: 14)),
          ),
          Obx(() => QsToggleBox('S', on: s.soloed.contains(voice), color: Qs.yellow, onTap: () => s.toggleSolo(voice), size: 24)),
          SizedBox(width: 4),
          Obx(() => QsToggleBox('M', on: s.muted.contains(voice), color: Qs.red, onTap: () => s.toggleMute(voice), size: 24)),
          if (wide) ...[
            SizedBox(width: 4),
            GestureDetector(
              onTap: () => s.randomizeRow(voice),
              child: Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(5), border: Border.all(color: Qs.line)),
                child: Icon(Icons.casino_outlined, size: 15, color: Qs.muted),
              ),
            ),
            SizedBox(width: 10),
            SizedBox(width: 30, child: Text('${p.totalSteps}', textAlign: TextAlign.center, style: TextStyle(color: Qs.muted, fontSize: 14))),
            SizedBox(width: 6),
            // Row level: drag up/down.
            GestureDetector(
              onVerticalDragUpdate: (d) => s.setRowVolume(voice, p.volumeOf(voice) - d.delta.dy / 200),
              onDoubleTap: () => s.setRowVolume(voice, 1),
              child: SizedBox(
                width: 46,
                child: Text('${(p.volumeOf(voice) * 100).round()}%', textAlign: TextAlign.right, style: TextStyle(color: Qs.muted, fontSize: 14)),
              ),
            ),
          ],
        ]),
      ),
    );
  }

  void _menu(BuildContext context) {
    final s = Sequencer.to;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Qs.panel,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(title: Text(voice.label, style: Qs.title)),
          ListTile(leading: Icon(Icons.casino_outlined), title: Text('Randomize this row'), onTap: () {
            Navigator.pop(c);
            s.randomizeRow(voice);
          }),
          ListTile(leading: Icon(Icons.clear_all), title: Text('Clear this row'), onTap: () {
            Navigator.pop(c);
            s.clearRow(voice);
          }),
          ListTile(leading: Icon(Icons.delete_outline), title: Text('Remove this row'), onTap: () {
            Navigator.pop(c);
            s.removeRow(voice);
          }),
        ]),
      ),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.voice, required this.step, required this.width, required this.height, required this.beatGap, required this.barGap});

  final DrumVoice voice;
  final int step;
  final double width;
  final double height;
  final bool beatGap;
  final bool barGap;

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    final bar = s.barOf(voice, step);
    final pitch = s.mode.value == SeqMode.pitch;
    final c = Qs.voice(voice);
    final faded = s.muted.contains(voice) || (s.soloed.isNotEmpty && !s.soloed.contains(voice));
    final color = faded ? c.withValues(alpha: 0.35) : c;
    final inner = height - 6;

    double frac(Offset local) => 1 - (local.dy - 3) / inner;

    return GestureDetector(
      onTap: () => s.tap(voice, step),
      onVerticalDragStart: (d) => s.setByFraction(voice, step, frac(d.localPosition), startOfDrag: true),
      onVerticalDragUpdate: (d) => s.setByFraction(voice, step, frac(d.localPosition)),
      child: Container(
        width: width,
        height: height,
        padding: EdgeInsets.only(left: barGap ? 4 : (beatGap ? 2.5 : 1), right: 1, top: 3, bottom: 3),
        child: Container(
          color: (step ~/ s.pattern.value.stepsPerBeat).isEven ? Qs.cell : Qs.cellAlt,
          alignment: Alignment.bottomCenter,
          child: bar == null
              ? null
              : pitch
                  // Pitch: a bar up or down from the middle line.
                  ? Stack(children: [
                      Positioned(
                        left: 0,
                        right: 0,
                        top: bar >= 0.5 ? inner * (1 - bar) : inner / 2,
                        height: (inner * (bar - 0.5).abs()).clamp(3.0, inner / 2),
                        child: Container(color: color),
                      ),
                      Positioned(left: 0, right: 0, top: inner / 2 - 0.5, height: 1, child: Container(color: color.withValues(alpha: 0.6))),
                    ])
                  : TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: bar.clamp(0.06, 1.0)),
                      duration: QsMotion.d(160),
                      curve: QsMotion.curve,
                      builder: (context, h, _) => FractionallySizedBox(heightFactor: h, widthFactor: 1, child: Container(color: color)),
                    ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------- global bar

class _GlobalBar extends StatelessWidget {
  const _GlobalBar();

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    final p = s.pattern.value;
    return Container(
      height: 56,
      margin: EdgeInsets.fromLTRB(12, 0, 12, 0),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: Qs.line))),
      child: ListView(scrollDirection: Axis.horizontal, children: [
        _label('Global'),
        _small(Icons.library_add_outlined, 'Add a kit piece', () => _TrackTabs()._addRow(context)),
        _small(Icons.close, 'Clear all', s.clearAll),
        if (p.bars > 1)
          _small(Icons.copy_all_outlined, 'Copy bar 1 to every bar', () {
            for (var b = 1; b < p.bars; b++) {
              s.copyBar(0, b);
            }
          }),
        SizedBox(width: 16),
        _label('Meter'),
        _Menu<String>(
          value: p.meter.label,
          items: {for (final m in Meter.presets) m.label: m.label},
          onChanged: (v) => s.setMeter(Meter.presets.firstWhere((m) => m.label == v)),
        ),
        SizedBox(width: 12),
        _label('Length'),
        _Menu<int>(value: p.bars, items: {1: '1 bar', 2: '2 bars', 4: '4 bars'}, onChanged: s.setBars),
        SizedBox(width: 12),
        if (p.stepsPerBeat.isEven) ...[
          _label('Swing'),
          SizedBox(width: 120, child: QsSlider(value: p.swing, max: 0.6, onChanged: s.setSwing)),
          SizedBox(width: 12),
        ],
        _label('Pattern bank'),
        for (var i = 0; i < Sequencer.bankSize; i++)
          Obx(() {
            final on = s.slot.value == i;
            final used = s.bank[i] != null;
            return GestureDetector(
              onTap: () => s.selectSlot(i),
              child: Container(
                width: 36,
                margin: EdgeInsets.symmetric(vertical: 10, horizontal: 1),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: on ? Qs.text : (used ? Qs.field : Qs.raised),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('${i + 1}', style: TextStyle(color: on ? Qs.bg : (used ? Qs.text : Qs.faint), fontWeight: FontWeight.w600)),
              ),
            );
          }),
        SizedBox(width: 16),
        _label('Randomize all'),
        _small(Icons.casino_outlined, 'Randomize all', s.randomizeAll),
        SizedBox(width: 16),
        _label('Speed'),
        for (final sp in Sequencer.speeds)
          Obx(() {
            final on = s.speed.value == sp;
            return GestureDetector(
              onTap: () => s.setSpeed(sp),
              child: Container(
                width: 46,
                margin: EdgeInsets.symmetric(vertical: 10, horizontal: 1),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: on ? Qs.text : Qs.raised, borderRadius: BorderRadius.circular(4)),
                child: Text(sp == 0.5 ? '1/2' : '×${sp.round()}', style: TextStyle(color: on ? Qs.bg : Qs.muted, fontWeight: FontWeight.w600)),
              ),
            );
          }),
      ]),
    );
  }

  Widget _label(String t) => Center(
        child: Padding(padding: EdgeInsets.only(right: 10), child: Text(t, style: TextStyle(color: Qs.muted, fontSize: 14))),
      );

  Widget _small(IconData i, String tip, VoidCallback onTap) => Center(
        child: Padding(padding: EdgeInsets.only(right: 6), child: QsIconButton(i, tooltip: tip, onPressed: onTap, size: 32, iconSize: 17)),
      );
}

class _Menu<T> extends StatelessWidget {
  const _Menu({required this.value, required this.items, required this.onChanged});

  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Center(child: QsDropdown<T>(value: value, items: items, onChanged: onChanged));
}

// ---------------------------------------------------------------------------------------- transport

class _TransportBar extends StatelessWidget {
  const _TransportBar();

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    final p = s.pattern.value;
    final v = s.selected.value;
    final row = p.tracks[v] ?? <int, int>{};
    final c = Qs.voice(v);
    return Container(
      height: 58,
      color: Qs.raised,
      padding: EdgeInsets.symmetric(horizontal: 12),
      child: Row(children: [
        Obx(() {
          final playing = s.playingThis;
          return QsIconButton(playing ? Icons.stop : Icons.play_arrow,
              size: 44, iconSize: 26, active: true, color: playing ? Qs.red : Qs.green, tooltip: playing ? 'Stop' : 'Play', onPressed: s.togglePlay);
        }),
        SizedBox(width: 8),
        Obx(() => QsIconButton(Icons.timer_outlined, size: 44, tooltip: 'Click', active: s.click.value, color: Qs.orange, onPressed: s.toggleClick)),
        SizedBox(width: 8),
        _BpmBox(bpm: p.bpm, speed: s.speed.value),
        SizedBox(width: 8),
        QsButton('EXPORT', icon: Icons.file_download_outlined, outlined: true, height: 44, onPressed: () async {
          try {
            final path = await s.exportWav();
            if (path != null && context.mounted) Toaster.show(context, 'Exported: $path');
          } catch (e) {
            if (context.mounted) Toaster.show(context, 'Could not export: $e');
          }
        }),
        SizedBox(width: 12),
        // Step buttons of the selected track: lit where it plays; the playhead shows on top.
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            final w = (box.maxWidth / p.totalSteps).clamp(22.0, 48.0);
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Obx(() {
                final step = s.playingThis ? AudioEngine.to.step.value : null;
                return Row(children: [
                  for (var i = 0; i < p.totalSteps; i++)
                    GestureDetector(
                      onTap: () {
                        s.mode.value = SeqMode.velocity;
                        s.tap(v, i);
                      },
                      child: Container(
                        width: w - 2,
                        height: 40,
                        margin: EdgeInsets.only(right: 2, left: i > 0 && i % p.stepsPerBeat == 0 ? 4 : 0),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: step == i ? Qs.text : (row.containsKey(i) ? c : Qs.field),
                          borderRadius: BorderRadius.circular(3),
                        ),
                        child: Text('${i + 1}',
                            style: TextStyle(color: step == i || row.containsKey(i) ? Qs.bg : Qs.muted, fontSize: 13, fontWeight: FontWeight.w600)),
                      ),
                    ),
                ]);
              }),
            );
          }),
        ),
      ]),
    );
  }
}

class _BpmBox extends StatelessWidget {
  const _BpmBox({required this.bpm, required this.speed});

  final double bpm;
  final double speed;

  @override
  Widget build(BuildContext context) {
    final s = Sequencer.to;
    return Container(
      height: 44,
      decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.line)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        IconButton(visualDensity: VisualDensity.compact, onPressed: () => s.setBpm(bpm - 1), icon: Icon(Icons.remove, size: 18, color: Qs.muted)),
        GestureDetector(
          onVerticalDragUpdate: (d) => s.setBpm(bpm - d.delta.dy / 3),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text('${(bpm * speed).round()}', style: TextStyle(color: Qs.text, fontSize: 17, fontWeight: FontWeight.w700)),
            Text('BPM', style: TextStyle(color: Qs.muted, fontSize: 9, letterSpacing: 1.2)),
          ]),
        ),
        IconButton(visualDensity: VisualDensity.compact, onPressed: () => s.setBpm(bpm + 1), icon: Icon(Icons.add, size: 18, color: Qs.muted)),
      ]),
    );
  }
}
