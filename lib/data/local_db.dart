import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as native;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import '../audio/pattern.dart';
import 'sample.dart';
import 'song.dart';

/// A practice session, for the stats (time practised, tempo reached).
class PracticeEntry {
  const PracticeEntry({
    required this.kind,
    required this.itemId,
    required this.itemName,
    required this.bpm,
    required this.seconds,
    required this.startedAt,
  });

  /// metronome | pattern | groove | loop
  final String kind;
  final String itemId;
  final String itemName;
  final double bpm;
  final int seconds;
  final DateTime startedAt;
}

/// The database on the device (SQLite): the main copy of the user's work. The app reads and writes
/// here first and never waits for the server; [SyncService] sends changes up when online.
///
/// iOS, Android and macOS use the system SQLite; Windows and Linux use the FFI build.
class LocalDb {
  LocalDb._(this._db, this.path);

  final Database _db;
  final String path;

  static LocalDb? _instance;
  static LocalDb get instance => _instance!;

  static Future<LocalDb> open() async {
    if (_instance != null) return _instance!;
    final DatabaseFactory factory;
    if (Platform.isMacOS || Platform.isIOS || Platform.isAndroid) {
      factory = native.databaseFactory;
    } else {
      sqfliteFfiInit();
      factory = databaseFactoryFfi;
    }
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final path = '${dir.path}${Platform.pathSeparator}qsounds.db';
    final db = await factory.openDatabase(path, options: OpenDatabaseOptions(version: 3, onCreate: _create, onUpgrade: _upgrade));
    return _instance = LocalDb._(db, path);
  }

  /// For tests: an in-memory database.
  static Future<LocalDb> openInMemory() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfi.openDatabase(inMemoryDatabasePath, options: OpenDatabaseOptions(version: 3, onCreate: _create, onUpgrade: _upgrade));
    return _instance = LocalDb._(db, inMemoryDatabasePath);
  }

  static Future<void> _create(Database db, int version) async {
    await db.execute('''
      CREATE TABLE patterns (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        data TEXT NOT NULL,
        updated_at INTEGER NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0,
        deleted INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('''
      CREATE TABLE practice_log (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        kind TEXT NOT NULL,
        item_id TEXT NOT NULL,
        item_name TEXT NOT NULL,
        bpm REAL NOT NULL,
        seconds INTEGER NOT NULL,
        started_at INTEGER NOT NULL,
        synced INTEGER NOT NULL DEFAULT 0
      )''');
    await db.execute('CREATE TABLE sync_state (key TEXT PRIMARY KEY, value TEXT NOT NULL)');
    await _createV2(db);
    await _createV3(db);
  }

  static Future<void> _upgrade(Database db, int from, int to) async {
    if (from < 2) await _createV2(db);
    if (from < 3) await _createV3(db);
  }

  /// Version 3: the chords of a song (Chord ID), as JSON.
  static Future<void> _createV3(Database db) async {
    final cols = await db.rawQuery('PRAGMA table_info(songs)');
    if (!cols.any((c) => c['name'] == 'chords')) {
      await db.execute("ALTER TABLE songs ADD COLUMN chords TEXT NOT NULL DEFAULT '[]'");
    }
  }

  /// Version 2: songs (stem player) and the sample library.
  static Future<void> _createV2(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS songs (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        artist TEXT NOT NULL DEFAULT '',
        bpm REAL,
        song_key TEXT,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        stems TEXT NOT NULL DEFAULT '[]',
        status TEXT NOT NULL DEFAULT 'ready',
        server_id INTEGER,
        message TEXT,
        loop_start REAL,
        loop_end REAL,
        created_at INTEGER NOT NULL
      )''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS samples (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        path TEXT NOT NULL UNIQUE,
        name TEXT NOT NULL,
        pack TEXT NOT NULL DEFAULT '',
        category TEXT NOT NULL DEFAULT '',
        duration_ms INTEGER NOT NULL DEFAULT 0,
        sample_rate INTEGER NOT NULL DEFAULT 0,
        bit_depth INTEGER NOT NULL DEFAULT 0,
        channels INTEGER NOT NULL DEFAULT 0,
        bpm REAL,
        song_key TEXT,
        size_bytes INTEGER NOT NULL DEFAULT 0,
        rating INTEGER NOT NULL DEFAULT 0,
        favorite INTEGER NOT NULL DEFAULT 0,
        trashed INTEGER NOT NULL DEFAULT 0,
        last_played_at INTEGER,
        tags TEXT NOT NULL DEFAULT '[]',
        crop_start REAL NOT NULL DEFAULT 0,
        crop_end REAL NOT NULL DEFAULT 1,
        added_at INTEGER NOT NULL
      )''');
    await db.execute('CREATE INDEX IF NOT EXISTS samples_category ON samples(category)');
    await db.execute('CREATE INDEX IF NOT EXISTS samples_pack ON samples(pack)');
  }

  // ------------------------------------------------------------------ songs

  Future<List<Song>> songs() async => [for (final r in await _db.query('songs', orderBy: 'created_at DESC')) Song.fromRow(r)];

  Future<void> saveSong(Song s) => _db.insert('songs', s.toRow(), conflictAlgorithm: ConflictAlgorithm.replace);

  Future<void> deleteSong(String id) => _db.delete('songs', where: 'id = ?', whereArgs: [id]);

  // ------------------------------------------------------------------ samples

  /// Adds or refreshes samples by path; keeps the user's rating, tags, favourites and crop.
  Future<int> upsertSamples(List<Sample> list) async {
    var added = 0;
    await _db.transaction((txn) async {
      for (final s in list) {
        final existing = await txn.query('samples', columns: ['id'], where: 'path = ?', whereArgs: [s.path], limit: 1);
        if (existing.isEmpty) {
          await txn.insert('samples', s.toRow()..remove('id'));
          added++;
        } else {
          await txn.update(
            'samples',
            {
              'name': s.name,
              'pack': s.pack,
              'category': s.category,
              'duration_ms': s.durationMs,
              'sample_rate': s.sampleRate,
              'bit_depth': s.bitDepth,
              'channels': s.channels,
              'bpm': s.bpm,
              'song_key': s.key,
              'size_bytes': s.sizeBytes,
              'trashed': 0,
            },
            where: 'id = ?',
            whereArgs: [existing.first['id']],
          );
        }
      }
    });
    return added;
  }

  /// Samples for a view. [view]: all | favorites | recent | trash.
  Future<List<Sample>> samples({String view = 'all', String? category, String? pack, String query = '', int limit = 2000}) async {
    final where = <String>[];
    final args = <Object?>[];
    switch (view) {
      case 'trash':
        where.add('trashed = 1');
      case 'favorites':
        where.add('favorite = 1 AND trashed = 0');
      case 'recent':
        where.add('last_played_at IS NOT NULL AND trashed = 0');
      default:
        where.add('trashed = 0');
    }
    if (category != null && category.isNotEmpty) {
      where.add('category = ?');
      args.add(category);
    }
    if (pack != null && pack.isNotEmpty) {
      where.add('pack = ?');
      args.add(pack);
    }
    if (query.trim().isNotEmpty) {
      where.add('(name LIKE ? OR pack LIKE ? OR tags LIKE ?)');
      final q = '%${query.trim()}%';
      args.addAll([q, q, q]);
    }
    final rows = await _db.query(
      'samples',
      where: where.join(' AND '),
      whereArgs: args,
      orderBy: view == 'recent' ? 'last_played_at DESC' : 'pack, name',
      limit: limit,
    );
    return [for (final r in rows) Sample.fromRow(r)];
  }

  Future<Sample?> sample(int id) async {
    final r = await _db.query('samples', where: 'id = ?', whereArgs: [id], limit: 1);
    return r.isEmpty ? null : Sample.fromRow(r.first);
  }

  Future<void> updateSample(Sample s) => _db.update('samples', s.toRow(), where: 'id = ?', whereArgs: [s.id]);

  /// Removed for good (from the library only; the file stays on disk).
  Future<void> forgetSample(int id) => _db.delete('samples', where: 'id = ?', whereArgs: [id]);

  /// Counts per category and per pack (not in the trash).
  Future<(Map<String, int>, Map<String, int>, int)> sampleCounts() async {
    final cats = await _db.rawQuery("SELECT category, COUNT(*) AS n FROM samples WHERE trashed = 0 GROUP BY category ORDER BY n DESC");
    final packs = await _db.rawQuery("SELECT pack, COUNT(*) AS n FROM samples WHERE trashed = 0 GROUP BY pack ORDER BY pack");
    final total = await _db.rawQuery('SELECT COUNT(*) AS n FROM samples WHERE trashed = 0');
    return (
      {for (final r in cats) '${r['category']}': r['n'] as int},
      {for (final r in packs) '${r['pack']}': r['n'] as int},
      (total.first['n'] as int?) ?? 0,
    );
  }

  // ------------------------------------------------------------------ patterns

  Future<List<DrumPattern>> patterns() async {
    final rows = await _db.query('patterns', where: 'deleted = 0', orderBy: 'updated_at DESC');
    return [for (final r in rows) _pattern(r)];
  }

  Future<DrumPattern?> pattern(String id) async {
    final rows = await _db.query('patterns', where: 'id = ? AND deleted = 0', whereArgs: [id], limit: 1);
    return rows.isEmpty ? null : _pattern(rows.first);
  }

  /// Saves on the device; marked to be sent to the server.
  Future<void> savePattern(DrumPattern p) async {
    p.updatedAt = DateTime.now();
    await _db.insert(
      'patterns',
      {'id': p.id, 'name': p.name, 'data': jsonEncode(p.toJson()), 'updated_at': p.updatedAt.millisecondsSinceEpoch, 'synced': 0, 'deleted': 0},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Deleting keeps a marker until the server has heard about it.
  Future<void> deletePattern(String id) async {
    await _db.update('patterns', {'deleted': 1, 'synced': 0, 'updated_at': DateTime.now().millisecondsSinceEpoch}, where: 'id = ?', whereArgs: [id]);
  }

  DrumPattern _pattern(Map<String, Object?> r) {
    final p = DrumPattern.fromJson(Map<String, dynamic>.from(jsonDecode(r['data'] as String) as Map));
    p.updatedAt = DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int);
    return p;
  }

  // ------------------------------------------------------------------ sync

  /// Patterns changed on the device since the last sync (deletions included).
  Future<List<Map<String, dynamic>>> unsyncedPatterns() async {
    final rows = await _db.query('patterns', where: 'synced = 0');
    return [
      for (final r in rows)
        {
          'id': r['id'],
          'name': r['name'],
          'data': jsonDecode(r['data'] as String),
          'deleted': r['deleted'] == 1,
          'updated_at': DateTime.fromMillisecondsSinceEpoch(r['updated_at'] as int).toUtc().toIso8601String(),
        },
    ];
  }

  Future<void> markPatternsSynced(Iterable<String> ids, {required DateTime upTo}) async {
    final batch = _db.batch();
    for (final id in ids) {
      // Only if not edited again while the sync was running.
      batch.update('patterns', {'synced': 1}, where: 'id = ? AND updated_at <= ?', whereArgs: [id, upTo.millisecondsSinceEpoch]);
    }
    await batch.commit(noResult: true);
    await _db.delete('patterns', where: 'deleted = 1 AND synced = 1');
  }

  /// A change from the server. The newer edit wins.
  Future<void> applyServerPattern(Map<String, dynamic> s) async {
    final id = s['id'] as String;
    final serverAt = DateTime.parse(s['updated_at'] as String).millisecondsSinceEpoch;
    final local = await _db.query('patterns', columns: ['updated_at', 'synced'], where: 'id = ?', whereArgs: [id], limit: 1);
    if (local.isNotEmpty && local.first['synced'] == 0 && (local.first['updated_at'] as int) > serverAt) return; // ours is newer
    if (s['deleted'] == true) {
      await _db.delete('patterns', where: 'id = ?', whereArgs: [id]);
      return;
    }
    final data = Map<String, dynamic>.from(s['data'] as Map)..['id'] = id;
    await _db.insert(
      'patterns',
      {'id': id, 'name': s['name'] ?? data['name'] ?? 'Pattern', 'data': jsonEncode(data), 'updated_at': serverAt, 'synced': 1, 'deleted': 0},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<String?> syncValue(String key) async {
    final r = await _db.query('sync_state', where: 'key = ?', whereArgs: [key], limit: 1);
    return r.isEmpty ? null : r.first['value'] as String;
  }

  Future<void> setSyncValue(String key, String value) =>
      _db.insert('sync_state', {'key': key, 'value': value}, conflictAlgorithm: ConflictAlgorithm.replace);

  // ------------------------------------------------------------------ practice log

  Future<void> logPractice(PracticeEntry e) => _db.insert('practice_log', {
        'kind': e.kind,
        'item_id': e.itemId,
        'item_name': e.itemName,
        'bpm': e.bpm,
        'seconds': e.seconds,
        'started_at': e.startedAt.millisecondsSinceEpoch,
      });

  /// Seconds practised per day for the last [days] days (oldest first), today included.
  Future<List<(DateTime, int)>> practiceByDay({int days = 7}) async {
    final now = DateTime.now();
    final from = DateTime(now.year, now.month, now.day).subtract(Duration(days: days - 1));
    final rows = await _db.query('practice_log', columns: ['seconds', 'started_at'], where: 'started_at >= ?', whereArgs: [from.millisecondsSinceEpoch]);
    final totals = <int, int>{};
    for (final r in rows) {
      final d = DateTime.fromMillisecondsSinceEpoch(r['started_at'] as int);
      final day = DateTime(d.year, d.month, d.day).difference(from).inDays;
      totals[day] = (totals[day] ?? 0) + (r['seconds'] as int);
    }
    return [for (var i = 0; i < days; i++) (from.add(Duration(days: i)), totals[i] ?? 0)];
  }

  /// The fastest tempo practised for an item (pattern id, groove slug…).
  Future<double?> bestBpm(String itemId) async {
    final r = await _db.rawQuery('SELECT MAX(bpm) AS m FROM practice_log WHERE item_id = ? AND seconds >= 20', [itemId]);
    return (r.first['m'] as num?)?.toDouble();
  }
}
