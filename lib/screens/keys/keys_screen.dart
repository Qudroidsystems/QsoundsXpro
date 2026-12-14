import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../audio/keys/builtin_sounds.dart';
import '../../audio/keys/keys_service.dart';
import '../../audio/keys/plugin_host.dart';
import '../../audio/keys/soundfont.dart';
import '../../audio/stem_player.dart';
import '../../services/file_chooser.dart';
import '../../services/midi_input.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../../ui/toast.dart';
import '../../ui/widgets.dart';
import '../pro/panes.dart' show Segmented;
import 'keys_fx_panel.dart';
import 'synth_panel.dart';
import '../../audio/keys/synth_patch.dart';

const _names = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
String noteName(int n) => '${_names[n % 12]}${n ~/ 12 - 1}';

/// Keys: sounds for keyboard players — built-in, SoundFonts and plug-ins (Audio Units, VST3) — in
/// up to four layers with splits, transposition and saved sets, played from a MIDI keyboard, the
/// on-screen keys or the computer keyboard.
class KeysScreen extends StatefulWidget {
  const KeysScreen({super.key});

  @override
  State<KeysScreen> createState() => _KeysScreenState();
}

class _KeysScreenState extends State<KeysScreen> {
  KeysService get _k => KeysService.to;
  int _layer = 0; // where the browser puts a sound
  int? _fxOpen; // the layer whose effects are shown
  int? _synthOpen; // the layer whose synth patch is shown
  int _tab = 0; // browser: built-in, SoundFonts, plug-ins
  String _q = '';
  String? _openFont;

  /// Computer keys → semitones above the keyboard's lowest C (like a piano on the home row).
  static final _pcKeys = <LogicalKeyboardKey, int>{
    LogicalKeyboardKey.keyA: 0, LogicalKeyboardKey.keyW: 1, LogicalKeyboardKey.keyS: 2, LogicalKeyboardKey.keyE: 3,
    LogicalKeyboardKey.keyD: 4, LogicalKeyboardKey.keyF: 5, LogicalKeyboardKey.keyT: 6, LogicalKeyboardKey.keyG: 7,
    LogicalKeyboardKey.keyY: 8, LogicalKeyboardKey.keyH: 9, LogicalKeyboardKey.keyU: 10, LogicalKeyboardKey.keyJ: 11,
    LogicalKeyboardKey.keyK: 12, LogicalKeyboardKey.keyO: 13, LogicalKeyboardKey.keyL: 14,
  };
  final Map<LogicalKeyboardKey, int> _pcDown = {};

  int get _base => 48 + _k.octave.value * 12; // C3

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed) return KeyEventResult.ignored;
    final k = e.logicalKey;
    if (e is KeyDownEvent) {
      if (k == LogicalKeyboardKey.keyZ) {
        _k.octave.value = max(-3, _k.octave.value - 1);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.keyX) {
        _k.octave.value = min(3, _k.octave.value + 1);
        return KeyEventResult.handled;
      }
      if (k == LogicalKeyboardKey.tab) {
        _k.toggleSustain();
        return KeyEventResult.handled;
      }
    }
    final semi = _pcKeys[k];
    if (semi == null) return KeyEventResult.ignored;
    if (e is KeyDownEvent && !_pcDown.containsKey(k)) {
      final n = _base + semi;
      _pcDown[k] = n;
      _k.noteOn(n, HardwareKeyboard.instance.isShiftPressed ? 120 : 92);
    } else if (e is KeyUpEvent) {
      final n = _pcDown.remove(k);
      if (n != null) _k.noteOff(n);
    }
    return KeyEventResult.handled;
  }

  Future<void> _put(String sound) async {
    final i = _layer >= _k.layers.length ? _k.layers.length : _layer;
    await _k.setSound(i, sound);
    final l = _k.layers.length > i ? _k.layers[i] : null;
    if (l?.problem != null) QsToast.error(l!.problem!);
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    return QsKeys(
      onKey: _onKey,
      child: Container(
        color: Qs.bg,
        child: Column(children: [
          _header(),
          Expanded(
            child: wide
                ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    SizedBox(width: 300, child: _browser()),
                    VerticalDivider(width: 1, color: Qs.line),
                    Expanded(child: _layers()),
                  ])
                : ListView(children: [SizedBox(height: 420, child: _layers()), SizedBox(height: 460, child: _browser())]),
          ),
          SizedBox(height: wide ? 150 : 120, child: const _Piano()),
        ]),
      ),
    );
  }

  // ---------------------------------------------------------------- header

  Widget _header() {
    final midi = MidiInput.to;
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line))),
      child: Obx(() {
        final key = midi.lastKey.value;
        final song = StemPlayer.to.song.value;
        final total = StemPlayer.to.length.value.inMilliseconds;
        final chord = song == null || total == 0 ? null : song.chordAt(StemPlayer.to.position.value.inMilliseconds / total);
        return Row(children: [
          Icon(Icons.piano, size: 18, color: Qs.purple),
          const SizedBox(width: 8),
          Text('Keys', style: TextStyle(color: Qs.text, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(width: 14),
          _Light(on: key?.at),
          const SizedBox(width: 6),
          Text(key == null ? 'Play your keyboard, the keys below, or A–L on the computer' : 'Last: ${noteName(key.note)} · ${key.velocity}',
              style: TextStyle(color: Qs.faint, fontSize: 11.5)),
          const Spacer(),
          if (chord != null) ...[
            Text('Chord', style: Qs.small),
            const SizedBox(width: 6),
            AnimatedSwitcher(
              duration: QsMotion.d(160),
              child: Text(chord.$1.name, key: ValueKey(chord.$2), style: TextStyle(color: Qs.text, fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 16),
          ],
          Text('Octave', style: Qs.small),
          QsIconButton(Icons.remove, size: 26, iconSize: 14, tooltip: 'Octave down (Z)', onPressed: () => _k.octave.value = max(-3, _k.octave.value - 1)),
          SizedBox(width: 22, child: Text('${_k.octave.value >= 0 ? '+' : ''}${_k.octave.value}', textAlign: TextAlign.center, style: Qs.body)),
          QsIconButton(Icons.add, size: 26, iconSize: 14, tooltip: 'Octave up (X)', onPressed: () => _k.octave.value = min(3, _k.octave.value + 1)),
          const SizedBox(width: 10),
          QsPill('Sustain', icon: Icons.unfold_more, dense: true, selected: _k.sustain.value, color: Qs.cyan, onTap: _k.toggleSustain),
          const SizedBox(width: 6),
          QsButton('Panic', icon: Icons.notifications_off_outlined, height: 28, outlined: true, onPressed: _k.allNotesOff),
        ]);
      }),
    );
  }

  // ---------------------------------------------------------------- browser

  Widget _browser() => Container(
        color: Qs.panel,
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Row(children: [
              Text('Sounds', style: TextStyle(color: Qs.text, fontWeight: FontWeight.w700)),
              const Spacer(),
              Segmented(items: const ['Built-in', 'Synth', 'SoundFonts', 'Plug-ins'], index: _tab, itemWidth: 60, onChanged: (i) => setState(() => _tab = i)),
            ]),
          ),
          Obx(() => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Text(
                  _k.layers.isEmpty || _layer >= _k.layers.length ? 'Tap a sound to add it as a new layer' : 'Tap a sound to put it on layer ${_layer + 1}',
                  style: Qs.small,
                ),
              )),
          Padding(
            padding: const EdgeInsets.all(8),
            child: SizedBox(
              height: 30,
              child: TextField(
                onChanged: (v) => setState(() => _q = v.trim().toLowerCase()),
                style: TextStyle(color: Qs.text, fontSize: 12),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Search',
                  prefixIcon: Icon(Icons.search, size: 15, color: Qs.faint),
                  filled: true,
                  fillColor: Qs.field,
                  contentPadding: const EdgeInsets.symmetric(vertical: 6),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: Qs.line)),
                ),
              ),
            ),
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: QsMotion.d(220),
              child: KeyedSubtree(key: ValueKey(_tab), child: [_builtin, _synth, _fonts, _plugins][_tab]()),
            ),
          ),
        ]),
      );

  bool _m(String s) => _q.isEmpty || s.toLowerCase().contains(_q);

  Widget _row(String title, String sub, IconData icon, VoidCallback onTap, {Widget? trailing}) => ListTile(
        dense: true,
        visualDensity: VisualDensity.compact,
        leading: Icon(icon, size: 17, color: Qs.purple),
        title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 12.5)),
        subtitle: sub.isEmpty ? null : Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.faint, fontSize: 10.5)),
        trailing: trailing,
        onTap: onTap,
        hoverColor: Qs.raised,
      );

  Widget _builtin() {
    final families = <String, List<BuiltinSound>>{};
    for (final s in BuiltinSounds.all.where((s) => _m('${s.name} ${s.family}'))) {
      families.putIfAbsent(s.family, () => []).add(s);
    }
    return ListView(children: [
      for (final e in families.entries) ...[
        Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 2), child: QsCaps(e.key)),
        for (final s in e.value) _row(s.name, 'Built in · works on every device', Icons.music_note, () => _put('builtin:${s.id}')),
      ],
    ]);
  }

  Widget _synth() => Obx(() {
        _k.version.value;
        final groups = <String, List<SynthPatch>>{};
        for (final p in _k.synthPatches.where((p) => _m('${p.name} ${p.category}'))) {
          groups.putIfAbsent(p.factory ? p.category : 'My patches', () => []).add(p);
        }
        // Mine first.
        final order = [if (groups.containsKey('My patches')) 'My patches', ...groups.keys.where((k) => k != 'My patches')];
        return ListView(children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: QsButton('New synth patch', icon: Icons.add, height: 30, expand: true, onPressed: () async {
              final p = _k.newSynth();
              final i = _layer >= _k.layers.length ? _k.layers.length : _layer;
              await _put(p.sound);
              setState(() => _synthOpen = i);
            }),
          ),
          for (final g in order) ...[
            Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 2), child: QsCaps(g)),
            for (final p in groups[g]!)
              _row(p.name, p.factory ? 'Synth · factory' : 'Synth · mine', Icons.graphic_eq, () => _put(p.sound),
                  trailing: p.factory
                      ? null
                      : IconButton(
                          icon: Icon(Icons.close, size: 15, color: Qs.faint),
                          tooltip: 'Delete this patch',
                          onPressed: () {
                            if (_k.layers.any((l) => l.sound == p.sound)) {
                              QsToast.show('A layer is playing this patch: choose another sound for it first.', icon: Icons.info_outline, color: Qs.muted);
                              return;
                            }
                            _k.deleteSynth(p.id);
                          },
                        )),
          ],
        ]);
      });

  Widget _fonts() => Obx(() {
        final files = _k.soundFonts.toList();
        return ListView(children: [
          Padding(
            padding: const EdgeInsets.all(10),
            child: QsButton('Add a SoundFont (.sf2)…', icon: Icons.add, height: 30, expand: true, onPressed: () async {
              final paths = await FileChooser.pickPaths(extensions: const ['sf2'], prompt: 'Choose SoundFont files', multiple: true);
              for (final p in paths) {
                try {
                  final f = await _k.addSoundFont(p);
                  setState(() => _openFont = f.path);
                } catch (e) {
                  QsToast.error(e);
                }
              }
            }),
          ),
          if (files.isEmpty)
            Padding(
              padding: const EdgeInsets.all(14),
              child: Text('SoundFonts are sound banks: pianos, organs, strings, whole General MIDI sets. Many are free online.', style: Qs.small),
            ),
          for (final path in files) _fontTile(path),
        ]);
      });

  Widget _fontTile(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final open = _openFont == path;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _row(name, File(path).existsSync() ? 'SoundFont' : 'File not found', open ? Icons.folder_open : Icons.folder, () => setState(() => _openFont = open ? null : path),
          trailing: IconButton(icon: Icon(Icons.close, size: 15, color: Qs.faint), tooltip: 'Remove from the list', onPressed: () => _k.removeSoundFont(path))),
      AnimatedSize(
        duration: QsMotion.d(220),
        child: !open
            ? const SizedBox(width: double.infinity)
            : FutureBuilder<SoundFont>(
                future: _k.soundFont(path),
                builder: (context, snap) {
                  if (snap.hasError) return Padding(padding: const EdgeInsets.all(12), child: Text('${snap.error}', style: TextStyle(color: Qs.red, fontSize: 11.5)));
                  final f = snap.data;
                  if (f == null) return const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator());
                  final presets = f.presets.where((p) => _m(p.name)).take(300).toList();
                  return Column(children: [
                    for (final p in presets)
                      Padding(
                        padding: const EdgeInsets.only(left: 18),
                        child: _row(p.name, p.label.substring(0, 7), Icons.music_note_outlined, () => _put('sf2:$path|${p.index}')),
                      ),
                  ]);
                },
              ),
      ),
    ]);
  }

  Widget _plugins() {
    final host = PluginHost.to;
    return Obx(() {
      final list = host.plugins.where((p) => p.kind == 'instrument' && _m('${p.name} ${p.vendor}')).toList();
      return ListView(children: [
        Padding(
          padding: const EdgeInsets.all(10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (!host.anyAvailable)
              Text('Plug-ins run on Mac, Windows, iPad and iPhone. On this device use the built-in sounds and SoundFonts.', style: Qs.small)
            else
              QsButton(host.scanning.value ? 'Looking for plug-ins…' : (host.plugins.isEmpty ? 'Find my plug-ins' : 'Look again'),
                  icon: Icons.search, height: 30, expand: true, onPressed: host.scanning.value ? null : host.scan),
            if (Platform.isMacOS && !host.vst3Available)
              Padding(padding: const EdgeInsets.only(top: 8), child: Text('Audio Units are ready. For VST3 too, run native/qsvst3/build_mac.sh once.', style: Qs.small)),
            if (host.note.value.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 8), child: Text(host.note.value, style: Qs.small)),
            if (host.scanning.value) const Padding(padding: EdgeInsets.only(top: 8), child: LinearProgressIndicator()),
          ]),
        ),
        for (final p in list)
          _row(p.name, p.vendor, Icons.extension_outlined, () => _put(p.format == 'au' ? 'au:${p.id}|${p.name}' : 'vst3:${p.path}|${p.id}|${p.name}'),
              trailing: Container(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                decoration: BoxDecoration(color: Qs.field, borderRadius: BorderRadius.circular(4)),
                child: Text(p.format == 'au' ? 'AU' : 'VST3', style: TextStyle(color: Qs.muted, fontSize: 9.5, fontWeight: FontWeight.w700)),
              )),
      ]);
    });
  }

  // ---------------------------------------------------------------- layers

  Widget _layers() => Obx(() {
        _k.version.value;
        final layers = _k.layers;
        return ListView(padding: const EdgeInsets.all(12), children: [
          Row(children: [
            Text('Layers', style: TextStyle(color: Qs.text, fontSize: 14, fontWeight: FontWeight.w700)),
            const SizedBox(width: 10),
            Text('Each layer plays over its own keys: layer and split sounds', style: Qs.small),
            const Spacer(),
            if (layers.length >= 2)
              QsPill(_k.learnSplit.value == -1 ? 'Play the split key…' : 'Split', icon: Icons.vertical_split, dense: true, selected: _k.learnSplit.value == -1,
                  onTap: () => _k.learnSplit.value = _k.learnSplit.value == -1 ? null : -1),
            const SizedBox(width: 6),
            if (layers.length < KeysService.maxLayers)
              QsButton('Add layer', icon: Icons.add, height: 28, outlined: true, onPressed: () => setState(() => _layer = layers.length)),
          ]),
          const SizedBox(height: 10),
          for (var i = 0; i < layers.length; i++) ...[
            QsAppear(index: i, child: _layerCard(i, layers[i])),
            if (_synthOpen == i && layers[i].sound.startsWith('synth:')) SynthPanel(key: ValueKey('synth$i${layers[i].sound}'), layer: i),
            if (_fxOpen == i && (layers[i].instrument?.supportsEffects ?? false)) KeysFxPanel(key: ValueKey('fx$i${layers[i].sound}'), layer: i),
          ],
          if (_layer >= layers.length && layers.length < KeysService.maxLayers)
            Container(
              height: 64,
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: Qs.purple, width: 1.5)),
              alignment: Alignment.center,
              child: Text('New layer: choose a sound on the left', style: TextStyle(color: Qs.muted, fontSize: 12.5)),
            ),
          const SizedBox(height: 14),
          _sets(),
        ]);
      });

  Widget _layerCard(int i, KeysLayer l) {
    final selected = i == _layer;
    final inst = l.instrument;
    return GestureDetector(
      onTap: () => setState(() => _layer = i),
      child: AnimatedContainer(
        duration: QsMotion.d(180),
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Qs.panel,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: selected ? Qs.purple : Qs.line, width: selected ? 1.5 : 1),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 22,
              height: 22,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: selected ? Qs.purple : Qs.field, borderRadius: BorderRadius.circular(5)),
              child: Text('${i + 1}', style: TextStyle(color: selected ? Colors.white : Qs.muted, fontSize: 11, fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(l.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: l.muted ? Qs.faint : Qs.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                Text(
                  l.loading ? 'Loading…' : (l.problem ?? '${switch (inst?.source) { 'au' => 'Audio Unit', 'vst3' => 'VST3', 'soundfont' => 'SoundFont', 'synth' => 'Synth', _ => 'Built in' }} · ${noteName(l.lo)}–${noteName(l.hi)}'),
                  style: TextStyle(color: l.problem != null ? Qs.red : Qs.faint, fontSize: 11),
                ),
              ]),
            ),
            if (l.loading) const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            if (inst != null && inst.hasEditor)
              QsIconButton(Icons.open_in_new, size: 28, iconSize: 15, tooltip: 'Open the plug-in', onPressed: () async {
                try {
                  final ok = await inst.openEditor();
                  if (!ok) QsToast.show('This plug-in has no screen of its own.', icon: Icons.info_outline, color: Qs.muted);
                } catch (e) {
                  QsToast.error(e);
                }
              }),
            if (l.sound.startsWith('synth:'))
              QsIconButton(Icons.graphic_eq, size: 28, iconSize: 15, active: _synthOpen == i, tooltip: 'Edit the synth', onPressed: () => setState(() => _synthOpen = _synthOpen == i ? null : i)),
            if (inst != null && inst.supportsEffects)
              QsIconButton(Icons.tune, size: 28, iconSize: 15, active: _fxOpen == i || !l.fx.isEmpty, tooltip: 'Filter, LFO and effects', onPressed: () => setState(() => _fxOpen = _fxOpen == i ? null : i)),
            QsIconButton(l.muted ? Icons.volume_off : Icons.volume_up, size: 28, iconSize: 15, active: l.muted, color: Qs.cyan, tooltip: 'Mute', onPressed: () => _k.toggleMute(i)),
            QsIconButton(Icons.delete_outline, size: 28, iconSize: 15, tooltip: 'Remove the layer', onPressed: () {
              _k.removeLayer(i);
              setState(() {
                _layer = max(0, _layer - 1);
                _fxOpen = null;
                _synthOpen = null;
              });
            }),
          ]),
          const SizedBox(height: 10),
          Wrap(spacing: 14, runSpacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Keys', style: Qs.small),
              const SizedBox(width: 6),
              QsPill(_k.learnSplit.value == i ? 'Play lowest, then highest…' : '${noteName(l.lo)} – ${noteName(l.hi)}', dense: true, selected: _k.learnSplit.value == i, onTap: () {
                if (_k.learnSplit.value == i) {
                  _k.learnSplit.value = null;
                } else {
                  _k.setRange(i, 0, 127);
                  _k.learnSplit.value = i;
                }
              }),
              if (l.lo != 0 || l.hi != 127) IconButton(icon: Icon(Icons.close, size: 14, color: Qs.faint), tooltip: 'All keys', onPressed: () => _k.setRange(i, 0, 127)),
            ]),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Transpose', style: Qs.small),
              QsIconButton(Icons.keyboard_double_arrow_down, size: 26, iconSize: 14, tooltip: 'Octave down', onPressed: () => _k.setTranspose(i, l.transpose - 12)),
              QsIconButton(Icons.remove, size: 26, iconSize: 14, onPressed: () => _k.setTranspose(i, l.transpose - 1)),
              SizedBox(width: 34, child: Text('${l.transpose > 0 ? '+' : ''}${l.transpose}', textAlign: TextAlign.center, style: Qs.body)),
              QsIconButton(Icons.add, size: 26, iconSize: 14, onPressed: () => _k.setTranspose(i, l.transpose + 1)),
              QsIconButton(Icons.keyboard_double_arrow_up, size: 26, iconSize: 14, tooltip: 'Octave up', onPressed: () => _k.setTranspose(i, l.transpose + 12)),
            ]),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text('Volume', style: Qs.small),
              SizedBox(width: 130, child: QsSlider(value: l.volume, max: 1.2, onChanged: (v) => _k.setVolume(i, v))),
            ]),
            if (inst != null) _PresetPicker(layer: i, instrumentKey: inst.hashCode),
          ]),
        ]),
      ),
    );
  }

  Widget _sets() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('Sets', style: TextStyle(color: Qs.text, fontSize: 14, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Text('Save this setup for a song; recall it in one tap or from a Live Loops scene', style: Qs.small),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final s in _k.sets)
            GestureDetector(
              onSecondaryTap: () => _k.deleteSet(s.name),
              onLongPress: () => _k.deleteSet(s.name),
              child: QsPill(s.name, icon: Icons.bookmark_outline, onTap: () => _k.recall(s.name)),
            ),
          QsPill('Save as a set…', icon: Icons.add, onTap: () async {
            final ctl = TextEditingController();
            final name = await showDialog<String>(
              context: context,
              builder: (c) => AlertDialog(
                backgroundColor: Qs.raised,
                title: Text('Name this set', style: Qs.title),
                content: TextField(controller: ctl, autofocus: true, style: Qs.body, decoration: const InputDecoration(hintText: 'e.g. Sunday worship – E-piano + pad'), onSubmitted: (v) => Navigator.pop(c, v)),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
                  TextButton(onPressed: () => Navigator.pop(c, ctl.text), child: const Text('Save')),
                ],
              ),
            );
            if (name != null) {
              _k.saveSet(name);
              QsToast.show('Set saved. Long-press a set to delete it.');
            }
          }),
        ]),
      ]);
}

/// An Audio Unit's factory presets.
class _PresetPicker extends StatelessWidget {
  const _PresetPicker({required this.layer, required this.instrumentKey});

  final int layer;
  final int instrumentKey;

  @override
  Widget build(BuildContext context) {
    final k = KeysService.to;
    final l = k.layers[layer];
    return FutureBuilder<List<String>>(
      key: ValueKey(instrumentKey),
      future: l.instrument!.presets(),
      builder: (context, snap) {
        final list = snap.data ?? const [];
        if (list.isEmpty) return const SizedBox.shrink();
        return Row(mainAxisSize: MainAxisSize.min, children: [
          Text('Preset', style: Qs.small),
          const SizedBox(width: 6),
          QsDropdown<int>(
            value: (l.preset ?? -1).clamp(-1, list.length - 1),
            items: {-1: '—', for (var i = 0; i < list.length; i++) i: list[i]},
            onChanged: (i) {
              if (i >= 0) k.setPreset(layer, i);
            },
          ),
        ]);
      },
    );
  }
}

/// The on-screen keyboard: lights the keys that sound, plays with touch or mouse.
class _Piano extends StatelessWidget {
  const _Piano();

  static const _black = {1, 3, 6, 8, 10};

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final k = KeysService.to;
        return Obx(() {
          final down = Map<int, int>.of(k.down);
          final whites = max(14, min(36, (box.maxWidth / 34).floor()));
          // Start from the C of the octave in use, so the keys and the computer keys line up.
          final first = 48 + k.octave.value * 12;
          final notes = <int>[];
          var n = first;
          while (notes.where((x) => !_black.contains(x % 12)).length < whites) {
            notes.add(n++);
          }
          final ww = box.maxWidth / whites;
          final layerColor = <int, Color>{};
          for (var li = 0; li < k.layers.length; li++) {
            final l = k.layers[li];
            if (l.lo == 0 && l.hi == 127) continue;
            for (var x = l.lo; x <= l.hi; x++) {
              layerColor[x] = [Qs.purple, Qs.orange, Qs.cyan, Qs.green][li % 4];
            }
          }
          final white = <Widget>[], black = <Widget>[];
          var wi = 0;
          for (final note in notes) {
            final isBlack = _black.contains(note % 12);
            final on = down.containsKey(note);
            if (!isBlack) {
              white.add(Positioned(
                left: wi * ww,
                top: 0,
                bottom: 0,
                width: ww,
                child: _Key(note: note, black: false, on: on, tint: layerColor[note], label: note % 12 == 0 ? noteName(note) : null),
              ));
              wi++;
            } else {
              black.add(Positioned(
                left: wi * ww - ww * 0.32,
                top: 0,
                height: box.maxHeight * 0.6,
                width: ww * 0.64,
                child: _Key(note: note, black: true, on: on, tint: layerColor[note]),
              ));
            }
          }
          return Container(
            color: Colors.black,
            padding: const EdgeInsets.only(top: 3),
            child: Stack(children: [...white, ...black]),
          );
        });
      });
}

class _Key extends StatelessWidget {
  const _Key({required this.note, required this.black, required this.on, this.tint, this.label});

  final int note;
  final bool black;
  final bool on;
  final Color? tint;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final k = KeysService.to;
    final base = black ? const Color(0xFF1A1A1C) : const Color(0xFFF4F4F6);
    return Listener(
      onPointerDown: (e) {
        // Harder towards the front of the key.
        final vel = (60 + 67 * (e.localPosition.dy / (context.size?.height ?? 100))).round().clamp(30, 127);
        k.noteOn(note, vel);
      },
      onPointerUp: (_) => k.noteOff(note),
      onPointerCancel: (_) => k.noteOff(note),
      child: AnimatedContainer(
        duration: QsMotion.d(on ? 30 : 160),
        margin: EdgeInsets.symmetric(horizontal: black ? 0 : 0.75),
        decoration: BoxDecoration(
          color: on ? Color.lerp(base, Qs.purple, black ? 0.7 : 0.55) : (tint != null ? Color.lerp(base, tint, black ? 0.25 : 0.12) : base),
          borderRadius: const BorderRadius.vertical(bottom: Radius.circular(5)),
          boxShadow: black ? [const BoxShadow(color: Colors.black54, blurRadius: 3, offset: Offset(0, 2))] : null,
        ),
        alignment: Alignment.bottomCenter,
        padding: const EdgeInsets.only(bottom: 6),
        child: label == null ? null : Text(label!, style: const TextStyle(color: Color(0xFF8A8A92), fontSize: 9.5)),
      ),
    );
  }
}

class _Light extends StatelessWidget {
  const _Light({this.on});

  final DateTime? on;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        key: ValueKey(on),
        tween: Tween(begin: on == null ? 0.0 : 1.0, end: 0.0),
        duration: QsMotion.d(350),
        builder: (context, v, _) => Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(shape: BoxShape.circle, color: Color.lerp(Qs.field, Qs.green, v), boxShadow: [BoxShadow(color: Qs.green.withValues(alpha: 0.6 * v), blurRadius: 8)]),
        ),
      );
}
