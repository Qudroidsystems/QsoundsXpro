import 'keys_fx.dart';

/// Something a keyboard plays: a built-in sound, a SoundFont preset, an Audio Unit or a VST3.
abstract class KeysInstrument {
  /// What the player sees ("Electric Piano", "Keyscape · Felt Piano").
  String get name;

  /// Where it comes from: 'built-in', 'soundfont', 'au' or 'vst3'.
  String get source;

  void noteOn(int note, int velocity);
  void noteOff(int note);

  /// Sustain pedal (64), modulation (1), expression (11)…
  void controller(int number, int value);

  /// 0–16383, 8192 = centre.
  void pitchBend(int value);

  // With the MIDI channel (0–15), for instruments that play each note on its own channel (MPE).
  void noteOnCh(int channel, int note, int velocity) => noteOn(note, velocity);
  void noteOffCh(int channel, int note) => noteOff(note);
  void controllerCh(int channel, int number, int value) => controller(number, value);
  void pitchBendCh(int channel, int value) => pitchBend(value);

  /// Channel pressure (aftertouch), 0–127.
  void pressureCh(int channel, int value) {}

  /// Silences everything (and lifts the sustain pedal).
  void allNotesOff();

  set volume(double v);

  /// Plug-ins have their own screen.
  bool get hasEditor => false;
  Future<bool> openEditor() async => false;

  /// The instrument's own presets (Audio Unit factory presets), if it has any.
  Future<List<String>> presets() async => const [];
  Future<void> choosePreset(int index) async {}

  /// Built-in sounds and SoundFonts take the layer's effects (filter, LFO, drive, delay, reverb…).
  /// Plug-ins have effects of their own.
  bool get supportsEffects => false;
  Future<void> setEffects(KeysFx fx) async {}

  Future<void> dispose();
}
