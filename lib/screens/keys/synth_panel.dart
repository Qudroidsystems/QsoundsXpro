import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'dart:io';

import '../../audio/keys/keys_service.dart';
import '../../audio/keys/live_synth.dart';
import '../../audio/keys/macros.dart';
import '../../audio/keys/patch_file.dart';
import '../../audio/keys/tuning.dart';
import '../../audio/keys/wavetable.dart';
import '../../controllers/player.dart';
import '../../services/file_chooser.dart';
import '../pro/panes.dart' show Segmented;
import '../../audio/keys/synth_patch.dart';
import '../../ui/tokens.dart';
import '../../ui/toast.dart';
import '../../ui/widgets.dart';

/// Edits the synth patch a Keys layer plays: two oscillators (wave, pitch, unison, shape), sub
/// and noise, and the amplitude envelope. Changes are heard a moment later (the notes are
/// rendered again); a factory patch is copied into "my patches" on the first change.
class SynthPanel extends StatefulWidget {
  const SynthPanel({super.key, required this.layer});

  final int layer;

  @override
  State<SynthPanel> createState() => _SynthPanelState();
}

class _SynthPanelState extends State<SynthPanel> {
  KeysService get _k => KeysService.to;
  late final TextEditingController _name = TextEditingController(text: _patch?.name ?? '');

  SynthPatch? get _patch {
    if (widget.layer >= _k.layers.length) return null;
    final s = _k.layers[widget.layer].sound;
    return s.startsWith('synth:') ? _k.synthPatch(s.substring(6)) : null;
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WavetableLibrary.to.refresh();
  }

  /// The scene being edited: 0 A, 1 B.
  int _scene = 0;

  /// Applies [edit] to the scene being edited (scene B is made from a copy of A the first time).
  void _sedit(void Function(SynthPatch p) edit) => _edit((p) => edit(_scene == 1 && p.liveOn ? p.ensureSceneB() : p));

  static const _noteNames = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
  static String _note(int n) => '${_noteNames[n % 12]}${n ~/ 12 - 1}';

  /// Scenes: which one is being edited, and how the two are played.
  Widget _scenes(SynthPatch p) => Wrap(spacing: 12, runSpacing: 6, crossAxisAlignment: WrapCrossAlignment.center, children: [
        Text('Scene', style: TextStyle(color: Qs.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
        Segmented(
          items: const ['A', 'B'],
          index: _scene,
          itemWidth: 44,
          onChanged: (i) {
            if (i == 1 && p.sceneB == null) {
              _edit((p) {
                p.ensureSceneB();
                if (p.sceneMode == 0) p.sceneMode = 2;
              });
            }
            setState(() => _scene = i);
          },
        ),
        SizedBox(width: 110, child: _dropdown(SynthPatch.sceneModes, p.sceneMode, (v) => _edit((p) => p.sceneMode = v))),
        if (p.sceneMode == 1)
          Row(mainAxisSize: MainAxisSize.min, children: [
            Text('Split at', style: Qs.small),
            QsIconButton(Icons.remove, size: 24, iconSize: 13, onPressed: p.splitNote > 0 ? () => _edit((p) => p.splitNote--) : null),
            SizedBox(width: 34, child: Text(_note(p.splitNote), textAlign: TextAlign.center, style: Qs.body)),
            QsIconButton(Icons.add, size: 24, iconSize: 13, onPressed: p.splitNote < 127 ? () => _edit((p) => p.splitNote++) : null),
          ]),
        Text(
          const [
            'Only scene A plays.',
            'Notes below the split play A, the rest B.',
            'A and B play together on every note.',
            'MIDI channel 2 plays B, the other channels A: two keyboards, two sounds.',
          ][p.sceneMode],
          style: Qs.small,
        ),
      ]);

  /// Applies [edit] to the layer's own copy of the patch and lets the layer hear it.
  void _edit(void Function(SynthPatch p) edit) {
    final wasFactory = _patch?.factory ?? false;
    final p = _k.editableSynth(widget.layer);
    if (p == null) return;
    _k.synthHistory.before(p);
    edit(p);
    _k.updateSynth(p);
    setState(() {});
    if (wasFactory) {
      _name.text = p.name;
      QsToast.show('Saved as “${p.name}” in your synth patches', icon: Icons.graphic_eq, seconds: 2);
    }
  }

  void _undo({bool redo = false}) {
    final id = _patch?.id;
    if (id == null) return;
    _k.undoSynth(id, redo: redo);
    _name.text = _patch?.name ?? '';
    if (_patch?.sceneB == null) _scene = 0;
    setState(() {});
  }

  /// Saves the patch as a file, its wavetables inside.
  Future<void> _saveFile(SynthPatch p) async {
    try {
      final path = await FileChooser.save(name: PatchFile.fileName(p), bytes: await PatchFile.encode(p), prompt: 'Save this patch as a file');
      if (path != null) QsToast.show('“${p.name}” saved as a file', icon: Icons.check, seconds: 2);
    } catch (e) {
      QsToast.error(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = _patch;
    if (p == null) return const SizedBox.shrink();
    // The scene being edited: B only while the live engine plays the patch.
    final live = p.liveOn && QsSynthLib.available;
    final sp = live && _scene == 1 && p.sceneB != null ? p.sceneB! : p;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(10), border: Border.all(color: Qs.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.graphic_eq, size: 16, color: Qs.purple),
          const SizedBox(width: 8),
          SizedBox(
            width: 200,
            height: 30,
            child: TextField(
              controller: _name,
              style: TextStyle(color: Qs.text, fontSize: 13, fontWeight: FontWeight.w700),
              decoration: InputDecoration(isDense: true, filled: true, fillColor: Qs.field, contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7), border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide.none)),
              onSubmitted: (v) => _edit((p) => p.name = v.trim().isEmpty ? p.name : v.trim()),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: Text(p.factory ? 'Factory patch: your first change makes your own copy' : 'Your patch · saved as you go', style: Qs.small, overflow: TextOverflow.ellipsis)),
          QsIconButton(Icons.copy, size: 28, iconSize: 15, tooltip: 'Duplicate this patch', onPressed: () async {
            final copy = _k.newSynth(from: p);
            copy.fx = _k.layers[widget.layer].fx.copy();
            await _k.setSound(widget.layer, copy.sound);
            _name.text = copy.name;
            setState(() {});
          }),
          QsIconButton(Icons.bookmark_add_outlined, size: 28, iconSize: 15, tooltip: "Keep this layer's filter and effects in the patch", onPressed: () {
            _edit((_) {});
            _k.keepFxInSynth(widget.layer);
            QsToast.show('Filter and effects kept in “${_patch?.name}”', icon: Icons.check, seconds: 2);
          }),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          if (!p.factory) ...[
            Text('Category', style: Qs.small),
            const SizedBox(width: 10),
            SizedBox(width: 130, child: _dropdown(SynthPatch.categories, SynthPatch.categories.indexOf(p.group), (i) => _edit((p) => p.category = SynthPatch.categories[i]))),
          ],
          const Spacer(),
          QsIconButton(Icons.undo, size: 28, iconSize: 15, tooltip: 'Undo the last change', onPressed: _k.synthHistory.canUndo(p.id) ? _undo : null),
          QsIconButton(Icons.redo, size: 28, iconSize: 15, tooltip: 'Redo', onPressed: _k.synthHistory.canRedo(p.id) ? () => _undo(redo: true) : null),
          QsIconButton(Icons.save_alt, size: 28, iconSize: 15, tooltip: 'Save this patch as a file', onPressed: () => _saveFile(p)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Transform.scale(
            scale: 0.8,
            child: Switch(value: p.liveOn, activeThumbColor: Qs.purple, onChanged: QsSynthLib.available ? (v) => _edit((p) => p.liveOn = v) : null),
          ),
          Text('Live engine', style: TextStyle(color: Qs.text, fontSize: 12.5, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              QsSynthLib.available
                  ? (p.liveOn
                      ? 'Played live: a filter on every note, modulation, MPE and microtuning. Changes are heard at once.'
                      : 'Turn on for a filter on every note, LFOs, a mod matrix, glide, MPE and microtuning.')
                  : 'The live engine runs on Mac and Windows once native/qssynth is built (see the README).',
              style: Qs.small,
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
            ),
          ),
        ]),
        if (p.liveOn && QsSynthLib.available) ...[
          const SizedBox(height: 8),
          _scenes(p),
        ],
        const SizedBox(height: 8),
        LayoutBuilder(builder: (context, box) {
          final cols = max(1, (box.maxWidth / 300).floor());
          final w = (box.maxWidth - (cols - 1) * 10) / cols;
          return Wrap(spacing: 10, runSpacing: 10, children: [
            for (var i = 0; i < 3; i++) _osc(w, i, sp.oscs[i], live: p.liveOn && QsSynthLib.available),
            _card(w, 'Sub & noise', Icons.blur_linear, [
              _slider('Sub', sp.subLevel, (v) => _sedit((p) => p.subLevel = v), '${(sp.subLevel * 100).round()}%'),
              _slider('Noise', sp.noiseLevel, (v) => _sedit((p) => p.noiseLevel = v), '${(sp.noiseLevel * 100).round()}%'),
            ]),
            _card(w, 'Envelope', Icons.show_chart, [
              SizedBox(height: 46, child: CustomPaint(size: Size.infinite, painter: _EnvPainter(sp, Qs.purple, Qs.line))),
              const SizedBox(height: 4),
              _slider('Attack', _logPos(sp.attack, 0.001, 4), (v) => _sedit((p) => p.attack = _logVal(v, 0.001, 4)), _secs(sp.attack)),
              _slider('Decay', _logPos(sp.decay, 0.01, 4), (v) => _sedit((p) => p.decay = _logVal(v, 0.01, 4)), _secs(sp.decay)),
              _slider('Sustain', sp.sustain, (v) => _sedit((p) => p.sustain = v < 0.02 ? 0 : v), '${(sp.sustain * 100).round()}%'),
              _slider('Release', _logPos(sp.release, 0.01, 6), (v) => _sedit((p) => p.release = _logVal(v, 0.01, 6)), _secs(sp.release)),
            ]),
            if (p.liveOn && QsSynthLib.available) ..._live(w, sp.live),
          ]);
        }),
        const SizedBox(height: 8),
        Text(
            p.liveOn && QsSynthLib.available
                ? 'MPE: set your controller to MPE mode (notes on channels 2–16); bend, pressure and slide then work per note.'
                : 'The filter, LFO and effects are in the ⚙︎ panel. Notes are made again after each change, so the sound updates a moment later.',
            style: TextStyle(color: Qs.faint, fontSize: 11)),
      ]),
    );
  }


  // ---------------------------------------------------------------- live engine

  List<Widget> _live(double w, LiveSettings l) => [
        _card(w, 'Filter (every note)', Icons.filter_alt_outlined, [
          _labeled('Type', _dropdown(LiveSettings.filterTypes, l.filterType, (i) => _sedit((p) => p.live.filterType = i))),
          _slider('Cutoff', _logPos(l.cutoff, 16, 20000), (v) => _sedit((p) => p.live.cutoff = _logVal(v, 16, 20000)), _hz(l.cutoff)),
          _slider('Resonance', l.resonance, (v) => _sedit((p) => p.live.resonance = v), '${(l.resonance * 100).round()}%'),
          _slider('Key track', l.keyTrack, (v) => _sedit((p) => p.live.keyTrack = v), '${(l.keyTrack * 100).round()}%'),
          _slider('Env amount', (l.filterEnv + 6) / 12, (v) => _sedit((p) => p.live.filterEnv = _snap(v * 12 - 6)), '${l.filterEnv >= 0 ? '+' : ''}${l.filterEnv.toStringAsFixed(1)} oct'),
          _slider('Drive', l.drive, (v) => _sedit((p) => p.live.drive = v), '${(l.drive * 100).round()}%'),
        ], on: l.filterOn, toggle: (v) => _sedit((p) => p.live.filterOn = v)),
        _card(w, 'Filter 2', Icons.filter_alt_outlined, [
          _labeled('Type', _dropdown(LiveSettings.filterTypes, l.f2Type, (i) => _sedit((p) => p.live.f2Type = i))),
          _slider('Cutoff', _logPos(l.f2Cutoff, 16, 20000), (v) => _sedit((p) => p.live.f2Cutoff = _logVal(v, 16, 20000)), _hz(l.f2Cutoff)),
          _slider('Resonance', l.f2Resonance, (v) => _sedit((p) => p.live.f2Resonance = v), '${(l.f2Resonance * 100).round()}%'),
          _slider('Key track', l.f2KeyTrack, (v) => _sedit((p) => p.live.f2KeyTrack = v), '${(l.f2KeyTrack * 100).round()}%'),
          _slider('Env amount', (l.f2Env + 6) / 12, (v) => _sedit((p) => p.live.f2Env = _snap(v * 12 - 6)), '${l.f2Env >= 0 ? '+' : ''}${l.f2Env.toStringAsFixed(1)} oct'),
        ], on: l.f2On, toggle: (v) => _sedit((p) => p.live.f2On = v)),
        _card(w, 'Routing & shaper', Icons.alt_route, [
          Segmented(items: LiveSettings.filterRoutes, index: l.filterRoute, itemWidth: 70, onChanged: (i) => _sedit((p) => p.live.filterRoute = i)),
          const SizedBox(height: 6),
          Text(const ['Filter 1 › shaper › filter 2', 'Filter 1 + filter 2 › shaper', 'Filter 1 left, filter 2 right › shaper'][l.filterRoute], style: Qs.small),
          const SizedBox(height: 4),
          _labeled('Shaper', _dropdown(LiveSettings.shaperTypes, l.shaperType, (i) => _sedit((p) => p.live.shaperType = i))),
          if (l.shaperType > 0) _slider('Drive', l.shaperDrive, (v) => _sedit((p) => p.live.shaperDrive = v), '${(l.shaperDrive * 100).round()}%'),
        ]),
        _card(w, 'FM, sync & ring', Icons.hub_outlined, [
          _labeled('FM', _dropdown(LiveSettings.fmRoutes, l.fmRoute, (i) => _sedit((p) => p.live.fmRoute = i))),
          if (l.fmRoute > 0) _slider('FM depth', l.fmDepth, (v) => _sedit((p) => p.live.fmDepth = v), '${(l.fmDepth * 100).round()}%'),
          _slider('Ring 1×2', l.ring12, (v) => _sedit((p) => p.live.ring12 = v < 0.01 ? 0 : v), '${(l.ring12 * 100).round()}%'),
          _slider('Ring 2×3', l.ring23, (v) => _sedit((p) => p.live.ring23 = v < 0.01 ? 0 : v), '${(l.ring23 * 100).round()}%'),
          Row(children: [
            Text('Sync 2 › 1', style: Qs.small),
            Transform.scale(scale: 0.7, child: Switch(value: l.sync2, activeThumbColor: Qs.purple, onChanged: (v) => _sedit((p) => p.live.sync2 = v))),
            const SizedBox(width: 8),
            Text('Sync 3 › 1', style: Qs.small),
            Transform.scale(scale: 0.7, child: Switch(value: l.sync3, activeThumbColor: Qs.purple, onChanged: (v) => _sedit((p) => p.live.sync3 = v))),
          ]),
          Text('A modulator still sounds at its level: set it to 0 to hear only the carrier.', style: TextStyle(color: Qs.faint, fontSize: 11)),
        ]),
        _card(w, 'Mod envelope', Icons.show_chart, [
          Text('Moves the filter (Env amount) and anything in the mod matrix.', style: TextStyle(color: Qs.faint, fontSize: 11)),
          _slider('Attack', _logPos(l.modA, 0.001, 8), (v) => _sedit((p) => p.live.modA = _logVal(v, 0.001, 8)), _secs(l.modA)),
          _slider('Decay', _logPos(l.modD, 0.01, 8), (v) => _sedit((p) => p.live.modD = _logVal(v, 0.01, 8)), _secs(l.modD)),
          _slider('Sustain', l.modS, (v) => _sedit((p) => p.live.modS = v), '${(l.modS * 100).round()}%'),
          _slider('Release', _logPos(l.modR, 0.01, 8), (v) => _sedit((p) => p.live.modR = _logVal(v, 0.01, 8)), _secs(l.modR)),
        ]),
        _card(w, 'Drawn envelope', Icons.draw_outlined, [
          Text('Draw a shape, then pick "Drawn env" as a source in the mod matrix. Drag to add or move points, double-tap one to remove it.',
              style: TextStyle(color: Qs.faint, fontSize: 11)),
          const SizedBox(height: 6),
          _MsegEditor(points: l.mseg, loop: l.msegLoop, onChanged: (pts) => _sedit((p) => p.live.mseg = pts)),
          const SizedBox(height: 6),
          Wrap(spacing: 4, runSpacing: 4, children: [
            for (final e in MsegPoint.shapes.entries) QsPill(e.key, dense: true, onTap: () => _sedit((p) => p.live.mseg = e.value())),
          ]),
          const SizedBox(height: 4),
          _slider('Length', _logPos(l.msegLength, 0.02, 30), (v) => _sedit((p) => p.live.msegLength = _logVal(v, 0.02, 30)), _secs(l.msegLength)),
          Row(children: [
            Transform.scale(scale: 0.7, child: Switch(value: l.msegLoop, activeThumbColor: Qs.purple, onChanged: (v) => _sedit((p) => p.live.msegLoop = v))),
            Text(l.msegLoop ? 'Loops while the note sounds' : 'Plays once, then holds its end', style: Qs.small),
          ]),
        ]),
        for (var i = 0; i < 6; i++)
          _card(w, 'LFO ${i + 1}', Icons.waves, [
            _labeled('Shape', _dropdown(LiveLfo.shapes, l.lfos[i].shape, (v) => _sedit((p) => p.live.lfos[i].shape = v))),
            _labeled('Sync', _dropdown(LiveLfo.syncNames, max(0, LiveLfo.syncs.indexOf(l.lfos[i].sync)), (v) => _sedit((p) => p.live.lfos[i].sync = LiveLfo.syncs[v]))),
            if (l.lfos[i].sync == 0)
              _slider('Rate', _logPos(l.lfos[i].rate, 0.01, 30), (v) => _sedit((p) => p.live.lfos[i].rate = _logVal(v, 0.01, 30)), '${l.lfos[i].rate.toStringAsFixed(l.lfos[i].rate < 1 ? 2 : 1)} Hz'),
            if (l.lfos[i].shape == 5) ...[
              const SizedBox(height: 4),
              _StepsEditor(steps: l.lfos[i].steps, onChanged: (st) => _sedit((p) => p.live.lfos[i].steps = st)),
              Row(children: [
                _stepper('Steps', l.lfos[i].steps.length, 1, 16, (n) => _sedit((p) {
                      final st = p.live.lfos[i].steps;
                      p.live.lfos[i].steps = [for (var k = 0; k < n; k++) k < st.length ? st[k] : 0.0];
                    })),
              ]),
            ],
            Row(children: [
              Transform.scale(scale: 0.7, child: Switch(value: l.lfos[i].retrigger, activeThumbColor: Qs.purple, onChanged: (v) => _sedit((p) => p.live.lfos[i].retrigger = v))),
              Text('Start again on each note', style: Qs.small),
            ]),
            _slider('Delay', sqrt(l.lfos[i].delay / 10), (v) => _sedit((p) => p.live.lfos[i].delay = v < 0.02 ? 0 : v * v * 10), l.lfos[i].delay == 0 ? 'Off' : _secs(l.lfos[i].delay)),
            _slider('Fade in', sqrt(l.lfos[i].fade / 10), (v) => _sedit((p) => p.live.lfos[i].fade = v < 0.02 ? 0 : v * v * 10), l.lfos[i].fade == 0 ? 'Off' : _secs(l.lfos[i].fade)),
          ]),
        _card(w, 'Effects rack', Icons.graphic_eq, [
          for (var k = 0; k < 4; k++) ...[
            Row(children: [
              SizedBox(width: 66, child: Text('Slot ${k + 1}', style: Qs.small)),
              Expanded(child: _dropdown(LiveFx.types, l.rack[k].type, (v) => _sedit((p) => p.live.rack[k].type = v))),
            ]),
            if (l.rack[k].type > 0) ...[
              _slider('Mix', l.rack[k].mix, (v) => _sedit((p) => p.live.rack[k].mix = v), '${(l.rack[k].mix * 100).round()}%'),
              for (var n = 0; n < 4; n++)
                if (LiveFx.knobs[l.rack[k].type][n].isNotEmpty)
                  _slider(LiveFx.knobs[l.rack[k].type][n], l.rack[k].values[n], (v) => _sedit((p) => p.live.rack[k].setKnob(n, v)), '${(l.rack[k].values[n] * 100).round()}%'),
            ],
            if (k < 3) Divider(height: 10, color: Qs.line),
          ],
          Text('Played in order, before the delay and reverb.', style: TextStyle(color: Qs.faint, fontSize: 11)),
        ]),
        _card(w, 'Tempo & macros', Icons.tune, [
          Row(children: [
            Transform.scale(scale: 0.7, child: Switch(value: l.followTempo, activeThumbColor: Qs.purple, onChanged: (v) => _sedit((p) => p.live.followTempo = v))),
            Expanded(child: Text('Follow the app\'s tempo', style: Qs.small)),
          ]),
          if (l.followTempo)
            Obx(() => _labeled('Tempo', Text('${Player.to.bpm.value.round()} BPM', style: Qs.body)))
          else
            _slider('Tempo', (l.tempo - 40) / 200, (v) => _sedit((p) => p.live.tempo = (40 + v * 200).roundToDouble()), '${l.tempo.round()} BPM'),
          const SizedBox(height: 4),
          Obx(() {
            final m = MacroBank.to;
            return Column(children: [
              for (var k = 0; k < MacroBank.count; k++)
                Row(children: [
                  SizedBox(width: 66, child: Text(m.names[k], style: Qs.small, overflow: TextOverflow.ellipsis)),
                  Expanded(child: QsSlider(value: m.values[k], onChanged: (v) => m.set(k, v))),
                  SizedBox(
                    width: 64,
                    child: TextButton(
                      style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 26)),
                      onPressed: () => m.learn(k),
                      onLongPress: () => m.forget(k),
                      child: Text(
                        m.learning.value == k ? 'Move a knob…' : (m.controllerOf(k) == null ? 'Learn' : 'CC ${m.controllerOf(k)}'),
                        style: TextStyle(fontSize: 10.5, color: m.learning.value == k ? Qs.purple : Qs.muted),
                      ),
                    ),
                  ),
                ]),
            ]);
          }),
          Text('Learn, then move a knob, slider or pedal on any keyboard. Hold to forget. Use a macro in the mod matrix to choose what it moves.',
              style: TextStyle(color: Qs.faint, fontSize: 11)),
        ]),
        _card(w, 'Mod matrix', Icons.hub_outlined, [
          // The slots in use and one or two free ones, so sixteen don't crowd the card.
          for (var k = 0; k < (l.mods.lastIndexWhere((m) => m.source != 0 || m.destination != 0) + 3).clamp(6, LiveSettings.modSlots); k++)
            Row(children: [
              Expanded(child: _dropdown(LiveMod.sources, l.mods[k].source, (v) => _sedit((p) => p.live.mods[k].source = v))),
              Icon(Icons.arrow_forward, size: 12, color: Qs.faint),
              Expanded(child: _dropdown(LiveMod.destinations, l.mods[k].destination, (v) => _sedit((p) => p.live.mods[k].destination = v))),
              SizedBox(width: 90, child: QsSlider(value: (l.mods[k].amount + 1) / 2, onChanged: (v) => _sedit((p) => p.live.mods[k].amount = _snap(v * 2 - 1)))),
              SizedBox(width: 34, child: Text('${(l.mods[k].amount * 100).round()}', textAlign: TextAlign.right, style: TextStyle(color: Qs.muted, fontSize: 10.5))),
            ]),
        ]),
        _card(w, 'Voices & expression', Icons.piano_outlined, [
          Row(children: [
            _stepper('Voices', l.poly, 1, 32, (v) => _sedit((p) => p.live.poly = v)),
            const Spacer(),
            Text('Mono', style: Qs.small),
            Transform.scale(scale: 0.7, child: Switch(value: l.mono, activeThumbColor: Qs.purple, onChanged: (v) => _sedit((p) => p.live.mono = v))),
          ]),
          _slider('Glide', l.glide / 2, (v) => _sedit((p) => p.live.glide = v < 0.01 ? 0 : v * 2), l.glide == 0 ? 'Off' : _secs(l.glide)),
          Row(children: [_stepper('Bend ±', l.bendRange, 0, 24, (v) => _sedit((p) => p.live.bendRange = v))]),
          Row(children: [
            Transform.scale(scale: 0.7, child: Switch(value: l.mpe, activeThumbColor: Qs.purple, onChanged: (v) => _sedit((p) => p.live.mpe = v))),
            Text('MPE', style: Qs.small),
            const Spacer(),
            if (l.mpe) _stepper('Note bend ±', l.mpeRange, 1, 96, (v) => _sedit((p) => p.live.mpeRange = v)),
          ]),
        ]),
        _card(w, 'Tuning', Icons.tune, [
          Text(l.tuning == null ? 'Equal temperament (A = 440 Hz)' : l.tuningName ?? 'Tuning', style: Qs.body),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: [
            QsPill('Load a Scala file (.scl)…', icon: Icons.file_open_outlined, dense: true, onTap: _loadScala),
            if (l.tuning != null)
              QsPill('Equal temperament', icon: Icons.restart_alt, dense: true, onTap: () => _sedit((p) {
                    p.live.tuning = null;
                    p.live.tuningName = null;
                  })),
          ]),
          const SizedBox(height: 4),
          Text('The scale starts on middle C and repeats up and down the keyboard.', style: TextStyle(color: Qs.faint, fontSize: 11)),
        ]),
        _card(w, 'Delay & reverb', Icons.blur_circular, [
          _slider('Delay time', _logPos(l.delayTime, 0.02, 2), (v) => _sedit((p) => p.live.delayTime = _logVal(v, 0.02, 2)), _secs(l.delayTime)),
          _slider('Feedback', l.delayFeedback / 0.92, (v) => _sedit((p) => p.live.delayFeedback = v * 0.92), '${(l.delayFeedback / 0.92 * 100).round()}%'),
          _slider('Delay mix', l.delayMix, (v) => _sedit((p) => p.live.delayMix = v < 0.01 ? 0 : v), '${(l.delayMix * 100).round()}%'),
          _slider('Room size', l.reverbSize, (v) => _sedit((p) => p.live.reverbSize = v), '${(l.reverbSize * 100).round()}%'),
          _slider('Damping', l.reverbDamp, (v) => _sedit((p) => p.live.reverbDamp = v), '${(l.reverbDamp * 100).round()}%'),
          _slider('Reverb mix', l.reverbMix, (v) => _sedit((p) => p.live.reverbMix = v < 0.01 ? 0 : v), '${(l.reverbMix * 100).round()}%'),
        ]),
      ];

  /// Adds wavetable files to the library and plays the first with oscillator [i].
  Future<void> _loadWavetables(int i) async {
    final paths = await FileChooser.pickPaths(extensions: const ['wav', 'wt'], prompt: 'Choose wavetables (WAV or Surge .wt)');
    String? first;
    Object? problem;
    for (final p in paths) {
      try {
        final name = await WavetableLibrary.to.add(p);
        first ??= name;
      } catch (e) {
        problem = e;
      }
    }
    if (!mounted) return;
    if (first != null) _sedit((p) => p.oscs[i].table = first);
    if (problem != null) QsToast.error(problem);
  }

  /// Which wavetable an oscillator plays, and what it looks like at its position.
  Widget _wavetable(int i, SynthOsc o) => Obx(() {
        final files = WavetableLibrary.to.files.toList();
        final t = o.table;
        final missing = t != null && !files.contains(t);
        final items = [null, ...files, if (missing) t];
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            SizedBox(width: 66, child: Text('Table', style: Qs.small)),
            Expanded(
              child: _dropdown(
                [for (final f in items) f == null ? 'Built-in' : '${WavetableLibrary.title(f)}${f == t && missing ? ' (missing)' : ''}'],
                items.indexOf(t),
                (v) => _sedit((p) => p.oscs[i].table = items[v]),
              ),
            ),
            QsIconButton(Icons.file_open_outlined, size: 26, iconSize: 15, tooltip: 'Load wavetables (WAV or Surge .wt)', onPressed: () => _loadWavetables(i)),
          ]),
          if (t != null && !missing)
            FutureBuilder<Wavetable?>(
              future: WavetableLibrary.to.load(t),
              builder: (_, s) => SizedBox(height: 46, child: s.data == null ? null : CustomPaint(size: Size.infinite, painter: _TablePainter(s.data!, o.shape, Qs.purple, Qs.line))),
            ),
        ]);
      });

  Future<void> _loadScala() async {
    final paths = await FileChooser.pickPaths(extensions: const ['scl'], prompt: 'Choose a Scala tuning file', multiple: false);
    if (paths.isEmpty) return;
    try {
      final (name, hz) = Tuning.fromScala(await File(paths.first).readAsString());
      _sedit((p) {
        p.live.tuningName = name;
        p.live.tuning = hz;
      });
      QsToast.show('Tuning: $name', icon: Icons.tune, seconds: 2);
    } catch (e) {
      QsToast.error(e);
    }
  }

  Widget _dropdown(List<String> items, int value, ValueChanged<int> onChanged) => DropdownButton<int>(
        value: value.clamp(0, items.length - 1),
        isDense: true,
        isExpanded: true,
        underline: const SizedBox.shrink(),
        dropdownColor: Qs.raised,
        style: TextStyle(color: Qs.text, fontSize: 12),
        items: [for (var i = 0; i < items.length; i++) DropdownMenuItem(value: i, child: Text(items[i], overflow: TextOverflow.ellipsis))],
        onChanged: (v) => v == null ? null : onChanged(v),
      );

  Widget _labeled(String label, Widget child) => Row(children: [
        SizedBox(width: 66, child: Text(label, style: Qs.small)),
        Expanded(child: child),
      ]);

  static double _snap(double v, {double to = 0}) => (v - to).abs() < 0.04 ? to : v;
  static String _hz(double v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(v >= 10000 ? 1 : 2)} kHz' : '${v.round()} Hz';

  Widget _osc(double width, int i, SynthOsc o, {bool live = false}) {
    final shape = o.wave.shapeLabel;
    return _card(width, 'Oscillator ${i + 1}', Icons.waves, [
      Wrap(spacing: 4, runSpacing: 4, children: [
        for (final w in SynthWave.values)
          if (live || !w.liveOnly || o.wave == w) QsPill(w.label, dense: true, selected: o.wave == w, onTap: () => _sedit((p) => p.oscs[i].wave = w)),
      ]),
      const SizedBox(height: 6),
      Row(children: [
        _stepper('Oct', o.octave, -3, 3, (v) => _sedit((p) => p.oscs[i].octave = v)),
        const SizedBox(width: 10),
        _stepper('Semi', o.semi, -12, 12, (v) => _sedit((p) => p.oscs[i].semi = v)),
      ]),
      _slider('Fine', (o.fine + 50) / 100, (v) => _sedit((p) => p.oscs[i].fine = ((v * 100 - 50).abs() < 2 ? 0 : v * 100 - 50)), '${o.fine >= 0 ? '+' : ''}${o.fine.round()} ct'),
      _slider('Level', o.level, (v) => _sedit((p) => p.oscs[i].level = v), '${(o.level * 100).round()}%'),
      if (o.wave == SynthWave.wavetable && live && (QsSynthLib.instance?.playsWavetables ?? false)) _wavetable(i, o),
      if (shape != null) _slider(shape, o.shape, (v) => _sedit((p) => p.oscs[i].shape = v), '${(o.shape * 100).round()}%'),
      if (o.wave == SynthWave.fm) _slider('Ratio', (o.ratio - 0.5) / 7.5, (v) => _sedit((p) => p.oscs[i].ratio = max(0.5, ((0.5 + v * 7.5) * 2).roundToDouble() / 2)), '×${o.ratio.toStringAsFixed(1)}'),
      Row(children: [
        _stepper('Unison', o.unison, 1, 7, (v) => _sedit((p) => p.oscs[i].unison = v)),
      ]),
      if (o.unison > 1) _slider('Spread', o.spread / 50, (v) => _sedit((p) => p.oscs[i].spread = v * 50), '±${o.spread.round()} ct'),
    ], on: o.on, toggle: (v) => _sedit((p) => p.oscs[i].on = v));
  }

  Widget _card(double width, String title, IconData icon, List<Widget> body, {bool on = true, ValueChanged<bool>? toggle}) => Container(
        width: width,
        padding: const EdgeInsets.fromLTRB(10, 6, 10, 8),
        decoration: BoxDecoration(color: Qs.panel, borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? Qs.purple.withValues(alpha: 0.6) : Qs.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SizedBox(
            height: 28,
            child: Row(children: [
              Icon(icon, size: 15, color: on ? Qs.purple : Qs.faint),
              const SizedBox(width: 6),
              Expanded(child: Text(title, style: TextStyle(color: on ? Qs.text : Qs.muted, fontSize: 12.5, fontWeight: FontWeight.w700))),
              if (toggle != null) Transform.scale(scale: 0.75, child: Switch(value: on, onChanged: toggle, activeThumbColor: Qs.purple)),
            ]),
          ),
          Opacity(opacity: on ? 1 : 0.5, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: body)),
        ]),
      );

  Widget _stepper(String label, int value, int lo, int hi, ValueChanged<int> onChanged) => Row(mainAxisSize: MainAxisSize.min, children: [
        Text(label, style: Qs.small),
        QsIconButton(Icons.remove, size: 24, iconSize: 13, onPressed: value > lo ? () => onChanged(value - 1) : null),
        SizedBox(width: 26, child: Text(value > 0 && (label == 'Oct' || label == 'Semi') ? '+$value' : '$value', textAlign: TextAlign.center, style: Qs.body)),
        QsIconButton(Icons.add, size: 24, iconSize: 13, onPressed: value < hi ? () => onChanged(value + 1) : null),
      ]);

  Widget _slider(String label, double pos, ValueChanged<double> onChanged, String value) => Row(children: [
        SizedBox(width: 66, child: Text(label, style: Qs.small)),
        Expanded(child: QsSlider(value: pos.clamp(0.0, 1.0), onChanged: onChanged)),
        SizedBox(width: 58, child: Text(value, textAlign: TextAlign.right, style: TextStyle(color: Qs.muted, fontSize: 11, fontFeatures: const [FontFeature.tabularFigures()]))),
      ]);

  static double _logPos(double v, double lo, double hi) => log(v.clamp(lo, hi) / lo) / log(hi / lo);
  static double _logVal(double p, double lo, double hi) => lo * pow(hi / lo, p.clamp(0.0, 1.0)).toDouble();
  static String _secs(double v) => v < 1 ? '${(v * 1000).round()} ms' : '${v.toStringAsFixed(2)} s';
}

/// One cycle of a wavetable at a position.
class _TablePainter extends CustomPainter {
  _TablePainter(this.table, this.position, this.color, this.grid);

  final Wavetable table;
  final double position;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), Paint()..color = grid);
    final path = Path();
    for (var i = 0; i < Wavetable.size; i += 8) {
      final x = i / (Wavetable.size - 1) * size.width, y = mid - table.at(position, i) * (mid - 2);
      i == 0 ? path.moveTo(x, y) : path.lineTo(x, y);
    }
    canvas.drawPath(path, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(_TablePainter old) => old.table != table || old.position != position;
}

/// The amplitude envelope's shape: attack, decay to sustain, a held stretch, release.
class _EnvPainter extends CustomPainter {
  _EnvPainter(this.p, this.color, this.grid);

  final SynthPatch p;
  final Color color;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final total = p.attack + p.decay + 0.6 + p.release;
    double x(double t) => t / total * size.width;
    double y(double level) => size.height - 2 - level * (size.height - 4);
    final path = Path()..moveTo(0, y(0));
    path.lineTo(x(p.attack), y(1));
    const steps = 24;
    for (var i = 1; i <= steps; i++) {
      final t = p.decay * i / steps;
      path.lineTo(x(p.attack + t), y(p.sustain + (1 - p.sustain) * exp(-t / (p.decay / 3))));
    }
    final hold = p.attack + p.decay + 0.6;
    path.lineTo(x(hold), y(p.sustain));
    path.lineTo(size.width, y(0));
    canvas.drawLine(Offset(0, y(0)), Offset(size.width, y(0)), Paint()..color = grid);
    canvas.drawPath(path, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
  }

  @override
  bool shouldRepaint(_EnvPainter old) => true;
}

/// Draws and edits the drawn envelope: drag to add or move a point, double-tap to remove one.
class _MsegEditor extends StatefulWidget {
  const _MsegEditor({required this.points, required this.loop, required this.onChanged});

  final List<MsegPoint> points;
  final bool loop;
  final ValueChanged<List<MsegPoint>> onChanged;

  @override
  State<_MsegEditor> createState() => _MsegEditorState();
}

class _MsegEditorState extends State<_MsegEditor> {
  static const _h = 110.0, _pad = 6.0;
  int? _drag;

  List<MsegPoint> get _pts => [for (final p in widget.points) MsegPoint(p.x, p.y)];

  Offset _toPx(MsegPoint p, Size s) => Offset(_pad + p.x * (s.width - 2 * _pad), _pad + (1 - (p.y + 1) / 2) * (s.height - 2 * _pad));

  MsegPoint _fromPx(Offset o, Size s) => MsegPoint(
        ((o.dx - _pad) / (s.width - 2 * _pad)).clamp(0.0, 1.0),
        (1 - (o.dy - _pad) / (s.height - 2 * _pad) * 2).clamp(-1.0, 1.0),
      );

  int? _near(Offset o, Size s) {
    int? best;
    var d = 16.0;
    for (var i = 0; i < widget.points.length; i++) {
      final e = (_toPx(widget.points[i], s) - o).distance;
      if (e < d) {
        d = e;
        best = i;
      }
    }
    return best;
  }

  void _move(int i, Offset o, Size s) {
    final pts = _pts, q = _fromPx(o, s);
    final last = pts.length - 1;
    // The first and last points stay at the start and end; the others keep their order.
    pts[i].x = i == 0 ? 0 : i == last ? 1 : q.x.clamp(pts[i - 1].x, pts[i + 1].x);
    pts[i].y = (q.y.abs() < 0.04 ? 0.0 : q.y);
    widget.onChanged(pts);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = Size(box.maxWidth, _h);
        return GestureDetector(
          onPanStart: (d) {
            var i = _near(d.localPosition, size);
            if (i == null && widget.points.length < 32) {
              final pts = _pts, q = _fromPx(d.localPosition, size);
              i = pts.indexWhere((p) => p.x > q.x);
              if (i <= 0) i = pts.length - 1;
              pts.insert(i, q);
              widget.onChanged(pts);
            }
            setState(() => _drag = i);
          },
          onPanUpdate: (d) {
            if (_drag != null && _drag! < widget.points.length) _move(_drag!, d.localPosition, size);
          },
          onPanEnd: (_) => setState(() => _drag = null),
          onDoubleTapDown: (d) {
            final i = _near(d.localPosition, size);
            if (i == null || i == 0 || i == widget.points.length - 1) return;
            widget.onChanged(_pts..removeAt(i));
          },
          onDoubleTap: () {},
          child: CustomPaint(
            size: size,
            painter: _MsegPainter(widget.points, _drag, widget.loop, _toPx, Qs.purple, Qs.line, Qs.faint),
          ),
        );
      });
}

class _MsegPainter extends CustomPainter {
  _MsegPainter(this.points, this.active, this.loop, this.toPx, this.color, this.grid, this.faint);

  final List<MsegPoint> points;
  final int? active;
  final bool loop;
  final Offset Function(MsegPoint, Size) toPx;
  final Color color, grid, faint;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(6));
    canvas.drawRRect(r, Paint()..color = grid.withValues(alpha: 0.25));
    final mid = toPx(MsegPoint(0, 0), size).dy;
    final g = Paint()..color = grid;
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), g);
    for (var k = 1; k < 4; k++) {
      final x = toPx(MsegPoint(k / 4, 0), size).dx;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), g..color = grid.withValues(alpha: 0.5));
    }
    if (points.length < 2) return;
    final path = Path()..moveTo(toPx(points.first, size).dx, toPx(points.first, size).dy);
    for (final p in points.skip(1)) {
      final o = toPx(p, size);
      path.lineTo(o.dx, o.dy);
    }
    final fill = Path.from(path)
      ..lineTo(toPx(points.last, size).dx, mid)
      ..lineTo(toPx(points.first, size).dx, mid)
      ..close();
    canvas.drawPath(fill, Paint()..color = color.withValues(alpha: 0.15));
    canvas.drawPath(path, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2);
    if (loop) {
      final a = toPx(points.last, size), b = Offset(size.width - 2, toPx(points.first, size).dy);
      canvas.drawLine(a, b, Paint()
        ..color = faint
        ..strokeWidth = 1);
    }
    for (var i = 0; i < points.length; i++) {
      canvas.drawCircle(toPx(points[i], size), i == active ? 6 : 4, Paint()..color = i == active ? Colors.white : color);
    }
  }

  @override
  bool shouldRepaint(_MsegPainter old) => true;
}


/// The step sequencer's steps: drag up and down across the bars.
class _StepsEditor extends StatelessWidget {
  const _StepsEditor({required this.steps, required this.onChanged});

  final List<double> steps;
  final ValueChanged<List<double>> onChanged;

  void _at(Offset o, Size size) {
    if (steps.isEmpty) return;
    final k = (o.dx / size.width * steps.length).floor().clamp(0, steps.length - 1);
    final v = (1 - o.dy / size.height * 2).clamp(-1.0, 1.0);
    final next = [...steps];
    next[k] = (v.abs() < 0.06 ? 0.0 : v).toDouble();
    onChanged(next);
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = Size(box.maxWidth, 64);
        return GestureDetector(
          onTapDown: (d) => _at(d.localPosition, size),
          onPanUpdate: (d) => _at(d.localPosition, size),
          child: CustomPaint(size: size, painter: _StepsPainter(steps, Qs.purple, Qs.line)),
        );
      });
}

class _StepsPainter extends CustomPainter {
  _StepsPainter(this.steps, this.color, this.line);

  final List<double> steps;
  final Color color, line;

  @override
  void paint(Canvas canvas, Size size) {
    final mid = size.height / 2;
    canvas.drawLine(Offset(0, mid), Offset(size.width, mid), Paint()..color = line);
    if (steps.isEmpty) return;
    final w = size.width / steps.length;
    final fill = Paint()..color = color.withValues(alpha: 0.75);
    for (var k = 0; k < steps.length; k++) {
      final y = mid - steps[k] * mid;
      canvas.drawRect(Rect.fromLTRB(k * w + 1, min(y, mid), (k + 1) * w - 1, max(y, mid) + (steps[k] == 0 ? 1 : 0)), fill);
    }
  }

  @override
  bool shouldRepaint(_StepsPainter old) => old.steps != steps || old.color != color;
}
