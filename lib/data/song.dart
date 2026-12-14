import 'dart:convert';

/// One part of a separated song (vocals, drums, bass, other…), as a file on the device.
class Stem {
  Stem({required this.name, required this.path, this.peaks = const [], this.volume = 0.8, this.muted = false, this.solo = false});

  final String name;
  String path;
  List<double> peaks;
  double volume;
  bool muted;
  bool solo;

  Map<String, dynamic> toJson() => {'name': name, 'path': path, 'peaks': peaks, 'volume': volume, 'muted': muted};

  factory Stem.fromJson(Map<String, dynamic> j) => Stem(
        name: j['name'] as String? ?? 'Stem',
        path: j['path'] as String? ?? '',
        peaks: [for (final p in (j['peaks'] as List? ?? const [])) (p as num).toDouble()],
        volume: ((j['volume'] as num?) ?? 0.8).toDouble(),
        muted: j['muted'] == true,
      );
}

/// A song in the stem player: separated (or imported) stems, tempo, key and the practice loop.
class Song {
  Song({
    required this.id,
    required this.title,
    this.artist = '',
    this.bpm,
    this.key,
    this.durationMs = 0,
    List<Stem>? stems,
    this.status = 'ready',
    this.serverId,
    this.message,
    this.loopStart,
    this.loopEnd,
    List<ChordSpan>? chords,
    DateTime? createdAt,
  })  : stems = stems ?? [],
        chords = chords ?? [],
        createdAt = createdAt ?? DateTime.now();

  final String id;
  String title;
  String artist;
  double? bpm;
  String? key;
  int durationMs;
  final List<Stem> stems;

  /// ready | uploading | processing | failed
  String status;

  /// The separation's id on the server, while it is being separated or downloaded.
  int? serverId;

  /// Progress or error message.
  String? message;

  /// The practice loop (A–B), as shares of the song; null = no loop.
  double? loopStart;
  double? loopEnd;
  final DateTime createdAt;

  /// The chords through the song (Chord ID), in order; empty until found.
  final List<ChordSpan> chords;

  /// The chord at [share] of the song (0–1), and its index.
  (ChordSpan, int)? chordAt(double share) {
    final t = share * durationMs / 1000;
    for (var i = 0; i < chords.length; i++) {
      if (t >= chords[i].start && t < chords[i].end) return (chords[i], i);
    }
    return null;
  }

  Duration get duration => Duration(milliseconds: durationMs);
  /// Playable: it has audio on the device (a song being separated plays as its mix meanwhile).
  bool get ready => stems.isNotEmpty;

  /// Being uploaded or separated on the server right now.
  bool get separating => status == 'uploading' || status == 'processing';

  Map<String, dynamic> toRow() => {
        'id': id,
        'title': title,
        'artist': artist,
        'bpm': bpm,
        'song_key': key,
        'duration_ms': durationMs,
        'stems': jsonEncode([for (final s in stems) s.toJson()]),
        'status': status,
        'server_id': serverId,
        'message': message,
        'loop_start': loopStart,
        'loop_end': loopEnd,
        'chords': jsonEncode([for (final c in chords) c.toJson()]),
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory Song.fromRow(Map<String, Object?> r) => Song(
        id: r['id'] as String,
        title: r['title'] as String? ?? 'Song',
        artist: r['artist'] as String? ?? '',
        bpm: (r['bpm'] as num?)?.toDouble(),
        key: r['song_key'] as String?,
        durationMs: (r['duration_ms'] as int?) ?? 0,
        stems: [for (final j in (jsonDecode(r['stems'] as String? ?? '[]') as List)) Stem.fromJson(Map<String, dynamic>.from(j as Map))],
        status: r['status'] as String? ?? 'ready',
        serverId: r['server_id'] as int?,
        message: r['message'] as String?,
        loopStart: (r['loop_start'] as num?)?.toDouble(),
        loopEnd: (r['loop_end'] as num?)?.toDouble(),
        chords: ChordSpan.listFrom(r['chords']),
        createdAt: DateTime.fromMillisecondsSinceEpoch((r['created_at'] as int?) ?? 0),
      );
}

/// A chord over a stretch of a song: [start] and [end] in seconds, [name] like "Am", "F#", "G7".
class ChordSpan {
  const ChordSpan(this.start, this.end, this.name);

  final double start;
  final double end;
  final String name;

  List<Object> toJson() => [double.parse(start.toStringAsFixed(2)), double.parse(end.toStringAsFixed(2)), name];

  /// From the database (a JSON string) or the server (a list of [start, end, name]).
  static List<ChordSpan> listFrom(Object? raw) {
    try {
      final list = raw is String ? jsonDecode(raw) : raw;
      if (list is! List) return [];
      return [
        for (final j in list)
          if (j is List && j.length >= 3) ChordSpan((j[0] as num).toDouble(), (j[1] as num).toDouble(), '${j[2]}'),
      ];
    } catch (_) {
      return [];
    }
  }
}
