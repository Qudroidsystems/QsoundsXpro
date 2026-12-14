import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_soloud/flutter_soloud.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path_provider/path_provider.dart';

import '../audio/drum_voice.dart';
import '../audio/synth_kit.dart';
import '../audio/wav_reader.dart';
import '../controllers/player.dart';
import '../data/local_db.dart';
import '../data/sample.dart';
import '../ui/waveform.dart';
import 'crash_log.dart';

/// The sample library: finding sound files (a folder scan on desktop, picked files on phones),
/// reading what they are (length, rate, bits, tempo and key from the name), waveforms, and putting
/// samples on kit pieces so the sequencer plays the user's own sounds.
class LibraryService extends GetxService {
  static LibraryService get to => Get.find();

  static const audioExtensions = ['wav', 'aif', 'aiff', 'mp3', 'flac', 'ogg', 'm4a'];
  static const categories = ['Kicks', 'Snares', 'Claps', 'Hats', 'Cymbals', 'Perc', 'Toms', 'Loops', 'Bass', 'Synth', 'Vocals', 'FX', 'Atmosphere', 'Other'];

  final _box = GetStorage();

  /// Folders scanned (desktop), scanned again by "Refresh library".
  final RxList<String> folders = <String>[].obs;
  final RxBool scanning = false.obs;
  final RxString scanStatus = ''.obs;

  /// Bumped when the library changes (scan, edit), so lists reload.
  final RxInt version = 0.obs;

  /// Kit piece → sample id, for the user's kit.
  final RxMap<DrumVoice, int> kitMap = <DrumVoice, int>{}.obs;

  final Map<String, List<double>> _peaks = {};

  Future<LibraryService> start() async {
    folders.assignAll([for (final f in (_box.read<List>('library_folders') ?? const [])) '$f']);
    final m = _box.read<Map>('kit_map');
    if (m != null) {
      m.forEach((k, v) {
        final voice = DrumVoice.byCode('$k');
        if (voice != null && v is int) kitMap[voice] = v;
      });
    }
    if (kitMap.isNotEmpty) await rebuildKit();
    return this;
  }

  // ------------------------------------------------------------------ finding samples

  /// Adds a folder (desktop) and scans it.
  Future<int> addFolder(String path) async {
    if (!folders.contains(path)) {
      folders.add(path);
      await _box.write('library_folders', folders.toList());
    }
    return scan([path]);
  }

  Future<void> removeFolder(String path) async {
    folders.remove(path);
    await _box.write('library_folders', folders.toList());
  }

  /// Scans folders (all known ones by default). Returns how many new samples were found.
  Future<int> scan([List<String>? which]) async {
    if (scanning.value) return 0;
    scanning.value = true;
    var added = 0;
    try {
      for (final root in which ?? folders) {
        final dir = Directory(root);
        if (!await dir.exists()) continue;
        final batch = <Sample>[];
        await for (final e in dir.list(recursive: true, followLinks: false)) {
          if (e is! File) continue;
          final ext = e.path.split('.').last.toLowerCase();
          if (!audioExtensions.contains(ext)) continue;
          batch.add(await describe(e.path, root: root));
          if (batch.length % 50 == 0) scanStatus.value = 'Reading ${batch.length} files…';
          if (batch.length >= 200) {
            added += await LocalDb.instance.upsertSamples(batch);
            batch.clear();
          }
        }
        added += await LocalDb.instance.upsertSamples(batch);
      }
    } catch (e, s) {
      CrashLog.error(e, s, where: 'library scan');
    } finally {
      scanning.value = false;
      scanStatus.value = '';
      version.value++;
    }
    return added;
  }

  /// Phones and tablets: picked files are copied into the app's library folder.
  Future<int> importFiles(List<String> paths, {String pack = 'Imported'}) async {
    final base = await getApplicationSupportDirectory();
    final dir = Directory('${base.path}${Platform.pathSeparator}library${Platform.pathSeparator}$pack');
    await dir.create(recursive: true);
    final list = <Sample>[];
    for (final p in paths) {
      final name = p.split(RegExp(r'[\\/]')).last;
      final copy = await File(p).copy('${dir.path}${Platform.pathSeparator}$name');
      list.add(await describe(copy.path, root: '${base.path}${Platform.pathSeparator}library'));
    }
    final added = await LocalDb.instance.upsertSamples(list);
    version.value++;
    return added;
  }

  /// What a file is: from its header (WAV) and its name and folders.
  static Future<Sample> describe(String path, {required String root}) async {
    final f = File(path);
    final name = path.split(RegExp(r'[\\/]')).last;
    final rel = path.length > root.length ? path.substring(root.length).replaceAll('\\', '/') : name;
    final parts = rel.split('/').where((x) => x.isNotEmpty).toList();
    final pack = parts.length > 1 ? parts.first : root.split(RegExp(r'[\\/]')).where((x) => x.isNotEmpty).last;
    final stem = name.contains('.') ? name.substring(0, name.lastIndexOf('.')) : name;
    final s = Sample(path: path, name: stem, pack: pack, category: guessCategory(rel), bpm: guessBpm(stem), key: guessKey(stem));
    try {
      s.sizeBytes = await f.length();
      if (s.extension == 'wav') {
        // The header is in the first few KB; read only that unless the file is small.
        final raf = await f.open();
        final head = await raf.read(s.sizeBytes < 65536 ? s.sizeBytes : 65536);
        await raf.close();
        final info = WavReader.info(head);
        if (info != null) {
          s.sampleRate = info.sampleRate;
          s.channels = info.channels;
          s.bitDepth = info.bitDepth;
          // Frames from the data size in the header (the read above may have been cut short).
          final bytesPerFrame = info.channels * (info.bitDepth ~/ 8);
          if (bytesPerFrame > 0) {
            final frames = (s.sizeBytes - info.dataOffset) ~/ bytesPerFrame;
            s.durationMs = (frames * 1000 / info.sampleRate).round();
          }
        }
      }
    } catch (_) {}
    return s;
  }

  static String guessCategory(String relPath) {
    final t = relPath.toLowerCase();
    bool has(List<String> words) => words.any((w) => RegExp('(^|[^a-z])$w').hasMatch(t));
    if (has(['loop', 'groove', 'break']) || RegExp(r'\d{2,3}\s?bpm').hasMatch(t)) return 'Loops';
    if (has(['kick', 'bd', 'bassdrum'])) return 'Kicks';
    if (has(['snare', 'sd', 'rim'])) return 'Snares';
    if (has(['clap', 'snap'])) return 'Claps';
    if (has(['hat', 'hh', 'hihat', 'hi-hat'])) return 'Hats';
    if (has(['crash', 'ride', 'cymbal', 'splash', 'china'])) return 'Cymbals';
    if (has(['tom'])) return 'Toms';
    if (has(['perc', 'shaker', 'conga', 'bongo', 'tamb', 'cowbell', 'talking', 'djembe', 'block'])) return 'Perc';
    if (has(['808', 'bass', 'sub'])) return 'Bass';
    if (has(['vocal', 'vox', 'voice', 'chant'])) return 'Vocals';
    if (has(['fx', 'riser', 'impact', 'sweep', 'downlifter', 'uplifter', 'whoosh', 'noise'])) return 'FX';
    if (has(['atmos', 'ambient', 'texture', 'drone', 'pad'])) return 'Atmosphere';
    if (has(['synth', 'lead', 'chord', 'keys', 'piano', 'pluck', 'stab'])) return 'Synth';
    return 'Other';
  }

  static double? guessBpm(String name) {
    final m = RegExp(r'(\d{2,3})\s?bpm', caseSensitive: false).firstMatch(name) ?? RegExp(r'[_\s-](\d{2,3})[_\s-]').firstMatch('_${name}_');
    final v = m == null ? null : double.tryParse(m.group(1)!);
    return v != null && v >= 60 && v <= 200 ? v : null;
  }

  static String? guessKey(String name) {
    final m = RegExp(r'(?:^|[\s_\-(])([A-G](?:#|b)?)\s?(m|min|minor|maj|major)?(?=$|[\s_\-).])').allMatches(name).lastOrNull;
    if (m == null) return null;
    final note = m.group(1)!;
    final q = m.group(2)?.toLowerCase();
    if (q == null) return note;
    return q.startsWith('maj') ? '$note Major' : '${note}m';
  }

  // ------------------------------------------------------------------ waveforms

  /// The waveform outline of a sample (cached).
  Future<List<double>> peaks(Sample s) async {
    final hit = _peaks[s.path];
    if (hit != null) return hit;
    List<double> p = const [];
    try {
      if (s.extension == 'wav' && s.sizeBytes < 60 * 1024 * 1024) {
        final mono = WavReader.mono(await File(s.path).readAsBytes());
        if (mono != null) p = Peaks.of(mono, count: 500);
      } else {
        final raw = await SoLoud.instance.readSamplesFromFile(s.path, 500);
        p = Peaks.normalize([for (final v in raw) v.abs().toDouble()]);
      }
    } catch (e) {
      CrashLog.note('Waveform not read for ${s.path}: $e');
    }
    if (_peaks.length > 400) _peaks.clear();
    _peaks[s.path] = p;
    return p;
  }

  // ------------------------------------------------------------------ edits

  Future<void> update(Sample s) async {
    await LocalDb.instance.updateSample(s);
    version.value++;
  }

  Future<void> markPlayed(Sample s) async {
    s.lastPlayedAt = DateTime.now();
    await LocalDb.instance.updateSample(s);
  }

  // ------------------------------------------------------------------ the user's kit

  /// Puts a sample on a kit piece (WAV files only: they are read into memory for the sequencer).
  Future<void> assign(DrumVoice v, Sample s) async {
    if (s.extension != 'wav') throw 'Only WAV files can go on a kit piece for now.';
    kitMap[v] = s.id!;
    await _box.write('kit_map', {for (final e in kitMap.entries) e.key.code: e.value});
    await rebuildKit();
  }

  Future<void> unassign(DrumVoice v) async {
    kitMap.remove(v);
    await _box.write('kit_map', {for (final e in kitMap.entries) e.key.code: e.value});
    await rebuildKit();
  }

  /// Kit pieces this sample is on.
  List<DrumVoice> voicesOf(Sample s) => [for (final e in kitMap.entries) if (e.value == s.id) e.key];

  /// The built-in kit with the user's samples on top, handed to the player.
  Future<void> rebuildKit() async {
    final player = Player.to;
    final base = player.builtInKit;
    final samples = Map<DrumVoice, Float32List>.of(base.samples);
    for (final e in kitMap.entries) {
      try {
        final s = await LocalDb.instance.sample(e.value);
        if (s == null) continue;
        final bytes = await File(s.path).readAsBytes();
        final info = WavReader.info(bytes);
        var mono = WavReader.mono(bytes);
        if (info == null || mono == null) continue;
        mono = WavReader.resample(mono, info.sampleRate, SynthKit.defaultRate);
        // Crop, with a 2 ms fade at the end so a cut never clicks.
        final a = (s.cropStart * mono.length).floor().clamp(0, mono.length);
        final b = (s.cropEnd * mono.length).ceil().clamp(a, mono.length);
        final cut = Float32List.fromList(mono.sublist(a, b));
        final fade = (SynthKit.defaultRate * 0.002).round().clamp(0, cut.length);
        for (var i = 0; i < fade; i++) {
          cut[cut.length - 1 - i] *= i / fade;
        }
        samples[e.key] = cut;
      } catch (err, st) {
        CrashLog.error(err, st, where: 'kit sample');
      }
    }
    await player.setKit(DrumKit(kitMap.isEmpty ? 'studio' : 'custom', kitMap.isEmpty ? base.name : 'My kit', base.sampleRate, samples));
  }
}
