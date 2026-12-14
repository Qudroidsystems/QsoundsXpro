import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/music_tags.dart';
import '../core/config.dart';
import '../data/music_track.dart';
import 'crash_log.dart';
import 'file_chooser.dart';

/// The music player's library: the user's songs (from folders on a computer, or files copied in
/// on a phone), their tags, playlists, favourites and what was played lately.
///
/// Kept as one JSON file in the app's support folder, apart from the sample library.
class MusicLibrary extends GetxService {
  static MusicLibrary get to => Get.find();

  /// Files the audio engine can play. (Opus is left out: this build of the engine cannot open it.)
  static const extensions = ['mp3', 'wav', 'flac', 'ogg', 'oga'];

  final _box = GetStorage();

  final RxList<MusicTrack> tracks = <MusicTrack>[].obs;
  final RxList<MusicPlaylist> playlists = <MusicPlaylist>[].obs;
  final RxList<String> folders = <String>[].obs;
  final RxSet<String> favorites = <String>{}.obs;

  /// Lately played songs, newest first.
  final RxList<String> recent = <String>[].obs;

  final RxBool scanning = false.obs;
  final RxString scanStatus = ''.obs;

  /// Bumped when anything in the library changes, so lists rebuild.
  final RxInt version = 0.obs;

  final Map<String, MusicTrack> _byPath = {};
  File? _file;
  Timer? _saveTimer;

  Future<MusicLibrary> start() async {
    folders.assignAll([for (final f in (_box.read<List>('music_folders') ?? const [])) '$f']);
    try {
      final base = await getApplicationSupportDirectory();
      final dir = Directory('${base.path}${Platform.pathSeparator}music');
      await dir.create(recursive: true);
      _file = File('${dir.path}${Platform.pathSeparator}library.json');
      if (await _file!.exists()) {
        final j = jsonDecode(await _file!.readAsString()) as Map<String, dynamic>;
        tracks.assignAll([for (final t in (j['tracks'] as List? ?? const [])) MusicTrack.fromJson(Map<String, dynamic>.from(t as Map))]);
        playlists.assignAll([for (final p in (j['playlists'] as List? ?? const [])) MusicPlaylist.fromJson(Map<String, dynamic>.from(p as Map))]);
        favorites.addAll([for (final f in (j['favorites'] as List? ?? const [])) '$f']);
        recent.assignAll([for (final r in (j['recent'] as List? ?? const [])) '$r']);
      }
    } catch (e, s) {
      CrashLog.error(e, s, where: 'music library load');
    }
    _reindex();
    // Pick up songs added to the folders since last time, without holding up the start.
    if (folders.isNotEmpty) unawaited(Future<void>.delayed(const Duration(seconds: 3), () => scan()));
    return this;
  }

  void _reindex() {
    _byPath
      ..clear()
      ..addEntries(tracks.map((t) => MapEntry(t.path, t)));
  }

  MusicTrack? byPath(String path) => _byPath[path];

  /// The songs of [paths] that are still in the library, in that order.
  List<MusicTrack> resolve(Iterable<String> paths) => [for (final p in paths) ?_byPath[p]];

  void _changed() {
    version.value++;
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 600), save);
  }

  Future<void> save() async {
    _saveTimer?.cancel();
    final f = _file;
    if (f == null) return;
    try {
      final tmp = File('${f.path}.tmp');
      await tmp.writeAsString(jsonEncode({
        'v': 1,
        'tracks': [for (final t in tracks) t.toJson()],
        'playlists': [for (final p in playlists) p.toJson()],
        'favorites': favorites.toList(),
        'recent': recent.toList(),
      }));
      await tmp.rename(f.path);
    } catch (e, s) {
      CrashLog.error(e, s, where: 'music library save');
    }
  }

  // ------------------------------------------------------------------ adding songs

  /// Computers: adds a folder of music and reads it. Returns how many songs were added.
  Future<int> addFolder(String path) async {
    if (!folders.contains(path)) {
      folders.add(path);
      await _box.write('music_folders', folders.toList());
    }
    return scan(only: [path]);
  }

  /// Forgets a folder and its songs (the files stay where they are).
  Future<void> removeFolder(String path) async {
    folders.remove(path);
    await _box.write('music_folders', folders.toList());
    final prefix = path.endsWith(Platform.pathSeparator) ? path : '$path${Platform.pathSeparator}';
    tracks.removeWhere((t) => t.path.startsWith(prefix));
    _reindex();
    _changed();
  }

  /// Asks for a folder (computers) and adds it.
  Future<int?> chooseFolder() async {
    final path = await FileChooser.pickFolder(prompt: 'Choose a folder of music');
    if (path == null) return null;
    return addFolder(path);
  }

  /// Asks for songs and adds them. On a computer they stay where they are; on a phone they are
  /// copied into the app (picked files are only lent to the app for a moment).
  Future<int?> chooseFiles() async {
    if (AppConfig.isDesktop && Platform.isMacOS) {
      final paths = await FileChooser.pickPaths(extensions: extensions, prompt: 'Choose songs');
      if (paths.isEmpty) return null;
      return addFiles(paths);
    }
    final picked = await FilePicker.pickFiles(dialogTitle: 'Choose songs', type: FileType.custom, allowedExtensions: extensions);
    if (picked.isEmpty) return null;
    if (AppConfig.isDesktop) {
      final paths = [for (final f in picked) ?f.path];
      return addFiles(paths);
    }
    final base = await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}Music');
    await dir.create(recursive: true);
    final copies = <String>[];
    for (final f in picked) {
      final safe = f.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
      var dest = '${dir.path}${Platform.pathSeparator}$safe';
      if (await File(dest).exists()) {
        final dot = safe.lastIndexOf('.');
        dest = '${dir.path}${Platform.pathSeparator}${dot > 0 ? safe.substring(0, dot) : safe}-${DateTime.now().millisecondsSinceEpoch}${dot > 0 ? safe.substring(dot) : ''}';
      }
      try {
        await f.xFile.saveTo(dest);
        copies.add(dest);
      } catch (e, s) {
        CrashLog.error(e, s, where: 'music import ${f.name}');
      }
    }
    return addFiles(copies);
  }

  /// Adds single files. Returns how many were new.
  Future<int> addFiles(List<String> paths) async {
    final wanted = paths.where((p) => extensions.contains(_ext(p))).toList();
    if (wanted.isEmpty) return 0;
    final read = await _readTags(wanted);
    var added = 0;
    for (final t in read) {
      if (_upsert(t)) added++;
    }
    _changed();
    return added;
  }

  /// Reads the folders again (all of them, or [only] these): new songs are added, changed files
  /// read again, and songs whose files are gone are dropped. Returns how many songs were added.
  Future<int> scan({List<String>? only}) async {
    if (scanning.value) return 0;
    scanning.value = true;
    scanStatus.value = 'Looking for songs…';
    var added = 0;
    try {
      final roots = only ?? folders.toList();
      final found = <String, (int, int)>{};
      for (final root in roots) {
        final dir = Directory(root);
        if (!await dir.exists()) continue;
        await for (final e in dir.list(recursive: true, followLinks: false).handleError((_) {})) {
          if (e is! File || !extensions.contains(_ext(e.path))) continue;
          final name = e.path.split(RegExp(r'[\\/]')).last;
          if (name.startsWith('._')) continue; // macOS resource forks on external drives
          try {
            final st = await e.stat();
            found[e.path] = (st.size, st.modified.millisecondsSinceEpoch);
          } catch (_) {}
          if (found.length % 200 == 0) scanStatus.value = 'Found ${found.length} songs…';
        }
      }
      // Only new or changed files are read.
      final toRead = [
        for (final e in found.entries)
          if (_byPath[e.key] == null || _byPath[e.key]!.size != e.value.$1 || _byPath[e.key]!.modifiedMs != e.value.$2) e.key,
      ];
      for (var i = 0; i < toRead.length; i += 100) {
        scanStatus.value = 'Reading tags ${i + 1}–${(i + 100).clamp(0, toRead.length)} of ${toRead.length}…';
        final batch = await _readTags(toRead.sublist(i, (i + 100).clamp(0, toRead.length)));
        for (final t in batch) {
          if (_upsert(t)) added++;
        }
        version.value++;
      }
      // Songs in a scanned folder whose file is gone.
      final sep = Platform.pathSeparator;
      final prefixes = [for (final r in roots) r.endsWith(sep) ? r : '$r$sep'];
      tracks.removeWhere((t) => prefixes.any(t.path.startsWith) && !found.containsKey(t.path));
      _reindex();
      _changed();
    } catch (e, s) {
      CrashLog.error(e, s, where: 'music scan');
    } finally {
      scanning.value = false;
      scanStatus.value = '';
    }
    return added;
  }

  bool _upsert(MusicTrack t) {
    final old = _byPath[t.path];
    if (old == null) {
      tracks.add(t);
      _byPath[t.path] = t;
      return true;
    }
    final i = tracks.indexOf(old);
    final keep = MusicTrack.fromJson({...t.toJson(), 'added': old.addedMs});
    if (keep.durationMs == 0) keep.durationMs = old.durationMs;
    tracks[i] = keep;
    _byPath[t.path] = keep;
    return false;
  }

  /// Reads the tags of [paths] in a background isolate.
  static Future<List<MusicTrack>> _readTags(List<String> paths) async {
    final rows = await Isolate.run(() {
      final out = <Map<String, dynamic>>[];
      for (final p in paths) {
        final f = File(p);
        int size = 0, mod = 0;
        try {
          final st = f.statSync();
          size = st.size;
          mod = st.modified.millisecondsSinceEpoch;
        } catch (_) {
          continue;
        }
        out.add({...MusicTags.read(p).toJson(), 'path': p, 'size': size, 'mod': mod});
      }
      return out;
    });
    return [
      for (final r in rows)
        MusicTrack.fromJson({...r, if ((r['title'] as String? ?? '').isEmpty) 'title': titleOf(r['path'] as String)}),
    ];
  }

  static String _ext(String p) => p.contains('.') ? p.substring(p.lastIndexOf('.') + 1).toLowerCase() : '';

  /// "01 - My Song.mp3" → "My Song".
  static String titleOf(String path) {
    var name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    name = name.replaceFirst(RegExp(r'^\d{1,3}[\s._-]+'), '').replaceAll('_', ' ').trim();
    return name.isEmpty ? 'Untitled' : name;
  }

  /// Forgets songs (files on a computer stay; copies made on a phone are deleted).
  Future<void> remove(Iterable<String> paths) async {
    final set = paths.toSet();
    tracks.removeWhere((t) => set.contains(t.path));
    favorites.removeAll(set);
    recent.removeWhere(set.contains);
    for (final p in playlists) {
      p.paths.removeWhere(set.contains);
    }
    if (AppConfig.isMobile) {
      final docs = (await getApplicationDocumentsDirectory()).path;
      for (final p in set) {
        if (p.startsWith(docs)) {
          try {
            await File(p).delete();
          } catch (_) {}
        }
      }
    }
    _reindex();
    playlists.refresh();
    _changed();
  }

  /// The audio engine knows the exact length once a song is opened.
  void setDuration(String path, int ms) {
    final t = _byPath[path];
    if (t == null || ms <= 0 || (t.durationMs - ms).abs() < 500) return;
    t.durationMs = ms;
    _changed();
  }

  // ------------------------------------------------------------------ favourites and history

  bool isFavorite(String path) => favorites.contains(path);

  void toggleFavorite(String path) {
    if (!favorites.remove(path)) favorites.add(path);
    _changed();
  }

  void markPlayed(String path) {
    recent.remove(path);
    recent.insert(0, path);
    if (recent.length > 60) recent.removeRange(60, recent.length);
    _changed();
  }

  // ------------------------------------------------------------------ playlists

  MusicPlaylist createPlaylist(String name, [List<String> paths = const []]) {
    final p = MusicPlaylist(id: 'pl${DateTime.now().microsecondsSinceEpoch}', name: name.trim().isEmpty ? 'New playlist' : name.trim(), paths: [...paths]);
    playlists.add(p);
    _changed();
    return p;
  }

  void renamePlaylist(MusicPlaylist p, String name) {
    if (name.trim().isEmpty) return;
    p.name = name.trim();
    playlists.refresh();
    _changed();
  }

  void deletePlaylist(MusicPlaylist p) {
    playlists.remove(p);
    _changed();
  }

  /// Adds songs to the end of a playlist (a song already on it is not added twice).
  int addToPlaylist(MusicPlaylist p, Iterable<String> paths) {
    var n = 0;
    for (final x in paths) {
      if (!p.paths.contains(x)) {
        p.paths.add(x);
        n++;
      }
    }
    playlists.refresh();
    _changed();
    return n;
  }

  void removeFromPlaylist(MusicPlaylist p, int index) {
    if (index < 0 || index >= p.paths.length) return;
    p.paths.removeAt(index);
    playlists.refresh();
    _changed();
  }

  void movePlaylistItem(MusicPlaylist p, int from, int to) {
    if (from < 0 || from >= p.paths.length) return;
    final x = p.paths.removeAt(from);
    p.paths.insert(to.clamp(0, p.paths.length), x);
    playlists.refresh();
    _changed();
  }

  // ------------------------------------------------------------------ views

  List<MusicAlbum> albums() {
    final map = <String, List<MusicTrack>>{};
    for (final t in tracks) {
      (map[t.albumKey] ??= []).add(t);
    }
    final out = [
      for (final list in map.values)
        MusicAlbum(list.first.albumOrUnknown, list.first.albumArtistOrArtist, list..sort(albumOrder)),
    ];
    out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return out;
  }

  /// Artists with their songs, by name.
  SplayTreeMap<String, List<MusicTrack>> artists() {
    final map = SplayTreeMap<String, List<MusicTrack>>((a, b) {
      final c = a.toLowerCase().compareTo(b.toLowerCase());
      return c != 0 ? c : a.compareTo(b);
    });
    for (final t in tracks) {
      (map[t.albumArtistOrArtist] ??= []).add(t);
    }
    for (final l in map.values) {
      l.sort((a, b) {
        final y = b.year.compareTo(a.year);
        if (y != 0) return y;
        final al = a.album.toLowerCase().compareTo(b.album.toLowerCase());
        return al != 0 ? al : albumOrder(a, b);
      });
    }
    return map;
  }

  static int albumOrder(MusicTrack a, MusicTrack b) {
    final d = a.discNo.compareTo(b.discNo);
    if (d != 0) return d;
    final n = a.trackNo.compareTo(b.trackNo);
    return n != 0 ? n : a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

  // ------------------------------------------------------------------ cover art

  final _art = <String, Uint8List?>{};
  final _artOrder = <String>[];
  final _artLoading = <String, Future<Uint8List?>>{};

  /// The cover of [t] (read once, then kept for a while), or null.
  Future<Uint8List?> art(MusicTrack t) {
    if (!t.hasArt) return Future.value(null);
    if (_art.containsKey(t.path)) return Future.value(_art[t.path]);
    return _artLoading[t.path] ??= () async {
      final path = t.path;
      Uint8List? bytes;
      try {
        bytes = await Isolate.run(() => MusicTags.readArt(path));
      } catch (_) {}
      _art[path] = bytes;
      _artOrder.add(path);
      if (_artOrder.length > 120) _art.remove(_artOrder.removeAt(0));
      _artLoading.remove(path);
      return bytes;
    }();
  }

  Uint8List? artNow(MusicTrack t) => _art[t.path];
}
