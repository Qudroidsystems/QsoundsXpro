import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/audio_engine.dart';
import '../../audio/drum_voice.dart';
import '../../audio/pattern.dart';
import '../../controllers/nav.dart';
import '../../controllers/player.dart';
import '../../controllers/sequencer.dart';
import '../../controllers/studio.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

/// The studio: the song's sections on a timeline, one track per kit piece with its clips,
/// a mixer below and an inspector on the right. Patterns come from the sequencer's bank.
class StudioScreen extends StatelessWidget {
  const StudioScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w > 1200;
    final medium = w > 760;
    return Container(
      color: Qs.bg,
      child: Obx(() {
        Studio.to.version.value;
        Sequencer.to.version.value; // patterns edited in the sequencer show here too
        return Column(children: [
          _Toolbar(),
          Divider(height: 1, color: Qs.line),
          Expanded(
            child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              if (wide) QsDock(id: 'studio.browser', child: SizedBox(width: 250, child: _PatternBrowser())),
              Expanded(
                child: Column(children: [
                  Expanded(flex: 5, child: _Arrangement()),
                  QsDock(id: 'studio.mixer', axis: Axis.vertical, end: true, child: SizedBox(height: medium ? 330 : 280, child: _Mixer())),
                ]),
              ),
              if (medium) QsDock(id: 'studio.inspector', end: true, child: SizedBox(width: wide ? 300 : 250, child: _Inspector())),
            ]),
          ),
        ]);
      }),
    );
  }
}

// ---------------------------------------------------------------------------------------- toolbar

class _Toolbar extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    return Container(
      height: 64,
      color: Qs.panel,
      padding: EdgeInsets.symmetric(horizontal: 14),
      child: Row(children: [
        Text('STUDIO', style: TextStyle(color: Qs.text, fontWeight: FontWeight.w800, letterSpacing: 1.5, fontSize: 16)),
        SizedBox(width: 18),
        QsIconButton(Icons.skip_previous_rounded, tooltip: 'Back to the start', onPressed: () async {
          if (st.playing) {
            await Player.to.stop();
            await st.togglePlay();
          }
        }),
        SizedBox(width: 6),
        Obx(() {
          AudioEngine.to.playing.value;
          final on = st.playing;
          return QsIconButton(on ? Icons.stop_rounded : Icons.play_arrow_rounded, size: 42, iconSize: 26, active: true, color: on ? Qs.red : Qs.cyan, tooltip: on ? 'Stop' : 'Play the song', onPressed: st.togglePlay);
        }),
        SizedBox(width: 14),
        // Position: bar . beat . 16th
        Container(
          height: 44,
          padding: EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(color: Qs.bg, borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.line)),
          alignment: Alignment.center,
          child: Obx(() {
            final pos = st.playing ? st.position(AudioEngine.to.step.value) : null;
            final txt = pos == null ? '001.1.1' : '${(pos.$1 + 1).toString().padLeft(3, '0')}.${pos.$2 ~/ 4 + 1}.${pos.$2 % 4 + 1}';
            return Text(txt, style: TextStyle(color: Qs.text, fontSize: 22, fontWeight: FontWeight.w300, letterSpacing: 2, fontFeatures: [FontFeature.tabularFigures()]));
          }),
        ),
        SizedBox(width: 10),
        Container(
          height: 44,
          decoration: BoxDecoration(color: Qs.bg, borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.line)),
          child: Row(children: [
            IconButton(visualDensity: VisualDensity.compact, onPressed: () => st.setBpm(st.bpm.value - 1), icon: Icon(Icons.remove, size: 16, color: Qs.muted)),
            GestureDetector(
              onVerticalDragUpdate: (d) => st.setBpm(st.bpm.value - d.delta.dy / 3),
              child: Text(st.bpm.value.toStringAsFixed(2), style: TextStyle(color: Qs.text, fontSize: 16, fontFeatures: [FontFeature.tabularFigures()])),
            ),
            IconButton(visualDensity: VisualDensity.compact, onPressed: () => st.setBpm(st.bpm.value + 1), icon: Icon(Icons.add, size: 16, color: Qs.muted)),
            Text('4/4  ', style: TextStyle(color: Qs.text, fontSize: 16)),
          ]),
        ),
        Spacer(),
        Text('${st.totalBars} bars · ${_len(st)}', style: Qs.small),
        SizedBox(width: 14),
        QsButton('Edit patterns', icon: Icons.grid_on, outlined: true, onPressed: () => Nav.go(Nav.sequencer)),
      ]),
    );
  }

  static String _len(Studio st) {
    final secs = st.totalBars * 4 * 60 / st.bpm.value;
    return '${secs ~/ 60}:${(secs % 60).round().toString().padLeft(2, '0')}';
  }
}

// ---------------------------------------------------------------------------------------- browser

class _PatternBrowser extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final seq = Sequencer.to;
    final st = Studio.to;
    return Container(
      color: Qs.panel,
      child: ListView(padding: EdgeInsets.all(14), children: [
        QsCaps('Pattern bank', padding: EdgeInsets.only(bottom: 10)),
        for (var i = 0; i < Sequencer.bankSize; i++)
          Obx(() {
            final p = st.patternIn(i);
            final empty = p.isEmpty;
            final playingIt = Player.to.playingItem.value == 'studio-slot-$i' && Player.to.kind.value != null;
            return Container(
              margin: EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(8), border: Border.all(color: seq.slot.value == i ? Qs.purple : Qs.line)),
              child: ListTile(
                dense: true,
                leading: Container(
                  width: 30,
                  height: 30,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: empty ? Qs.field : Qs.purpleWash, borderRadius: BorderRadius.circular(6)),
                  child: Text('${i + 1}', style: TextStyle(color: empty ? Qs.faint : Qs.text, fontWeight: FontWeight.w700)),
                ),
                title: Text(empty ? 'Empty' : p.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: empty ? Qs.faint : Qs.text, fontSize: 13.5)),
                subtitle: empty ? null : Text('${p.meter.label} · ${p.bars} bar${p.bars == 1 ? '' : 's'}', style: Qs.small),
                trailing: empty
                    ? null
                    : IconButton(
                        icon: Icon(playingIt ? Icons.stop : Icons.play_arrow, color: Qs.muted, size: 20),
                        onPressed: () => playingIt ? Player.to.stop() : Player.to.playPattern(p.copy()..bpm = st.bpm.value, countInBars: 0, itemId: 'studio-slot-$i', itemName: p.name),
                      ),
                onTap: () {
                  final sel = st.selected.value;
                  if (sel != null) st.updateSection(sel, slot: i);
                },
              ),
            );
          }),
        SizedBox(height: 8),
        Text('Select a section, then tap a pattern to put it there.', style: Qs.small),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------- arrangement

class _Arrangement extends StatelessWidget {
  static const headW = 170.0;

  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    final voices = st.voices;
    final total = max(1, st.totalBars);
    return LayoutBuilder(builder: (context, box) {
      final barW = ((box.maxWidth - headW - 24) / total).clamp(10.0, 60.0);
      final laneW = barW * total;
      final rowH = voices.isEmpty ? 60.0 : ((box.maxHeight - 90) / voices.length).clamp(44.0, 70.0);

      Widget sectionsRow() => Row(children: [
            for (var i = 0; i < st.sections.length; i++)
              GestureDetector(
                onTap: () => st.select(st.selected.value == i ? null : i),
                child: Container(
                  width: barW * st.sections[i].bars,
                  height: 30,
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  alignment: Alignment.centerLeft,
                  decoration: BoxDecoration(
                    color: st.selected.value == i ? Qs.purpleWash : Qs.raised,
                    border: Border(left: BorderSide(color: Qs.line, width: 1), bottom: BorderSide(color: st.selected.value == i ? Qs.purple : Qs.line, width: 2)),
                  ),
                  child: Text(st.sections[i].name.toUpperCase(), overflow: TextOverflow.clip, maxLines: 1, style: Qs.caps(color: Qs.text, size: 12)),
                ),
              ),
          ]);

      Widget ruler() => SizedBox(
            height: 24,
            child: Stack(children: [
              for (var b = 0; b < total; b += max(1, (40 / barW).ceil()))
                Positioned(left: b * barW + 3, top: 4, child: Text('${b + 1}', style: TextStyle(color: Qs.muted, fontSize: 11))),
            ]),
          );

      final lanes = SizedBox(
        width: laneW,
        child: Stack(children: [
          Column(children: [
            ruler(),
            sectionsRow(),
            for (final v in voices)
              Container(
                height: rowH,
                decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Qs.lineSoft))),
                child: Row(children: [
                  for (var i = 0; i < st.sections.length; i++)
                    Container(
                      width: barW * st.sections[i].bars,
                      height: rowH,
                      padding: EdgeInsets.symmetric(vertical: 6, horizontal: 1),
                      child: CustomPaint(painter: _ClipPainter(st.patternIn(st.sections[i].slot), v, st.sections[i].bars, Qs.voice(v), st.audible(v))),
                    ),
                ]),
              ),
          ]),
          // Playhead
          Positioned.fill(
            child: IgnorePointer(
              child: Obx(() {
                final step = AudioEngine.to.step.value;
                if (!st.playing || step == null) return SizedBox.shrink();
                final x = step / Studio.timelineStepsPerBar * barW;
                return Align(alignment: Alignment.topLeft, child: Container(margin: EdgeInsets.only(left: x), width: 1.5, color: Qs.cyan));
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
            child: Column(children: [
              SizedBox(height: 24),
              SizedBox(
                height: 30,
                child: Row(children: [
                  QsIconButton(Icons.add, size: 28, iconSize: 16, tooltip: 'Add a section', onPressed: st.addSection),
                  SizedBox(width: 8),
                  Text('Sections', style: Qs.small),
                ]),
              ),
              for (final v in voices) _TrackHead(voice: v, height: rowH),
              if (voices.isEmpty)
                Padding(padding: EdgeInsets.only(top: 20), child: Text('Make a pattern in the sequencer to fill the tracks.', style: Qs.small)),
            ]),
          ),
          Expanded(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: lanes)),
        ]),
      );
    });
  }
}

class _TrackHead extends StatelessWidget {
  const _TrackHead({required this.voice, required this.height});

  final DrumVoice voice;
  final double height;

  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    final ch = st.channel(voice);
    final c = Qs.voice(voice);
    return Container(
      height: height,
      decoration: BoxDecoration(color: Qs.panel, border: Border(left: BorderSide(color: c, width: 3), bottom: BorderSide(color: Qs.lineSoft))),
      padding: EdgeInsets.symmetric(horizontal: 10),
      child: Row(children: [
        Expanded(child: Text(voice.label, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 13.5))),
        QsToggleBox('M', on: ch.muted, color: Qs.red, size: 24, onTap: () => st.toggleMute(voice)),
        SizedBox(width: 4),
        QsToggleBox('S', on: ch.solo, color: Qs.yellow, size: 24, onTap: () => st.toggleSolo(voice)),
      ]),
    );
  }
}

/// A clip: the kit piece's hits across a section, the pattern repeated.
class _ClipPainter extends CustomPainter {
  _ClipPainter(this.p, this.v, this.bars, this.color, this.on);

  final DrumPattern p;
  final DrumVoice v;
  final int bars;
  final Color color;
  final bool on;

  @override
  void paint(Canvas canvas, Size s) {
    final hits = p.tracks[v];
    final bg = Paint()..color = color.withValues(alpha: on ? 0.14 : 0.05);
    canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, Radius.circular(4)), bg);
    if (hits == null || hits.isEmpty) return;
    final paint = Paint()..color = color.withValues(alpha: on ? 0.95 : 0.3);
    final stepsTotal = bars * p.stepsPerBar;
    final stepW = s.width / stepsTotal;
    for (var b = 0; b < bars; b++) {
      final barInPattern = b % max(1, p.bars);
      hits.forEach((step, vel) {
        if (step ~/ p.stepsPerBar != barInPattern) return;
        final x = (b * p.stepsPerBar + step % p.stepsPerBar) * stepW;
        final h = s.height * (0.25 + 0.75 * vel / 127);
        canvas.drawRect(Rect.fromLTWH(x, (s.height - h) / 2, max(1.0, stepW * 0.6), h), paint);
      });
    }
  }

  @override
  bool shouldRepaint(_ClipPainter o) => true;
}

// ---------------------------------------------------------------------------------------- mixer

class _Mixer extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    final voices = st.voices;
    return Container(
      color: Qs.panel,
      child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.all(8), children: [
        for (final v in voices) _Strip(voice: v),
        _MasterStrip(),
      ]),
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({required this.voice});

  final DrumVoice voice;

  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    final ch = st.channel(voice);
    final c = Qs.voice(voice);
    return Container(
      width: 112,
      margin: EdgeInsets.only(right: 6),
      decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(8), border: Border(top: BorderSide(color: c, width: 3))),
      padding: EdgeInsets.fromLTRB(8, 10, 8, 8),
      child: Column(children: [
        Text(voice.label, overflow: TextOverflow.ellipsis, style: TextStyle(color: c, fontWeight: FontWeight.w600, fontSize: 13)),
        SizedBox(height: 8),
        QsKnob(value: ch.drive, color: c, label: 'Drive', onChanged: (x) => st.setDrive(voice, x)),
        SizedBox(height: 6),
        Expanded(
          child: Obx(() {
            final step = AudioEngine.to.step.value;
            final level = st.playing && step != null ? st.hitLevel(voice, step) : 0.0;
            return LayoutBuilder(builder: (context, box) => QsFader(value: ch.volume, level: level, color: c, height: box.maxHeight, onChanged: (x) => st.setVolume(voice, x)));
          }),
        ),
        SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(color: Qs.bg, borderRadius: BorderRadius.circular(4)),
          child: Text(QsFader.db(ch.volume), textAlign: TextAlign.center, style: TextStyle(color: Qs.text, fontSize: 12)),
        ),
        SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
          QsToggleBox('S', on: ch.solo, color: Qs.yellow, onTap: () => st.toggleSolo(voice)),
          QsToggleBox('M', on: ch.muted, color: Qs.red, onTap: () => st.toggleMute(voice)),
        ]),
      ]),
    );
  }
}

class _MasterStrip extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    return Container(
      width: 120,
      decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(8), border: Border(top: BorderSide(color: Qs.cyan, width: 3))),
      padding: EdgeInsets.fromLTRB(8, 10, 8, 8),
      child: Column(children: [
        Text('Master', style: TextStyle(color: Qs.cyan, fontWeight: FontWeight.w700, fontSize: 13)),
        SizedBox(height: 8),
        QsKnob(value: st.masterDrive.value, label: 'Saturate', onChanged: st.setMasterDrive),
        SizedBox(height: 6),
        Expanded(
          child: Obx(() {
            final step = AudioEngine.to.step.value;
            var level = 0.0;
            if (st.playing && step != null) {
              for (final v in st.voices) {
                level = max(level, st.hitLevel(v, step));
              }
            }
            return LayoutBuilder(builder: (context, box) => QsFader(value: st.masterVolume.value, level: level * st.masterVolume.value / 0.85, height: box.maxHeight, onChanged: st.setMaster));
          }),
        ),
        SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: EdgeInsets.symmetric(vertical: 4),
          decoration: BoxDecoration(color: Qs.bg, borderRadius: BorderRadius.circular(4)),
          child: Text(QsFader.db(st.masterVolume.value * 0.8 / 0.85), textAlign: TextAlign.center, style: TextStyle(color: Qs.text, fontSize: 12)),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------------- inspector

class _Inspector extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final st = Studio.to;
    final i = st.selected.value;
    Widget kv(String k, String v) => Padding(
          padding: EdgeInsets.symmetric(vertical: 6),
          child: Row(children: [Text(k, style: Qs.small), Spacer(), Text(v, style: TextStyle(color: Qs.text, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]))]),
        );
    return Container(
      color: Qs.panel,
      child: ListView(padding: EdgeInsets.all(16), children: [
        Row(children: [
          Text('Inspector', style: Qs.caps(color: Qs.cyan, size: 12.5)),
        ]),
        SizedBox(height: 14),
        if (i == null || i >= st.sections.length) ...[
          Text('No selection', style: Qs.small),
          SizedBox(height: 4),
          Text('Tap a section on the timeline to edit it.', style: Qs.small),
          SizedBox(height: 18),
          QsCaps('Song'),
          kv('Sections', '${st.sections.length}'),
          kv('Length', '${st.totalBars} bars'),
          kv('Tempo', '${st.bpm.value.round()} BPM'),
          kv('Tracks', '${st.voices.length}'),
        ] else
          ..._section(context, st, i, kv),
        SizedBox(height: 22),
        QsCaps('Master'),
        SizedBox(height: 8),
        Row(children: [
          Text('Level', style: Qs.small),
          Expanded(child: QsSlider(value: st.masterVolume.value, onChanged: st.setMaster, color: Qs.cyan)),
        ]),
        Row(children: [
          Text('Saturate', style: Qs.small),
          Expanded(child: QsSlider(value: st.masterDrive.value, onChanged: st.setMasterDrive, color: Qs.orange)),
        ]),
      ]),
    );
  }

  List<Widget> _section(BuildContext context, Studio st, int i, Widget Function(String, String) kv) {
    final s = st.sections[i];
    final start = st.starts[i];
    return [
      QsCaps('Section'),
      SizedBox(height: 8),
      QsDropdown<String>(
        value: Studio.sectionNames.contains(s.name) ? s.name : '',
        label: s.name,
        items: {for (final n in Studio.sectionNames) n: n},
        onChanged: (v) => st.updateSection(i, name: v),
      ),
      SizedBox(height: 10),
      kv('Start', '${(start + 1).toString().padLeft(3, '0')}.1.1'),
      kv('End', '${(start + s.bars + 1).toString().padLeft(3, '0')}.1.1'),
      Row(children: [
        Text('Length', style: Qs.small),
        Spacer(),
        IconButton(onPressed: s.bars > 1 ? () => st.updateSection(i, bars: s.bars - (s.bars > 4 ? 4 : 1)) : null, icon: Icon(Icons.remove, size: 18, color: Qs.muted)),
        Text('${s.bars} bars', style: TextStyle(color: Qs.text)),
        IconButton(onPressed: () => st.updateSection(i, bars: s.bars + (s.bars >= 4 ? 4 : 1)), icon: Icon(Icons.add, size: 18, color: Qs.muted)),
      ]),
      SizedBox(height: 6),
      Text('Pattern', style: Qs.small),
      SizedBox(height: 6),
      QsDropdown<int>(
        value: s.slot,
        items: {for (var k = 0; k < Sequencer.bankSize; k++) k: '${k + 1} · ${st.patternIn(k).isEmpty ? 'Empty' : st.patternIn(k).name}'},
        onChanged: (v) => st.updateSection(i, slot: v),
      ),
      SizedBox(height: 12),
      Wrap(spacing: 8, runSpacing: 8, children: [
        QsIconButton(Icons.arrow_back, tooltip: 'Move earlier', onPressed: i > 0 ? () => st.moveSection(i, -1) : null),
        QsIconButton(Icons.arrow_forward, tooltip: 'Move later', onPressed: i < st.sections.length - 1 ? () => st.moveSection(i, 1) : null),
        QsIconButton(Icons.edit, tooltip: 'Edit this pattern in the sequencer', onPressed: () {
          Sequencer.to.selectSlot(s.slot);
          Nav.go(Nav.sequencer);
        }),
        QsIconButton(Icons.delete_outline, tooltip: 'Remove section', onPressed: st.sections.length > 1 ? () => st.removeSection(i) : null),
      ]),
    ];
  }
}
