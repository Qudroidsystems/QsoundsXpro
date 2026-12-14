/// The pieces of a kit, in the order the sequencer shows them (top to bottom).
///
/// Each has a short [code] used in saved patterns and on the server
/// (`{"tracks": {"kick": [[0, 100], …]}}`), so names can change without breaking saved work.
enum DrumVoice {
  crash('crash', 'Crash', 'CR'),
  ride('ride', 'Ride', 'RD'),
  rideBell('ride_bell', 'Ride bell', 'BL'),
  hatOpen('hihat_open', 'Hi-hat open', 'HO'),
  hatClosed('hihat_closed', 'Hi-hat', 'HH'),
  hatPedal('hihat_pedal', 'Hi-hat foot', 'HF'),
  tomHigh('tom_high', 'High tom', 'T1'),
  tomMid('tom_mid', 'Mid tom', 'T2'),
  snare('snare', 'Snare', 'SN'),
  sideStick('side_stick', 'Side-stick', 'SS'),
  clap('clap', 'Clap', 'CL'),
  tomFloor('tom_floor', 'Floor tom', 'FT'),
  kick('kick', 'Kick', 'BD'),
  shaker('shaker', 'Shaker', 'SH'),
  cowbell('cowbell', 'Cowbell', 'CB'),
  talkingDrum('talking_drum', 'Talking drum', 'TD'),
  conga('conga', 'Conga', 'CG'),
  click('click', 'Click', 'CK'),
  clickAccent('click_accent', 'Click (beat 1)', 'C1');

  const DrumVoice(this.code, this.label, this.short);

  final String code;
  final String label;
  final String short;

  static DrumVoice? byCode(String code) {
    for (final v in values) {
      if (v.code == code) return v;
    }
    return null;
  }

  /// Rows a new pattern starts with.
  static const starterRows = [hatClosed, snare, kick];

  /// Voices offered in the sequencer (the clicks belong to the metronome).
  static List<DrumVoice> get kitVoices => [for (final v in values) if (v != click && v != clickAccent) v];
}

/// How hard a hit is played. Stored as MIDI-style velocity (1–127).
class Velocity {
  Velocity._();

  static const int ghost = 38;
  static const int normal = 96;
  static const int accent = 124;

  /// Tapping a cell cycles: off → normal → accent → ghost → off.
  static int? next(int? v) {
    if (v == null) return normal;
    if (v >= accent - 8) return ghost;
    if (v <= ghost + 8) return null;
    return accent;
  }

  static bool isGhost(int v) => v <= ghost + 8;
  static bool isAccent(int v) => v >= accent - 8;
}
