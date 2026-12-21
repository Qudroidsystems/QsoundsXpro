import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

/// Eight macro knobs for the live synth, shared by every synth layer, and MIDI learn: any knob,
/// slider or pedal on any keyboard (each controller number, on any channel) can turn a macro.
/// A patch's mod matrix decides what each macro moves.
class MacroBank extends GetxService {
  MacroBank._() {
    final saved = _read<List>('macro_values');
    if (saved != null) {
      for (var k = 0; k < count && k < saved.length; k++) {
        values[k] = ((saved[k] as num?)?.toDouble() ?? 0).clamp(0.0, 1.0);
      }
    }
    final names = _read<List>('macro_names');
    if (names != null) {
      for (var k = 0; k < count && k < names.length; k++) {
        if (names[k] is String && (names[k] as String).isNotEmpty) this.names[k] = names[k] as String;
      }
    }
    final b = _read<Map>('macro_learn');
    b?.forEach((cc, k) {
      final c = int.tryParse('$cc'), m = (k as num?)?.toInt();
      if (c != null && m != null && m >= 0 && m < count) bindings[c] = m;
    });
  }

  static MacroBank get to => Get.isRegistered<MacroBank>() ? Get.find<MacroBank>() : Get.put(MacroBank._(), permanent: true);

  static const count = 8;

  // Saved settings (left alone where storage isn't set up, as in tests).
  static T? _read<T>(String key) {
    try {
      return GetStorage().read<T>(key);
    } catch (_) {
      return null;
    }
  }

  static void _write(String key, Object value) {
    try {
      GetStorage().write(key, value);
    } catch (_) {}
  }

  final RxList<double> values = List<double>.filled(count, 0).obs;
  final RxList<String> names = List<String>.generate(count, (k) => 'Macro ${k + 1}').obs;

  /// Controller number → macro.
  final RxMap<int, int> bindings = <int, int>{}.obs;

  /// The macro waiting for a controller to be moved (MIDI learn), or −1.
  final RxInt learning = (-1).obs;

  void set(int k, double v, {bool save = true}) {
    values[k] = v.clamp(0.0, 1.0);
    if (save) _write('macro_values', values.toList());
  }

  void rename(int k, String name) {
    names[k] = name.trim().isEmpty ? 'Macro ${k + 1}' : name.trim();
    _write('macro_names', names.toList());
  }

  /// Starts (or stops) waiting for a controller for macro [k].
  void learn(int k) => learning.value = learning.value == k ? -1 : k;

  /// The controller number that turns macro [k], if any.
  int? controllerOf(int k) => bindings.entries.where((e) => e.value == k).map((e) => e.key).firstOrNull;

  void forget(int k) {
    bindings.removeWhere((_, m) => m == k);
    _saveBindings();
  }

  /// A controller from a keyboard. Returns true when it turned a macro (it is not passed on).
  bool onController(int channel, int number, int value) {
    // Sustain, all-notes-off and the like stay what they are.
    if (number == 64 || number >= 120) return false;
    final k = learning.value;
    if (k >= 0) {
      bindings.removeWhere((cc, m) => m == k || cc == number);
      bindings[number] = k;
      learning.value = -1;
      _saveBindings();
    }
    final m = bindings[number];
    if (m == null) return false;
    set(m, value / 127, save: false);
    return true;
  }

  void _saveBindings() => _write('macro_learn', {for (final e in bindings.entries) '${e.key}': e.value});
}
