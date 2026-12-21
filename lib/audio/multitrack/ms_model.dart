import 'dart:math';

import '../keys/keys_fx.dart';

/// The Record Studio's song: audio tracks on a timeline, recorded over each other with a click.
///
/// All positions and lengths are in samples at [MsProject.rate] (mono).
class MsProject {
  MsProject({
    required this.id,
    required this.name,
    this.bpm = 100,
    this.beatsPerBar = 4,
    this.click = true,
    this.clickVolume = 0.7,
    this.countInBars = 1,
    this.snap = true,
    this.latencyMs = 0,
    this.master = 0.9,
    this.punch = false,
    this.punchIn = 0,
    this.punchOut = 0,
    List<MsTrack>? tracks,
    List<MsTake>? takes,
  })  : tracks = tracks ?? [],
        takes = takes ?? [];

  static const rate = 44100;
  static const maxTracks = 8;

  final String id;
  String name;
  double bpm;
  int beatsPerBar;

  /// The click plays while recording and playing back (never in the exported mix).
  bool click;
  double clickVolume;

  /// Bars of click before recording starts.
  int countInBars;

  /// Clips moved or trimmed land on beats.
  bool snap;

  /// Recording delay of this computer's input and output, in ms: recordings are moved this much
  /// earlier so they line up with what was heard.
  double latencyMs;

  double master;

  /// Punch in and out: recording keeps only what is played between [punchIn] and [punchOut].
  /// The two are equal until set once.
  bool punch;
  int punchIn;
  int punchOut;

  final List<MsTrack> tracks;

  /// Every recording or import, kept on disk; clips play parts of them.
  final List<MsTake> takes;

  int get samplesPerBeat => (rate * 60 / bpm).round();
  int get samplesPerBar => samplesPerBeat * beatsPerBar;

  /// Where the last clip ends.
  int get end {
    var e = 0;
    for (final t in tracks) {
      for (final c in t.clips) {
        if (c.end > e) e = c.end;
      }
    }
    return e;
  }

  MsTake? take(String id) => takes.where((t) => t.id == id).firstOrNull;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'bpm': bpm,
        'beats_per_bar': beatsPerBar,
        'click': click,
        'click_volume': clickVolume,
        'count_in': countInBars,
        'snap': snap,
        'latency_ms': latencyMs,
        'master': master,
        'punch': punch,
        'punch_in': punchIn,
        'punch_out': punchOut,
        'tracks': [for (final t in tracks) t.toJson()],
        'takes': [for (final t in takes) t.toJson()],
      };

  factory MsProject.fromJson(Map j) => MsProject(
        id: '${j['id']}',
        name: '${j['name'] ?? 'Song'}',
        bpm: ((j['bpm'] as num?)?.toDouble() ?? 100).clamp(30, 300).toDouble(),
        beatsPerBar: ((j['beats_per_bar'] as num?)?.toInt() ?? 4).clamp(1, 12),
        click: j['click'] != false,
        clickVolume: ((j['click_volume'] as num?)?.toDouble() ?? 0.7).clamp(0, 1).toDouble(),
        countInBars: ((j['count_in'] as num?)?.toInt() ?? 1).clamp(0, 4),
        snap: j['snap'] != false,
        latencyMs: ((j['latency_ms'] as num?)?.toDouble() ?? 0).clamp(-500, 500).toDouble(),
        master: ((j['master'] as num?)?.toDouble() ?? 0.9).clamp(0, 1.5).toDouble(),
        punch: j['punch'] == true && ((j['punch_out'] as num?) ?? 0) > ((j['punch_in'] as num?) ?? 0),
        punchIn: max(0, (j['punch_in'] as num?)?.toInt() ?? 0),
        punchOut: max(0, (j['punch_out'] as num?)?.toInt() ?? 0),
        tracks: [for (final t in (j['tracks'] as List? ?? const [])) if (t is Map) MsTrack.fromJson(t)],
        takes: [for (final t in (j['takes'] as List? ?? const [])) if (t is Map) MsTake.fromJson(t)],
      );
}

/// A recording on disk (mono WAV at [MsProject.rate]).
class MsTake {
  MsTake({required this.id, required this.name, required this.path, required this.length});

  final String id;
  String name;
  final String path;
  final int length;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'path': path, 'length': length};

  factory MsTake.fromJson(Map j) => MsTake(id: '${j['id']}', name: '${j['name'] ?? 'Take'}', path: '${j['path']}', length: (j['length'] as num?)?.toInt() ?? 0);
}

/// One audio track: its clips, its place in the mix and its effects.
class MsTrack {
  MsTrack({
    required this.id,
    required this.name,
    this.color = 0,
    this.volume = 0.8,
    this.pan = 0,
    this.mute = false,
    this.solo = false,
    this.input = 0,
    KeysFx? fx,
    List<MsPlugin>? plugins,
    List<MsClip>? clips,
  })  : fx = fx ?? KeysFx(),
        plugins = plugins ?? [],
        clips = clips ?? [];

  final String id;
  String name;
  int color;
  double volume;

  /// −1 (left) … 1 (right).
  double pan;
  bool mute;
  bool solo;

  /// The channel of the input it records (from 0), on interfaces with several.
  int input;
  KeysFx fx;

  /// Effect plug-ins, after [fx], in order.
  final List<MsPlugin> plugins;
  final List<MsClip> clips;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'color': color,
        'volume': volume,
        'pan': pan,
        'mute': mute,
        'solo': solo,
        'input': input,
        'fx': fx.toJson(),
        if (plugins.isNotEmpty) 'plugins': [for (final x in plugins) x.toJson()],
        'clips': [for (final c in clips) c.toJson()],
      };

  factory MsTrack.fromJson(Map j) => MsTrack(
        id: '${j['id']}',
        name: '${j['name'] ?? 'Track'}',
        color: (j['color'] as num?)?.toInt() ?? 0,
        volume: ((j['volume'] as num?)?.toDouble() ?? 0.8).clamp(0, 1.5).toDouble(),
        pan: ((j['pan'] as num?)?.toDouble() ?? 0).clamp(-1, 1).toDouble(),
        mute: j['mute'] == true,
        solo: j['solo'] == true,
        input: ((j['input'] as num?)?.toInt() ?? 0).clamp(0, 63),
        fx: j['fx'] is Map ? KeysFx.fromJson(j['fx'] as Map) : null,
        plugins: [for (final x in (j['plugins'] as List? ?? const [])) if (x is Map) MsPlugin.fromJson(x)],
        clips: [for (final c in (j['clips'] as List? ?? const [])) if (c is Map) MsClip.fromJson(c)],
      );
}

/// An effect plug-in (VST3) on a track.
class MsPlugin {
  MsPlugin({required this.id, required this.path, required this.classId, required this.name, this.vendor = '', this.on = true, this.state});

  final String id;
  final String path;
  final String classId;
  final String name;
  final String vendor;
  bool on;

  /// Its settings: the name of a file in the song's folder; null as the plug-in comes.
  String? state;

  Map<String, dynamic> toJson() => {'id': id, 'path': path, 'class': classId, 'name': name, 'vendor': vendor, 'on': on, if (state != null) 'state': state};

  factory MsPlugin.fromJson(Map j) => MsPlugin(
        id: '${j['id']}',
        path: '${j['path']}',
        classId: '${j['class']}',
        name: '${j['name'] ?? 'Plug-in'}',
        vendor: '${j['vendor'] ?? ''}',
        on: j['on'] != false,
        state: j['state'] as String?,
      );
}

/// Part of a take placed on a track: from [offset] in the take, [length] samples, at [start].
///
/// [alts] are the other takes recorded over the same place (newest first); one can be swapped in.
class MsClip {
  MsClip({
    required this.id,
    required this.takeId,
    required this.start,
    required this.offset,
    required this.length,
    this.gain = 1,
    this.fadeIn = 0,
    this.fadeOut = 0,
    List<MsClip>? alts,
  }) : alts = alts ?? [];

  final String id;
  String takeId;
  int start;
  int offset;
  int length;
  double gain;

  /// Fade lengths in samples.
  int fadeIn;
  int fadeOut;
  final List<MsClip> alts;

  int get end => start + length;

  MsClip copy({String? id}) => MsClip.fromJson({...toJson(), if (id != null) 'id': id});

  Map<String, dynamic> toJson() => {
        'id': id,
        'take': takeId,
        'start': start,
        'offset': offset,
        'length': length,
        'gain': gain,
        'fade_in': fadeIn,
        'fade_out': fadeOut,
        if (alts.isNotEmpty) 'alts': [for (final a in alts) a.toJson()],
      };

  factory MsClip.fromJson(Map j) => MsClip(
        id: '${j['id']}',
        takeId: '${j['take']}',
        start: (j['start'] as num?)?.toInt() ?? 0,
        offset: (j['offset'] as num?)?.toInt() ?? 0,
        length: (j['length'] as num?)?.toInt() ?? 0,
        gain: ((j['gain'] as num?)?.toDouble() ?? 1).clamp(0, 4).toDouble(),
        fadeIn: (j['fade_in'] as num?)?.toInt() ?? 0,
        fadeOut: (j['fade_out'] as num?)?.toInt() ?? 0,
        alts: [for (final a in (j['alts'] as List? ?? const [])) if (a is Map) MsClip.fromJson(a)],
      );
}
