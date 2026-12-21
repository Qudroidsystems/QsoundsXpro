import 'dart:async';
import 'dart:io';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/chord_id.dart';
import '../audio/audio_edit.dart';
import '../audio/pattern.dart';
import '../audio/separator/demucs.dart';
import '../audio/separator/separator_model.dart';
import '../audio/stem_player.dart';
import '../controllers/account.dart';
import '../core/config.dart';
import '../core/storage.dart';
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
    // A separation on this computer cut off when the app closed: start it again by itself.
    final pending = _pending();
    for (final x in songs.where((x) => x.status == 'processing' && x.serverId == null && pending.containsKey(x.id)).toList()) {
      x.message = 'Starting the separation again (the app was closed)…';
      Future<void>.delayed(const Duration(seconds: 3), () async {
        await _removeParts(x);
        try {
          await separateHere(x, stemCount: pending[x.id]!);
        } catch (_) {} // shown on the song
      });
    }
    // An upload cut off when the app closed: the song is still here, separate it again from its menu.
    for (final x in songs.where((x) => x.status == 'uploading' || (x.status == 'processing' && x.serverId == null && !pending.containsKey(x.id)))) {
      x.message = 'Not separated · the ${x.status == 'uploading' ? 'upload' : 'separation'} was interrupted';
      x.status = 'failed';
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

  /// Songs deleted since the app started: work still finishing for one must not bring it back.
  final _deleted = <String>{};

  /// How many stems each song was last asked to be split into, for trying again.
  final _askedFor = <String, int>{};

  int stemsAskedFor(Song s) => _askedFor[s.id] ?? 4;

  Future<void> _save(Song s) async {
    if (_deleted.contains(s.id)) return;
    await LocalDb.instance.saveSong(s);
    final i = songs.indexWhere((x) => x.id == s.id);
    if (i < 0) {
      songs.insert(0, s);
    } else {
      songs[i] = s;
    }
    songs.refresh();
  }

  // ------------------------------------------------------------------ where to separate

  /// Where a song is split: 'device', 'server' or 'ask', from Account › Stems, else the build's
  /// default (AppConfig.separateDefault). 'device' falls back to the server where this computer
  /// can't separate. Moving everyone to the server later is that one default.
  static String whereToSeparate() {
    var where = Store.separateWhere ?? AppConfig.separateDefault;
    if (where != 'server' && !Demucs.supported) where = 'server';
    return where;
  }

  /// Splits [song] where [where] says ('device' or 'server').
  Future<void> separateAt(String where, Song song, {int stemCount = 4}) =>
      where == 'device' ? separateHere(song, stemCount: stemCount) : separate(song, stemCount: stemCount);

  // ------------------------------------------------------------------ separate on this computer

  /// Songs being separated on this computer, and how to stop each.
  final _cancels = <String, Completer<void>>{};

  bool separatingHere(Song s) => _cancels.containsKey(s.id);

  /// Separations on this computer that have started and not ended (song id → stem count), kept
  /// on the device so one cut off by closing the app starts again when it opens.
  static final _box = GetStorage();
  static Map<String, int> _pending() =>
      {for (final e in (_box.read<Map>('local_separations') ?? const {}).entries) '${e.key}': (e.value as num).toInt()};
  static void _setPending(String id, int? stems) {
    final m = _pending();
    if (stems == null) {
      m.remove(id);
    } else {
      m[id] = stems;
    }
    _box.write('local_separations', m);
  }

  /// Splits a song (only its mix so far) into [stemCount] stems (2, 4 or 6) on this computer:
  /// the model for that count is downloaded the first time it is needed. The song plays as its mix meanwhile; the stems replace it when they are done.
  Future<void> separateHere(Song song, {int stemCount = 4}) async {
    if (_cancels.containsKey(song.id)) return;
    final cancel = Completer<void>();
    _cancels[song.id] = cancel;
    _askedFor[song.id] = stemCount;
    _setPending(song.id, stemCount);
    song.serverId = null; // an earlier try on the server is over: don't ask it about this one
    final source = song.stems.first.path;
    song.status = 'processing';
    song.message = 'Getting the separator ready…';
    await _save(song);
    var last = -1;
    Stopwatch? clock;
    void tell(String what, double p, {bool eta = false}) {
      final pc = (p * 100).floor();
      if (pc == last) return;
      last = pc;
      var left = '';
      if (eta) {
        clock ??= Stopwatch()..start();
        final s = clock!.elapsed.inSeconds;
        if (p > 0.08 && s > 10) {
          final rest = (s / p * (1 - p)).round();
          left = rest < 60 ? ' · under a minute left' : ' · about ${(rest / 60).ceil()} min left';
        }
      }
      song.message = '$what $pc%$left';
      songs.refresh();
    }

    try {
      final sep = SeparatorModel.forStems(stemCount);
      String model;
      if (await sep.present()) {
        model = (await sep.file()).path;
      } else {
        model = await Future.any([
          sep.ensure(onProgress: (p) => tell('Downloading the separator (${sep.size}, once) ·', p)),
          cancel.future.then<String>((_) => throw const SeparationCancelled()),
        ]);
      }
      last = -1;
      final dir = await _songDir(song.id);
      final out = await Demucs.separate(
        model: model,
        input: source,
        outDir: dir.path,
        stems: stemCount,
        modelSources: sep.sources,
        cancel: cancel,
        onProgress: (p) => tell('Separating on this computer ·', p, eta: true),
      );
      song.stems
        ..clear()
        ..addAll(_ordered([for (final o in out) Stem(name: o.name, path: o.path, peaks: o.peaks)]));
      song.status = 'ready';
      song.message = null;
      await _save(song);
      await _reloadIfPlaying(song);
      unawaited(_analyse(song));
    } on SeparationCancelled {
      await _removeParts(song);
      song.status = 'ready';
      song.message = null;
      await _save(song);
    } catch (e, st) {
      CrashLog.error(e, st, where: 'separate here');
      song.status = 'failed';
      song.message = 'Not separated · ${'$e'.replaceFirst('Exception: ', '')}';
      await _save(song);
      rethrow;
    } finally {
      _cancels.remove(song.id);
      _setPending(song.id, null);
    }
  }

  /// Unfinished stem files left by a cancelled separation.
  Future<void> _removeParts(Song s) async {
    if (_deleted.contains(s.id)) return; // its folder is gone
    try {
      final dir = await _songDir(s.id);
      await for (final f in dir.list()) {
        if (f is File && f.path.endsWith('.wav.part')) await f.delete();
      }
    } catch (_) {}
  }

  /// Stops a separation on this computer; the song stays as its mix.
  void cancelHere(Song s) {
    final c = _cancels[s.id];
    if (c != null && !c.isCompleted) c.complete();
  }

  /// Tempo (from the drums), chords and key for a song separated here.
  Future<void> _analyse(Song s) async {
    try {
      final drums = s.stems.firstWhereOrNull((x) => x.name.toLowerCase() == 'drums');
      if (drums != null && s.bpm == null && s.durationMs > 0) {
        const rate = 11025;
        final raw = await SoLoud.instance.readSamplesFromFile(drums.path, (s.durationMs / 1000 * rate).round());
        final bpm = AudioEdit.estimateBpm(AudioEdit.onsets(raw, rate), rate);
        if (bpm != null) s.bpm = bpm.roundToDouble();
      }
      if (s.chords.isEmpty) await findChords(s);
      s.key ??= keyFromChords(s.chords);
      await _save(s);
    } catch (e, st) {
      CrashLog.error(e, st, where: 'analyse separated song');
    }
  }

  /// The song's key, guessed from the chord heard longest: "A Minor", "Eb Major"…
  static String? keyFromChords(List<ChordSpan> chords) {
    final time = <String, double>{};
    for (final c in chords) {
      final m = RegExp(r'^([A-G][#b]?)(m(?!aj))?').firstMatch(c.name);
      if (m == null) continue;
      final k = '${m.group(1)} ${m.group(2) != null ? 'Minor' : 'Major'}';
      time[k] = (time[k] ?? 0) + (c.end - c.start);
    }
    if (time.isEmpty) return null;
    return (time.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  }

  Future<void> _reloadIfPlaying(Song s) async {
    final p = StemPlayer.to;
    if (p.song.value?.id != s.id) return;
    final at = p.position.value;
    final was = p.playing.value;
    await p.load(s);
    p.seek(at);
    if (was) await p.play();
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
    _askedFor[song.id] = stemCount;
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
    await _reloadIfPlaying(s);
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
    _deleted.add(s.id);
    cancelHere(s);
    if (StemPlayer.to.song.value?.id == s.id) await StemPlayer.to.unload();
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
