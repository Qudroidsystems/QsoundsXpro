import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'fonts.dart';
import 'storage.dart';
import 'theme.dart';

/// Colours and shape of the console, in six looks: Studio (slate with an indigo brand colour and orange for live; the default),
/// Cockpit and Apple, each dark or light. Read them anywhere with `Cockpit.of(context)`.
@immutable
class Cockpit extends ThemeExtension<Cockpit> {
  const Cockpit({
    required this.bg,
    required this.panel,
    required this.bezel,
    required this.line,
    required this.text,
    required this.muted,
    required this.amber,
    required this.green,
    required this.cyan,
    required this.red,
    required this.isDark,
    this.apple = false,
    this.radius = 10,
    this.mono = false,
    this.brandColor,
    this.glass = false,
    this.blur = 20,
  });

  /// Studio look: neutral Material surfaces (no colour tints); colour comes only from the accent and status colours.
  final bool mono;

  /// The brand colour: selection, tabs, toggles, focus (indigo in Studio, cyan in Cockpit, system blue in Apple).
  final Color? brandColor;

  /// Glass look (Settings › Appearance): panels, bars, buttons and menus are frosted and see-through.
  final bool glass;

  /// How much glass blurs what is behind it.
  final double blur;

  /// A panel / bar / menu surface: solid, or see-through when [glass].
  Color get surface => glass ? panel.withValues(alpha: isDark ? 0.52 : 0.62) : panel;

  /// A button / field surface: solid, or a light frosted tint when [glass].
  Color get chip => glass ? (isDark ? Colors.white.withValues(alpha: 0.07) : Colors.white.withValues(alpha: 0.55)) : bezel;

  /// Edges: glass has a bright hairline, like light catching the rim.
  Color get edge => glass ? Colors.white.withValues(alpha: isDark ? 0.12 : 0.65) : line;
  Color get brand => brandColor ?? cyan;

  /// Text / icons drawn on top of [brand].
  Color get onBrand => brand.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;

  /// A soft wash of the brand colour, for highlighted rows.
  Color get brandWash => brand.withValues(alpha: isDark ? 0.18 : 0.12);

  /// The colour of live and output actions (going live, the LIVE badge): orange in Studio, amber in Cockpit,
  /// the system orange in Apple.
  Color get accent => amber;

  /// Text / icons drawn on top of [accent].
  Color get onAccent => accent.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;

  /// A soft wash of the accent, for highlighted rows.
  Color get accentWash => accent.withValues(alpha: isDark ? 0.16 : 0.12);

  final Color bg; // the console background
  final Color panel; // instrument panels / cards
  final Color bezel; // buttons and fields
  final Color line; // borders / separators
  final Color text;
  final Color muted; // labels
  final Color amber; // caution: remote control, running late, pause
  final Color green; // normal: connected, on time, running
  final Color cyan; // information: messages, network (Apple: the system blue)
  final Color red; // warning: time up, failure, blackout
  final bool isDark;

  /// Apple look: system font, sentence-case labels, rounder corners, soft shadows instead of borders.
  final bool apple;
  final double radius;

  /// Studio, dark (the default): layered slate-navy panels, an indigo brand colour for
  /// selection, orange for live, and distinct status colours (green ok, red error, sky blue info).
  static const studioDark = Cockpit(
    bg: Color(0xFF0D1117),
    panel: Color(0xFF151B26),
    bezel: Color(0xFF1C2432),
    line: Color(0xFF2A3446),
    text: Color(0xFFE6EBF2),
    muted: Color(0xFF8B96A8),
    amber: Color(0xFFFF8A3D),
    green: Color(0xFF2ECC8F),
    cyan: Color(0xFF38B6FF),
    red: Color(0xFFFF5370),
    isDark: true,
    radius: 8,
    mono: true,
    brandColor: Color(0xFF6E7BFF),
  );

  /// QsoundsXpro (the default): deep violet-navy studio surfaces with a purple brand colour.
  static const qsounds = Cockpit(
    bg: Color(0xFF0D0C15),
    panel: Color(0xFF14131E),
    bezel: Color(0xFF1B1A28),
    line: Color(0xFF2B2940),
    text: Color(0xFFEDEBF7),
    muted: Color(0xFF8D89A6),
    amber: Color(0xFFFF8A3D),
    green: Color(0xFF3EE07A),
    cyan: Color(0xFF38C8FF),
    red: Color(0xFFFF5A6A),
    isDark: true,
    radius: 10,
    brandColor: Color(0xFF7C5CFF),
  );

  /// Cockpit: the instrument-panel look, dark.
  static const dark = Cockpit(
    bg: Color(0xFF0A0E13),
    panel: Color(0xFF111821),
    bezel: Color(0xFF18212C),
    line: Color(0xFF2A3644),
    text: Color(0xFFE7EDF4),
    muted: Color(0xFF93A1B2),
    amber: Color(0xFFFFB020),
    green: Color(0xFF3DDC84),
    cyan: Color(0xFF4FC3F7),
    red: Color(0xFFFF6B5E),
    isDark: true,
  );

  /// Cockpit, light.
  static const light = Cockpit(
    bg: Color(0xFFE9EDF2),
    panel: Color(0xFFFFFFFF),
    bezel: Color(0xFFF1F4F8),
    line: Color(0xFFC7D0DB),
    text: Color(0xFF0E141B),
    muted: Color(0xFF4A5665),
    amber: Color(0xFFA35F00),
    green: Color(0xFF0F7A45),
    cyan: Color(0xFF0A6A9E),
    red: Color(0xFFB3261E),
    isDark: false,
  );

  static const studioLight = Cockpit(
    bg: Color(0xFFF2F4F8),
    panel: Color(0xFFFFFFFF),
    bezel: Color(0xFFF5F7FB),
    line: Color(0xFFDDE2EB),
    text: Color(0xFF161B26),
    muted: Color(0xFF5C6678),
    amber: Color(0xFFE0620F),
    green: Color(0xFF128A5E),
    cyan: Color(0xFF0B7BC4),
    red: Color(0xFFD7334A),
    isDark: false,
    radius: 8,
    mono: true,
    brandColor: Color(0xFF4B57D6),
  );

  /// Apple light: grouped background, white cards, system colours (accessible shades for text).
  static const appleLight = Cockpit(
    bg: Color(0xFFF2F2F7),
    panel: Color(0xFFFFFFFF),
    bezel: Color(0xFFEEEEF1),
    line: Color(0xFFD1D1D6),
    text: Color(0xFF1C1C1E),
    muted: Color(0xFF6C6C70),
    amber: Color(0xFFC93400),
    green: Color(0xFF248A3D),
    cyan: Color(0xFF0058D0),
    red: Color(0xFFD70015),
    isDark: false,
    apple: true,
    radius: 14,
  );

  /// Apple dark: true black, elevated grey cards, the bright dark-mode system colours.
  static const appleDark = Cockpit(
    bg: Color(0xFF000000),
    panel: Color(0xFF1C1C1E),
    bezel: Color(0xFF2C2C2E),
    line: Color(0xFF38383A),
    text: Color(0xFFFFFFFF),
    muted: Color(0xFF98989F),
    amber: Color(0xFFFF9F0A),
    green: Color(0xFF30D158),
    cyan: Color(0xFF0A84FF),
    red: Color(0xFFFF453A),
    isDark: true,
    apple: true,
    radius: 14,
  );

  /// The looks offered in the console's theme menu.
  static const themeNames = {
    'qsounds': 'QsoundsXpro',
    'studio-dark': 'Studio · Dark',
    'studio-light': 'Studio · Light',
    'cockpit-dark': 'Cockpit · Dark',
    'cockpit-light': 'Cockpit · Light',
    'apple-dark': 'Apple · Dark',
    'apple-light': 'Apple · Light',
  };

  static Cockpit byName(String name) => switch (name) {
        'qsounds' => qsounds,
        'studio-light' => studioLight,
        'cockpit-dark' => dark,
        'cockpit-light' => light,
        'apple-light' => appleLight,
        'apple-dark' => appleDark,
        'studio-dark' => studioDark,
        _ => qsounds,
      };

  static Cockpit of(BuildContext context) => Theme.of(context).extension<Cockpit>() ?? qsounds;

  /// Timer colour for the time left: green, then amber, then red.
  Color forRemaining(double secondsLeft, int warnAt, int dangerAt) =>
      secondsLeft <= dangerAt ? red : (secondsLeft <= warnAt ? amber : green);

  @override
  Cockpit copyWith({Color? bg, Color? panel, Color? text, Color? brandColor, bool? glass, double? blur, double? radius}) => Cockpit(
        bg: bg ?? this.bg,
        panel: panel ?? this.panel,
        bezel: bezel,
        line: line,
        text: text ?? this.text,
        muted: muted,
        amber: amber,
        green: green,
        cyan: cyan,
        red: red,
        isDark: isDark,
        apple: apple,
        radius: radius ?? this.radius,
        mono: mono,
        brandColor: brandColor ?? this.brandColor,
        glass: glass ?? this.glass,
        blur: blur ?? this.blur,
      );

  /// Colours blend smoothly when the user switches theme.
  @override
  Cockpit lerp(covariant ThemeExtension<Cockpit>? other, double t) {
    if (other is! Cockpit) return this;
    Color c(Color a, Color b) => Color.lerp(a, b, t)!;
    return Cockpit(
      bg: c(bg, other.bg),
      panel: c(panel, other.panel),
      bezel: c(bezel, other.bezel),
      line: c(line, other.line),
      text: c(text, other.text),
      muted: c(muted, other.muted),
      amber: c(amber, other.amber),
      green: c(green, other.green),
      cyan: c(cyan, other.cyan),
      red: c(red, other.red),
      isDark: t < 0.5 ? isDark : other.isDark,
      apple: t < 0.5 ? apple : other.apple,
      radius: radius + (other.radius - radius) * t,
      mono: t < 0.5 ? mono : other.mono,
      brandColor: Color.lerp(brand, other.brand, t),
      glass: t < 0.5 ? glass : other.glass,
      blur: blur + (other.blur - blur) * t,
    );
  }

  /// Studio theme for the given brightness.
  static ThemeData theme(Brightness brightness) => themeNamed(brightness == Brightness.dark ? 'studio-dark' : 'studio-light');

  /// The whole app theme for one of [themeNames]. Also switches the console's label / number fonts.
  ///
  /// With [prefs], the user's Appearance settings are applied: glass, blur, brand colour and corners.
  static ThemeData themeNamed(String name, {bool prefs = true}) {
    var c = byName(name);
    if (prefs) {
      final brand = Store.brandColor;
      c = c.copyWith(
        glass: Store.uiStyle == 'glass',
        blur: Store.glassBlur,
        brandColor: brand == 0 ? null : Color(brand),
        radius: switch (Store.corners) { 'compact' => 6.0, 'round' => c.apple ? 18.0 : 14.0, _ => c.radius },
      );
    }
    AppFonts.apple = c.apple;
    return c.apple ? _apple(c) : _cockpit(c);
  }

  // Cockpit: UniVite's AppTheme (Poppins), recoloured as an instrument panel.
  static ThemeData _cockpit(Cockpit c) {
    final base = c.isDark ? AppTheme.dark(AppTheme.fallback) : AppTheme.light(AppTheme.fallback);
    // Monochrome scheme, so no Material colour (secondary, containers, tints) brings blue back.
    final mono = ColorScheme.fromSeed(
      seedColor: const Color(0xFF808080),
      brightness: c.isDark ? Brightness.dark : Brightness.light,
      dynamicSchemeVariant: DynamicSchemeVariant.monochrome,
    );
    final scheme = (c.mono ? mono : base.colorScheme).copyWith(
      primary: c.brand,
      onPrimary: c.onBrand,
      secondary: c.accent,
      onSecondary: c.onAccent,
      surface: c.panel,
      onSurface: c.text,
      outline: c.muted,
      outlineVariant: c.line,
      surfaceContainerLowest: c.bezel,
      error: c.red,
    );
    return base.copyWith(
      colorScheme: scheme,
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.panel,
      dividerColor: c.line,
      appBarTheme: base.appBarTheme.copyWith(backgroundColor: c.bg, foregroundColor: c.text),
      dialogTheme: DialogThemeData(backgroundColor: c.panel),
      textSelectionTheme: TextSelectionThemeData(cursorColor: c.brand, selectionColor: c.brand.withValues(alpha: 0.3)),
      snackBarTheme: _snack(c),
      pageTransitionsTheme: _transitions,
      inputDecorationTheme: base.inputDecorationTheme.copyWith(
        fillColor: c.bezel,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c.line)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c.line)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: BorderSide(color: c.brand, width: 1.8)),
      ),
      extensions: [c],
    );
  }

  // Apple: the system font (San Francisco on a Mac / iPhone), system colours, rounded grouped cards.
  static ThemeData _apple(Cockpit c) {
    final brightness = c.isDark ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme.fromSeed(seedColor: c.cyan, brightness: brightness).copyWith(
      primary: c.cyan,
      onPrimary: Colors.white,
      surface: c.panel,
      onSurface: c.text,
      outline: c.muted,
      outlineVariant: c.line,
      surfaceContainerLowest: c.bezel,
      error: c.red,
    );
    final base = ThemeData(useMaterial3: true, brightness: brightness, colorScheme: scheme);
    final r = BorderRadius.circular(10);
    return base.copyWith(
      scaffoldBackgroundColor: c.bg,
      canvasColor: c.panel,
      dividerColor: c.line,
      cupertinoOverrideTheme: CupertinoThemeData(brightness: brightness, primaryColor: c.cyan),
      appBarTheme: AppBarTheme(
        backgroundColor: c.bg,
        foregroundColor: c.text,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: true,
        titleTextStyle: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.text),
      ),
      textTheme: base.textTheme.apply(bodyColor: c.text, displayColor: c.text),
      dialogTheme: DialogThemeData(backgroundColor: c.panel, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
      textSelectionTheme: TextSelectionThemeData(cursorColor: c.cyan, selectionColor: c.cyan.withValues(alpha: 0.3)),
      snackBarTheme: _snack(c),
      pageTransitionsTheme: _transitions,
      switchTheme: SwitchThemeData(
        thumbColor: const WidgetStatePropertyAll(Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? c.green : c.line),
        trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: c.bezel,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(borderRadius: r, borderSide: BorderSide.none),
        enabledBorder: OutlineInputBorder(borderRadius: r, borderSide: BorderSide.none),
        focusedBorder: OutlineInputBorder(borderRadius: r, borderSide: BorderSide(color: c.cyan, width: 2)),
      ),
      extensions: [c],
    );
  }

  static SnackBarThemeData _snack(Cockpit c) => SnackBarThemeData(
        behavior: SnackBarBehavior.floating,
        backgroundColor: c.mono ? (c.isDark ? const Color(0xFF232C3D) : const Color(0xFF1C2333)) : (c.isDark ? const Color(0xFF2C3A4E) : const Color(0xFF1C2631)),
        contentTextStyle: const TextStyle(color: Colors.white),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(c.apple ? 14 : 10)),
      );

  /// Screens slide in the way they do on a Mac / iPhone, everywhere.
  static const _transitions = PageTransitionsTheme(builders: {
    TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
    TargetPlatform.android: CupertinoPageTransitionsBuilder(),
    TargetPlatform.windows: CupertinoPageTransitionsBuilder(),
    TargetPlatform.linux: CupertinoPageTransitionsBuilder(),
  });
}
