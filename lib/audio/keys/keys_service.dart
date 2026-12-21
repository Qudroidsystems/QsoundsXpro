import 'macros.dart';
import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart' show Icons;
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../../services/crash_log.dart';
import '../../services/midi_input.dart';
import '../../ui/toast.dart';
import 'builtin_sounds.dart';
import 'instrument.dart';
import 'live_synth.dart';
import 'keys_fx.dart';
import 'plugin_host.dart';
import 'sampler.dart';
import 'soundfont.dart';
import 'patch_file.dart';
import 'synth_engine.dart';
import 'synth_patch.dart';

/// One sound on the keyboard, over a range of keys.
class KeysLayer {
  KeysLayer({required this.sound, this.lo = 0, this.hi = 127, this.transpose = 0, this.volume = 0.8, this.muted = false, this.preset, KeysFx? fx}) : fx = fx ?? KeysFx();

  /// What plays: 'builtin:epiano', 'sf2:<file>|<preset index>', 'au:<id>|<name>' or
  /// 'vst3:<path>|<id>|<name>'.
  String sound;
  int lo, hi;

  /// Semitones (octaves are ±12).
  int transpose;
  double volume;
  bool muted;

  /// An Audio Unit's chosen factory preset.
  int? preset;

  /// Filter, LFO and effects (built-in sounds and SoundFonts).
  KeysFx fx;

  /// The loaded instrument (not saved).
  KeysInstrument? instrument;
  bool loading = false;
  String? problem;

  /// Counts the loads started, so one overtaken by a newer choice is dropped.
  int loadTurn = 0;

  String get label {
    if (sound.startsWith('synth:') && Get.isRegistered<KeysService>()) {
      final p = KeysService.to.synthPatch(sound.substring(6));
      if (p != null) return p.name;
    }
    final i = instrument;
    if (i != null) return i.name;
    final parts = sound.split(':');
    if (parts.first == 'builtin') return BuiltinSounds.byId(parts.length > 1 ? parts[1] : '')?.name ?? 'Sound';
    if (parts.first == 'synth') return (Get.isRegistered<KeysService>() ? KeysService.to.synthPatch(parts.last)?.name : null) ?? 'Synth';
    final rest = sound.substring(sound.indexOf(':') + 1).split('|');
    return rest.length > 1 ? rest.last : rest.first;
  }

  Map<String, dynamic> toJson() => {'sound': sound, 'lo': lo, 'hi': hi, 'transpose': transpose, 'volume': volume, 'muted': muted, if (preset != null) 'preset': preset, if (!fx.isEmpty) 'fx': fx.toJson()};

  factory KeysLayer.fromJson(Map j) => KeysLayer(
        sound: '${j['sound']}',
        lo: (j['lo'] as num?)?.toInt() ?? 0,
        hi: (j['hi'] as num?)?.toInt() ?? 127,
        transpose: (j['transpose'] as num?)?.toInt() ?? 0,
        volume: (j['volume'] as num?)?.toDouble() ?? 0.8,
        muted: j['muted'] == true,
        preset: (j['preset'] as num?)?.toInt(),
        fx: j['fx'] is Map ? KeysFx.fromJson(j['fx'] as Map) : null,
      );
}

/// A saved keyboard setup: layers, splits, transposition.
class KeysSet {
  KeysSet(this.name, this.layers);

  String name;
  final List<Map<String, dynamic>> layers;

  Map<String, dynamic> toJson() => {'name': name, 'layers': layers};

  factory KeysSet.fromJson(Map j) => KeysSet('${j['name']}', [for (final l in (j['layers'] as List? ?? const [])) Map<String, dynamic>.from(l as Map)]);
}

/// The keys: whatever a keyboard (or the on-screen keys) plays goes to up to four layers, each
/// with its own sound — built-in, SoundFont, Audio Unit or VST3 — key range (splits), transposition
/// and volume. The sustain pedal and pitch bend reach every layer. Setups can be saved as sets and
/// recalled in one tap (or by a Live Loops scene).
class KeysService extends GetxService {
  static KeysService get to => Get.find();

  static const maxLayers = 4;

  final _box = GetStorage();
  final RxList<KeysLayer> layers = <KeysLayer>[].obs;
  final RxList<KeysSet> sets = <KeysSet>[].obs;
  final RxInt version = 0.obs;

  /// Keys down now (for the on-screen keyboard), note → velocity.
  final RxMap<int, int> down = <int, int>{}.obs;
  final RxBool sustain = false.obs;

  /// Octave shift for the on-screen keyboard and the computer keyboard.
  final RxInt octave = 0.obs;

  /// While set, the next key played becomes this layer's split point.
  final RxnInt learnSplit = RxnInt();

  /// note → the layers and transposed notes it started (so note-offs match).
  final Map<int, List<(KeysLayer, int)>> _sounding = {};
  StreamSubscription<MidiMsg>? _sub;

  final Map<String, SoundFont> _fonts = {};

  /// SoundFont files the user added.
  final RxList<String> soundFonts = <String>[].obs;

  /// Synth patches: the factory ones, then the player's own.
  final RxList<SynthPatch> synthPatches = <SynthPatch>[].obs;

  /// Ids of the starred synth patches.
  final RxSet<String> synthFavourites = <String>{}.obs;

  void toggleSynthFavourite(String id) {
    synthFavourites.contains(id) ? synthFavourites.remove(id) : synthFavourites.add(id);
    _box.write('keys_synth_favs', synthFavourites.toList());
  }

  Future<KeysService> start() async {
    synthFavourites.assignAll([for (final id in _box.read<List>('keys_synth_favs') ?? const []) '$id']);
    synthPatches.assignAll([
      ...SynthPatch.factoryPatches,
      for (final j in _box.read<List>('keys_synth') ?? const []) if (j is Map) SynthPatch.fromJson(j),
    ]);
    soundFonts.assignAll((_box.read<List>('keys_sf2') ?? const []).map((e) => '$e'));
    sets.assignAll([for (final j in _box.read<List>('keys_sets') ?? const []) if (j is Map) KeysSet.fromJson(j)]);
    final saved = _box.read<List>('keys_layers');
    layers.assignAll(saved == null || saved.isEmpty ? [KeysLayer(sound: 'builtin:epiano')] : [for (final j in saved) if (j is Map) KeysLayer.fromJson(j)]);
    _sub = MidiInput.to.keys.listen(_onMidi);
    // Sounds load in the background: the app is usable straight away.
    unawaited(_loadAll());
    return this;
  }

  void _save() {
    _box.write('keys_layers', [for (final l in layers) l.toJson()]);
    version.value++;
  }

  Future<void> _loadAll() async {
    for (final l in List.of(layers)) {
      await _load(l);
    }
  }

  Future<void> _load(KeysLayer l) async {
    // Another sound may be chosen before this one is ready: only the last one stays.
    final turn = ++l.loadTurn;
    l.loading = true;
    l.problem = null;
    version.value++;
    final old = l.instrument;
    l.instrument = null;
    try {
      if (old != null) await old.dispose();
      if (turn != l.loadTurn) return;
      final made = await _make(l.sound);
      if (turn != l.loadTurn) return await made.dispose();
      l.instrument = made;
      made.volume = l.volume;
      if (l.preset != null) await made.choosePreset(l.preset!);
      if (turn == l.loadTurn && !l.fx.isEmpty) await made.setEffects(l.fx);
    } catch (e, s) {
      if (turn == l.loadTurn) l.problem = '$e';
      CrashLog.error(e, s, where: 'keys load ${l.sound}');
    } finally {
      if (turn == l.loadTurn) {
        l.loading = false;
        version.value++;
      }
    }
  }

  Future<KeysInstrument> _make(String sound) async {
    final i = sound.indexOf(':');
    final kind = sound.substring(0, i), rest = sound.substring(i + 1);
    switch (kind) {
      case 'builtin':
        return (await BuiltinSounds.make(rest)).load();
      case 'synth':
        final patch = synthPatch(rest);
        if (patch == null) throw 'This synth patch was deleted';
        if (patch.liveOn && QsSynthLib.available) return LiveSynthInstrument.create(patch);
        return (await SynthEngine.make(patch)).load();
      case 'sf2':
        final parts = rest.split('|');
        final font = await soundFont(parts[0]);
        final idx = int.tryParse(parts.length > 1 ? parts[1] : '0') ?? 0;
        final preset = font.presets.firstWhere((p) => p.index == idx, orElse: () => font.presets.first);
        return (await font.instrument(preset)).load();
      case 'au':
        final parts = rest.split('|');
        return PluginHost.to.load(PluginInfo(format: 'au', id: parts[0], name: parts.length > 1 ? parts[1] : 'Audio Unit', vendor: ''));
      case 'vst3':
        final parts = rest.split('|');
        return PluginHost.to.load(PluginInfo(format: 'vst3', path: parts[0], id: parts[1], name: parts.length > 2 ? parts[2] : 'VST3', vendor: ''));
    }
    throw 'Unknown sound $sound';
  }

  // ------------------------------------------------------------------ SoundFonts

  Future<SoundFont> soundFont(String path) async => _fonts[path] ??= await SoundFont.open(path);

  Future<SoundFont> addSoundFont(String path) async {
    final f = await soundFont(path); // throws if it is not a SoundFont
    if (!soundFonts.contains(path)) {
      soundFonts.add(path);
      await _box.write('keys_sf2', soundFonts.toList());
    }
    return f;
  }

  Future<void> removeSoundFont(String path) async {
    soundFonts.remove(path);
    _fonts.remove(path);
    await _box.write('keys_sf2', soundFonts.toList());
  }

  // ------------------------------------------------------------------ layers

  /// Puts [sound] on layer [index] (or a new layer).
  Future<void> setSound(int index, String sound) async {
    if (index >= layers.length) {
      if (layers.length >= maxLayers) return;
      layers.add(KeysLayer(sound: sound));
      index = layers.length - 1;
    } else {
      layers[index].sound = sound;
      layers[index].preset = null;
    }
    // A synth patch brings its own filter and effects.
    if (sound.startsWith('synth:')) {
      final p = synthPatch(sound.substring(6));
      // Without the live engine, a patch made for it keeps at least its filter, delay and reverb.
      if (p != null) layers[index].fx = p.liveOn && p.fx.isEmpty && !QsSynthLib.available ? p.live.asFx() : p.fx.copy();
    }
    _save();
    await _load(layers[index]);
  }

  Future<void> addLayer(String sound) => setSound(layers.length, sound);

  Future<void> removeLayer(int index) async {
    if (index < 0 || index >= layers.length) return;
    final l = layers.removeAt(index);
    l.loadTurn++; // a sound still loading for it is dropped
    _save();
    await l.instrument?.dispose();
  }

  void setRange(int index, int lo, int hi) {
    final l = layers[index];
    l.lo = lo.clamp(0, 127);
    l.hi = hi.clamp(l.lo, 127);
    _save();
  }

  void setTranspose(int index, int semis) {
    allNotesOff();
    layers[index].transpose = semis.clamp(-36, 36);
    _save();
  }

  void setVolume(int index, double v) {
    final l = layers[index];
    l.volume = v;
    l.instrument?.volume = v;
    _save();
  }

  void toggleMute(int index) {
    final l = layers[index];
    l.muted = !l.muted;
    if (l.muted) l.instrument?.allNotesOff();
    _save();
  }

  Future<void> setPreset(int index, int preset) async {
    final l = layers[index];
    l.preset = preset;
    _save();
    await l.instrument?.choosePreset(preset);
  }

  Timer? _saveSoon;

  /// Changes layer [index]'s effects (live, on the notes sounding too).
  Future<void> setFx(int index, KeysFx fx) async {
    if (index < 0 || index >= layers.length) return;
    final l = layers[index];
    l.fx = fx;
    _saveSoon?.cancel();
    _saveSoon = Timer(const Duration(milliseconds: 400), _save);
    final inst = l.instrument;
    if (inst == null || !inst.supportsEffects) return;
    try {
      await inst.setEffects(fx);
    } catch (e, s) {
      CrashLog.error(e, s, where: 'keys effects');
    }
  }

  // ------------------------------------------------------------------ synth patches

  SynthPatch? synthPatch(String id) => synthPatches.where((p) => p.id == id).firstOrNull;

  void _saveSynths() {
    _box.write('keys_synth', [for (final p in synthPatches) if (!p.factory) p.toJson()]);
    version.value++;
  }

  String _newId() => 'u${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

  /// A new plain patch (or a copy of [from]), saved with the player's patches.
  SynthPatch newSynth({SynthPatch? from}) {
    final p = from == null ? SynthPatch.init(_newId()) : from.copyWith(id: _newId(), name: '${from.name} copy');
    synthPatches.add(p);
    _saveSynths();
    return p;
  }

  /// Adds the patch in a patch file to the player's own. Throws a message when it isn't one.
  Future<SynthPatch> importSynth(Uint8List bytes) async {
    final p = await PatchFile.decode(bytes, _newId());
    synthPatches.add(p);
    _saveSynths();
    return p;
  }

  final synthHistory = PatchHistory();

  /// Takes back (or, with [redo], brings back) the last change to one of the player's patches.
  void undoSynth(String id, {bool redo = false}) {
    final at = synthPatches.indexWhere((p) => p.id == id);
    if (at < 0 || synthPatches[at].factory) return;
    final p = redo ? synthHistory.redo(synthPatches[at]) : synthHistory.undo(synthPatches[at]);
    if (p == null) return;
    synthPatches[at] = p;
    updateSynth(p);
  }

  void deleteSynth(String id) {
    final p = synthPatch(id);
    if (p == null || p.factory) return;
    synthPatches.remove(p);
    synthHistory.forget(id);
    if (synthFavourites.contains(id)) toggleSynthFavourite(id);
    _saveSynths();
  }

  /// The patch layer [index] plays, ready to edit: a factory patch is copied first (the layer
  /// switches to the copy, which sounds the same, so nothing reloads).
  SynthPatch? editableSynth(int index) {
    if (index < 0 || index >= layers.length) return null;
    final l = layers[index];
    if (!l.sound.startsWith('synth:')) return null;
    final p = synthPatch(l.sound.substring(6));
    if (p == null) return null;
    if (!p.factory) return p;
    final mine = p.copyWith(id: _newId(), name: '${p.name} (mine)');
    mine.fx = l.fx.copy();
    synthPatches.add(mine);
    for (final x in layers.where((x) => x.sound == l.sound && x == l)) {
      x.sound = mine.sound;
    }
    _saveSynths();
    _save();
    return mine;
  }

  final Map<String, Timer> _renderSoon = {};
  final Map<String, int> _renderGen = {};
  final Map<String, String> _rendered = {};

  /// Saves an edited patch. The layers playing it hear the change: the release at once, the
  /// rest once it is rendered again (shortly after the last change).
  void updateSynth(SynthPatch p) {
    if (p.factory) return;
    _saveSynths();
    for (final l in layers.where((l) => l.sound == p.sound).toList()) {
      final inst = l.instrument;
      // Live engine on or off: a different instrument.
      final wantLive = p.liveOn && QsSynthLib.available;
      if ((inst is LiveSynthInstrument) != wantLive && inst != null && !l.loading) {
        unawaited(_load(l));
        continue;
      }
      if (inst is LiveSynthInstrument) inst.apply(p);
      if (inst is SamplerInstrument) {
        for (final z in inst.zones) {
          z.release = p.release;
        }
      }
    }
    if (p.liveOn && QsSynthLib.available) return; // the live engine needs no rendering
    final key = '${p.soundJson()}';
    if (_rendered[p.id] == key) return;
    _renderSoon[p.id]?.cancel();
    _renderSoon[p.id] = Timer(const Duration(milliseconds: 450), () => _rerender(p, key));
  }

  Future<void> _rerender(SynthPatch p, String key) async {
    final gen = (_renderGen[p.id] ?? 0) + 1;
    _renderGen[p.id] = gen;
    try {
      for (final l in layers.where((l) => l.sound == p.sound).toList()) {
        l.loading = true;
        version.value++;
        final next = await (await SynthEngine.make(p)).load();
        if (_renderGen[p.id] != gen || l.sound != p.sound || !layers.contains(l)) {
          unawaited(next.dispose());
          continue;
        }
        next.volume = l.volume;
        await next.setEffects(l.fx);
        final old = l.instrument;
        l.instrument = next;
        l.loading = false;
        version.value++;
        unawaited(old?.dispose());
      }
      _rendered[p.id] = key;
    } catch (e, s) {
      CrashLog.error(e, s, where: 'synth render');
    } finally {
      for (final l in layers.where((l) => l.sound == p.sound)) {
        l.loading = false;
      }
      version.value++;
    }
  }

  /// Puts layer [index]'s current filter and effects into its synth patch.
  void keepFxInSynth(int index) {
    if (index < 0 || index >= layers.length) return;
    final l = layers[index];
    final p = l.sound.startsWith('synth:') ? synthPatch(l.sound.substring(6)) : null;
    if (p == null || p.factory) return;
    p.fx = l.fx.copy();
    _saveSynths();
  }

  /// Quick split: layer 0 below [point], layer 1 from [point] up.
  void splitAt(int point) {
    if (layers.length < 2) return;
    layers[0].lo = 0;
    layers[0].hi = point - 1;
    layers[1].lo = point;
    layers[1].hi = 127;
    _save();
  }

  // ------------------------------------------------------------------ playing

  void _onMidi(MidiMsg m) {
    final ch = m.status & 0x0F;
    if (m.isNoteOn) {
      noteOn(m.data1, m.data2, channel: ch);
    } else if (m.isNoteOff) {
      noteOff(m.data1, channel: ch);
    } else if (m.type == 0xB0) {
      controller(m.data1, m.data2, channel: ch);
    } else if (m.type == 0xE0) {
      pitchBend(m.data1 | (m.data2 << 7), channel: ch);
    } else if (m.type == 0xD0) {
      for (final l in layers) {
        l.instrument?.pressureCh(ch, m.data1);
      }
    }
  }

  void noteOn(int note, int velocity, {int channel = 0}) {
    final split = learnSplit.value;
    if (split != null) {
      learnSplit.value = null;
      if (split == -1) {
        splitAt(note);
      } else if (split < layers.length) {
        // Learning one layer's lowest key, then (next key) its highest.
        final l = layers[split];
        if (l.lo == 0 && l.hi == 127) {
          l.lo = note;
          learnSplit.value = split;
        } else {
          setRange(split, l.lo, note);
        }
        _save();
      }
    }
    down[note] = velocity;
    final started = <(KeysLayer, int)>[];
    for (final l in layers) {
      final inst = l.instrument;
      if (l.muted || inst == null || note < l.lo || note > l.hi) continue;
      final n = (note + l.transpose).clamp(0, 127);
      inst.noteOnCh(channel, n, velocity);
      started.add((l, n));
    }
    _sounding[channel << 8 | note] = started;
  }

  void noteOff(int note, {int channel = 0}) {
    down.remove(note);
    for (final (l, n) in _sounding.remove(channel << 8 | note) ?? const <(KeysLayer, int)>[]) {
      l.instrument?.noteOffCh(channel, n);
    }
  }

  void controller(int number, int value, {int channel = 0}) {
    // A knob learnt by a macro turns the macro instead (Keys › Synth › Macros).
    if (MacroBank.to.onController(channel, number, value)) return;
    if (number == 64) sustain.value = value >= 64;
    for (final l in layers) {
      l.instrument?.controllerCh(channel, number, value);
    }
  }

  void pitchBend(int value, {int channel = 0}) {
    for (final l in layers) {
      l.instrument?.pitchBendCh(channel, value);
    }
  }

  void allNotesOff() {
    down.clear();
    _sounding.clear();
    sustain.value = false;
    for (final l in layers) {
      l.instrument?.allNotesOff();
    }
  }

  void toggleSustain() => controller(64, sustain.value ? 0 : 127);

  // ------------------------------------------------------------------ sets

  void saveSet(String name) {
    final s = KeysSet(name.trim().isEmpty ? 'Set ${sets.length + 1}' : name.trim(), [for (final l in layers) l.toJson()]);
    final i = sets.indexWhere((x) => x.name == s.name);
    i >= 0 ? sets[i] = s : sets.add(s);
    _box.write('keys_sets', [for (final x in sets) x.toJson()]);
  }

  void deleteSet(String name) {
    sets.removeWhere((s) => s.name == name);
    _box.write('keys_sets', [for (final x in sets) x.toJson()]);
  }

  /// Recalls a saved set (sounds that are already loaded are kept, so it switches fast).
  Future<void> recall(String name) async {
    final s = sets.where((x) => x.name == name).firstOrNull;
    if (s == null) return;
    allNotesOff();
    final old = List<KeysLayer>.of(layers);
    final next = [for (final j in s.layers) KeysLayer.fromJson(j)];
    // Reuse loaded instruments with the same sound.
    for (final n in next) {
      final same = old.where((o) => o.sound == n.sound && o.instrument != null).firstOrNull;
      if (same != null) {
        n.instrument = same.instrument;
        old.remove(same);
        n.instrument!.volume = n.volume;
        unawaited(n.instrument!.setEffects(n.fx));
      }
    }
    layers.assignAll(next);
    _save();
    for (final o in old) {
      unawaited(o.instrument?.dispose());
    }
    for (final n in next) {
      if (n.instrument == null) {
        await _load(n);
      } else if (n.preset != null) {
        await n.instrument!.choosePreset(n.preset!);
      }
    }
    QsToast.show('Keys: ${s.name}', icon: Icons.piano, seconds: 2);
  }

  @override
  void onClose() {
    _sub?.cancel();
    for (final l in layers) {
      unawaited(l.instrument?.dispose());
    }
    super.onClose();
  }
}

