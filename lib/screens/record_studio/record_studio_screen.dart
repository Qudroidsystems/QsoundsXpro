import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../audio/keys/keys_fx.dart';
import '../../audio/keys/plugin_host.dart';
import '../../audio/multitrack/ms_model.dart';
import '../../controllers/nav.dart';
import '../../controllers/record_studio.dart';
import '../../services/file_chooser.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import '../../widgets/toast.dart';

/// Track colours, by [MsTrack.color].
Color _trackColor(int i) => [Qs.purple, Qs.cyan, Qs.orange, Qs.green, Qs.magenta, Qs.yellow, Qs.red, Qs.muted][i % 8];

const _rowH = 86.0;
const _rulerH = 30.0;
const _headW = 214.0;

/// Record Studio: a multitrack recorder. Tracks on a timeline, recorded over each other with a
/// click and a count-in; clips to move, trim, split and swap takes on; a mixer with effects; and a
/// WAV mixdown.
class RecordStudioScreen extends StatefulWidget {
  const RecordStudioScreen({super.key});

  @override
  State<RecordStudioScreen> createState() => _RecordStudioScreenState();
}

class _RecordStudioScreenState extends State<RecordStudioScreen> {
  RecordStudio get _s => RecordStudio.to;

  final _h = ScrollController();
  final _focus = FocusNode();
  double _pps = 60; // pixels per second
  Worker? _follow;
  Worker? _problems;

  @override
  void initState() {
    super.initState();
    _problems = ever<String?>(_s.problem, (m) {
      if (m == null) return;
      if (mounted) Toaster.show(context, m, duration: const Duration(seconds: 6));
      _s.problem.value = null;
    });
    // Keep the playhead in view while playing.
    _follow = ever<int>(_s.playhead, (at) {
      if (!_s.playing.value || !_h.hasClients) return;
      final x = at / RecordStudio.rate * _pps;
      final v = _h.position;
      if (x > v.pixels + v.viewportDimension - 40 || x < v.pixels) {
        _h.jumpTo((x - 60).clamp(0.0, v.maxScrollExtent));
      }
    });
  }

  @override
  void dispose() {
    _follow?.dispose();
    _problems?.dispose();
    _h.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() f) async {
    try {
      await f();
    } catch (e) {
      if (mounted) Toaster.show(context, '$e');
    }
  }

  void _zoom(double by) => setState(() => _pps = (_pps * by).clamp(8.0, 600.0));

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.space): () => _run(_s.togglePlay),
        const SingleActivator(LogicalKeyboardKey.keyR): () => _run(_s.record),
        const SingleActivator(LogicalKeyboardKey.keyP): _s.togglePunch,
        const SingleActivator(LogicalKeyboardKey.enter): () => _run(() async {
              await _s.stop();
              _s.seek(0);
            }),
        const SingleActivator(LogicalKeyboardKey.delete): _s.deleteClip,
        const SingleActivator(LogicalKeyboardKey.backspace): _s.deleteClip,
        const SingleActivator(LogicalKeyboardKey.keyS): _s.splitAtPlayhead,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true): _s.undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, control: true): _s.undo,
        const SingleActivator(LogicalKeyboardKey.keyZ, meta: true, shift: true): _s.redo,
        const SingleActivator(LogicalKeyboardKey.keyY, control: true): _s.redo,
      },
      child: Focus(
        focusNode: _focus,
        autofocus: true,
        child: Container(
          color: Qs.bg,
          child: Obx(() {
            _s.version.value;
            final narrow = MediaQuery.sizeOf(context).width < 760;
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              _Toolbar(onRun: _run, onZoom: _zoom),
              Divider(height: 1, color: Qs.line),
              if (_s.selectedClip.value != null) _ClipBar(onRun: _run),
              Expanded(child: GestureDetector(onTap: () => _focus.requestFocus(), behavior: HitTestBehavior.translucent, child: _timeline(narrow))),
              QsDock(id: 'rs.mixer', axis: Axis.vertical, end: true, child: SizedBox(height: narrow ? 250 : 280, child: _Mixer(onRun: _run))),
            ]);
          }),
        ),
      ),
    );
  }

  Widget _timeline(bool narrow) {
    final s = _s;
    final p = s.p;
    final headW = narrow ? 150.0 : _headW;
    return LayoutBuilder(builder: (context, box) {
      final seconds = max(max(p.end / RecordStudio.rate + 30, 120.0), (box.maxWidth - headW) / _pps);
      final width = seconds * _pps;
      final perSample = _pps / RecordStudio.rate;
      return SingleChildScrollView(
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            width: headW,
            child: Column(children: [
              Container(height: _rulerH, decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line)))),
              for (final t in p.tracks) _TrackHeader(track: t, compact: narrow, onRun: _run),
              _AddTrackRow(),
            ]),
          ),
          VerticalDivider(width: 1, color: Qs.line),
          Expanded(
            child: Scrollbar(
              controller: _h,
              child: SingleChildScrollView(
                controller: _h,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: width,
                  height: _rulerH + p.tracks.length * _rowH + 48,
                  child: Stack(children: [
                    Positioned(left: 0, right: 0, top: 0, height: _rulerH, child: _Ruler(perSample: perSample, width: width)),
                    if (p.punch) ..._punchBar(perSample),
                    for (var i = 0; i < p.tracks.length; i++)
                      Positioned(left: 0, right: 0, top: _rulerH + i * _rowH, height: _rowH, child: _Lane(track: p.tracks[i], index: i, perSample: perSample)),
                    // The playhead.
                    Obx(() {
                      final x = max(0, s.playhead.value) * perSample;
                      return Positioned(
                        left: x - 1,
                        top: 0,
                        bottom: 0,
                        width: 2,
                        child: IgnorePointer(child: Container(color: s.recording.value ? Qs.red : Qs.text.withValues(alpha: 0.85))),
                      );
                    }),
                  ]),
                ),
              ),
            ),
          ),
        ]),
      );
    });
  }
}

// ==================================================================================== toolbar

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.onRun, required this.onZoom});

  final Future<void> Function(Future<void> Function()) onRun;
  final void Function(double) onZoom;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final p = s.p;
    return Container(
      color: Qs.panel,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Wrap(spacing: 8, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
        _SongMenu(onRun: onRun),
        const SizedBox(width: 4),
        _Btn(icon: Icons.skip_previous_rounded, tip: 'To the start (Enter)', onTap: () => onRun(() async {
              await s.stop();
              s.seek(0);
            })),
        Obx(() => _Btn(
              icon: s.playing.value && !s.recording.value ? Icons.stop_rounded : Icons.play_arrow_rounded,
              tip: 'Play / stop (Space)',
              on: s.playing.value && !s.recording.value,
              busy: s.busy.value && !s.recording.value,
              onTap: () => onRun(s.togglePlay),
            )),
        Obx(() => _Btn(
              icon: s.recording.value ? Icons.stop_rounded : Icons.fiber_manual_record_rounded,
              tip: 'Record on the armed tracks (R)',
              color: Qs.red,
              on: s.recording.value,
              onTap: () => onRun(s.record),
            )),
        _Lcd(),
        _Stepper(
          label: 'BPM',
          value: p.bpm.round().toString(),
          onMinus: () => s.setBpm(p.bpm - 1),
          onPlus: () => s.setBpm(p.bpm + 1),
          onEdit: () => _askNumber(context, 'Tempo (BPM)', p.bpm.round().toString(), (v) => s.setBpm(v)),
        ),
        _Choice<int>(
          value: p.beatsPerBar,
          items: const {2: '2/4', 3: '3/4', 4: '4/4', 5: '5/4', 6: '6/8', 7: '7/8'},
          onChanged: s.setBeatsPerBar,
        ),
        _Toggle(icon: Icons.av_timer, label: 'Click', on: p.click, onTap: () => s.setClick(!p.click)),
        _Choice<int>(
          value: p.countInBars,
          items: const {0: 'No count-in', 1: 'Count-in 1 bar', 2: 'Count-in 2 bars'},
          onChanged: s.setCountIn,
        ),
        _Toggle(icon: Icons.grid_4x4, label: 'Snap', on: p.snap, onTap: () => s.setSnap(!p.snap)),
        Tooltip(
          message: 'Punch in and out (P): record only between two points, set on the ruler',
          child: _Toggle(icon: Icons.compress, label: 'Punch', on: p.punch, onTap: s.togglePunch),
        ),
        _Btn(icon: Icons.zoom_out, tip: 'Zoom out', onTap: () => onZoom(1 / 1.4)),
        _Btn(icon: Icons.zoom_in, tip: 'Zoom in', onTap: () => onZoom(1.4)),
        _Btn(icon: Icons.undo, tip: 'Undo (⌘Z)', onTap: s.canUndo ? s.undo : null),
        _Btn(icon: Icons.redo, tip: 'Redo (⇧⌘Z)', onTap: s.canRedo ? s.redo : null),
        _TextBtn(icon: Icons.add, label: 'Track', onTap: p.tracks.length < MsProject.maxTracks ? s.addTrack : null),
        _TextBtn(
          icon: Icons.file_download_outlined,
          label: 'Import',
          onTap: () => onRun(() async {
            final paths = await FileChooser.pickPaths(extensions: FileChooser.audioExtensions, prompt: 'Choose an audio file to put on the selected track', multiple: false);
            if (paths.isEmpty) return;
            await s.importFile(paths.first);
          }),
        ),
        Obx(() => _TextBtn(
              icon: Icons.ios_share,
              label: s.busy.value ? 'Mixing…' : 'Export mix',
              accent: true,
              onTap: s.busy.value
                  ? null
                  : () => onRun(() async {
                        await s.stop();
                        final bytes = await s.exportMix();
                        if (bytes == null) throw 'Nothing to export yet: record or import something first.';
                        final path = await FileChooser.save(name: '${p.name}.wav', bytes: bytes, prompt: 'Save the mix as', mime: 'audio/wav');
                        if (path != null && context.mounted) Toaster.show(context, 'Mix saved: $path');
                      }),
            )),
      ]),
    );
  }
}

class _SongMenu extends StatelessWidget {
  const _SongMenu({required this.onRun});

  final Future<void> Function(Future<void> Function()) onRun;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    return PopupMenuButton<String>(
      tooltip: 'Songs',
      color: Qs.raised,
      onSelected: (v) async {
        switch (v) {
          case 'new':
            await _askText(context, 'New song', '', (name) => onRun(() => s.newSong(name)));
          case 'rename':
            await _askText(context, 'Rename song', s.p.name, s.renameSong);
          case 'delete':
            final ok = await _confirm(context, 'Delete "${s.p.name}"?', 'Its tracks and recordings are removed from this device. This can\'t be undone.');
            if (ok) await onRun(s.deleteSong);
          default:
            if (v.startsWith('open:')) await onRun(() => s.openSong(v.substring(5)));
        }
      },
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'new', child: Text('New song')),
        const PopupMenuItem(value: 'rename', child: Text('Rename')),
        const PopupMenuItem(value: 'delete', child: Text('Delete song')),
        if (s.songs.length > 1) const PopupMenuDivider(),
        for (final (id, name) in s.songs)
          if (id != s.p.id) PopupMenuItem(value: 'open:$id', child: Text('Open "$name"')),
      ],
      child: Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: Qs.raised, borderRadius: Qs.r, border: Border.all(color: Qs.line)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.album_outlined, size: 18, color: Qs.purple),
          const SizedBox(width: 8),
          ConstrainedBox(constraints: const BoxConstraints(maxWidth: 160), child: Text(s.p.name, overflow: TextOverflow.ellipsis, style: Qs.body.copyWith(fontWeight: FontWeight.w700))),
          Icon(Icons.arrow_drop_down, color: Qs.muted),
        ]),
      ),
    );
  }
}

/// Bar.beat and minutes:seconds of the playhead.
class _Lcd extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    return Obx(() {
      final at = s.playhead.value;
      final p = s.p;
      String txt;
      if (at < 0) {
        final beatsLeft = (-at / p.samplesPerBeat).ceil();
        txt = 'Count-in  $beatsLeft';
      } else {
        final beat = at ~/ p.samplesPerBeat;
        final bar = beat ~/ p.beatsPerBar + 1;
        final b = beat % p.beatsPerBar + 1;
        final secs = at / RecordStudio.rate;
        final m = (secs ~/ 60).toString().padLeft(2, '0');
        final sec = (secs % 60).toStringAsFixed(1).padLeft(4, '0');
        txt = '$bar.$b   $m:$sec';
      }
      return Container(
        height: 36,
        constraints: const BoxConstraints(minWidth: 150),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(color: Qs.lcdBg, borderRadius: Qs.r),
        child: Center(widthFactor: 1, child: Text(txt, style: Qs.mono.copyWith(color: s.recording.value ? Qs.red : Qs.lcdText, fontWeight: FontWeight.w700, fontSize: 14))),
      );
    });
  }
}

// ==================================================================================== clip bar

/// Tools for the selected clip.
class _ClipBar extends StatelessWidget {
  const _ClipBar({required this.onRun});

  final Future<void> Function(Future<void> Function()) onRun;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final tc = s.clip(s.selectedClip.value);
    if (tc == null) return const SizedBox.shrink();
    final (t, c) = tc;
    final secs = c.length / RecordStudio.rate;
    return Container(
      color: Qs.raised,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: Wrap(spacing: 8, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: _trackColor(t.color), shape: BoxShape.circle)),
        Text('${s.takeName(c)} · ${secs.toStringAsFixed(1)} s', style: Qs.body.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(width: 8),
        Text('Gain', style: Qs.small),
        SizedBox(
          width: 120,
          child: Slider(value: c.gain.clamp(0, 2), max: 2, onChanged: (v) => s.setClipGain(v), activeColor: Qs.purple),
        ),
        _Choice<double>(
          value: _nearest(c.fadeIn / RecordStudio.rate),
          items: {0.0: 'No fade in', 0.05: 'Fade in 50 ms', 0.5: 'Fade in 0.5 s', 2.0: 'Fade in 2 s'},
          onChanged: (v) => s.setFade(fadeIn: true, seconds: v),
        ),
        _Choice<double>(
          value: _nearest(c.fadeOut / RecordStudio.rate),
          items: {0.0: 'No fade out', 0.05: 'Fade out 50 ms', 0.5: 'Fade out 0.5 s', 2.0: 'Fade out 2 s'},
          onChanged: (v) => s.setFade(fadeIn: false, seconds: v),
        ),
        if (c.alts.isNotEmpty)
          PopupMenuButton<int>(
            tooltip: 'Other takes recorded here',
            color: Qs.raised,
            onSelected: s.useAlt,
            itemBuilder: (_) => [for (var i = 0; i < c.alts.length; i++) PopupMenuItem(value: i, child: Text('Use ${s.takeName(c.alts[i])}'))],
            child: _TextBtn(icon: Icons.layers_outlined, label: 'Takes (${c.alts.length + 1})', menu: true),
          ),
        _TextBtn(icon: Icons.content_cut, label: 'Split (S)', onTap: s.splitAtPlayhead),
        _TextBtn(icon: Icons.compress, label: 'Punch here', onTap: s.punchClip),
        _TextBtn(icon: Icons.copy_all_outlined, label: 'Duplicate', onTap: s.duplicateClip),
        _TextBtn(
          icon: Icons.graphic_eq,
          label: 'Edit in Recorder',
          onTap: () => onRun(() async {
            if (await s.openInEditor()) Nav.go(Nav.recorder);
          }),
        ),
        _TextBtn(icon: Icons.delete_outline, label: 'Delete', onTap: s.deleteClip),
        _Btn(icon: Icons.close, tip: 'Deselect', onTap: () => s.selectClip(null)),
      ]),
    );
  }

  static double _nearest(double secs) {
    const opts = [0.0, 0.05, 0.5, 2.0];
    var best = opts.first;
    for (final o in opts) {
      if ((o - secs).abs() < (best - secs).abs()) best = o;
    }
    return best;
  }
}

// ==================================================================================== tracks

class _TrackHeader extends StatelessWidget {
  const _TrackHeader({required this.track, required this.compact, required this.onRun});

  final MsTrack track;
  final bool compact;
  final Future<void> Function(Future<void> Function()) onRun;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final t = track;
    return Obx(() {
      final selected = s.selectedTrack.value == t.id;
      final armed = s.isArmed(t.id);
      final several = s.canArmSeveral;
      return GestureDetector(
        onTap: () => s.selectTrack(t.id),
        child: Container(
          height: _rowH,
          padding: const EdgeInsets.fromLTRB(10, 4, 6, 6),
          decoration: BoxDecoration(
            color: selected ? Qs.purpleWash : Qs.panel,
            border: Border(bottom: BorderSide(color: Qs.line), left: BorderSide(color: _trackColor(t.color), width: 4)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: GestureDetector(
                  onDoubleTap: () => _askText(context, 'Track name', t.name, (v) => s.renameTrack(t.id, v)),
                  child: Text(t.name, overflow: TextOverflow.ellipsis, style: Qs.body.copyWith(fontWeight: FontWeight.w700)),
                ),
              ),
              PopupMenuButton<String>(
                tooltip: 'Track',
                color: Qs.raised,
                padding: EdgeInsets.zero,
                icon: Icon(Icons.more_vert, size: 18, color: Qs.muted),
                onSelected: (v) async {
                  switch (v) {
                    case 'rename':
                      await _askText(context, 'Track name', t.name, (x) => s.renameTrack(t.id, x));
                    case 'fx':
                      await _editFx(context, t);
                    case 'up':
                      s.moveTrack(t.id, -1);
                    case 'down':
                      s.moveTrack(t.id, 1);
                    case 'delete':
                      s.removeTrack(t.id);
                  }
                },
                itemBuilder: (_) => const [
                  PopupMenuItem(value: 'rename', child: Text('Rename')),
                  PopupMenuItem(value: 'fx', child: Text('Effects…')),
                  PopupMenuItem(value: 'up', child: Text('Move up')),
                  PopupMenuItem(value: 'down', child: Text('Move down')),
                  PopupMenuItem(value: 'delete', child: Text('Delete track')),
                ],
              ),
            ]),
            const Spacer(),
            Row(children: [
              _Small(label: '●', tip: 'Arm for recording', on: armed, color: Qs.red, onTap: () => s.arm(t.id)),
              _Small(label: 'M', tip: 'Mute', on: t.mute, color: Qs.orange, onTap: () => s.toggleMute(t.id)),
              _Small(label: 'S', tip: 'Solo', on: t.solo, color: Qs.yellow, onTap: () => s.toggleSolo(t.id)),
              if (!compact || !several) // in a narrow window, the track's menu has them
                _Small(label: 'FX', tip: 'Effects', on: !t.fx.isEmpty || t.plugins.any((x) => x.on), color: Qs.purple, onTap: () => _editFx(context, t)),
              if (several) _InputPicker(track: t),
              if (!compact) ...[
                const SizedBox(width: 4),
                Expanded(child: _MiniLevel(track: t)),
              ],
            ]),
          ]),
        ),
      );
    });
  }
}

/// Which input of the interface a track records.
class _InputPicker extends StatelessWidget {
  const _InputPicker({required this.track});

  final MsTrack track;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    return PopupMenuButton<int>(
      tooltip: 'Input of the interface',
      color: Qs.raised,
      onSelected: (c) => s.setTrackInput(track.id, c),
      itemBuilder: (_) => [for (var c = 0; c < s.inputChannels.value; c++) PopupMenuItem(value: c, child: Text('Input ${c + 1}'))],
      child: Container(
        width: 32,
        height: 24,
        padding: const EdgeInsets.symmetric(horizontal: 3),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(5), border: Border.all(color: Qs.line)),
        child: FittedBox(fit: BoxFit.scaleDown, child: Text('In ${track.input + 1}', style: TextStyle(color: Qs.text, fontSize: 10, fontWeight: FontWeight.w700))),
      ),
    );
  }
}

/// The input meter on an armed track, while recording or hearing the input.
class _MiniLevel extends StatelessWidget {
  const _MiniLevel({required this.track});

  final MsTrack track;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    return Obx(() {
      final v = s.isArmed(track.id) ? s.levels[track.id] ?? 0.0 : 0.0;
      return Container(
        height: 6,
        decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(3)),
        alignment: Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: v.clamp(0.0, 1.0),
          child: Container(decoration: BoxDecoration(color: v > 0.92 ? Qs.red : Qs.green, borderRadius: BorderRadius.circular(3))),
        ),
      );
    });
  }
}

class _AddTrackRow extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final full = s.p.tracks.length >= MsProject.maxTracks;
    return SizedBox(
      height: 48,
      child: Center(
        child: TextButton.icon(
          onPressed: full ? null : s.addTrack,
          icon: Icon(Icons.add, size: 18, color: full ? Qs.faint : Qs.purple),
          label: Text(full ? '${MsProject.maxTracks} tracks max' : 'Add track', style: TextStyle(color: full ? Qs.faint : Qs.purple)),
        ),
      ),
    );
  }
}

// ==================================================================================== timeline

class _Ruler extends StatelessWidget {
  const _Ruler({required this.perSample, required this.width});

  final double perSample;
  final double width;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    void seekAt(double x) => s.seek(s.snap((x / perSample).round()));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) => seekAt(d.localPosition.dx),
      onHorizontalDragUpdate: (d) => s.playhead.value = max(0, (d.localPosition.dx / perSample).round()),
      onHorizontalDragEnd: (_) => s.seek(s.playhead.value),
      child: CustomPaint(
        size: Size(width, _rulerH),
        painter: _RulerPainter(perBar: s.p.samplesPerBar * perSample, perBeat: s.p.samplesPerBeat * perSample, panel: Qs.panel, line: Qs.line, text: Qs.muted),
      ),
    );
  }
}

/// The punch region on the ruler: drag its ends, or the middle to move it.
List<Widget> _punchBar(double perSample) {
  final s = RecordStudio.to;
  final p = s.p;
  final x0 = p.punchIn * perSample, x1 = p.punchOut * perSample;
  Widget grip(double left, double width, MouseCursor cursor, void Function(int moved) move, {Widget? child}) => Positioned(
        left: left,
        width: width,
        top: _rulerH - 12,
        height: 12,
        child: MouseRegion(
          cursor: cursor,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: (_) {
              _Drag.dx = 0;
              _Drag.origin = p.punchIn;
              _Drag.end = p.punchOut;
            },
            onHorizontalDragUpdate: (d) {
              _Drag.dx += d.delta.dx;
              move((_Drag.dx / perSample).round());
            },
            onHorizontalDragEnd: (_) => s.setPunch(p.punchIn, p.punchOut, done: true),
            child: child,
          ),
        ),
      );
  Widget end(BorderRadius r) => Center(child: Container(width: 6, decoration: BoxDecoration(color: Qs.red, borderRadius: r)));
  return [
    grip(x0, max(1, x1 - x0), SystemMouseCursors.grab, (by) {
      final at = max(0, s.snap(_Drag.origin + by));
      s.setPunch(at, at + _Drag.end - _Drag.origin);
    }, child: Container(margin: const EdgeInsets.symmetric(vertical: 2), color: Qs.red.withValues(alpha: 0.35))),
    grip(x0 - 7, 14, SystemMouseCursors.resizeLeftRight, (by) => s.setPunch(min(s.snap(_Drag.origin + by), _Drag.end - RecordStudio.rate ~/ 4), _Drag.end),
        child: end(const BorderRadius.horizontal(left: Radius.circular(3)))),
    grip(x1 - 7, 14, SystemMouseCursors.resizeLeftRight, (by) => s.setPunch(_Drag.origin, s.snap(_Drag.end + by)),
        child: end(const BorderRadius.horizontal(right: Radius.circular(3)))),
    for (final x in [x0, x1]) Positioned(left: x - 0.5, width: 1, top: _rulerH, bottom: 48, child: IgnorePointer(child: ColoredBox(color: Qs.red.withValues(alpha: 0.5)))),
  ];
}

class _RulerPainter extends CustomPainter {
  _RulerPainter({required this.perBar, required this.perBeat, required this.panel, required this.line, required this.text});

  final double perBar, perBeat;
  final Color panel, line, text;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = panel);
    final pen = Paint()
      ..color = line
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height - 0.5), Offset(size.width, size.height - 0.5), pen);
    // Label every bar, or fewer when zoomed far out.
    final every = max(1, (48 / perBar).ceil());
    var bar = 0;
    for (var x = 0.0; x < size.width; x += perBar, bar++) {
      canvas.drawLine(Offset(x, size.height * 0.35), Offset(x, size.height), pen);
      if (bar % every == 0) {
        final tp = TextPainter(text: TextSpan(text: '${bar + 1}', style: TextStyle(color: text, fontSize: 11)), textDirection: TextDirection.ltr)..layout();
        tp.paint(canvas, Offset(x + 4, 3));
      }
      if (perBeat > 10) {
        for (var b = 1; b * perBeat < perBar - 1; b++) {
          canvas.drawLine(Offset(x + b * perBeat, size.height * 0.7), Offset(x + b * perBeat, size.height), pen);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_RulerPainter o) => o.perBar != perBar || o.perBeat != perBeat || o.panel != panel;
}

/// One track's lane: its clips, and the take being recorded.
class _Lane extends StatelessWidget {
  const _Lane({required this.track, required this.index, required this.perSample});

  final MsTrack track;
  final int index;
  final double perSample;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final t = track;
    final color = _trackColor(t.color);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: (d) {
        s.selectTrack(t.id);
        s.selectClip(null);
        s.seek(s.snap((d.localPosition.dx / perSample).round()));
      },
      child: Container(
        decoration: BoxDecoration(
          color: index.isEven ? Qs.cell : Qs.cellAlt,
          border: Border(bottom: BorderSide(color: Qs.line)),
        ),
        child: Stack(clipBehavior: Clip.none, children: [
          Positioned.fill(child: CustomPaint(painter: _GridPainter(perBar: s.p.samplesPerBar * perSample, color: Qs.lineSoft))),
          for (final c in t.clips) _ClipView(track: t, clip: c, perSample: perSample, color: color, index: index),
          // The take being recorded.
          Obx(() {
            if (!s.recording.value || !s.isArmed(t.id) || s.playhead.value <= s.recFrom.value) return const SizedBox.shrink();
            final left = s.recFrom.value * perSample;
            final w = (min(s.playhead.value, s.recTo.value ?? s.playhead.value) - s.recFrom.value) * perSample;
            return Positioned(
              left: left,
              width: w,
              top: 4,
              bottom: 4,
              child: Container(
                decoration: BoxDecoration(color: Qs.red.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(6), border: Border.all(color: Qs.red)),
                child: CustomPaint(painter: _LivePainter(List.of(s.livePeaks[t.id] ?? const <double>[]), Qs.red)),
              ),
            );
          }),
        ]),
      ),
    );
  }
}

class _GridPainter extends CustomPainter {
  _GridPainter({required this.perBar, required this.color});

  final double perBar;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (perBar < 6) return;
    final pen = Paint()..color = color;
    for (var x = perBar; x < size.width; x += perBar) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), pen);
    }
  }

  @override
  bool shouldRepaint(_GridPainter o) => o.perBar != perBar || o.color != color;
}

class _LivePainter extends CustomPainter {
  _LivePainter(this.peaks, this.color);

  final List<double> peaks;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    if (peaks.isEmpty) return;
    final pen = Paint()..color = color;
    final mid = size.height / 2;
    final step = size.width / peaks.length;
    for (var i = 0; i < peaks.length; i++) {
      final h = peaks[i] * mid * 0.95;
      canvas.drawRect(Rect.fromLTRB(i * step, mid - h, i * step + max(1, step - 0.5), mid + h), pen);
    }
  }

  @override
  bool shouldRepaint(_LivePainter o) => true;
}

/// A clip: drag it to move (also to another track), drag its edges to trim, tap to select.
class _ClipView extends StatelessWidget {
  const _ClipView({required this.track, required this.clip, required this.perSample, required this.color, required this.index});

  final MsTrack track;
  final MsClip clip;
  final double perSample;
  final Color color;
  final int index;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final c = clip;
    final selected = s.selectedClip.value == c.id;
    final left = c.start * perSample;
    final w = max(6.0, c.length * perSample);
    final peaks = s.peaks[c.takeId];

    return Positioned(
      left: left,
      width: w,
      top: 4,
      bottom: 4,
      child: GestureDetector(
        onTapDown: (_) => s.selectClip(c.id),
        onTap: () {},
        onPanStart: (_) {
          s.selectClip(c.id);
          _Drag.origin = c.start;
          _Drag.dx = 0;
          _Drag.dy = 0;
          s.beginDrag();
        },
        onPanUpdate: (d) {
          _Drag.dx += d.delta.dx;
          _Drag.dy += d.delta.dy;
          s.moveClip(c.id, s.snap(_Drag.origin + (_Drag.dx / perSample).round()));
        },
        // Changing track at the end: the clip's widget moves to the other lane.
        onPanEnd: (_) {
          final rows = (_Drag.dy / _rowH).round();
          final tracks = s.p.tracks;
          final from = tracks.indexWhere((t) => t.clips.contains(c));
          final to = (from + rows).clamp(0, tracks.length - 1);
          if (from >= 0 && to != from) s.moveClip(c.id, c.start, toTrack: tracks[to].id);
          s.endDrag();
        },
        child: Container(
          decoration: BoxDecoration(
            color: color.withValues(alpha: selected ? 0.42 : 0.26),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: selected ? Qs.text : color, width: selected ? 2 : 1),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: Stack(children: [
              Positioned.fill(child: CustomPaint(painter: _ClipPainter(peaks: peaks, offset: c.offset, length: c.length, gain: c.gain, fadeIn: c.fadeIn, fadeOut: c.fadeOut, color: color))),
              Positioned(
                left: 6,
                top: 3,
                right: 6,
                child: Row(children: [
                  if (c.alts.isNotEmpty) Padding(padding: const EdgeInsets.only(right: 4), child: Icon(Icons.layers, size: 12, color: Qs.text)),
                  Expanded(child: Text(s.takeName(c), maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(color: Qs.text, fontSize: 11, fontWeight: FontWeight.w600))),
                ]),
              ),
              _edge(s, left: true),
              _edge(s, left: false),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _edge(RecordStudio s, {required bool left}) {
    return Positioned(
      left: left ? 0 : null,
      right: left ? null : 0,
      top: 0,
      bottom: 0,
      width: 8,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeLeftRight,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (_) {
            s.selectClip(clip.id);
            _Drag.origin = left ? clip.start : clip.end;
            _Drag.dx = 0;
            s.beginDrag();
          },
          onHorizontalDragUpdate: (d) {
            _Drag.dx += d.delta.dx;
            final at = s.snap(_Drag.origin + (_Drag.dx / perSample).round());
            left ? s.trimStart(clip.id, at) : s.trimEnd(clip.id, at);
          },
          onHorizontalDragEnd: (_) => s.endDrag(),
          child: Container(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
    );
  }
}

/// The one drag in progress (the clip's widget is rebuilt while it moves, so not kept there).
class _Drag {
  static int origin = 0, end = 0;
  static double dx = 0, dy = 0;
}

class _ClipPainter extends CustomPainter {
  _ClipPainter({required this.peaks, required this.offset, required this.length, required this.gain, required this.fadeIn, required this.fadeOut, required this.color});

  final Float32List? peaks;
  final int offset, length, fadeIn, fadeOut;
  final double gain;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final pk = peaks;
    final mid = size.height / 2 + 6;
    final half = (size.height - 16) / 2;
    if (pk != null && pk.isNotEmpty && length > 0) {
      final pen = Paint()
        ..color = color
        ..strokeWidth = 1;
      const per = RecordStudio.peakEvery;
      final cols = size.width.floor();
      for (var x = 0; x < cols; x++) {
        final a = offset + (x / size.width * length).floor();
        final b = offset + ((x + 1) / size.width * length).ceil();
        var m = 0.0;
        for (var k = a ~/ per; k <= b ~/ per && k < pk.length; k++) {
          if (k >= 0 && pk[k] > m) m = pk[k];
        }
        final h = (m * gain).clamp(0.0, 1.0) * half;
        canvas.drawLine(Offset(x + 0.5, mid - h), Offset(x + 0.5, mid + h), pen);
      }
    }
    // Fades.
    final fade = Paint()
      ..color = Colors.black.withValues(alpha: 0.35)
      ..style = PaintingStyle.fill;
    if (fadeIn > 0) {
      final w = fadeIn / length * size.width;
      canvas.drawPath(Path()
        ..moveTo(0, 0)
        ..lineTo(w, 0)
        ..lineTo(0, size.height)
        ..close(), fade);
    }
    if (fadeOut > 0) {
      final w = fadeOut / length * size.width;
      canvas.drawPath(Path()
        ..moveTo(size.width, 0)
        ..lineTo(size.width - w, 0)
        ..lineTo(size.width, size.height)
        ..close(), fade);
    }
  }

  @override
  bool shouldRepaint(_ClipPainter o) =>
      o.peaks != peaks || o.offset != offset || o.length != length || o.gain != gain || o.fadeIn != fadeIn || o.fadeOut != fadeOut || o.color != color;
}

// ==================================================================================== mixer

class _Mixer extends StatelessWidget {
  const _Mixer({required this.onRun});

  final Future<void> Function(Future<void> Function()) onRun;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final p = s.p;
    return Container(
      color: Qs.panel,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Expanded(
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.all(8), children: [
            for (final t in p.tracks) _Strip(track: t),
            _MasterStrip(),
          ]),
        ),
        VerticalDivider(width: 1, color: Qs.line),
        SizedBox(width: 250, child: _InputPanel(onRun: onRun)),
      ]),
    );
  }
}

class _Strip extends StatelessWidget {
  const _Strip({required this.track});

  final MsTrack track;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final t = track;
    final color = _trackColor(t.color);
    return Obx(() {
      s.version.value;
      final selected = s.selectedTrack.value == t.id;
      return GestureDetector(
        onTap: () => s.selectTrack(t.id),
        child: Container(
          width: 96,
          margin: const EdgeInsets.only(right: 6),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: selected ? Qs.purpleWash : Qs.raised,
            borderRadius: Qs.r,
            border: Border.all(color: selected ? Qs.purple : Qs.line),
          ),
          child: Column(children: [
            Row(children: [
              Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
              const SizedBox(width: 6),
              Expanded(child: Text(t.name, overflow: TextOverflow.ellipsis, style: Qs.small.copyWith(color: Qs.text, fontWeight: FontWeight.w600))),
            ]),
            const SizedBox(height: 4),
            _FxButton(track: t),
            const SizedBox(height: 4),
            Tooltip(
              message: 'Pan ${t.pan == 0 ? 'centre' : t.pan < 0 ? 'L ${(-t.pan * 100).round()}' : 'R ${(t.pan * 100).round()}'} (double-tap to centre)',
              child: GestureDetector(
                onDoubleTap: () => s.setPan(t.id, 0),
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(trackHeight: 2, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6), overlayShape: SliderComponentShape.noOverlay),
                  child: Slider(value: t.pan, min: -1, max: 1, onChanged: (v) => s.setPan(t.id, v), activeColor: color),
                ),
              ),
            ),
            Expanded(
              child: RotatedBox(
                quarterTurns: 3,
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(trackHeight: 4, overlayShape: SliderComponentShape.noOverlay),
                  child: Slider(value: t.volume.clamp(0, 1.5), max: 1.5, onChanged: (v) => s.setVolume(t.id, v), activeColor: color),
                ),
              ),
            ),
            Text(_db(t.volume), style: Qs.small),
            const SizedBox(height: 4),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              _Small(label: 'M', tip: 'Mute', on: t.mute, color: Qs.orange, onTap: () => s.toggleMute(t.id)),
              _Small(label: 'S', tip: 'Solo', on: t.solo, color: Qs.yellow, onTap: () => s.toggleSolo(t.id)),
            ]),
          ]),
        ),
      );
    });
  }
}

String _db(double g) => g <= 0.0001 ? '−∞ dB' : '${(20 * log(g) / ln10).toStringAsFixed(1)} dB';

class _FxButton extends StatelessWidget {
  const _FxButton({required this.track});

  final MsTrack track;

  @override
  Widget build(BuildContext context) {
    final on = !track.fx.isEmpty || track.plugins.any((x) => x.on);
    final names = <String>[
      if (track.fx.eqOn) 'EQ',
      if (track.fx.filterOn) 'Filter',
      if (track.fx.driveOn) 'Drive',
      if (track.fx.crushOn) 'Crush',
      if (track.fx.chorusOn) 'Chorus',
      if (track.fx.delayOn) 'Delay',
      if (track.fx.reverbOn) 'Reverb',
      if (track.fx.lfoOn) 'LFO',
      for (final x in track.plugins)
        if (x.on) x.name,
    ];
    return InkWell(
      onTap: () => _editFx(context, track),
      borderRadius: BorderRadius.circular(6),
      child: Container(
        height: 26,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 4),
        decoration: BoxDecoration(color: on ? Qs.purpleWash : Qs.field, borderRadius: BorderRadius.circular(6), border: Border.all(color: on ? Qs.purple : Qs.line)),
        child: Text(on ? names.join(' · ') : 'FX', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: on ? Qs.text : Qs.muted, fontSize: 10.5, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _MasterStrip extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    return Container(
      width: 96,
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(color: Qs.raised, borderRadius: Qs.r, border: Border.all(color: Qs.line)),
      child: Column(children: [
        Text('Master', style: Qs.small.copyWith(color: Qs.text, fontWeight: FontWeight.w700)),
        Expanded(
          child: RotatedBox(
            quarterTurns: 3,
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(trackHeight: 4, overlayShape: SliderComponentShape.noOverlay),
              child: Slider(value: s.p.master.clamp(0, 1.5), max: 1.5, onChanged: s.setMaster, activeColor: Qs.text),
            ),
          ),
        ),
        Text(_db(s.p.master), style: Qs.small),
      ]),
    );
  }
}

/// Input, latency and click settings.
class _InputPanel extends StatelessWidget {
  const _InputPanel({required this.onRun});

  final Future<void> Function(Future<void> Function()) onRun;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    final p = s.p;
    return ListView(padding: const EdgeInsets.all(12), children: [
      QsCaps('Input'),
      const SizedBox(height: 6),
      Obx(() {
        final list = s.inputs;
        return DropdownButton<String>(
          isExpanded: true,
          dropdownColor: Qs.raised,
          value: s.input.value?.id ?? '',
          onTap: s.refreshInputs,
          items: [
            DropdownMenuItem(value: '', child: Text('System default', style: Qs.body)),
            for (final d in list) DropdownMenuItem(value: d.id, child: Text(d.label, overflow: TextOverflow.ellipsis, style: Qs.body)),
          ],
          onChanged: s.recording.value ? null : s.setInput,
        );
      }),
      if (s.engine != null)
        Obx(() => SwitchListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              title: Text('Hear yourself', style: Qs.body),
              subtitle: Text('The armed tracks, with their built-in effects (not plug-ins). Headphones only: speakers will howl.', style: Qs.small.copyWith(fontSize: 11)),
              value: s.monitor.value,
              activeThumbColor: Qs.purple,
              onChanged: (v) => onRun(() => s.setMonitor(v)),
            )),
      const SizedBox(height: 10),
      QsCaps('Latency fix'),
      Row(children: [
        Expanded(child: Slider(value: s.latencyMs.clamp(-200, 400), min: -200, max: 400, divisions: 120, onChanged: s.setLatency, activeColor: Qs.purple)),
        SizedBox(width: 56, child: Text('${s.latencyMs.round()} ms', style: Qs.small)),
      ]),
      Text('If new takes sound late against the others, raise this until they line up.', style: Qs.small.copyWith(fontSize: 11)),
      if (s.engine != null)
        Obx(() => Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: s.measuring.value || s.recording.value
                    ? null
                    : () => onRun(() async {
                          final ms = await s.measureLatency();
                          if (context.mounted) Toaster.show(context, 'Latency measured: ${ms.round()} ms.');
                        }),
                child: Text(s.measuring.value ? 'Listening…' : 'Measure it (plays 5 beeps)', style: TextStyle(color: Qs.purple, fontSize: 12)),
              ),
            )),
      const SizedBox(height: 10),
      QsCaps('Click volume'),
      Slider(value: p.clickVolume, onChanged: s.setClickVolume, activeColor: Qs.purple),
      Text('Use headphones when recording, so the click and other tracks stay out of the take.', style: Qs.small.copyWith(fontSize: 11)),
    ]);
  }
}

// ==================================================================================== effects

Future<void> _editFx(BuildContext context, MsTrack t) async {
  final s = RecordStudio.to;
  final fx = t.fx.copy();
  await showDialog<void>(
    context: context,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      void change(void Function() f) => set(f);
      Widget section(String name, bool on, ValueChanged<bool> toggle, List<Widget> body) => Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(10, 4, 10, 6),
            decoration: BoxDecoration(color: Qs.field, borderRadius: Qs.r, border: Border.all(color: on ? Qs.purple : Qs.line)),
            child: Column(children: [
              Row(children: [
                Expanded(child: Text(name, style: Qs.body.copyWith(fontWeight: FontWeight.w700))),
                Switch(value: on, onChanged: (v) => change(() => toggle(v)), activeThumbColor: Qs.purple),
              ]),
              if (on) ...body,
            ]),
          );
      Widget knob(String label, double v, double lo, double hi, ValueChanged<double> f, {String Function(double)? show}) => Row(children: [
            SizedBox(width: 82, child: Text(label, style: Qs.small)),
            Expanded(child: Slider(value: v.clamp(lo, hi), min: lo, max: hi, onChanged: (x) => change(() => f(x)), activeColor: Qs.purple)),
            SizedBox(width: 56, child: Text(show?.call(v) ?? v.toStringAsFixed(2), style: Qs.small)),
          ]);
      String pct(double v) => '${(v * 100).round()}%';
      return AlertDialog(
        backgroundColor: Qs.panel,
        title: Text('${t.name} effects', style: Qs.title),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final e in _presets.entries)
                  ActionChip(
                    label: Text(e.key),
                    backgroundColor: Qs.raised,
                    labelStyle: Qs.small.copyWith(color: Qs.text),
                    onPressed: () => change(() {
                      final n = e.value();
                      fx
                        ..eqOn = n.eqOn
                        ..eqLow = n.eqLow
                        ..eqMid = n.eqMid
                        ..eqHigh = n.eqHigh
                        ..filterOn = n.filterOn
                        ..filterType = n.filterType
                        ..cutoff = n.cutoff
                        ..resonance = n.resonance
                        ..driveOn = n.driveOn
                        ..drive = n.drive
                        ..crushOn = n.crushOn
                        ..chorusOn = n.chorusOn
                        ..chorusMix = n.chorusMix
                        ..chorusRate = n.chorusRate
                        ..delayOn = n.delayOn
                        ..delayTime = n.delayTime
                        ..delayFeedback = n.delayFeedback
                        ..delayMix = n.delayMix
                        ..reverbOn = n.reverbOn
                        ..reverbSize = n.reverbSize
                        ..reverbDamp = n.reverbDamp
                        ..reverbMix = n.reverbMix
                        ..lfoOn = n.lfoOn
                        ..lfoTarget = n.lfoTarget
                        ..lfoRate = n.lfoRate
                        ..lfoDepth = n.lfoDepth;
                    }),
                  ),
              ]),
              const SizedBox(height: 12),
              _Plugins(trackId: t.id),
              section('EQ', fx.eqOn, (v) => fx.eqOn = v, [
                knob('Low', fx.eqLow, 0, 2, (v) => fx.eqLow = v, show: _db),
                knob('Mid', fx.eqMid, 0, 2, (v) => fx.eqMid = v, show: _db),
                knob('High', fx.eqHigh, 0, 2, (v) => fx.eqHigh = v, show: _db),
              ]),
              section('Filter', fx.filterOn, (v) => fx.filterOn = v, [
                Row(children: [
                  for (final (i, n) in const [(0, 'Low-pass'), (1, 'High-pass'), (2, 'Band-pass')])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: Text(n), selected: fx.filterType == i, onSelected: (_) => change(() => fx.filterType = i)),
                    ),
                ]),
                knob('Cutoff', fx.cutoff, 20, 16000, (v) => fx.cutoff = v, show: (v) => '${v.round()} Hz'),
                knob('Resonance', fx.resonance, 0.5, 12, (v) => fx.resonance = v),
              ]),
              section('Drive', fx.driveOn, (v) => fx.driveOn = v, [knob('Amount', fx.drive, 0, 0.95, (v) => fx.drive = v, show: pct)]),
              section('Bit crusher', fx.crushOn, (v) => fx.crushOn = v, [
                knob('Rate', fx.crushRate, 500, 22000, (v) => fx.crushRate = v, show: (v) => '${v.round()} Hz'),
                knob('Bits', fx.crushBits, 2, 16, (v) => fx.crushBits = v, show: (v) => '${v.round()}'),
              ]),
              section('Chorus', fx.chorusOn, (v) => fx.chorusOn = v, [
                knob('Rate', fx.chorusRate, 0.05, 5, (v) => fx.chorusRate = v, show: (v) => '${v.toStringAsFixed(2)} Hz'),
                knob('Mix', fx.chorusMix, 0, 1, (v) => fx.chorusMix = v, show: pct),
              ]),
              section('Delay', fx.delayOn, (v) => fx.delayOn = v, [
                knob('Time', fx.delayTime, 0.05, 1.5, (v) => fx.delayTime = v, show: (v) => '${(v * 1000).round()} ms'),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => change(() => fx.delayTime = (60 / s.p.bpm / 2).clamp(0.05, 1.5)),
                    child: Text('Set to an 8th note at ${s.p.bpm.round()} BPM', style: TextStyle(color: Qs.purple, fontSize: 12)),
                  ),
                ),
                knob('Feedback', fx.delayFeedback, 0, 0.9, (v) => fx.delayFeedback = v, show: pct),
                knob('Mix', fx.delayMix, 0, 1, (v) => fx.delayMix = v, show: pct),
              ]),
              section('Reverb', fx.reverbOn, (v) => fx.reverbOn = v, [
                knob('Size', fx.reverbSize, 0, 1, (v) => fx.reverbSize = v, show: pct),
                knob('Damping', fx.reverbDamp, 0, 1, (v) => fx.reverbDamp = v, show: pct),
                knob('Mix', fx.reverbMix, 0, 1, (v) => fx.reverbMix = v, show: pct),
              ]),
              section('Tremolo / filter sweep', fx.lfoOn, (v) => fx.lfoOn = v, [
                Row(children: [
                  for (final (tg, n) in const [(LfoTarget.volume, 'Tremolo'), (LfoTarget.cutoff, 'Filter sweep')])
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(label: Text(n), selected: fx.lfoTarget == tg || (tg == LfoTarget.volume && fx.lfoTarget == LfoTarget.pan), onSelected: (_) => change(() => fx.lfoTarget = tg)),
                    ),
                ]),
                knob('Rate', fx.lfoRate, 0.05, 12, (v) => fx.lfoRate = v, show: (v) => '${v.toStringAsFixed(2)} Hz'),
                knob('Depth', fx.lfoDepth, 0, 1, (v) => fx.lfoDepth = v, show: pct),
              ]),
            ]),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text('Cancel', style: TextStyle(color: Qs.muted))),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Qs.purple),
            onPressed: () {
              s.setFx(t.id, fx);
              Navigator.pop(c);
            },
            child: const Text('Apply'),
          ),
        ],
      );
    }),
  );
}

/// The track's effect plug-ins. Changes here count at once, without the dialog's Apply.
class _Plugins extends StatelessWidget {
  const _Plugins({required this.trackId});

  final String trackId;

  @override
  Widget build(BuildContext context) {
    final s = RecordStudio.to;
    if (!Platform.isMacOS && !Platform.isWindows) return const SizedBox.shrink();
    Future<void> run(Future<void> Function() job) async {
      try {
        await job();
      } catch (e) {
        if (context.mounted) Toaster.show(context, '$e');
      }
    }

    return Obx(() {
      s.version.value;
      final list = s.track(trackId)?.plugins ?? const <MsPlugin>[];
      final host = Get.isRegistered<PluginHost>() ? PluginHost.to : null;
      final found = [...?host?.plugins.where((x) => x.format == 'vst3' && x.kind == 'effect')];
      final looking = host?.scanning.value ?? false;
      return Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
        decoration: BoxDecoration(color: Qs.field, borderRadius: Qs.r, border: Border.all(color: list.any((x) => x.on) ? Qs.purple : Qs.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('VST3 plug-ins', style: Qs.body.copyWith(fontWeight: FontWeight.w700)),
          Text(
            s.rack == null ? 'These need the plug-in library: run native/qsvst3/build_mac.sh once and restart Qsounds.' : 'After the effects below, in this order. Changes here are kept straight away.',
            style: Qs.small.copyWith(fontSize: 11),
          ),
          for (final (i, x) in list.indexed)
            Row(children: [
              Expanded(child: Text(x.name, overflow: TextOverflow.ellipsis, style: Qs.body)),
              if (i > 0) IconButton(tooltip: 'Earlier', iconSize: 18, onPressed: () => s.raisePlugin(x.id), icon: Icon(Icons.arrow_upward, color: Qs.muted)),
              IconButton(tooltip: 'Open its window', iconSize: 18, onPressed: s.rack == null ? null : () => run(() => s.openPlugin(x.id)), icon: Icon(Icons.tune, color: Qs.purple)),
              IconButton(tooltip: 'Remove', iconSize: 18, onPressed: () => s.removePlugin(x.id), icon: Icon(Icons.close, color: Qs.muted)),
              Switch(value: x.on, onChanged: (_) => s.togglePlugin(x.id), activeThumbColor: Qs.purple),
            ]),
          if (s.rack != null && host != null)
            Wrap(spacing: 6, children: [
              if (found.isNotEmpty)
                PopupMenuButton<PluginInfo>(
                  tooltip: 'Add a plug-in',
                  color: Qs.raised,
                  onSelected: (x) => s.addPlugin(trackId, path: x.path, classId: x.id, name: x.name, vendor: x.vendor),
                  itemBuilder: (_) => [for (final x in found) PopupMenuItem(value: x, child: Text(x.vendor.isEmpty ? x.name : '${x.name} · ${x.vendor}'))],
                  child: Padding(padding: const EdgeInsets.symmetric(vertical: 8), child: Text('Add plug-in…', style: TextStyle(color: Qs.purple, fontSize: 12, fontWeight: FontWeight.w600))),
                ),
              TextButton(
                onPressed: looking ? null : host.scan,
                child: Text(looking ? 'Looking for plug-ins…' : (found.isEmpty ? 'Find my plug-ins' : 'Look again'), style: TextStyle(color: Qs.purple, fontSize: 12)),
              ),
              if (!looking && found.isEmpty && host.plugins.isNotEmpty) Text('No VST3 effects were found.', style: Qs.small),
            ]),
        ]),
      );
    });
  }
}

/// Starting points for recorded tracks.
final Map<String, KeysFx Function()> _presets = {
  'Clean': KeysFx.new,
  'Vocal': () => KeysFx(eqOn: true, eqLow: 0.7, eqMid: 1.1, eqHigh: 1.35, filterOn: true, filterType: 1, cutoff: 90, resonance: 0.7, reverbOn: true, reverbSize: 0.55, reverbMix: 0.22),
  'Vocal + echo': () => KeysFx(eqOn: true, eqLow: 0.7, eqHigh: 1.3, filterOn: true, filterType: 1, cutoff: 100, resonance: 0.7, delayOn: true, delayTime: 0.3, delayFeedback: 0.3, delayMix: 0.2, reverbOn: true, reverbSize: 0.5, reverbMix: 0.18),
  'Acoustic guitar': () => KeysFx(eqOn: true, eqLow: 0.8, eqMid: 0.95, eqHigh: 1.25, chorusOn: true, chorusMix: 0.2, reverbOn: true, reverbSize: 0.45, reverbMix: 0.15),
  'Crunch guitar': () => KeysFx(driveOn: true, drive: 0.6, eqOn: true, eqLow: 1.1, eqMid: 1.3, eqHigh: 0.8, reverbOn: true, reverbSize: 0.35, reverbMix: 0.12),
  'Bass': () => KeysFx(eqOn: true, eqLow: 1.35, eqMid: 0.9, eqHigh: 0.7, driveOn: true, drive: 0.2),
  'Drums room': () => KeysFx(eqOn: true, eqLow: 1.2, eqHigh: 1.15, reverbOn: true, reverbSize: 0.3, reverbDamp: 0.6, reverbMix: 0.15),
  'Telephone': () => KeysFx(filterOn: true, filterType: 2, cutoff: 1500, resonance: 1.2, driveOn: true, drive: 0.4),
  'Lo-fi': () => KeysFx(crushOn: true, crushRate: 8000, crushBits: 8, filterOn: true, cutoff: 4000, eqOn: true, eqHigh: 0.7),
  'Big hall': () => KeysFx(reverbOn: true, reverbSize: 0.9, reverbDamp: 0.35, reverbMix: 0.4),
};

// ==================================================================================== small parts

class _Btn extends StatelessWidget {
  const _Btn({required this.icon, required this.tip, this.onTap, this.on = false, this.color, this.busy = false});

  final IconData icon;
  final String tip;
  final VoidCallback? onTap;
  final bool on;
  final Color? color;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Qs.text;
    return Tooltip(
      message: tip,
      child: Material(
        color: on ? c.withValues(alpha: 0.22) : Qs.raised,
        borderRadius: Qs.r,
        child: InkWell(
          borderRadius: Qs.r,
          onTap: onTap,
          child: Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(borderRadius: Qs.r, border: Border.all(color: on ? c : Qs.line)),
            child: busy
                ? Padding(padding: const EdgeInsets.all(10), child: CircularProgressIndicator(strokeWidth: 2, color: Qs.purple))
                : Icon(icon, size: 20, color: onTap == null ? Qs.faint : (color ?? Qs.text)),
          ),
        ),
      ),
    );
  }
}

class _TextBtn extends StatelessWidget {
  const _TextBtn({required this.icon, required this.label, this.onTap, this.accent = false, this.menu = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool accent;

  /// Shown as a popup menu's button: no tap of its own, but not greyed out.
  final bool menu;

  @override
  Widget build(BuildContext context) {
    final fg = onTap == null && !menu ? Qs.faint : (accent ? Qs.on(Qs.purple) : Qs.text);
    return Material(
      color: accent ? Qs.purple : Qs.raised,
      borderRadius: Qs.r,
      child: InkWell(
        borderRadius: Qs.r,
        onTap: onTap,
        child: Container(
          height: 34,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(borderRadius: Qs.r, border: Border.all(color: accent ? Qs.purple : Qs.line)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon, size: 16, color: fg),
            const SizedBox(width: 6),
            Text(label, style: TextStyle(color: fg, fontSize: 12.5, fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle({required this.icon, required this.label, required this.on, required this.onTap});

  final IconData icon;
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Material(
        color: on ? Qs.purpleWash : Qs.raised,
        borderRadius: Qs.r,
        child: InkWell(
          borderRadius: Qs.r,
          onTap: onTap,
          child: Container(
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(borderRadius: Qs.r, border: Border.all(color: on ? Qs.purple : Qs.line)),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 16, color: on ? Qs.text : Qs.muted),
              const SizedBox(width: 6),
              Text(label, style: TextStyle(color: on ? Qs.text : Qs.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );
}

class _Small extends StatelessWidget {
  const _Small({required this.label, required this.tip, required this.on, required this.color, required this.onTap});

  final String label;
  final String tip;
  final bool on;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tip,
        child: Padding(
          padding: const EdgeInsets.only(right: 4),
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(5),
            child: Container(
              width: 28,
              height: 24,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? color : Qs.field, borderRadius: BorderRadius.circular(5), border: Border.all(color: on ? color : Qs.line)),
              child: Text(label, style: TextStyle(color: on ? Qs.on(color) : Qs.muted, fontSize: 11, fontWeight: FontWeight.w800)),
            ),
          ),
        ),
      );
}

class _Stepper extends StatelessWidget {
  const _Stepper({required this.label, required this.value, required this.onMinus, required this.onPlus, required this.onEdit});

  final String label;
  final String value;
  final VoidCallback onMinus, onPlus, onEdit;

  @override
  Widget build(BuildContext context) => Container(
        height: 36,
        decoration: BoxDecoration(color: Qs.raised, borderRadius: Qs.r, border: Border.all(color: Qs.line)),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(visualDensity: VisualDensity.compact, icon: Icon(Icons.remove, size: 16, color: Qs.muted), onPressed: onMinus),
          InkWell(
            onTap: onEdit,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Text('$value $label', style: Qs.mono.copyWith(fontWeight: FontWeight.w700)),
            ),
          ),
          IconButton(visualDensity: VisualDensity.compact, icon: Icon(Icons.add, size: 16, color: Qs.muted), onPressed: onPlus),
        ]),
      );
}

class _Choice<T> extends StatelessWidget {
  const _Choice({required this.value, required this.items, required this.onChanged});

  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: Qs.raised, borderRadius: Qs.r, border: Border.all(color: Qs.line)),
        child: DropdownButtonHideUnderline(
          child: DropdownButton<T>(
            value: items.containsKey(value) ? value : items.keys.first,
            dropdownColor: Qs.raised,
            style: Qs.body,
            items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) {
              if (v != null) onChanged(v);
            },
          ),
        ),
      );
}

Future<void> _askText(BuildContext context, String title, String initial, void Function(String) done) async {
  final ctl = TextEditingController(text: initial);
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: Qs.panel,
      title: Text(title, style: Qs.title),
      content: TextField(controller: ctl, autofocus: true, style: Qs.body, onSubmitted: (_) => Navigator.pop(c, true)),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel', style: TextStyle(color: Qs.muted))),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: Qs.purple), onPressed: () => Navigator.pop(c, true), child: const Text('OK')),
      ],
    ),
  );
  if (ok == true) done(ctl.text);
}

Future<void> _askNumber(BuildContext context, String title, String initial, void Function(double) done) =>
    _askText(context, title, initial, (v) {
      final n = double.tryParse(v.trim());
      if (n != null) done(n);
    });

Future<bool> _confirm(BuildContext context, String title, String body) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: Qs.panel,
      title: Text(title, style: Qs.title),
      content: Text(body, style: Qs.body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel', style: TextStyle(color: Qs.muted))),
        FilledButton(style: FilledButton.styleFrom(backgroundColor: Qs.red), onPressed: () => Navigator.pop(c, true), child: const Text('Delete')),
      ],
    ),
  );
  return ok == true;
}
