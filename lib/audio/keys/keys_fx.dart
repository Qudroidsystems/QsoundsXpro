import 'dart:math';

/// The sound shaping of one Keys layer: a filter (with its own envelope and key tracking), an LFO,
/// drive, bit crushing, a tone EQ, chorus, delay and reverb.
///
/// Built-in sounds and SoundFonts use it (see `SamplerInstrument.setEffects`); plug-ins have
/// their own effects. Every section can be switched off; a layer with nothing on sounds as before.
class KeysFx {
  KeysFx({
    this.filterOn = false,
    this.filterType = 0,
    this.cutoff = 2400,
    this.resonance = 1.2,
    this.keyTrack = 0.5,
    this.envAmount = 0,
    this.envDecay = 0.6,
    this.lfoOn = false,
    this.lfoTarget = LfoTarget.cutoff,
    this.lfoRate = 2,
    this.lfoDepth = 0.5,
    this.driveOn = false,
    this.drive = 0.4,
    this.crushOn = false,
    this.crushRate = 8000,
    this.crushBits = 8,
    this.eqOn = false,
    this.eqLow = 1,
    this.eqMid = 1,
    this.eqHigh = 1,
    this.chorusOn = false,
    this.chorusRate = 0.6,
    this.chorusMix = 0.5,
    this.delayOn = false,
    this.delayTime = 0.375,
    this.delayFeedback = 0.35,
    this.delayMix = 0.35,
    this.reverbOn = false,
    this.reverbSize = 0.6,
    this.reverbDamp = 0.5,
    this.reverbMix = 0.3,
  });

  // Filter: 0 low-pass, 1 high-pass, 2 band-pass.
  bool filterOn;
  int filterType;

  /// Hz at middle C (key tracking moves it with the note).
  double cutoff;

  /// 0.5 (gentle) to 12 (whistling).
  double resonance;

  /// 0: the same cutoff on every key; 1: the cutoff follows the note.
  double keyTrack;

  /// −1…1: the cutoff starts this many × 4 octaves away and glides back over [envDecay] seconds.
  double envAmount;
  double envDecay;

  bool lfoOn;
  LfoTarget lfoTarget;

  /// Hz.
  double lfoRate;

  /// 0…1.
  double lfoDepth;

  /// Waveshaper amount, 0…0.95.
  bool driveOn;
  double drive;

  /// Sample rate (Hz) and bits of the bit crusher.
  bool crushOn;
  double crushRate;
  double crushBits;

  /// Gains (0…2, 1 = unchanged) for lows (< ~350 Hz), mids and highs (> ~3 kHz).
  bool eqOn;
  double eqLow, eqMid, eqHigh;

  bool chorusOn;
  double chorusRate;
  double chorusMix;

  /// Seconds between repeats, how much each repeat keeps (0…0.9), and the level of the repeats.
  bool delayOn;
  double delayTime;
  double delayFeedback;
  double delayMix;

  bool reverbOn;
  double reverbSize;
  double reverbDamp;
  double reverbMix;

  /// Delay or reverb: notes keep ringing after they are let go.
  bool get hasTail => delayOn || reverbOn;

  bool get isEmpty => !filterOn && !lfoOn && !driveOn && !crushOn && !eqOn && !chorusOn && !delayOn && !reverbOn;

  /// How long (seconds) a note keeps sounding after its own release, for the delay and reverb.
  double get tailSeconds {
    var t = 0.0;
    if (delayOn) {
      // Until the repeats are 60 dB down.
      final fb = delayFeedback.clamp(0.05, 0.9);
      t = max(t, delayTime * (log(0.001) / log(fb)));
    }
    if (reverbOn) t = max(t, 1.2 + reverbSize * 4.5);
    return t.clamp(0.0, maxTail);
  }

  /// Longest tail a note can have; one-shot recordings are padded with this much silence.
  static const maxTail = 6.0;

  /// The cutoff for [note], key tracking applied, in the filter's range.
  double cutoffFor(int note) => (cutoff * pow(2, (note - 60) / 12 * keyTrack)).clamp(20.0, 16000.0).toDouble();

  KeysFx copy() => KeysFx.fromJson(toJson());

  Map<String, dynamic> toJson() => {
        'filterOn': filterOn,
        'filterType': filterType,
        'cutoff': cutoff,
        'resonance': resonance,
        'keyTrack': keyTrack,
        'envAmount': envAmount,
        'envDecay': envDecay,
        'lfoOn': lfoOn,
        'lfoTarget': lfoTarget.name,
        'lfoRate': lfoRate,
        'lfoDepth': lfoDepth,
        'driveOn': driveOn,
        'drive': drive,
        'crushOn': crushOn,
        'crushRate': crushRate,
        'crushBits': crushBits,
        'eqOn': eqOn,
        'eqLow': eqLow,
        'eqMid': eqMid,
        'eqHigh': eqHigh,
        'chorusOn': chorusOn,
        'chorusRate': chorusRate,
        'chorusMix': chorusMix,
        'delayOn': delayOn,
        'delayTime': delayTime,
        'delayFeedback': delayFeedback,
        'delayMix': delayMix,
        'reverbOn': reverbOn,
        'reverbSize': reverbSize,
        'reverbDamp': reverbDamp,
        'reverbMix': reverbMix,
      };

  factory KeysFx.fromJson(Map j) {
    final d = KeysFx();
    double n(String k, double def, double lo, double hi) => ((j[k] as num?)?.toDouble() ?? def).clamp(lo, hi).toDouble();
    bool b(String k) => j[k] == true;
    return KeysFx(
      filterOn: b('filterOn'),
      filterType: ((j['filterType'] as num?)?.toInt() ?? 0).clamp(0, 2),
      cutoff: n('cutoff', d.cutoff, 20, 16000),
      resonance: n('resonance', d.resonance, 0.5, 12),
      keyTrack: n('keyTrack', d.keyTrack, 0, 1),
      envAmount: n('envAmount', d.envAmount, -1, 1),
      envDecay: n('envDecay', d.envDecay, 0.01, 4),
      lfoOn: b('lfoOn'),
      lfoTarget: LfoTarget.values.where((t) => t.name == j['lfoTarget']).firstOrNull ?? LfoTarget.cutoff,
      lfoRate: n('lfoRate', d.lfoRate, 0.05, 12),
      lfoDepth: n('lfoDepth', d.lfoDepth, 0, 1),
      driveOn: b('driveOn'),
      drive: n('drive', d.drive, 0, 0.95),
      crushOn: b('crushOn'),
      crushRate: n('crushRate', d.crushRate, 500, 22000),
      crushBits: n('crushBits', d.crushBits, 2, 16),
      eqOn: b('eqOn'),
      eqLow: n('eqLow', 1, 0, 2),
      eqMid: n('eqMid', 1, 0, 2),
      eqHigh: n('eqHigh', 1, 0, 2),
      chorusOn: b('chorusOn'),
      chorusRate: n('chorusRate', d.chorusRate, 0.05, 5),
      chorusMix: n('chorusMix', d.chorusMix, 0, 1),
      delayOn: b('delayOn'),
      delayTime: n('delayTime', d.delayTime, 0.05, 1.5),
      delayFeedback: n('delayFeedback', d.delayFeedback, 0, 0.9),
      delayMix: n('delayMix', d.delayMix, 0, 1),
      reverbOn: b('reverbOn'),
      reverbSize: n('reverbSize', d.reverbSize, 0, 1),
      reverbDamp: n('reverbDamp', d.reverbDamp, 0, 1),
      reverbMix: n('reverbMix', d.reverbMix, 0, 1),
    );
  }

  /// Starting points, one tap each.
  static final Map<String, KeysFx Function()> presets = {
    'Clean': KeysFx.new,
    'Hall': () => KeysFx(reverbOn: true, reverbSize: 0.8, reverbDamp: 0.4, reverbMix: 0.35),
    'Lush pad': () => KeysFx(chorusOn: true, chorusRate: 0.4, chorusMix: 0.5, reverbOn: true, reverbSize: 0.85, reverbMix: 0.4, filterOn: true, cutoff: 3000, resonance: 0.8),
    'Synth pluck': () => KeysFx(filterOn: true, cutoff: 500, resonance: 4, keyTrack: 0.7, envAmount: 0.8, envDecay: 0.35, delayOn: true, delayTime: 0.375, delayFeedback: 0.3, delayMix: 0.25),
    'Wah sweep': () => KeysFx(filterOn: true, filterType: 2, cutoff: 900, resonance: 6, keyTrack: 0.2, lfoOn: true, lfoTarget: LfoTarget.cutoff, lfoRate: 1.5, lfoDepth: 0.8),
    'Dub echo': () => KeysFx(delayOn: true, delayTime: 0.5, delayFeedback: 0.6, delayMix: 0.45, filterOn: true, cutoff: 2000, keyTrack: 0),
    'Lo-fi': () => KeysFx(crushOn: true, crushRate: 6000, crushBits: 7, filterOn: true, cutoff: 3500, keyTrack: 0, eqOn: true, eqLow: 1.2, eqHigh: 0.6),
    'Overdrive': () => KeysFx(driveOn: true, drive: 0.6, filterOn: true, cutoff: 4000, keyTrack: 0, eqOn: true, eqLow: 1.1, eqMid: 1.3, eqHigh: 0.8),
    'Tremolo': () => KeysFx(lfoOn: true, lfoTarget: LfoTarget.volume, lfoRate: 5, lfoDepth: 0.6, reverbOn: true, reverbSize: 0.5, reverbMix: 0.2),
    'Auto-pan': () => KeysFx(lfoOn: true, lfoTarget: LfoTarget.pan, lfoRate: 0.5, lfoDepth: 0.8, chorusOn: true, chorusMix: 0.35),
  };
}

/// What the LFO moves.
enum LfoTarget {
  cutoff('Filter'),
  volume('Volume'),
  pan('Pan');

  const LfoTarget(this.label);

  final String label;
}
