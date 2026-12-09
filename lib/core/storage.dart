import 'package:get_storage/get_storage.dart';

/// Small settings kept on the device. The real data (patterns, grooves, loops, practice stats)
/// lives in the local SQLite database.
class Store {
  Store._();

  static final GetStorage _box = GetStorage();

  // ---- Appearance (Settings › Appearance)

  /// The look: studio-dark (default) | studio-light | cockpit-dark | cockpit-light | apple-dark | apple-light.
  static String get themeName => _box.read<String>('theme_name') ?? 'studio-dark';
  static Future<void> setThemeName(String v) => _box.write('theme_name', v);

  /// 'solid' or 'glass' (frosted, see-through panels and buttons).
  static String get uiStyle => _box.read<String>('ui_style') ?? 'solid';
  static Future<void> setUiStyle(String v) => _box.write('ui_style', v);

  /// How strongly glass blurs what is behind it (4–40).
  static double get glassBlur => (_box.read<num>('glass_blur') ?? 20).toDouble();
  static Future<void> setGlassBlur(double v) => _box.write('glass_blur', v);

  /// Brand colour chosen by the user (ARGB), or 0 for the theme's own.
  static int get brandColor => _box.read<int>('brand_color') ?? 0;
  static Future<void> setBrandColor(int v) => _box.write('brand_color', v);

  /// 'compact' | 'standard' | 'round'.
  static String get corners => _box.read<String>('ui_corners') ?? 'standard';
  static Future<void> setCorners(String v) => _box.write('ui_corners', v);

  /// 'full' | 'fast' | 'off'.
  static String get motion => _box.read<String>('ui_motion') ?? 'full';
  static Future<void> setMotion(String v) => _box.write('ui_motion', v);

  // ---- Practice defaults

  /// Last tempo used in the metronome and sequencer.
  static int get lastBpm => _box.read<int>('last_bpm') ?? 100;
  static Future<void> setLastBpm(int v) => _box.write('last_bpm', v);

  /// Count-in before playback starts: 0, 1 or 2 bars.
  static int get countInBars => _box.read<int>('count_in_bars') ?? 1;
  static Future<void> setCountInBars(int v) => _box.write('count_in_bars', v);

  /// Keep the screen on while practising.
  static bool get keepAwake => _box.read<bool>('keep_awake') ?? true;
  static Future<void> setKeepAwake(bool v) => _box.write('keep_awake', v);
}
