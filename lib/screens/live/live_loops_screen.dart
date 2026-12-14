import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../audio/audio_engine.dart';
import '../../audio/stem_player.dart';
import '../../audio/keys/keys_service.dart';
import '../../controllers/live_loops.dart';
import '../../controllers/player.dart';
import '../../controllers/sequencer.dart';
import '../../data/grooves.dart';
import '../../services/midi_input.dart';
import '../../services/stems_service.dart';
import '../../services/sync_service.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

/// Live Loops: a grid of grooves and song sections to launch live, like a pad controller.
/// Rows are lanes (drums, song), columns are scenes. Launches wait for the bar line.
class LiveLoopsScreen extends StatelessWidget {
  const LiveLoopsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final ll = LiveLoops.to;
    return QsKeys(
      // 1–8 launch scenes; 0 stops everything.
      onKey: (node, e) {
        if (e is! KeyDownEvent) return KeyEventResult.ignored;
        final k = e.logicalKey;
        if (k == LogicalKeyboardKey.digit0) {
          ll.stopAll();
          return KeyEventResult.handled;
        }
        final d = k.keyId - LogicalKeyboardKey.digit1.keyId;
        if (d >= 0 && d < LiveLoops.columns && !HardwareKeyboard.instance.isMetaPressed && !HardwareKeyboard.instance.isControlPressed) {
          ll.launchScene(d);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Container(
        color: Qs.bg,
        child: Column(children: [
          const _Header(),
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              const laneW = 96.0;
              final cellW = max(92.0, (box.maxWidth - laneW - 24) / LiveLoops.columns);
              final cellH = min(150.0, max(96.0, (box.maxHeight - 60) / LiveLoops.lanes - 8));
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Obx(() {
                  ll.version.value;
                  ll.playing.toList();
                  ll.queued.toList();
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      const SizedBox(width: laneW),
                      for (var c = 0; c < LiveLoops.columns; c++) _SceneHeader(col: c, width: cellW),
                    ]),
                    const SizedBox(height: 6),
                    for (var l = 0; l < LiveLoops.lanes; l++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(children: [
                          _LaneHeader(lane: l, width: laneW, height: cellH),
                          for (var c = 0; c < LiveLoops.columns; c++)
                            QsAppear(index: l * LiveLoops.columns + c, child: _Cell(lane: l, col: c, width: cellW, height: cellH)),
                        ]),
                      ),
                  ]);
                }),
              );
            }),
          ),
        ]),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header();

  @override
  Widget build(BuildContext context) {
    final ll = LiveLoops.to;
    final midi = MidiInput.to;
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line))),
      child: Row(children: [
        Icon(Icons.apps_rounded, size: 18, color: Qs.purple),
        const SizedBox(width: 8),
        Text('Live Loops', style: TextStyle(color: Qs.text, fontSize: 15, fontWeight: FontWeight.w700)),
        const SizedBox(width: 14),
        Text('Keys 1–8 launch a scene · 0 stops', style: TextStyle(color: Qs.faint, fontSize: 11)),
        const Spacer(),
        Text('Launch on', style: TextStyle(color: Qs.muted, fontSize: 12)),
        const SizedBox(width: 8),
        Obx(() => QsDropdown<String>(
              value: ll.quantize.value,
              items: const {'bar': 'Next bar', '2bars': 'Every 2 bars', 'beat': 'Next beat', 'now': 'Straight away'},
              onChanged: ll.setQuantize,
            )),
        const SizedBox(width: 10),
        Obx(() => Tooltip(
              message: 'Pads on a MIDI controller launch cells (notes 36–51)',
              child: QsPill('MIDI pads launch', icon: Icons.piano, dense: true, selected: midi.target.value == 'loops', onTap: () => midi.setTarget(midi.target.value == 'loops' ? 'drums' : 'loops')),
            )),
        const SizedBox(width: 10),
        QsButton('Stop all', icon: Icons.stop_rounded, height: 30, outlined: true, onPressed: ll.stopAll),
      ]),
    );
  }
}

class _SceneHeader extends StatelessWidget {
  const _SceneHeader({required this.col, required this.width});

  final int col;
  final double width;

  @override
  Widget build(BuildContext context) {
    final ll = LiveLoops.to;
    final on = List.generate(LiveLoops.lanes, (l) => ll.playing[l] == col).any((x) => x);
    return SizedBox(
      width: width,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 3),
        child: QsPressable(
          onTap: () => ll.launchScene(col),
          onLongPress: () => _rename(context),
          child: AnimatedContainer(
            duration: QsMotion.d(200),
            height: 30,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: on ? Qs.green.withValues(alpha: 0.18) : Qs.panel,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: on ? Qs.green : Qs.line),
            ),
            child: Row(children: [
              Icon(Icons.play_arrow_rounded, size: 15, color: on ? Qs.green : Qs.muted),
              const SizedBox(width: 4),
              Expanded(child: Text(ll.sceneNames[col], overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 11.5, fontWeight: FontWeight.w600))),
              if (ll.sceneKeys[col] != null) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.piano, size: 12, color: Qs.purple)),
              Text('${col + 1}', style: TextStyle(color: Qs.faint, fontSize: 10)),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _rename(BuildContext context) async {
    final ll = LiveLoops.to;
    final box = context.findRenderObject() as RenderBox;
    final pos = box.localToGlobal(Offset(0, box.size.height));
    final sets = KeysService.to.sets.map((s) => s.name).toList();
    final v = await showMenu<String>(
      context: context,
      color: Qs.raised,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx + 1, pos.dy + 1),
      items: [
        const PopupMenuItem(value: '#rename', child: Text('Rename')),
        const PopupMenuDivider(),
        PopupMenuItem(value: '#none', child: Text(ll.sceneKeys[col] == null ? '✓ Keys: no change' : 'Keys: no change')),
        for (final s in sets) PopupMenuItem(value: s, child: Text('${ll.sceneKeys[col] == s ? '✓ ' : ''}Keys: $s')),
        if (sets.isEmpty) const PopupMenuItem(enabled: false, value: '', child: Text('Save keyboard sets in Keys to switch them here')),
      ],
    );
    if (!context.mounted || v == null || v.isEmpty) return;
    if (v == '#rename') {
      final name = await _askText(context, 'Scene name', ll.sceneNames[col]);
      if (name != null) ll.renameScene(col, name);
    } else {
      ll.setSceneKeys(col, v == '#none' ? null : v);
    }
  }
}

class _LaneHeader extends StatelessWidget {
  const _LaneHeader({required this.lane, required this.width, required this.height});

  final int lane;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final ll = LiveLoops.to;
    final on = ll.playing[lane] >= 0;
    final color = lane == 0 ? Qs.orange : Qs.cyan;
    return Container(
      width: width - 6,
      height: height,
      margin: const EdgeInsets.only(right: 6),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: Qs.panel, borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: color, width: 3))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(lane == 0 ? Icons.grid_on : Icons.call_split, size: 18, color: color),
        const SizedBox(height: 4),
        Text(LiveLoops.laneNames[lane], style: TextStyle(color: Qs.text, fontSize: 13, fontWeight: FontWeight.w700)),
        const Spacer(),
        QsIconButton(Icons.stop_rounded, size: 26, iconSize: 15, active: on, color: Qs.red, tooltip: 'Stop this lane', onPressed: () => ll.stopLane(lane)),
      ]),
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.lane, required this.col, required this.width, required this.height});

  final int lane;
  final int col;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final ll = LiveLoops.to;
    final cell = ll.cells[lane][col];
    final playing = ll.playing[lane] == col;
    final queued = ll.queued[lane] == col;
    final color = lane == 0 ? Qs.orange : Qs.cyan;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: GestureDetector(
        onSecondaryTapDown: cell == null ? null : (d) => _menu(context, d.globalPosition),
        child: QsPressable(
          onTap: cell == null ? () => _assign(context) : () => ll.tap(lane, col),
          onLongPress: cell == null ? null : () => _menu(context, null),
          child: _Blinking(
            on: queued,
            builder: (blink) => AnimatedContainer(
              duration: QsMotion.d(220),
              curve: QsMotion.curve,
              width: width - 6,
              height: height,
              decoration: BoxDecoration(
                color: cell == null ? Qs.panel.withValues(alpha: 0.5) : (playing ? color.withValues(alpha: 0.28) : color.withValues(alpha: 0.12)),
                borderRadius: BorderRadius.circular(9),
                border: Border.all(
                  color: queued ? color.withValues(alpha: 0.4 + 0.6 * blink) : (playing ? color : (cell == null ? Qs.lineSoft : color.withValues(alpha: 0.35))),
                  width: playing || queued ? 2 : 1,
                ),
                boxShadow: playing ? [BoxShadow(color: color.withValues(alpha: 0.3), blurRadius: 14)] : null,
              ),
              child: cell == null
                  ? Center(child: Icon(Icons.add, size: 20, color: Qs.faint))
                  : Padding(
                      padding: const EdgeInsets.all(9),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          AnimatedSwitcher(
                            duration: QsMotion.d(180),
                            child: Icon(playing ? Icons.graphic_eq : (cell.isPattern ? Icons.grid_on : Icons.call_split),
                                key: ValueKey(playing), size: 15, color: playing ? color : Qs.muted),
                          ),
                          const Spacer(),
                          if (cell.repeats > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                              decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(4)),
                              child: Text('×${cell.repeats} →', style: TextStyle(color: Qs.muted, fontSize: 9.5)),
                            ),
                        ]),
                        const SizedBox(height: 6),
                        Text(cell.name, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 12.5, fontWeight: FontWeight.w600, height: 1.2)),
                        const Spacer(),
                        Text(_detail(cell), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.faint, fontSize: 10.5)),
                        const SizedBox(height: 5),
                        if (playing) _Progress(lane: lane, cell: cell, color: color) else const SizedBox(height: 3),
                      ]),
                    ),
            ),
          ),
        ),
      ),
    );
  }

  String _detail(LoopCell c) {
    if (c.isPattern) {
      final p = c.toPattern();
      return '${p.bpm.round()} BPM · ${p.bars} bar${p.bars == 1 ? '' : 's'}';
    }
    final song = StemsService.to.songs.where((s) => s.id == c.songId).firstOrNull;
    if (song == null) return 'Song missing';
    final secs = ((c.end ?? 1) - (c.start ?? 0)) * song.durationMs / 1000;
    return '${song.title} · ${secs.toStringAsFixed(1)} s';
  }

  // ---------------------------------------------------------------- assigning

  Future<void> _assign(BuildContext context) async {
    final choice = await showModalBottomSheet<LoopCell>(
      context: context,
      backgroundColor: Qs.panel,
      isScrollControlled: true,
      constraints: const BoxConstraints(maxWidth: 560),
      builder: (c) => lane == 0 ? const _PatternPicker() : const _SongPicker(),
    );
    if (choice != null) LiveLoops.to.put(lane, col, choice);
  }

  Future<void> _menu(BuildContext context, Offset? at) async {
    final ll = LiveLoops.to;
    final cell = ll.cells[lane][col]!;
    final pos = at ?? (context.findRenderObject() as RenderBox).localToGlobal(Offset(width / 2, height / 2));
    final v = await showMenu<String>(
      context: context,
      color: Qs.raised,
      position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx + 1, pos.dy + 1),
      items: [
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        PopupMenuItem(value: 'repeats', child: Text(cell.repeats == 0 ? 'Then move on after…' : 'Moves on after ${cell.repeats} plays')),
        if (col + 1 < LiveLoops.columns) const PopupMenuItem(value: 'copy', child: Text('Copy to the next scene')),
        const PopupMenuItem(value: 'replace', child: Text('Replace…')),
        const PopupMenuItem(value: 'clear', child: Text('Clear')),
      ],
    );
    if (!context.mounted) return;
    switch (v) {
      case 'rename':
        final n = await _askText(context, 'Cell name', cell.name);
        if (n != null) ll.rename(lane, col, n);
      case 'repeats':
        final r = await showMenu<int>(
          context: context,
          color: Qs.raised,
          position: RelativeRect.fromLTRB(pos.dx, pos.dy, pos.dx + 1, pos.dy + 1),
          items: [
            for (final n in const [0, 1, 2, 4, 8, 16]) PopupMenuItem(value: n, child: Text(n == 0 ? 'Keep playing (no follow)' : 'Play $n× then the next cell')),
          ],
        );
        if (r != null) ll.setRepeats(lane, col, r);
      case 'copy':
        ll.copy(lane, col, col + 1);
      case 'replace':
        await _assign(context);
      case 'clear':
        ll.put(lane, col, null);
    }
  }
}

/// The playing cell's position in its loop.
class _Progress extends StatelessWidget {
  const _Progress({required this.lane, required this.cell, required this.color});

  final int lane;
  final LoopCell cell;
  final Color color;

  @override
  Widget build(BuildContext context) => Obx(() {
        double v = 0;
        if (lane == 0) {
          final step = AudioEngine.to.step.value;
          final p = Player.to.pattern;
          if (step != null && p != null && p.totalSteps > 0) v = (step + 1) / p.totalSteps;
        } else {
          final sp = StemPlayer.to;
          final total = sp.length.value.inMilliseconds;
          final a = cell.start ?? 0, b = cell.end ?? 1;
          if (total > 0 && b > a) v = ((sp.position.value.inMilliseconds / total - a) / (b - a)).clamp(0.0, 1.0);
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(2),
          child: LinearProgressIndicator(value: v, minHeight: 3, color: color, backgroundColor: Qs.field),
        );
      });
}

/// Glows on and off while a cell waits for the bar line.
class _Blinking extends StatefulWidget {
  const _Blinking({required this.on, required this.builder});

  final bool on;
  final Widget Function(double blink) builder;

  @override
  State<_Blinking> createState() => _BlinkingState();
}

class _BlinkingState extends State<_Blinking> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 380));

  @override
  void initState() {
    super.initState();
    if (widget.on) _c.repeat(reverse: true);
  }

  @override
  void didUpdateWidget(covariant _Blinking old) {
    super.didUpdateWidget(old);
    if (widget.on && !_c.isAnimating) _c.repeat(reverse: true);
    if (!widget.on && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(animation: _c, builder: (context, _) => widget.builder(_c.value));
}

// ================================================================== pickers

class _PatternPicker extends StatelessWidget {
  const _PatternPicker();

  @override
  Widget build(BuildContext context) {
    final seq = Sequencer.to;
    final grooves = {for (final g in StarterGrooves.all) g.slug: g, for (final g in SyncService.to.grooves) g.slug: g}.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
    final cur = seq.pattern.value;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: ListView(padding: const EdgeInsets.all(14), children: [
        Text('Put a groove in this cell', style: Qs.title),
        const SizedBox(height: 10),
        _PickRow(Icons.grid_on, 'The pattern open in the sequencer', cur.name,
            () => Navigator.pop(context, LoopCell.pattern(cur.toJson(), name: cur.name))),
        const SizedBox(height: 10),
        QsCaps('Pattern bank'),
        for (var i = 0; i < Sequencer.bankSize; i++)
          if (seq.bank[i] != null && i != seq.slot.value)
            _PickRow(Icons.bookmark_outline, '${seq.bank[i]!['name'] ?? 'Pattern ${i + 1}'}', 'Slot ${i + 1}',
                () => Navigator.pop(context, LoopCell.pattern(Map<String, dynamic>.from(seq.bank[i]!), name: '${seq.bank[i]!['name'] ?? 'Pattern ${i + 1}'}'))),
        const SizedBox(height: 10),
        QsCaps('Groove library'),
        for (final g in grooves)
          _PickRow(Icons.library_music_outlined, g.name, '${g.genre} · ${g.bpm.round()} BPM',
              () => Navigator.pop(context, LoopCell.pattern(g.toPattern().toJson(), name: g.name))),
      ]),
    );
  }
}

class _SongPicker extends StatelessWidget {
  const _SongPicker();

  @override
  Widget build(BuildContext context) {
    final sp = StemPlayer.to;
    final cur = sp.song.value;
    final songs = StemsService.to.songs.where((s) => s.ready).toList();
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.7,
      child: ListView(padding: const EdgeInsets.all(14), children: [
        Text('Put a song section in this cell', style: Qs.title),
        const SizedBox(height: 6),
        Text('Set an A–B loop on the song in Stems first to use just that section.', style: Qs.small),
        const SizedBox(height: 10),
        if (cur != null && cur.loopStart != null && cur.loopEnd != null)
          _PickRow(Icons.loop, 'The A–B loop of "${cur.title}"', 'The section you set in Stems',
              () => Navigator.pop(context, LoopCell.song(songId: cur.id, start: cur.loopStart!, end: cur.loopEnd!, name: '${cur.title} · section'))),
        if (songs.isEmpty) Padding(padding: const EdgeInsets.all(12), child: Text('No separated songs yet.', style: Qs.small)),
        for (final s in songs)
          _PickRow(Icons.call_split, s.title, 'Whole song${s.bpm != null ? ' · ${s.bpm!.round()} BPM' : ''}',
              () => Navigator.pop(context, LoopCell.song(songId: s.id, start: 0, end: 1, name: s.title))),
      ]),
    );
  }
}

class _PickRow extends StatelessWidget {
  const _PickRow(this.icon, this.title, this.subtitle, this.onTap);

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
        dense: true,
        leading: Icon(icon, size: 18, color: Qs.purple),
        title: Text(title, style: TextStyle(color: Qs.text, fontSize: 13)),
        subtitle: Text(subtitle, style: TextStyle(color: Qs.faint, fontSize: 11)),
        onTap: onTap,
        hoverColor: Qs.raised,
      );
}

Future<String?> _askText(BuildContext context, String title, String initial) async {
  final ctl = TextEditingController(text: initial);
  final v = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: Qs.raised,
      title: Text(title, style: Qs.title),
      content: TextField(controller: ctl, autofocus: true, style: Qs.body, onSubmitted: (s) => Navigator.pop(c, s)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
        TextButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Save')),
      ],
    ),
  );
  if (v == null || v.trim().isEmpty) return null;
  return v;
}
