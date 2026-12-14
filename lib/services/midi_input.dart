import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_midi_command/flutter_midi_command.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../audio/drum_voice.dart';
import 'crash_log.dart';

/// A note from a MIDI device.
class MidiNote {
  const MidiNote(this.note, this.velocity, this.channel, this.at, {this.role = 'drums'});

  final int note;
  final int velocity;
  final int channel; // 1–16
  final DateTime at;

  /// What the device is used for: 'drums', 'keys' or 'loops'.
  final String role;
}

/// A raw channel message for the keys (note on/off, controller, pitch bend, pressure).
class MidiMsg {
  const MidiMsg(this.status, this.data1, this.data2);

  final int status;
  final int data1;
  final int data2;

  int get type => status & 0xF0;
  int get channel => (status & 0x0F) + 1;
  bool get isNoteOn => type == 0x90 && data2 > 0;
  bool get isNoteOff => type == 0x80 || (type == 0x90 && data2 == 0);
}

/// A drum hit, from an electronic kit, pads, the on-screen pads or the computer keyboard.
class DrumHit {
  const DrumHit(this.voice, this.velocity, this.at);

  final DrumVoice voice;
  final int velocity; // 1–127
  final DateTime at;
}

/// MIDI input from electronic drum kits (Roland, Alesis, Yamaha…), pad controllers and keyboards,
/// over USB (and Bluetooth/network where the system offers them).
///
/// Notes are turned into kit pieces with the General MIDI drum map plus the extra notes Roland and
/// Alesis kits send (rims, hi-hat edges); any note can be re-learned. When [target] is 'loops',
/// notes launch Live Loops cells instead.
class MidiInput extends GetxService {
  static MidiInput get to => Get.find();

  final _box = GetStorage();
  MidiCommand? _midi;

  final RxList<MidiDevice> devices = <MidiDevice>[].obs;

  /// Ids of the devices we are connected to.
  final RxSet<String> connected = <String>{}.obs;
  final RxString error = ''.obs;

  /// Where drum notes go: 'drums' (play the kit) or 'loops' (launch Live Loops cells).
  final RxString target = 'drums'.obs;

  /// What each device is used for (device id → 'auto', 'drums', 'keys' or 'loops'). 'auto' sends
  /// channel 10 to the drums (the General MIDI drum channel, used by e-kits) and every other
  /// channel to the keys.
  final RxMap<String, String> roles = <String, String>{}.obs;

  String roleOf(String deviceId) => roles[deviceId] ?? 'auto';

  void setRole(String deviceId, String role) {
    roles[deviceId] = role;
    _box.write('midi_roles', Map<String, String>.from(roles));
  }

  String _route(String deviceId, int channel) {
    final r = roleOf(deviceId);
    if (r != 'auto') return r;
    return channel == 10 ? 'drums' : 'keys';
  }

  /// The last note in, for the "learn" and activity light.
  final Rxn<MidiNote> last = Rxn<MidiNote>();

  /// While set, the next note played is mapped to this kit piece.
  final Rxn<DrumVoice> learning = Rxn<DrumVoice>();

  /// The user's own note → kit piece changes (on top of [defaultMap]).
  final RxMap<int, DrumVoice> custom = <int, DrumVoice>{}.obs;

  /// Hi-hat pedal position from CC4 (0 open – 127 closed).
  int hatPedal = 0;

  final _notes = StreamController<MidiNote>.broadcast();
  final _hits = StreamController<DrumHit>.broadcast();

  /// Every note-on (velocity > 0).
  Stream<MidiNote> get notes => _notes.stream;

  /// Note-ons that map to a kit piece, while [target] is 'drums'.
  Stream<DrumHit> get hits => _hits.stream;

  final _keys = StreamController<MidiMsg>.broadcast();

  /// Everything from keyboards (and devices set to 'keys'): notes, sustain, pitch bend…
  Stream<MidiMsg> get keys => _keys.stream;

  /// The last note from a keyboard (the activity light and split learning).
  final Rxn<MidiNote> lastKey = Rxn<MidiNote>();

  StreamSubscription? _dataSub, _setupSub;

  /// General MIDI drums, with the extra notes common e-kits send.
  static const Map<int, DrumVoice> defaultMap = {
    35: DrumVoice.kick, 36: DrumVoice.kick,
    37: DrumVoice.sideStick, 38: DrumVoice.snare, 40: DrumVoice.snare, 39: DrumVoice.clap,
    42: DrumVoice.hatClosed, 22: DrumVoice.hatClosed, 44: DrumVoice.hatPedal,
    46: DrumVoice.hatOpen, 26: DrumVoice.hatOpen,
    48: DrumVoice.tomHigh, 50: DrumVoice.tomHigh, 47: DrumVoice.tomMid, 45: DrumVoice.tomMid,
    43: DrumVoice.tomFloor, 41: DrumVoice.tomFloor, 58: DrumVoice.tomFloor,
    49: DrumVoice.crash, 57: DrumVoice.crash, 55: DrumVoice.crash, 52: DrumVoice.crash,
    51: DrumVoice.ride, 59: DrumVoice.ride, 53: DrumVoice.rideBell,
    54: DrumVoice.shaker, 69: DrumVoice.shaker, 70: DrumVoice.shaker,
    56: DrumVoice.cowbell, 62: DrumVoice.conga, 63: DrumVoice.conga, 64: DrumVoice.conga,
    60: DrumVoice.talkingDrum, 61: DrumVoice.talkingDrum,
  };

  DrumVoice? voiceFor(int note) => custom[note] ?? defaultMap[note];

  /// The notes that play [v] (custom first).
  List<int> notesFor(DrumVoice v) => [
        for (final e in custom.entries) if (e.value == v) e.key,
        for (final e in defaultMap.entries) if (e.value == v && !custom.containsKey(e.key)) e.key,
      ];

  Future<MidiInput> start() async {
    final saved = _box.read<Map>('midi_map') ?? const {};
    for (final e in saved.entries) {
      final v = DrumVoice.byCode('${e.value}');
      final n = int.tryParse('${e.key}');
      if (v != null && n != null) custom[n] = v;
    }
    target.value = _box.read<String>('midi_target') ?? 'drums';
    final savedRoles = _box.read<Map>('midi_roles') ?? const {};
    roles.addAll({for (final e in savedRoles.entries) '${e.key}': '${e.value}'});
    try {
      final m = MidiCommand();
      _midi = m;
      _dataSub = m.onMidiPacketReceived?.listen((p) => _onBytes(p.data, p.device.id));
      _setupSub = m.onMidiSetupChanged?.listen((_) => refreshDevices());
      await refreshDevices();
      // Kits are usually plugged in before the app opens: connect to them straight away.
      for (final d in devices) {
        if (_box.read<bool>('midi_auto_${d.id}') ?? true) unawaited(connect(d));
      }
    } catch (e, s) {
      error.value = 'MIDI is not available on this device.';
      CrashLog.error(e, s, where: 'midi start');
    }
    return this;
  }

  Future<void> refreshDevices() async {
    try {
      final list = await _midi?.devices ?? const <MidiDevice>[];
      devices.assignAll(list);
      connected.removeWhere((id) => !list.any((d) => d.id == id));
    } catch (e) {
      CrashLog.note('MIDI devices not listed: $e');
    }
  }

  Future<void> connect(MidiDevice d) async {
    if (connected.contains(d.id)) return;
    try {
      await _midi?.connectToDevice(d);
      connected.add(d.id);
      error.value = '';
      await _box.write('midi_auto_${d.id}', true);
    } catch (e) {
      error.value = 'Could not connect to ${d.name}.';
      CrashLog.note('MIDI connect ${d.name}: $e');
    }
  }

  Future<void> disconnect(MidiDevice d) async {
    try {
      _midi?.disconnectDevice(d);
    } catch (_) {}
    connected.remove(d.id);
    await _box.write('midi_auto_${d.id}', false);
  }

  bool isConnected(MidiDevice d) => connected.contains(d.id);

  void setTarget(String t) {
    target.value = t;
    _box.write('midi_target', t);
  }

  void learn(DrumVoice? v) => learning.value = v;

  void map(int note, DrumVoice v) {
    custom[note] = v;
    _saveMap();
  }

  void resetMap() {
    custom.clear();
    _saveMap();
  }

  void _saveMap() => _box.write('midi_map', {for (final e in custom.entries) '${e.key}': e.value.code});

  // ------------------------------------------------------------------ parsing

  int _status = 0; // running status

  void _onBytes(Uint8List data, [String device = '']) {
    var i = 0;
    while (i < data.length) {
      var b = data[i];
      if (b >= 0xF8) {
        i++; // clock, start, stop… (real-time bytes can appear anywhere)
        continue;
      }
      if (b >= 0xF0) {
        // System messages: skip SysEx up to F7, others carry no notes.
        if (b == 0xF0) {
          while (i < data.length && data[i] != 0xF7) {
            i++;
          }
        }
        i++;
        _status = 0;
        continue;
      }
      if (b & 0x80 != 0) {
        _status = b;
        i++;
      }
      if (_status == 0) {
        i++;
        continue;
      }
      final type = _status & 0xF0;
      final ch = (_status & 0x0F) + 1;
      final need = (type == 0xC0 || type == 0xD0) ? 1 : 2;
      if (i + need > data.length) break;
      final d1 = data[i], d2 = need == 2 ? data[i + 1] : 0;
      i += need;
      final role = _route(device, ch);
      if (role == 'keys') {
        // Keyboards: every channel message goes to the keys, in order.
        if (type != 0xC0) _keys.add(MidiMsg(_status, d1, d2));
        if (type == 0x90 && d2 > 0) {
          final n = MidiNote(d1, d2, ch, DateTime.now(), role: 'keys');
          lastKey.value = n;
          _notes.add(n);
        }
        continue;
      }
      if (type == 0x90 && d2 > 0) {
        _noteOn(d1, d2, ch, role);
      } else if (type == 0xB0 && d1 == 4) {
        hatPedal = d2;
      }
    }
  }

  void _noteOn(int note, int vel, int ch, [String role = 'drums']) {
    final n = MidiNote(note, vel, ch, DateTime.now(), role: role);
    last.value = n;
    final l = learning.value;
    if (l != null) {
      map(note, l);
      learning.value = null;
    }
    _notes.add(n);
    if (role == 'loops' || target.value != 'drums') return;
    var v = voiceFor(note);
    if (v == null) return;
    // An open hi-hat hit with the pedal pressed down sounds closed.
    if (v == DrumVoice.hatOpen && hatPedal > 100) v = DrumVoice.hatClosed;
    _hits.add(DrumHit(v, vel, n.at));
  }

  /// Hits from the on-screen pads and the computer keyboard come in here too, so everything that
  /// listens to [hits] (recording, Flashback) treats them the same.
  void play(DrumVoice v, int velocity) => _hits.add(DrumHit(v, velocity.clamp(1, 127), DateTime.now()));

  @override
  void onClose() {
    _dataSub?.cancel();
    _setupSub?.cancel();
    _notes.close();
    _hits.close();
    _keys.close();
    try {
      _midi?.dispose();
    } catch (_) {}
    super.onClose();
  }
}
