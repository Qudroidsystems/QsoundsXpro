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

  /// Silences everything (and lifts the sustain pedal).
  void allNotesOff();

  set volume(double v);

  /// Plug-ins have their own screen.
  bool get hasEditor => false;
  Future<bool> openEditor() async => false;

  /// The instrument's own presets (Audio Unit factory presets), if it has any.
  Future<List<String>> presets() async => const [];
  Future<void> choosePreset(int index) async {}

  Future<void> dispose();
}
