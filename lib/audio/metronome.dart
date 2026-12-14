import 'drum_voice.dart';
import 'pattern.dart';

/// Settings of the metronome, turned into a pattern of clicks for the renderer.
class MetronomeSettings {
  const MetronomeSettings({
    this.bpm = 100,
    this.meter = const Meter('4/4', 4, 4, 4),
    this.subdivision = 1,
    this.accentFirst = true,
    this.gapOnBars = 0,
    this.gapOffBars = 0,
  });

  final double bpm;
  final Meter meter;

  /// Clicks per beat: 1, 2 (8ths), 3 (triplets) or 4 (16ths).
  final int subdivision;
  final bool accentFirst;

  /// Gap training: [gapOnBars] bars of click, then [gapOffBars] bars of silence. 0 = off.
  final int gapOnBars;
  final int gapOffBars;

  bool get gapTraining => gapOnBars > 0 && gapOffBars > 0;

  MetronomeSettings copyWith({double? bpm, Meter? meter, int? subdivision, bool? accentFirst, int? gapOnBars, int? gapOffBars}) =>
      MetronomeSettings(
        bpm: bpm ?? this.bpm,
        meter: meter ?? this.meter,
        subdivision: subdivision ?? this.subdivision,
        accentFirst: accentFirst ?? this.accentFirst,
        gapOnBars: gapOnBars ?? this.gapOnBars,
        gapOffBars: gapOffBars ?? this.gapOffBars,
      );

  /// The bars where the click is silent (from 0), for gap training.
  Set<int> get mutedBars => gapTraining ? {for (var i = gapOnBars; i < gapOnBars + gapOffBars; i++) i} : const {};

  /// The click as a pattern. The grid uses the subdivision so every click falls on a step.
  DrumPattern toPattern() {
    // Steps per beat: enough to hold the subdivision (3 → triplets, else 4).
    final spb = subdivision == 3 ? 3 : (meter.stepsPerBeat == 3 ? 3 : 4);
    final bars = gapTraining ? gapOnBars + gapOffBars : 1;
    final p = DrumPattern(
      id: 'metronome',
      name: 'Metronome',
      bpm: bpm,
      beatsPerBar: meter.beatsPerBar,
      beatUnit: meter.beatUnit,
      stepsPerBeat: spb,
      bars: bars,
      tracks: {DrumVoice.click: {}, DrumVoice.clickAccent: {}},
    );
    final every = (spb / subdivision.clamp(1, spb)).floor().clamp(1, spb);
    for (var s = 0; s < p.totalSteps; s += every) {
      final onBeat = s % spb == 0;
      final first = s % p.stepsPerBar == 0;
      if (first && accentFirst) {
        p.setHit(DrumVoice.clickAccent, s, Velocity.accent);
      } else {
        p.setHit(DrumVoice.click, s, onBeat ? Velocity.normal : 60);
      }
    }
    return p;
  }
}

/// Tempo trainer: start slower, go up a little every few loops until the target.
class TempoTrainer {
  const TempoTrainer({required this.startBpm, required this.targetBpm, this.stepBpm = 2, this.everyLoops = 4});

  final double startBpm;
  final double targetBpm;
  final double stepBpm;
  final int everyLoops;

  /// The tempo after [loopsDone] full loops.
  double bpmAfter(int loopsDone) {
    final steps = loopsDone ~/ everyLoops.clamp(1, 1000);
    final up = targetBpm >= startBpm;
    final v = startBpm + (up ? 1 : -1) * steps * stepBpm.abs();
    return up ? (v > targetBpm ? targetBpm : v) : (v < targetBpm ? targetBpm : v);
  }

  bool reached(int loopsDone) => bpmAfter(loopsDone) == targetBpm;
}

/// Tap tempo: the average of the last few taps.
class TapTempo {
  final List<DateTime> _taps = [];

  /// Records a tap; returns the tempo once there are two taps close enough together.
  double? tap([DateTime? at]) {
    final now = at ?? DateTime.now();
    if (_taps.isNotEmpty && now.difference(_taps.last).inMilliseconds > 2000) _taps.clear();
    _taps.add(now);
    if (_taps.length > 6) _taps.removeAt(0);
    if (_taps.length < 2) return null;
    final ms = _taps.last.difference(_taps.first).inMicroseconds / 1000 / (_taps.length - 1);
    return (60000 / ms).clamp(30, 300).toDouble();
  }
}
