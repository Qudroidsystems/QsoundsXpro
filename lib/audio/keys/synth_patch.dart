import 'dart:math';

import 'factory_live.dart';
import 'keys_fx.dart';

/// An oscillator's waveform.
enum SynthWave {
  sine('Sine'),
  triangle('Triangle'),
  saw('Saw'),
  square('Pulse'),
  wavetable('Wavetable'),
  fm('FM'),
  // Live engine only (played by the nearest wave above when rendered into notes):
  syncSaw('Sync saw'),
  shNoise('S&H noise'),
  alias('Alias'),
  string('String');

  const SynthWave(this.label);

  final String label;

  /// What the [SynthOsc.shape] knob does for this wave (null: nothing).
  String? get shapeLabel => switch (this) {
        square => 'Width',
        wavetable => 'Position',
        fm => 'FM amount',
        saw => 'Brightness',
        syncSaw => 'Sync',
        shNoise => 'Smooth',
        alias => 'Steps',
        string => 'Ring',
        _ => null,
      };

  /// Only the live engine (native/qssynth) plays this wave.
  bool get liveOnly => index >= syncSaw.index;

  /// The wave used when the patch is rendered into notes instead of played live.
  SynthWave get offline => switch (this) {
        syncSaw => saw,
        shNoise => saw,
        alias => square,
        string => triangle,
        _ => this,
      };
}

/// One oscillator of a [SynthPatch].
class SynthOsc {
  SynthOsc({
    this.on = true,
    this.wave = SynthWave.saw,
    this.octave = 0,
    this.semi = 0,
    this.fine = 0,
    this.level = 0.8,
    this.shape = 0.5,
    this.ratio = 2,
    this.unison = 1,
    this.spread = 12,
    this.table,
  });

  bool on;
  SynthWave wave;

  /// −3…3 octaves, −12…12 semitones, −50…50 cents.
  int octave;
  int semi;
  double fine;

  /// 0…1.
  double level;

  /// 0…1: pulse width (square), table position (wavetable), modulation index (FM), brightness (saw).
  double shape;

  /// FM: the modulator's frequency as a multiple of the note (0.5…8).
  double ratio;

  /// Voices stacked on each note (1…7), spread ±[spread] cents apart.
  int unison;
  double spread;

  /// Wavetable: the player's file it plays (in WavetableLibrary, live engine only); null for the
  /// built-in table.
  String? table;

  /// The oscillator's pitch as a multiple of the note's.
  double get pitch => pow(2, octave + (semi + fine / 100) / 12).toDouble();

  Map<String, dynamic> toJson() => {
        'on': on,
        'wave': wave.name,
        'octave': octave,
        'semi': semi,
        'fine': fine,
        'level': level,
        'shape': shape,
        'ratio': ratio,
        'unison': unison,
        'spread': spread,
        if (table != null) 'table': table,
      };

  factory SynthOsc.fromJson(Map j) {
    final d = SynthOsc();
    double n(String k, double def, double lo, double hi) => ((j[k] as num?)?.toDouble() ?? def).clamp(lo, hi).toDouble();
    int i(String k, int def, int lo, int hi) => ((j[k] as num?)?.toInt() ?? def).clamp(lo, hi);
    return SynthOsc(
      on: j['on'] != false,
      wave: SynthWave.values.where((w) => w.name == j['wave']).firstOrNull ?? SynthWave.saw,
      octave: i('octave', 0, -3, 3),
      semi: i('semi', 0, -12, 12),
      fine: n('fine', 0, -50, 50),
      level: n('level', d.level, 0, 1),
      shape: n('shape', d.shape, 0, 1),
      ratio: n('ratio', d.ratio, 0.5, 8),
      unison: i('unison', 1, 1, 7),
      spread: n('spread', d.spread, 0, 50),
      table: j['table'] is String ? j['table'] as String : null,
    );
  }
}

/// A sound made with the synth: two oscillators, a sub oscillator and noise, shaped by an
/// amplitude envelope. Like a synth patch it also keeps the filter and effects ([fx]) it was made
/// with: choosing the patch puts them on the layer.
///
/// The sound is rendered once into notes (see `SynthEngine`) and played like the other built-in
/// sounds, so it works on every device.
class SynthPatch {
  SynthPatch({
    required this.id,
    required this.name,
    this.category = 'Other',
    List<SynthOsc>? oscs,
    this.subLevel = 0,
    this.noiseLevel = 0,
    this.attack = 0.003,
    this.decay = 0.5,
    this.sustain = 0.8,
    this.release = 0.3,
    this.factory = false,
    KeysFx? fx,
    this.liveOn = false,
    LiveSettings? live,
    this.sceneB,
    this.sceneMode = 0,
    this.splitNote = 60,
  })  : oscs = [...(oscs ?? [SynthOsc(), SynthOsc(on: false, semi: 7, level: 0.5)]).take(3), for (var k = oscs?.length ?? 2; k < 3; k++) SynthOsc(on: false, octave: -1, level: 0.5)],
        fx = fx ?? KeysFx(),
        live = live ?? LiveSettings();

  final String id;
  String name;
  String category;

  /// Always three (the third came with the Surge-style features; older patches have it off).
  final List<SynthOsc> oscs;

  /// A sine an octave below the note, and white noise; 0…1.
  double subLevel;
  double noiseLevel;

  /// Seconds (attack, decay, release) and level (sustain, 0…1).
  double attack;
  double decay;
  double sustain;
  double release;

  /// Comes with the app (read-only: editing one makes a copy).
  final bool factory;

  KeysFx fx;

  /// Played by the live engine (native/qssynth: Mac, Windows) instead of rendered notes: a
  /// filter on every note, modulation, MPE and microtuning, as set in [live].
  bool liveOn;

  /// Scene B (live engine only): a second whole sound in the patch, played by [sceneMode]:
  /// 0 single (only this one, scene A), 1 split (notes below [splitNote] play A, the rest B),
  /// 2 layer (both on every note), 3 dual (MIDI channel 2 plays B, the others A).
  SynthPatch? sceneB;
  int sceneMode;
  int splitNote;

  static const categories = ['Bass', 'Leads', 'Pads', 'Plucks & keys', 'Effects', 'Other'];

  /// Its category in the browser (older patches of the player's were saved as "Mine").
  String get group => categories.contains(category) ? category : 'Other';

  /// The waves heard in it, scene B's too.
  Set<String> get waves => {
        for (final p in [this, if (liveOn && hasSceneB) sceneB!])
          for (final o in p.oscs) if (o.on && o.level > 0) o.wave.label,
      };

  /// Whether every word of [query] is in its name, category, waves, wavetable names, or "live",
  /// "factory", "mine".
  bool matches(String query) {
    final text = [
      name, group, ...waves, if (liveOn) 'live', factory ? 'factory' : 'mine',
      for (final o in oscs) if (o.on && o.wave == SynthWave.wavetable) o.table ?? '',
    ].join(' ').toLowerCase();
    return query.toLowerCase().split(RegExp(r'\s+')).every(text.contains);
  }

  static const sceneModes = ['Single', 'Split', 'Layer', 'Dual'];

  bool get hasSceneB => sceneMode != 0 && sceneB != null;

  /// Scene B, made from a copy of scene A the first time.
  SynthPatch ensureSceneB() => sceneB ??= SynthPatch.fromJson({...toJson()..remove('sceneB'), 'id': '$id-b', 'name': 'B', 'sceneMode': 0})..liveOn = true;
  LiveSettings live;

  String get sound => 'synth:$id';

  SynthPatch copyWith({required String id, String? name, bool factory = false}) {
    final j = toJson();
    return SynthPatch.fromJson({...j, 'id': id, 'name': name ?? this.name}, factory: factory);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'oscs': [for (final o in oscs) o.toJson()],
        'sub': subLevel,
        'noise': noiseLevel,
        'attack': attack,
        'decay': decay,
        'sustain': sustain,
        'release': release,
        if (!fx.isEmpty) 'fx': fx.toJson(),
        if (liveOn) 'liveOn': true,
        'live': live.toJson(),
        if (sceneB != null) 'sceneB': (sceneB!.toJson()..remove('sceneB')),
        if (sceneMode != 0) 'sceneMode': sceneMode,
        if (splitNote != 60) 'splitNote': splitNote,
      };

  /// Just what changes the rendered sound (not the name or the effects).
  Map<String, dynamic> soundJson() => toJson()
    ..remove('id')
    ..remove('name')
    ..remove('category')
    ..remove('fx')
    ..remove('release')
    ..remove('liveOn')
    ..remove('live')
    ..remove('sceneB')
    ..remove('sceneMode')
    ..remove('splitNote');

  factory SynthPatch.fromJson(Map j, {bool factory = false}) {
    double n(String k, double def, double lo, double hi) => ((j[k] as num?)?.toDouble() ?? def).clamp(lo, hi).toDouble();
    final list = [for (final o in (j['oscs'] as List? ?? const [])) if (o is Map) SynthOsc.fromJson(o)];
    while (list.length < 3) {
      list.add(list.length == 2 ? SynthOsc(on: false, octave: -1, level: 0.5) : SynthOsc(on: false));
    }
    return SynthPatch(
      id: '${j['id']}',
      name: '${j['name'] ?? 'Synth'}',
      category: '${j['category'] ?? 'Other'}',
      oscs: list.take(3).toList(),
      subLevel: n('sub', 0, 0, 1),
      noiseLevel: n('noise', 0, 0, 1),
      attack: n('attack', 0.003, 0.001, 4),
      decay: n('decay', 0.5, 0.01, 4),
      sustain: n('sustain', 0.8, 0, 1),
      release: n('release', 0.3, 0.01, 6),
      factory: factory,
      fx: j['fx'] is Map ? KeysFx.fromJson(j['fx'] as Map) : null,
      liveOn: j['liveOn'] == true,
      live: j['live'] is Map ? LiveSettings.fromJson(j['live'] as Map) : null,
      sceneB: j['sceneB'] is Map ? SynthPatch.fromJson(j['sceneB'] as Map) : null,
      sceneMode: ((j['sceneMode'] as num?)?.toInt() ?? 0).clamp(0, sceneModes.length - 1),
      splitNote: ((j['splitNote'] as num?)?.toInt() ?? 60).clamp(0, 127),
    );
  }

  /// A plain saw: the start of a new patch.
  static SynthPatch init(String id) => SynthPatch(id: id, name: 'New synth');

  /// The patches that come with the app.
  static final List<SynthPatch> factoryPatches = [
    SynthPatch(id: 'f_supersaw', name: 'Supersaw Lead', category: 'Leads', factory: true, oscs: [
      SynthOsc(wave: SynthWave.saw, unison: 7, spread: 22, shape: 0.8),
      SynthOsc(wave: SynthWave.saw, octave: 1, unison: 3, spread: 14, level: 0.35),
    ], attack: 0.004, decay: 0.6, sustain: 0.85, release: 0.35, fx: KeysFx(filterOn: true, cutoff: 5200, resonance: 1, keyTrack: 0.4, chorusOn: true, chorusMix: 0.3, delayOn: true, delayTime: 0.375, delayFeedback: 0.3, delayMix: 0.22, reverbOn: true, reverbSize: 0.5, reverbMix: 0.18)),
    SynthPatch(id: 'f_hollow', name: 'Hollow Pulse Lead', category: 'Leads', factory: true, oscs: [
      SynthOsc(wave: SynthWave.square, shape: 0.18, unison: 2, spread: 6),
      SynthOsc(wave: SynthWave.triangle, octave: 1, level: 0.3),
    ], attack: 0.01, decay: 0.3, sustain: 0.9, release: 0.25, fx: KeysFx(filterOn: true, cutoff: 3000, resonance: 2.5, envAmount: 0.25, envDecay: 0.3, delayOn: true, delayTime: 0.25, delayFeedback: 0.35, delayMix: 0.2)),
    SynthPatch(id: 'f_square_bass', name: 'Square Bass', category: 'Bass', factory: true, oscs: [
      SynthOsc(wave: SynthWave.square, octave: -1, shape: 0.5),
      SynthOsc(on: false),
    ], subLevel: 0.6, attack: 0.002, decay: 0.4, sustain: 0.6, release: 0.08, fx: KeysFx(filterOn: true, cutoff: 650, resonance: 2.2, keyTrack: 0.3, envAmount: 0.55, envDecay: 0.25)),
    SynthPatch(id: 'f_reese', name: 'Reese Bass', category: 'Bass', factory: true, oscs: [
      SynthOsc(wave: SynthWave.saw, octave: -1, fine: -9, unison: 2, spread: 8),
      SynthOsc(wave: SynthWave.saw, octave: -1, fine: 9, level: 0.8),
    ], subLevel: 0.4, attack: 0.004, decay: 0.5, sustain: 0.9, release: 0.12, fx: KeysFx(filterOn: true, cutoff: 900, resonance: 1.5, keyTrack: 0.2, driveOn: true, drive: 0.35)),
    SynthPatch(id: 'f_sub', name: 'Sub Bass', category: 'Bass', factory: true, oscs: [
      SynthOsc(wave: SynthWave.sine, octave: -1),
      SynthOsc(wave: SynthWave.triangle, octave: -1, level: 0.25),
    ], attack: 0.003, decay: 0.3, sustain: 1, release: 0.1),
    SynthPatch(id: 'f_fm_bass', name: 'FM Bass', category: 'Bass', factory: true, oscs: [
      SynthOsc(wave: SynthWave.fm, octave: -1, ratio: 1, shape: 0.45),
      SynthOsc(on: false),
    ], subLevel: 0.3, attack: 0.002, decay: 0.35, sustain: 0.5, release: 0.1),
    SynthPatch(id: 'f_wt_pad', name: 'Wavetable Pad', category: 'Pads', factory: true, oscs: [
      SynthOsc(wave: SynthWave.wavetable, shape: 0.62, unison: 5, spread: 14),
      SynthOsc(wave: SynthWave.wavetable, shape: 0.3, octave: 1, unison: 3, spread: 10, level: 0.35),
    ], attack: 0.9, decay: 1.2, sustain: 0.8, release: 1.6, fx: KeysFx(chorusOn: true, chorusMix: 0.45, chorusRate: 0.35, reverbOn: true, reverbSize: 0.85, reverbMix: 0.38)),
    SynthPatch(id: 'f_glass', name: 'Glass Pad', category: 'Pads', factory: true, oscs: [
      SynthOsc(wave: SynthWave.triangle, unison: 3, spread: 9),
      SynthOsc(wave: SynthWave.sine, octave: 1, semi: 7, level: 0.3),
    ], attack: 0.6, decay: 1.5, sustain: 0.7, release: 2.0, fx: KeysFx(reverbOn: true, reverbSize: 0.9, reverbDamp: 0.3, reverbMix: 0.42, delayOn: true, delayTime: 0.5, delayFeedback: 0.4, delayMix: 0.2)),
    SynthPatch(id: 'f_noise_sweep', name: 'Noise Sweep', category: 'Pads', factory: true, oscs: [
      SynthOsc(wave: SynthWave.saw, unison: 4, spread: 20, level: 0.5),
      SynthOsc(on: false),
    ], noiseLevel: 0.7, attack: 1.2, decay: 1, sustain: 0.8, release: 1.8, fx: KeysFx(filterOn: true, filterType: 2, cutoff: 1200, resonance: 5, keyTrack: 0, lfoOn: true, lfoTarget: LfoTarget.cutoff, lfoRate: 0.15, lfoDepth: 0.8, reverbOn: true, reverbSize: 0.8, reverbMix: 0.35)),
    SynthPatch(id: 'f_pluck', name: 'Synth Pluck', category: 'Plucks & keys', factory: true, oscs: [
      SynthOsc(wave: SynthWave.saw, unison: 2, spread: 7),
      SynthOsc(wave: SynthWave.square, octave: 1, shape: 0.3, level: 0.3),
    ], attack: 0.001, decay: 0.35, sustain: 0, release: 0.2, fx: KeysFx(filterOn: true, cutoff: 600, resonance: 3, keyTrack: 0.7, envAmount: 0.75, envDecay: 0.25, delayOn: true, delayTime: 0.375, delayFeedback: 0.35, delayMix: 0.25, reverbOn: true, reverbSize: 0.5, reverbMix: 0.2)),
    SynthPatch(id: 'f_fm_bell', name: 'FM Bell', category: 'Plucks & keys', factory: true, oscs: [
      SynthOsc(wave: SynthWave.fm, ratio: 3.5, shape: 0.55),
      SynthOsc(wave: SynthWave.sine, octave: 1, level: 0.2),
    ], attack: 0.001, decay: 1.8, sustain: 0, release: 1.2, fx: KeysFx(reverbOn: true, reverbSize: 0.7, reverbMix: 0.3)),
    SynthPatch(id: 'f_brass', name: 'Synth Brass', category: 'Plucks & keys', factory: true, oscs: [
      SynthOsc(wave: SynthWave.saw, unison: 3, spread: 10),
      SynthOsc(wave: SynthWave.saw, octave: -1, level: 0.4),
    ], attack: 0.06, decay: 0.5, sustain: 0.8, release: 0.25, fx: KeysFx(filterOn: true, cutoff: 1400, resonance: 1.3, keyTrack: 0.5, envAmount: 0.4, envDecay: 0.35, reverbOn: true, reverbSize: 0.5, reverbMix: 0.15)),
    SynthPatch(id: 'f_chip', name: 'Chip Square', category: 'Plucks & keys', factory: true, oscs: [
      SynthOsc(wave: SynthWave.square, shape: 0.25),
      SynthOsc(on: false),
    ], attack: 0.001, decay: 0.2, sustain: 0.6, release: 0.05, fx: KeysFx(crushOn: true, crushRate: 11000, crushBits: 6)),
    SynthPatch(id: 'f_string', name: 'Plucked String', category: 'Plucks & keys', factory: true, oscs: [
      SynthOsc(wave: SynthWave.string, shape: 0.68, unison: 2, spread: 3, level: 1),
      SynthOsc(on: false),
    ], attack: 0.001, decay: 4, sustain: 1, release: 0.35, liveOn: true, live: LiveSettings(filterOn: false, drive: 0.15, reverbMix: 0.16, reverbSize: 0.5)),
    SynthPatch(id: 'f_tape_harp', name: 'Tape Harp', category: 'Plucks & keys', factory: true, oscs: [
      SynthOsc(wave: SynthWave.string, shape: 0.85, unison: 2, spread: 5),
      SynthOsc(wave: SynthWave.sine, octave: 1, level: 0.12),
    ], attack: 0.001, decay: 4, sustain: 0.9, release: 1.4, liveOn: true, live: LiveSettings(filterOn: false, rack: [LiveFx(type: 9, mix: 0.85, a: 0.25, b: 0.5, c: 0.55, d: 0.15)], delayTime: 0.42, delayFeedback: 0.4, delayMix: 0.22, reverbMix: 0.3, reverbSize: 0.8)),
    SynthPatch(id: 'f_slow_lead', name: 'Late Vibrato Lead', category: 'Leads', factory: true, oscs: [
      SynthOsc(wave: SynthWave.saw, shape: 0.75, unison: 3, spread: 9),
      SynthOsc(wave: SynthWave.square, shape: 0.3, octave: -1, level: 0.3),
    ], attack: 0.01, decay: 0.5, sustain: 0.9, release: 0.3, liveOn: true, live: LiveSettings(filterType: 5, cutoff: 2600, resonance: 0.25, mono: true, glide: 0.08, lfos: [LiveLfo(rate: 5.4, delay: 0.35, fade: 0.8)], mods: [LiveMod(source: 1, destination: 1, amount: 0.015)], delayTime: 0.375, delayFeedback: 0.3, delayMix: 0.18, reverbMix: 0.15)),
    ...liveFactoryPatches(),
  ];
}

/// What the live engine adds to a patch (see native/qssynth/src/qssynth.h).
class LiveSettings {
  LiveSettings({
    this.filterOn = true,
    this.filterType = 0,
    this.cutoff = 3000,
    this.resonance = 0.2,
    this.keyTrack = 0.5,
    this.filterEnv = 0,
    this.drive = 0,
    this.modA = 0.003,
    this.modD = 0.5,
    this.modS = 0,
    this.modR = 0.3,
    List<LiveLfo>? lfos,
    List<LiveMod>? mods,
    this.poly = 16,
    this.mono = false,
    this.glide = 0,
    this.bendRange = 2,
    this.mpe = false,
    this.mpeRange = 48,
    this.delayTime = 0.375,
    this.delayFeedback = 0.35,
    this.delayMix = 0,
    this.reverbSize = 0.6,
    this.reverbDamp = 0.5,
    this.reverbMix = 0,
    this.tuningName,
    this.tuning,
    List<MsegPoint>? mseg,
    this.msegLength = 1,
    this.msegLoop = false,
    this.fmRoute = 0,
    this.fmDepth = 0.3,
    this.ring12 = 0,
    this.ring23 = 0,
    this.sync2 = false,
    this.sync3 = false,
    this.f2On = false,
    this.f2Type = 2,
    this.f2Cutoff = 120,
    this.f2Resonance = 0.1,
    this.f2KeyTrack = 0,
    this.f2Env = 0,
    this.filterRoute = 0,
    this.shaperType = 0,
    this.shaperDrive = 0.3,
    this.tempo = 120,
    this.followTempo = false,
    List<LiveFx>? rack,
  })  : rack = [...(rack ?? const <LiveFx>[]).take(4), for (var k = rack?.length ?? 0; k < 4; k++) LiveFx()],
        mseg = mseg ?? MsegPoint.shapes['Rise and fall']!(),
        lfos = [...(lfos ?? [LiveLfo(), LiveLfo(rate: 0.5)]).take(6), for (var k = lfos?.length ?? 2; k < 6; k++) LiveLfo(rate: 1)],
        mods = [...(mods ?? const <LiveMod>[]).take(modSlots), for (var k = mods?.length ?? 0; k < modSlots; k++) LiveMod()];

  /// 0 low-pass 12 dB, 1 low-pass 24 dB, 2 high-pass, 3 band-pass, 4 notch.
  bool filterOn;
  int filterType;
  double cutoff, resonance, keyTrack;

  /// Octaves the mod envelope moves the cutoff (−6…6).
  double filterEnv;
  double drive;

  /// The mod envelope (also a modulation source).
  double modA, modD, modS, modR;

  final List<LiveLfo> lfos;
  final List<LiveMod> mods;

  int poly;
  bool mono;
  double glide;
  int bendRange;
  bool mpe;
  int mpeRange;

  double delayTime, delayFeedback, delayMix, reverbSize, reverbDamp, reverbMix;

  /// A Scala tuning: its name and 128 frequencies (null: equal temperament).
  String? tuningName;
  List<double>? tuning;

  /// The drawn envelope (a mod source, "Drawn env"): points from x 0 to 1 across [msegLength]
  /// seconds, values −1…1, joined by straight lines. Plays once and holds its end, or loops.
  List<MsegPoint> mseg;
  double msegLength;
  bool msegLoop;

  /// FM between the oscillators: [fmRoutes] (0 off), at [fmDepth] 0…1. A modulator still sounds
  /// at its own level. Ring modulation levels (osc 1 × 2, osc 2 × 3) and hard sync of osc 2 and
  /// osc 3 to osc 1.
  int fmRoute;
  double fmDepth, ring12, ring23;
  bool sync2, sync3;

  /// Filter 2 (the same types as filter 1), how the filters are joined ([filterRoutes]), and the
  /// waveshaper ([shaperTypes], 0 off) with its drive 0…1.
  bool f2On;
  int f2Type;
  double f2Cutoff, f2Resonance, f2KeyTrack, f2Env;
  int filterRoute, shaperType;
  double shaperDrive;

  /// Beats per minute for LFOs synced to the tempo; with [followTempo], the app's own tempo (what
  /// plays, or played last) is used instead.
  double tempo;
  bool followTempo;

  /// Slots in the modulation matrix.
  static const modSlots = 16;

  /// The effects rack: four slots played in order, before the delay and reverb.
  final List<LiveFx> rack;

  /// The nearest filter and effects a layer has without the live engine (see KeysFx).
  KeysFx asFx() {
    // The first filter that has a match there; the others leave the sound open.
    const types = {0: 0, 1: 0, 5: 0, 2: 1, 6: 1, 3: 2};
    final second = f2On && !(filterOn && types.containsKey(filterType));
    final type = second ? types[f2Type] : (filterOn ? types[filterType] : null);
    final env = second ? f2Env : filterEnv;
    return KeysFx(
      filterOn: type != null,
      filterType: type ?? 0,
      cutoff: (second ? f2Cutoff : cutoff).clamp(40, 16000).toDouble(),
      resonance: 0.7 + (second ? f2Resonance : resonance) * 7,
      keyTrack: second ? f2KeyTrack : keyTrack,
      envAmount: (env / 4).clamp(-1, 1).toDouble(),
      envDecay: modD.clamp(0.02, 4).toDouble(),
      delayOn: delayMix > 0,
      delayTime: delayTime,
      delayFeedback: delayFeedback.clamp(0, 0.9).toDouble(),
      delayMix: delayMix,
      reverbOn: reverbMix > 0,
      reverbSize: reverbSize,
      reverbDamp: reverbDamp,
      reverbMix: reverbMix,
    );
  }

  static const filterTypes = ['LP 12', 'LP 24', 'HP', 'BP', 'Notch', 'Ladder', 'HP 24', 'Comb +', 'Comb −', 'Vowel'];
  static const fmRoutes = ['Off', '2 › 1', '3 › 2 › 1', '2 + 3 › 1'];
  static const filterRoutes = ['Serial', 'Parallel', 'Stereo'];
  static const shaperTypes = ['Off', 'Soft', 'Hard clip', 'Asymmetric', 'Sine fold', 'Digital'];

  Map<String, dynamic> toJson() => {
        'filterOn': filterOn,
        'filterType': filterType,
        'cutoff': cutoff,
        'resonance': resonance,
        'keyTrack': keyTrack,
        'filterEnv': filterEnv,
        'drive': drive,
        'modA': modA,
        'modD': modD,
        'modS': modS,
        'modR': modR,
        'lfos': [for (final l in lfos) l.toJson()],
        'mods': [for (final m in mods) if (m.used) m.toJson() else null],
        'poly': poly,
        'mono': mono,
        'glide': glide,
        'bendRange': bendRange,
        'mpe': mpe,
        'mpeRange': mpeRange,
        'delayTime': delayTime,
        'delayFeedback': delayFeedback,
        'delayMix': delayMix,
        'reverbSize': reverbSize,
        'reverbDamp': reverbDamp,
        'reverbMix': reverbMix,
        'mseg': [for (final m in mseg) [m.x, m.y]],
        'msegLength': msegLength,
        'msegLoop': msegLoop,
        'fmRoute': fmRoute,
        'fmDepth': fmDepth,
        'ring12': ring12,
        'ring23': ring23,
        'sync2': sync2,
        'sync3': sync3,
        'f2On': f2On,
        'f2Type': f2Type,
        'f2Cutoff': f2Cutoff,
        'f2Resonance': f2Resonance,
        'f2KeyTrack': f2KeyTrack,
        'f2Env': f2Env,
        'filterRoute': filterRoute,
        'shaperType': shaperType,
        'shaperDrive': shaperDrive,
        'tempo': tempo,
        if (followTempo) 'followTempo': true,
        if (rack.any((f) => f.type != 0)) 'rack': [for (final f in rack) f.toJson()],
        if (tuning != null) 'tuningName': tuningName,
        if (tuning != null) 'tuning': tuning,
      };

  factory LiveSettings.fromJson(Map j) {
    final d = LiveSettings();
    double n(String k, double def, double lo, double hi) => ((j[k] as num?)?.toDouble() ?? def).clamp(lo, hi).toDouble();
    int i(String k, int def, int lo, int hi) => ((j[k] as num?)?.toInt() ?? def).clamp(lo, hi);
    final lfos = [for (final l in (j['lfos'] as List? ?? const [])) if (l is Map) LiveLfo.fromJson(l)];
    final mods = [for (final m in (j['mods'] as List? ?? const [])) m is Map ? LiveMod.fromJson(m) : LiveMod()];
    final mseg = [
      for (final m in (j['mseg'] as List? ?? const []))
        if (m is List && m.length == 2) MsegPoint(((m[0] as num).toDouble()).clamp(0.0, 1.0), ((m[1] as num).toDouble()).clamp(-1.0, 1.0)),
    ]..sort((a, b) => a.x.compareTo(b.x));
    final t = j['tuning'];
    final tuning = t is List && t.length == 128 ? [for (final x in t) (x as num).toDouble()] : null;
    return LiveSettings(
      filterOn: j['filterOn'] != false,
      filterType: i('filterType', 0, 0, filterTypes.length - 1),
      cutoff: n('cutoff', d.cutoff, 16, 20000),
      resonance: n('resonance', d.resonance, 0, 1),
      keyTrack: n('keyTrack', d.keyTrack, 0, 1),
      filterEnv: n('filterEnv', 0, -6, 6),
      drive: n('drive', 0, 0, 1),
      modA: n('modA', d.modA, 0.001, 8),
      modD: n('modD', d.modD, 0.01, 8),
      modS: n('modS', 0, 0, 1),
      modR: n('modR', d.modR, 0.01, 8),
      lfos: [...lfos.take(6), for (var k = lfos.length; k < 6; k++) k < 2 ? LiveLfo() : LiveLfo(rate: 1)],
      mods: mods,
      poly: i('poly', 16, 1, 32),
      mono: j['mono'] == true,
      glide: n('glide', 0, 0, 2),
      bendRange: i('bendRange', 2, 0, 24),
      mpe: j['mpe'] == true,
      mpeRange: i('mpeRange', 48, 1, 96),
      delayTime: n('delayTime', d.delayTime, 0.02, 2),
      delayFeedback: n('delayFeedback', d.delayFeedback, 0, 0.92),
      delayMix: n('delayMix', 0, 0, 1),
      reverbSize: n('reverbSize', d.reverbSize, 0, 1),
      reverbDamp: n('reverbDamp', d.reverbDamp, 0, 1),
      reverbMix: n('reverbMix', 0, 0, 1),
      tuningName: tuning == null ? null : '${j['tuningName'] ?? 'Tuning'}',
      tuning: tuning,
      mseg: mseg.length >= 2 ? mseg.take(32).toList() : null,
      msegLength: n('msegLength', 1, 0.02, 30),
      msegLoop: j['msegLoop'] == true,
      fmRoute: i('fmRoute', 0, 0, fmRoutes.length - 1),
      fmDepth: n('fmDepth', d.fmDepth, 0, 1),
      ring12: n('ring12', 0, 0, 1),
      ring23: n('ring23', 0, 0, 1),
      sync2: j['sync2'] == true,
      sync3: j['sync3'] == true,
      f2On: j['f2On'] == true,
      f2Type: i('f2Type', d.f2Type, 0, filterTypes.length - 1),
      f2Cutoff: n('f2Cutoff', d.f2Cutoff, 16, 20000),
      f2Resonance: n('f2Resonance', d.f2Resonance, 0, 1),
      f2KeyTrack: n('f2KeyTrack', 0, 0, 1),
      f2Env: n('f2Env', 0, -6, 6),
      filterRoute: i('filterRoute', 0, 0, filterRoutes.length - 1),
      shaperType: i('shaperType', 0, 0, shaperTypes.length - 1),
      shaperDrive: n('shaperDrive', d.shaperDrive, 0, 1),
      tempo: n('tempo', 120, 20, 400),
      followTempo: j['followTempo'] == true,
      rack: [for (final f in (j['rack'] as List? ?? const [])) if (f is Map) LiveFx.fromJson(f)],
    );
  }
}

/// A point of the drawn envelope.
class MsegPoint {
  MsegPoint(this.x, this.y);

  double x, y;

  /// Starting shapes.
  static final Map<String, List<MsegPoint> Function()> shapes = {
    'Rise and fall': () => [MsegPoint(0, 0), MsegPoint(0.25, 1), MsegPoint(1, 0)],
    'Ramp up': () => [MsegPoint(0, 0), MsegPoint(1, 1)],
    'Ramp down': () => [MsegPoint(0, 1), MsegPoint(1, 0)],
    'Triangle': () => [MsegPoint(0, -1), MsegPoint(0.5, 1), MsegPoint(1, -1)],
    'Steps': () => [
          for (var i = 0; i < 4; i++) ...[MsegPoint(i / 4, [0.0, 1.0, 0.5, -0.5][i]), MsegPoint((i + 1) / 4 - 0.001, [0.0, 1.0, 0.5, -0.5][i])],
        ],
    'Gate': () => [MsegPoint(0, 1), MsegPoint(0.45, 1), MsegPoint(0.5, 0), MsegPoint(0.95, 0), MsegPoint(1, 1)],
  };
}

/// A low-frequency oscillator of the live engine.
class LiveLfo {
  LiveLfo({this.shape = 0, this.rate = 2, this.retrigger = false, this.sync = 0, this.delay = 0, this.fade = 0, List<double>? steps})
      : steps = steps ?? [1, -1, 0.5, -0.5, 1, -1, 0.5, -0.5];

  /// 0 sine, 1 triangle, 2 saw, 3 square, 4 random, 5 steps.
  int shape;
  double rate;

  /// 0: free, at [rate]. Otherwise one cycle every [sync] beats of the synth's tempo.
  double sync;

  /// Seconds after a note starts before the LFO sets in, and how long it takes to fade in (0…10).
  double delay, fade;

  /// The step sequencer's steps (1…16), each −1…1.
  List<double> steps;

  static const syncs = <double>[0, 1 / 8, 1 / 4, 1 / 2, 1, 2, 4, 8, 16];
  static const syncNames = ['Free', '1/32', '1/16', '1/8', '1/4', '1/2', '1 bar', '2 bars', '4 bars'];

  /// Each note starts it from the beginning (otherwise all notes share one).
  bool retrigger;

  static const shapes = ['Sine', 'Triangle', 'Saw', 'Square', 'Random', 'Steps'];

  Map<String, dynamic> toJson() => {'shape': shape, 'rate': rate, 'retrigger': retrigger, 'sync': sync, 'steps': steps, if (delay > 0) 'delay': delay, if (fade > 0) 'fade': fade};

  factory LiveLfo.fromJson(Map j) {
    final st = [for (final x in (j['steps'] as List? ?? const [])) if (x is num) x.toDouble().clamp(-1.0, 1.0)];
    return LiveLfo(
      shape: ((j['shape'] as num?)?.toInt() ?? 0).clamp(0, shapes.length - 1),
      rate: ((j['rate'] as num?)?.toDouble() ?? 2).clamp(0.01, 30).toDouble(),
      retrigger: j['retrigger'] == true,
      sync: ((j['sync'] as num?)?.toDouble() ?? 0).clamp(0, 16).toDouble(),
      delay: ((j['delay'] as num?)?.toDouble() ?? 0).clamp(0, 10).toDouble(),
      fade: ((j['fade'] as num?)?.toDouble() ?? 0).clamp(0, 10).toDouble(),
      steps: st.isEmpty ? null : st.take(16).toList(),
    );
  }
}

/// One slot of the live synth's effects rack (native/qssynth: QS_FX).
class LiveFx {
  LiveFx({this.type = 0, this.mix = 0.5, this.a = 0.5, this.b = 0.5, this.c = 0.5, this.d = 0.5});

  /// 0 off, then [types].
  int type;
  double mix, a, b, c, d;

  static const types = ['Off', 'Phaser', 'Flanger', 'Chorus', 'Rotary', 'Distortion', 'EQ', 'Freq shifter', 'Ring mod', 'Tape', 'Resonator', 'Spring reverb', 'Combulator', 'Bit crusher', 'Limiter'];

  /// What knobs A–D do for each type.
  static const knobs = <List<String>>[
    [],
    ['Rate', 'Depth', 'Feedback', 'Stages'],
    ['Rate', 'Depth', 'Feedback', 'Delay'],
    ['Rate', 'Depth', 'Width', 'Delay'],
    ['Speed', 'Drive', 'Horn/drum', 'Width'],
    ['Drive', 'Tone', 'Type', 'Output'],
    ['Low', 'Mid', 'Mid freq', 'High'],
    ['Shift', 'Feedback', 'Stereo', ''],
    ['Frequency', 'Shape', 'Stereo', ''],
    ['Drive', 'Wow', 'Tone', 'Hiss'],
    ['Pitch', 'Resonance', 'Spread', ''],
    ['Decay', 'Tone', 'Chirp', 'Length'],
    ['Pitch', 'Feedback', 'Spread', 'Tone'],
    ['Bits', 'Rate', 'Tone', 'Output'],
    ['Drive', 'Release', 'Width', 'Output'],
  ];

  List<double> get values => [a, b, c, d];

  void setKnob(int k, double v) {
    switch (k) {
      case 0:
        a = v;
      case 1:
        b = v;
      case 2:
        c = v;
      default:
        d = v;
    }
  }

  Map<String, dynamic> toJson() => {'type': type, 'mix': mix, 'a': a, 'b': b, 'c': c, 'd': d};

  factory LiveFx.fromJson(Map j) {
    double n(String k) => ((j[k] as num?)?.toDouble() ?? 0.5).clamp(0.0, 1.0).toDouble();
    return LiveFx(type: ((j['type'] as num?)?.toInt() ?? 0).clamp(0, types.length - 1), mix: n('mix'), a: n('a'), b: n('b'), c: n('c'), d: n('d'));
  }
}

/// One slot of the modulation matrix: [source] moves [destination] by [amount] (−1…1).
class LiveMod {
  LiveMod({this.source = 0, this.destination = 0, this.amount = 0.5});

  int source;
  int destination;
  double amount;

  bool get used => source != 0 && destination != 0;

  static const sources = ['—', 'LFO 1', 'LFO 2', 'Mod env', 'Velocity', 'Key', 'Mod wheel', 'Pressure', 'Slide', 'Random', 'Drawn env',
    'LFO 3', 'LFO 4', 'LFO 5', 'LFO 6', 'Macro 1', 'Macro 2', 'Macro 3', 'Macro 4', 'Macro 5', 'Macro 6', 'Macro 7', 'Macro 8'];
  static const destinations = ['—', 'Pitch', 'Osc 1 pitch', 'Osc 2 pitch', 'Osc 1 shape', 'Osc 2 shape', 'Osc 1 level', 'Osc 2 level', 'Cutoff', 'Resonance', 'Volume', 'Pan', 'LFO 1 rate', 'LFO 2 rate', 'Noise',
    'Osc 3 pitch', 'Osc 3 shape', 'Osc 3 level', 'Cutoff 2', 'Resonance 2', 'Shaper drive', 'FM depth', 'Ring mod',
    'LFO 3 rate', 'LFO 4 rate', 'LFO 5 rate', 'LFO 6 rate', 'Delay mix', 'Reverb mix'];

  Map<String, dynamic> toJson() => {'src': source, 'dst': destination, 'amount': amount};

  factory LiveMod.fromJson(Map j) => LiveMod(
        source: ((j['src'] as num?)?.toInt() ?? 0).clamp(0, sources.length - 1),
        destination: ((j['dst'] as num?)?.toInt() ?? 0).clamp(0, destinations.length - 1),
        amount: ((j['amount'] as num?)?.toDouble() ?? 0.5).clamp(-1.0, 1.0).toDouble(),
      );
}
