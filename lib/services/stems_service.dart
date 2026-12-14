import 'dart:async';
import 'dart:io';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/chord_id.dart';
import '../audio/pattern.dart';
import '../audio/stem_player.dart';
import '../controllers/account.dart';
import '../data/local_db.dart';
import '../data/song.dart';
import '../ui/waveform.dart';
import 'cloud_api.dart';
import 'crash_log.dart';

/// The songs in the stem player, and getting them there: separating a song on the Qsounds server
/// (upload, wait, download the stems), or opening stems or a mix that are already on the device.
class StemsService extends GetxService {
  static StemsService get to => Get.find();

  final RxList<Song> songs = <Song>[].obs;

  /// Upload progress (0–1) per song id while uploading.
  final RxMap<String, double> uploads = <String, double>{}.obs;

  Timer? _poll;

  Future<StemsService> start() async {
    songs.assignAll(await LocalDb.instance.songs());
    // An upload cut off when the app closed: the song is still here, separate it again from its menu.
    for (final x in songs.where((x) => x.status == 'uploading')) {
      x.status = 'failed';
      x.message = 'Not separated · the upload was interrupted';
      await LocalDb.instance.saveSong(x);
    }
    if (songs.any((s) => s.status == 'processing')) _startPolling();
    return this;
  }

  Future<Directory> _songDir(String id) async {
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}songs${Platform.pathSeparator}$id');
    await d.create(recursive: true);
    return d;
  }

  static String titleOf(String path) {
    final name = path.split(RegExp(r'[\\/]')).last;
    final dot = name.lastIndexOf('.');
    return (dot > 0 ? name.substring(0, dot) : name).replaceAll('_', ' ').trim();
  }

  Future<void> _save(Song s) async {
    await LocalDb.instance.saveSong(s);
    final i = songs.indexWhere((x) => x.id == s.id);
    if (i < 0) {
      songs.insert(0, s);
    } else {
      songs[i] = s;
    }
    songs.refresh();
  }

  // ------------------------------------------------------------------ separate online

  /// Opens [path] on this device straight away (it plays as one "Mix" stem), then separates it on
  /// the server in the background. The stems replace the mix when they come back; if the upload
  /// fails the song stays here to play, and can be separated again from its menu.
  ///
  /// [onError] hears why the background separation failed.
  Future<Song> importAndSeparate(String path, {int stemCount = 4, void Function(CloudError)? onError}) async {
    final song = await openMix(path);
    unawaited(separate(song, stemCount: stemCount).then((_) {}, onError: (Object e) {
      if (e is CloudError) {
        onError?.call(e);
      } else {
        CrashLog.note('Separation: $e');
      }
    }));
    return song;
  }

  /// Whether [s] is just the full mix, so it can still be separated.
  static bool canSeparate(Song s) => !s.separating && s.stems.length == 1 && s.stems.first.name == 'Mix';

  /// Sends a song's mix to the server to split into [stemCount] stems (2: vocals + instrumental, 4, or 6).
  /// The song keeps playing as its mix meanwhile.
  Future<Song> separate(Song song, {int stemCount = 4}) async {
    if (!Account.to.signedIn) {
      song.status = 'failed';
      song.message = 'Not separated · sign in to separate songs';
      await _save(song);
      throw const CloudError(401, 'sign_in', 'Sign in to separate songs into stems.');
    }
    final path = song.stems.first.path;
    song.status = 'uploading';
    song.message = 'Uploading…';
    await _save(song);
    try {
      final api = Account.to.api;
      final fields = {'stems': '$stemCount', 'title': song.title};
      void progress(double p) => uploads[song.id] = p;
      CloudResponse r;
      try {
        r = await api.upload('/separations', File(path), fields: fields, onProgress: progress);
      } on CloudError catch (e) {
        // Some hosts' firewalls refuse any multipart upload (an HTML 403 from the web server):
        // send the song again as the raw request body, which the server also accepts.
        if (e.code != 'blocked') rethrow;
        r = await api.uploadRaw('/separations', File(path), fields: fields, onProgress: progress);
      }
      uploads.remove(song.id);
      song.serverId = (r.map['id'] as num).toInt();
      song.status = 'processing';
      song.message = 'Waiting for the server…';
      await _save(song);
      _startPolling();
    } on CloudError catch (e) {
      uploads.remove(song.id);
      song.status = 'failed';
      song.message = 'Not separated · ${e.message}';
      await _save(song);
      rethrow;
    }
    return song;
  }

  void _startPolling() {
    _poll?.cancel();
    _poll = Timer.periodic(const Duration(seconds: 4), (_) => _check());
  }

  Future<void> _check() async {
    final waiting = songs.where((s) => s.status == 'processing' && s.serverId != null).toList();
    if (waiting.isEmpty) {
      _poll?.cancel();
      return;
    }
    for (final s in waiting) {
      try {
        final r = await Account.to.api.get('/separations/${s.serverId}');
        final d = r.map;
        final status = d['status'] as String? ?? 'processing';
        final progress = (d['progress'] as num?)?.toInt() ?? 0;
        if (status == 'done') {
          await _downloadStems(s, d);
        } else if (status == 'failed') {
          s.status = 'failed';
          s.message = 'Not separated · ${d['error'] as String? ?? 'the server could not separate this song.'}';
          await _save(s);
        } else {
          s.message = '${d['message'] ?? 'Separating'} · $progress%';
          songs.refresh();
        }
      } on CloudError catch (e) {
        if (!e.offline) CrashLog.note('Separation check: ${e.message}');
      } catch (e, st) {
        CrashLog.error(e, st, where: 'separation check');
      }
    }
  }

  Future<void> _downloadStems(Song s, Map<String, dynamic> d) async {
    final dir = await _songDir(s.id);
    final list = [for (final j in (d['stems'] as List? ?? const [])) Map<String, dynamic>.from(j as Map)];
    s.message = 'Downloading stems…';
    songs.refresh();
    final stems = <Stem>[];
    for (final j in list) {
      final name = j['name'] as String;
      final ext = (j['format'] as String?) ?? 'mp3';
      final file = File('${dir.path}${Platform.pathSeparator}$name.$ext');
      if (!await file.exists()) await Account.to.api.download(j['url'] as String, file);
      stems.add(Stem(name: name, path: file.path, peaks: [for (final p in (j['peaks'] as List? ?? const [])) (p as num).toDouble()]));
    }
    s.stems
      ..clear()
      ..addAll(_ordered(stems));
    s.bpm = (d['bpm'] as num?)?.toDouble();
    s.key = d['key'] as String?;
    s.chords
      ..clear()
      ..addAll(ChordSpan.listFrom(d['chords']));
    s.durationMs = (d['duration_ms'] as num?)?.toInt() ?? s.durationMs;
    s.status = 'ready';
    s.message = null;
    await _save(s);
    // Open in the player as the mix: load the stems in its place, at the same spot.
    final p = StemPlayer.to;
    if (p.song.value?.id == s.id) {
      final at = p.position.value;
      final was = p.playing.value;
      await p.load(s);
      p.seek(at);
      if (was) await p.play();
    }
  }

  static const _order = ['vocals', 'drums', 'bass', 'guitar', 'piano', 'other'];

  static List<Stem> _ordered(List<Stem> l) => l..sort((a, b) => _rank(a.name).compareTo(_rank(b.name)));

  static int _rank(String n) {
    final i = _order.indexOf(n.toLowerCase());
    return i < 0 ? 99 : i;
  }

  // ------------------------------------------------------------------ on the device

  /// Stems already separated elsewhere: one file per stem, named by the file ("drums.wav").
  Future<Song> openStems(List<String> paths, {String? title}) async {
    final id = DrumPattern.newId();
    final dir = await _songDir(id);
    final stems = <Stem>[];
    for (final p in paths) {
      final name = _stemName(titleOf(p));
      final copy = File('${dir.path}${Platform.pathSeparator}${p.split(RegExp(r'[\\/]')).last}');
      await File(p).copy(copy.path);
      stems.add(Stem(name: name, path: copy.path, peaks: await _peaks(copy.path)));
    }
    final s = Song(id: id, title: title ?? titleOf(paths.first), stems: _ordered(stems));
    await _save(s);
    return s;
  }

  /// A full mix with no stems: still useful for looping and slowing down.
  Future<Song> openMix(String path) async {
    final id = DrumPattern.newId();
    final dir = await _songDir(id);
    final copy = File('${dir.path}${Platform.pathSeparator}${path.split(RegExp(r'[\\/]')).last}');
    await File(path).copy(copy.path);
    final s = Song(id: id, title: titleOf(path), stems: [Stem(name: 'Mix', path: copy.path, peaks: await _peaks(copy.path), volume: 0.9)]);
    await _save(s);
    return s;
  }

  static String _stemName(String fileTitle) {
    final t = fileTitle.toLowerCase();
    for (final n in ['vocals', 'drums', 'bass', 'guitar', 'piano', 'other']) {
      if (t.contains(n)) return n[0].toUpperCase() + n.substring(1);
    }
    if (t.contains('vocal') || t.contains('vox')) return 'Vocals';
    if (t.contains('drum')) return 'Drums';
    return fileTitle;
  }

  /// The waveform outline of a file on the device (by the audio engine, any format it can open).
  static Future<List<double>> _peaks(String path) async {
    try {
      final raw = await SoLoud.instance.readSamplesFromFile(path, 800);
      return Peaks.normalize([for (final v in raw) v.abs().toDouble()]);
    } catch (e) {
      CrashLog.note('Peaks not read for $path: $e');
      return const [];
    }
  }

  Future<void> save(Song s) => _save(s);

  /// Songs whose chords are being found right now (song ids).
  final RxSet<String> findingChords = <String>{}.obs;

  /// Chord ID on the device, for songs that came without chords.
  Future<void> findChords(Song s) async {
    if (findingChords.contains(s.id) || !s.ready) return;
    findingChords.add(s.id);
    try {
      final list = await ChordId.forSong(s);
      s.chords
        ..clear()
        ..addAll(list);
      await _save(s);
      songs.refresh();
    } catch (e, st) {
      CrashLog.error(e, st, where: 'chord id');
      rethrow;
    } finally {
      findingChords.remove(s.id);
    }
  }

  Future<void> delete(Song s) async {
    await LocalDb.instance.deleteSong(s.id);
    songs.removeWhere((x) => x.id == s.id);
    try {
      final dir = await _songDir(s.id);
      await dir.delete(recursive: true);
    } catch (_) {}
    if (s.serverId != null && Account.to.signedIn) {
      try {
        await Account.to.api.delete('/separations/${s.serverId}');
      } catch (_) {}
    }
  }

  @override
  void onClose() {
    _poll?.cancel();
    super.onClose();
  }
}
