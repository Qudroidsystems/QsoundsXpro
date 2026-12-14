import 'dart:math';

import 'drum_voice.dart';

/// A grid preset: how a bar is divided.
class Meter {
  const Meter(this.label, this.beatsPerBar, this.beatUnit, this.stepsPerBeat);

  final String label;
  final int beatsPerBar; // counted beats in a bar
  final int beatUnit; // 4 = quarter-note beats, 8 = dotted-quarter (compound) beats
  final int stepsPerBeat; // grid steps in one beat: 4 = 16ths, 3 = triplets / compound 8ths

  int get stepsPerBar => beatsPerBar * stepsPerBeat;

  /// The common grids. Compound meters (6/8, 12/8) count dotted-quarter beats split in 3.
  static const presets = [
    Meter('4/4', 4, 4, 4),
    Meter('4/4 triplets', 4, 4, 3),
    Meter('3/4', 3, 4, 4),
    Meter('6/8', 2, 8, 3),
    Meter('12/8', 4, 8, 3),
    Meter('5/4', 5, 4, 4),
    Meter('7/8', 7, 8, 2),
  ];

  static Meter find(int beatsPerBar, int beatUnit, int stepsPerBeat) {
    for (final m in presets) {
      if (m.beatsPerBar == beatsPerBar && m.beatUnit == beatUnit && m.stepsPerBeat == stepsPerBeat) return m;
    }
    return Meter('$beatsPerBar/$beatUnit', beatsPerBar, beatUnit, stepsPerBeat);
  }
}

/// A drum pattern: a grid of hits for one to several bars, the tempo and the feel.
///
/// Saved as JSON on the device and on the server:
/// ```json
/// { "name": "Afrobeat 1", "bpm": 110, "beats_per_bar": 4, "beat_unit": 4, "steps_per_beat": 4,
///   "bars": 2, "swing": 0, "kit": "studio",
///   "tracks": { "kick": [[0, 100], [6, 90]], "snare": [[4, 110], [7, 38]] } }
/// ```
/// Each pair is `[step, velocity]`; steps count from 0 across all bars.
class DrumPattern {
  DrumPattern({
    String? id,
    this.name = 'New pattern',
    this.bpm = 100,
    this.beatsPerBar = 4,
    this.beatUnit = 4,
    this.stepsPerBeat = 4,
    this.bars = 1,
    this.swing = 0,
    this.kit = 'studio',
    this.genre = '',
    Map<DrumVoice, Map<int, int>>? tracks,
    Map<DrumVoice, Map<int, int>>? chance,
    Map<DrumVoice, Map<int, int>>? repeat,
    Map<DrumVoice, Map<int, int>>? pitch,
    Map<DrumVoice, double>? volumes,
    DateTime? updatedAt,
  })  : id = id ?? newId(),
        tracks = tracks ?? {for (final v in DrumVoice.starterRows) v: <int, int>{}},
        chance = chance ?? {},
        repeat = repeat ?? {},
        pitch = pitch ?? {},
        volumes = volumes ?? {},
        updatedAt = updatedAt ?? DateTime.now();

  final String id;
  String name;
  double bpm;
  int beatsPerBar;
  int beatUnit;
  int stepsPerBeat;
  int bars;

  /// 0 = straight; up to 0.75. Delays every second step of each beat by this share of a step.
  double swing;
  String kit;
  String genre;

  /// Rows shown in the sequencer, each with its hits (step → velocity). A row can be empty.
  final Map<DrumVoice, Map<int, int>> tracks;

  /// Per-step extras, only where set: chance to play (1–100 %; absent = always),
  /// repeats inside the step (2–4: a roll or flam; absent = 1), pitch in semitones (absent = 0).
  final Map<DrumVoice, Map<int, int>> chance;
  final Map<DrumVoice, Map<int, int>> repeat;
  final Map<DrumVoice, Map<int, int>> pitch;

  /// Row level 0–1 (absent = 1).
  final Map<DrumVoice, double> volumes;
  DateTime updatedAt;

  int chanceAt(DrumVoice v, int step) => chance[v]?[step] ?? 100;
  int repeatAt(DrumVoice v, int step) => repeat[v]?[step] ?? 1;
  int pitchAt(DrumVoice v, int step) => pitch[v]?[step] ?? 0;
  double volumeOf(DrumVoice v) => volumes[v] ?? 1.0;

  /// Whether any step is left to chance: then each repeat of the loop sounds a little different.
  bool get hasChance => chance.values.any((row) => row.values.any((c) => c < 100));

  void setParam(Map<DrumVoice, Map<int, int>> which, DrumVoice v, int step, int? value) {
    final row = which.putIfAbsent(v, () => <int, int>{});
    if (value == null) {
      row.remove(step);
    } else {
      row[step] = value;
    }
    updatedAt = DateTime.now();
  }

  void setVolume(DrumVoice v, double level) {
    volumes[v] = level.clamp(0.0, 1.0);
    updatedAt = DateTime.now();
  }

  void removeRow(DrumVoice v) {
    tracks.remove(v);
    chance.remove(v);
    repeat.remove(v);
    pitch.remove(v);
    volumes.remove(v);
    updatedAt = DateTime.now();
  }

  Iterable<Map<DrumVoice, Map<int, int>>> get _stepMaps => [tracks, chance, repeat, pitch];

  Meter get meter => Meter.find(beatsPerBar, beatUnit, stepsPerBeat);
  int get stepsPerBar => beatsPerBar * stepsPerBeat;
  int get totalSteps => stepsPerBar * bars;

  /// Step length in seconds. A beat is a quarter note, or a dotted quarter in compound meters,
  /// so [bpm] always counts the beats a drummer would count.
  double get secondsPerStep => 60.0 / bpm / stepsPerBeat;
  double get secondsPerLoop => secondsPerStep * totalSteps;

  bool get isEmpty => tracks.values.every((t) => t.isEmpty);

  int? hit(DrumVoice v, int step) => tracks[v]?[step];

  void setHit(DrumVoice v, int step, int? velocity) {
    final row = tracks.putIfAbsent(v, () => <int, int>{});
    if (velocity == null) {
      row.remove(step);
    } else {
      row[step] = velocity.clamp(1, 127);
    }
    updatedAt = DateTime.now();
  }

  /// Changes the grid, keeping hits that still fit.
  void reshape({int? beatsPerBar, int? beatUnit, int? stepsPerBeat, int? bars}) {
    final oldSpb = this.stepsPerBeat;
    this.beatsPerBar = beatsPerBar ?? this.beatsPerBar;
    this.beatUnit = beatUnit ?? this.beatUnit;
    this.stepsPerBeat = stepsPerBeat ?? this.stepsPerBeat;
    this.bars = bars ?? this.bars;
    for (final row in _stepMaps.expand((m) => m.values)) {
      final moved = <int, int>{};
      row.forEach((step, vel) {
        // Same moment in the new grid when the beat division changed (16ths → triplets keeps the beats).
        final beatPos = step / oldSpb;
        final s = (beatPos * this.stepsPerBeat).round();
        if (s < totalSteps && (beatPos * this.stepsPerBeat - s).abs() < 0.01) moved[s] = vel;
      });
      row
        ..clear()
        ..addAll(moved);
    }
    updatedAt = DateTime.now();
  }

  void clear() {
    for (final row in _stepMaps.expand((m) => m.values)) {
      row.clear();
    }
    updatedAt = DateTime.now();
  }

  /// Copies bar [from] onto bar [to] (both counted from 0).
  void copyBar(int from, int to) {
    for (final row in _stepMaps.expand((m) => m.values)) {
      row.removeWhere((s, _) => s ~/ stepsPerBar == to);
      final add = <int, int>{};
      row.forEach((s, v) {
        if (s ~/ stepsPerBar == from) add[s - from * stepsPerBar + to * stepsPerBar] = v;
      });
      row.addAll(add);
    }
    updatedAt = DateTime.now();
  }

  DrumPattern copy({String? id, String? name}) => DrumPattern.fromJson(toJson()..addAll({'id': id ?? newId(), if (name != null) 'name': name}));

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'bpm': bpm,
        'beats_per_bar': beatsPerBar,
        'beat_unit': beatUnit,
        'steps_per_beat': stepsPerBeat,
        'bars': bars,
        'swing': swing,
        'kit': kit,
        'genre': genre,
        'tracks': {
          for (final e in tracks.entries)
            e.key.code: [
              for (final h in (e.value.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) [h.key, h.value],
            ],
        },
        if (chance.values.any((r) => r.isNotEmpty)) 'chance': _rowsJson(chance),
        if (repeat.values.any((r) => r.isNotEmpty)) 'repeat': _rowsJson(repeat),
        if (pitch.values.any((r) => r.isNotEmpty)) 'pitch': _rowsJson(pitch),
        if (volumes.isNotEmpty) 'volumes': {for (final e in volumes.entries) e.key.code: e.value},
        'updated_at': updatedAt.toUtc().toIso8601String(),
      };

  static Map<String, dynamic> _rowsJson(Map<DrumVoice, Map<int, int>> m) => {
        for (final e in m.entries)
          if (e.value.isNotEmpty)
            e.key.code: [
              for (final h in (e.value.entries.toList()..sort((a, b) => a.key.compareTo(b.key)))) [h.key, h.value],
            ],
      };

  static Map<DrumVoice, Map<int, int>> _rowsFrom(dynamic raw, int lo, int hi) {
    final out = <DrumVoice, Map<int, int>>{};
    if (raw is! Map) return out;
    raw.forEach((code, hits) {
      final v = DrumVoice.byCode('$code');
      if (v == null || hits is! List) return;
      final row = <int, int>{};
      for (final h in hits) {
        if (h is List && h.length >= 2) row[(h[0] as num).toInt()] = (h[1] as num).toInt().clamp(lo, hi);
      }
      out[v] = row;
    });
    return out;
  }

  factory DrumPattern.fromJson(Map<String, dynamic> j) {
    final tracks = <DrumVoice, Map<int, int>>{};
    final raw = j['tracks'];
    if (raw is Map) {
      raw.forEach((code, hits) {
        final v = DrumVoice.byCode('$code');
        if (v == null) return; // a voice this version does not know: skipped, not lost on the server
        final row = <int, int>{};
        if (hits is List) {
          for (final h in hits) {
            if (h is List && h.length >= 2) row[(h[0] as num).toInt()] = (h[1] as num).toInt().clamp(1, 127);
          }
        }
        tracks[v] = row;
      });
    }
    return DrumPattern(
      id: j['id'] as String?,
      name: (j['name'] as String?) ?? 'Pattern',
      bpm: ((j['bpm'] as num?) ?? 100).toDouble(),
      beatsPerBar: ((j['beats_per_bar'] as num?) ?? 4).toInt(),
      beatUnit: ((j['beat_unit'] as num?) ?? 4).toInt(),
      stepsPerBeat: ((j['steps_per_beat'] as num?) ?? 4).toInt(),
      bars: ((j['bars'] as num?) ?? 1).toInt(),
      swing: ((j['swing'] as num?) ?? 0).toDouble(),
      kit: (j['kit'] as String?) ?? 'studio',
      genre: (j['genre'] as String?) ?? '',
      tracks: tracks.isEmpty ? null : tracks,
      chance: _rowsFrom(j['chance'], 1, 100),
      repeat: _rowsFrom(j['repeat'], 1, 4),
      pitch: _rowsFrom(j['pitch'], -12, 12),
      volumes: {
        if (j['volumes'] is Map)
          for (final e in (j['volumes'] as Map).entries)
            if (DrumVoice.byCode('${e.key}') != null && e.value is num) DrumVoice.byCode('${e.key}')!: (e.value as num).toDouble().clamp(0.0, 1.0),
      },
      updatedAt: DateTime.tryParse('${j['updated_at'] ?? ''}')?.toLocal(),
    );
  }

  static final _rand = Random.secure();

  /// A random UUID (v4), made on the device so records never clash with the server's.
  static String newId() {
    final b = List<int>.generate(16, (_) => _rand.nextInt(256));
    b[6] = (b[6] & 0x0f) | 0x40;
    b[8] = (b[8] & 0x3f) | 0x80;
    final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
    return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
  }
}
