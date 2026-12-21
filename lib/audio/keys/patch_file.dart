import 'dart:convert';
import 'dart:typed_data';

import 'synth_patch.dart';
import 'wavetable.dart';

/// A synth patch as a file to keep or pass on: JSON, with the player's wavetables it uses inside.
class PatchFile {
  PatchFile._();

  static const extension = 'qspatch';
  static const _format = 'qsounds-synth-patch';

  /// A file name for [p], without the characters file systems (and the Save window) trip over.
  static String fileName(SynthPatch p) {
    final name = p.name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').trim();
    return '${name.isEmpty ? 'Patch' : name.substring(0, name.length.clamp(0, 80))}.$extension';
  }

  static Iterable<SynthOsc> _tables(SynthPatch p) =>
      [...p.oscs, ...?p.sceneB?.oscs].where((o) => o.wave == SynthWave.wavetable && o.table != null);

  static Future<Uint8List> encode(SynthPatch p) async {
    final tables = <String, String>{};
    for (final o in _tables(p)) {
      final b = await WavetableLibrary.to.bytes(o.table!);
      if (b != null) tables[o.table!] = base64Encode(b);
    }
    return utf8.encode(jsonEncode({'format': _format, 'version': 1, 'patch': p.toJson(), if (tables.isNotEmpty) 'tables': tables}));
  }

  /// The patch in [bytes], as [id]; its wavetables are added to the library. Throws a message for
  /// the player when it isn't a patch file.
  static Future<SynthPatch> decode(Uint8List bytes, String id) async {
    final SynthPatch p;
    final Map tables;
    try {
      final j = jsonDecode(utf8.decode(bytes)) as Map;
      if (j['format'] != _format) throw const FormatException();
      if (((j['version'] as num?) ?? 1) > 1) throw 'This patch was made with a newer Qsounds. Update the app to open it.';
      p = SynthPatch.fromJson({...j['patch'] as Map, 'id': id});
      tables = j['tables'] as Map? ?? const {};
    } on String {
      rethrow;
    } catch (_) {
      throw 'This is not a Qsounds synth patch.';
    }
    final names = <String, String>{}; // in the file → in the library
    for (final o in _tables(p)) {
      final name = o.table!, data = tables[name];
      if (data is! String) continue; // not in the file: the panel shows it as missing
      if (names[name] == null) {
        final Uint8List raw;
        try {
          raw = base64Decode(data);
        } catch (_) {
          throw 'This patch file is damaged.';
        }
        names[name] = await WavetableLibrary.to.addBytes(name, raw);
      }
      o.table = names[name];
    }
    return p;
  }
}

/// Undo and redo for synth patches, kept while the app runs. Changes close together (a knob being
/// turned) count as one.
class PatchHistory {
  static const _most = 60, _together = Duration(milliseconds: 600);

  final _undo = <String, List<String>>{}, _redo = <String, List<String>>{};
  String? _last;
  DateTime _at = DateTime(0);

  static String _state(SynthPatch p) => jsonEncode(p.toJson());

  /// Call before [p] changes.
  void before(SynthPatch p, {DateTime? now}) {
    final t = now ?? DateTime.now();
    final same = _last == p.id && t.difference(_at) < _together;
    _last = p.id;
    _at = t;
    _redo.remove(p.id);
    if (same) return;
    final u = _undo.putIfAbsent(p.id, () => []);
    u.add(_state(p));
    if (u.length > _most) u.removeAt(0);
  }

  bool canUndo(String id) => _undo[id]?.isNotEmpty ?? false;
  bool canRedo(String id) => _redo[id]?.isNotEmpty ?? false;

  /// The patch as it was before its last change (null: nothing to undo).
  SynthPatch? undo(SynthPatch p) => _go(p, _undo, _redo);
  SynthPatch? redo(SynthPatch p) => _go(p, _redo, _undo);

  SynthPatch? _go(SynthPatch p, Map<String, List<String>> from, Map<String, List<String>> to) {
    final list = from[p.id] ?? [];
    final now = _state(p);
    while (list.isNotEmpty) {
      final s = list.removeLast();
      if (s == now) continue; // a touch that changed nothing
      to.putIfAbsent(p.id, () => []).add(now);
      _last = null; // the next change is a new step
      return SynthPatch.fromJson(jsonDecode(s) as Map);
    }
    return null;
  }

  void forget(String id) {
    _undo.remove(id);
    _redo.remove(id);
  }
}
