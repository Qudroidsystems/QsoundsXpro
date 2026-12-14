import 'dart:convert';

/// A sound file in the user's sample library.
class Sample {
  Sample({
    this.id,
    required this.path,
    required this.name,
    this.pack = '',
    this.category = '',
    this.durationMs = 0,
    this.sampleRate = 0,
    this.bitDepth = 0,
    this.channels = 0,
    this.bpm,
    this.key,
    this.sizeBytes = 0,
    this.rating = 0,
    this.favorite = false,
    this.trashed = false,
    this.lastPlayedAt,
    List<String>? tags,
    this.cropStart = 0,
    this.cropEnd = 1,
    DateTime? addedAt,
  })  : tags = tags ?? [],
        addedAt = addedAt ?? DateTime.now();

  int? id;
  final String path;
  final String name;

  /// The pack: the top folder under the scanned folder ("Afro House Vol 1").
  String pack;

  /// Kicks, Snares, Hats, Claps, Perc, Toms, Cymbals, Loops, FX, Vocals, Bass, Synth, Atmosphere, Other.
  String category;
  int durationMs;
  int sampleRate;
  int bitDepth;
  int channels;
  double? bpm;
  String? key;
  int sizeBytes;
  int rating;
  bool favorite;
  bool trashed;
  DateTime? lastPlayedAt;
  final List<String> tags;

  /// Crop as shares of the sound (0–1): used when the sample plays on a kit piece.
  double cropStart;
  double cropEnd;
  final DateTime addedAt;

  /// One-shot or loop (by category and length).
  String get type => category == 'Loops' || durationMs > 2500 ? 'Loop' : 'One Shot';

  String get extension => path.contains('.') ? path.split('.').last.toLowerCase() : '';

  Map<String, Object?> toRow() => {
        if (id != null) 'id': id,
        'path': path,
        'name': name,
        'pack': pack,
        'category': category,
        'duration_ms': durationMs,
        'sample_rate': sampleRate,
        'bit_depth': bitDepth,
        'channels': channels,
        'bpm': bpm,
        'song_key': key,
        'size_bytes': sizeBytes,
        'rating': rating,
        'favorite': favorite ? 1 : 0,
        'trashed': trashed ? 1 : 0,
        'last_played_at': lastPlayedAt?.millisecondsSinceEpoch,
        'tags': jsonEncode(tags),
        'crop_start': cropStart,
        'crop_end': cropEnd,
        'added_at': addedAt.millisecondsSinceEpoch,
      };

  factory Sample.fromRow(Map<String, Object?> r) => Sample(
        id: r['id'] as int?,
        path: r['path'] as String,
        name: r['name'] as String,
        pack: r['pack'] as String? ?? '',
        category: r['category'] as String? ?? '',
        durationMs: (r['duration_ms'] as int?) ?? 0,
        sampleRate: (r['sample_rate'] as int?) ?? 0,
        bitDepth: (r['bit_depth'] as int?) ?? 0,
        channels: (r['channels'] as int?) ?? 0,
        bpm: (r['bpm'] as num?)?.toDouble(),
        key: r['song_key'] as String?,
        sizeBytes: (r['size_bytes'] as int?) ?? 0,
        rating: (r['rating'] as int?) ?? 0,
        favorite: r['favorite'] == 1,
        trashed: r['trashed'] == 1,
        lastPlayedAt: r['last_played_at'] == null ? null : DateTime.fromMillisecondsSinceEpoch(r['last_played_at'] as int),
        tags: [for (final t in (jsonDecode(r['tags'] as String? ?? '[]') as List)) '$t'],
        cropStart: ((r['crop_start'] as num?) ?? 0).toDouble(),
        cropEnd: ((r['crop_end'] as num?) ?? 1).toDouble(),
        addedAt: DateTime.fromMillisecondsSinceEpoch((r['added_at'] as int?) ?? 0),
      );
}
