import 'package:get_storage/get_storage.dart';

/// Small settings kept on the device. The real data (patterns, grooves, loops, practice stats)
/// lives in the local SQLite database.
class Store {
  Store._();

  static final GetStorage _box = GetStorage();

  // ---- Appearance (Settings › Appearance)

  /// The look: qsounds (default) | studio-dark | studio-light | cockpit-dark | cockpit-light | apple-dark | apple-light.
  static String get themeName {
    final v = _box.read<String>('theme_name') ?? 'pro-studio';
    // Names from earlier versions.
    return switch (v) { 'qsounds' || 'studio-dark' || 'cockpit-dark' => 'qsounds-dark', 'studio-light' || 'cockpit-light' => 'qsounds-light', _ => v };
  }
  static Future<void> setThemeName(String v) => _box.write('theme_name', v);

  /// Interface size: 'compact' (0.8), 'standard' (0.9) or 'large' (1.0). Computers and tablets
  /// start compact, phones standard.
  static String get uiSize => _box.read<String>('ui_size') ?? 'auto';
  static Future<void> setUiSize(String v) => _box.write('ui_size', v);

  /// How much the interface is scaled for a screen [shortestSide] logical pixels across.
  static double uiScaleFor(double shortestSide) => switch (uiSize) {
        'compact' => 0.8,
        'standard' => 0.9,
        'large' => 1.0,
        _ => shortestSide >= 600 ? 0.82 : 1.0,
      };

  /// Computers and tablets: 'pro' (one studio window with docks) or 'tabs' (one section at a time).
  static String get layout => _box.read<String>('ui_layout') ?? 'pro';
  static Future<void> setLayout(String v) => _box.write('ui_layout', v);

  /// Where songs are split into stems: 'device' (this computer), 'server' or 'ask' each time.
  /// Null until chosen: this computer where it can, the server elsewhere.
  static String? get separateWhere => _box.read<String>('separate_where');
  static Future<void> setSeparateWhere(String v) => _box.write('separate_where', v);

  /// The Pro window's main area: tracks | sequencer | stems | recorder | practice | sounds.
  static String get workspace => _box.read<String>('ui_workspace') ?? 'tracks';
  static Future<void> setWorkspace(String v) => _box.write('ui_workspace', v);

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
