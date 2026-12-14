import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../core/cockpit.dart';
import '../core/fonts.dart';
import 'tokens.dart';

/// Builds the Material theme of a look, so dialogs, menus, fields and sheets match the screens.
class QsTheme {
  QsTheme._();

  static ThemeData build(QsPalette p) {
    final b = p.dark ? Brightness.dark : Brightness.light;
    final scheme = ColorScheme.fromSeed(seedColor: p.accent, brightness: b).copyWith(
      primary: p.accent,
      onPrimary: Qs.on(p.accent),
      secondary: p.orange,
      surface: p.panel,
      onSurface: p.text,
      outline: p.muted,
      outlineVariant: p.line,
      surfaceContainerLowest: p.bg,
      surfaceContainerLow: p.panel,
      surfaceContainer: p.raised,
      surfaceContainerHigh: p.raised,
      surfaceContainerHighest: p.field,
      error: p.red,
    );
    // Apple looks use the system font (San Francisco on Apple devices); the others use Poppins.
    final font = p.apple ? null : 'Poppins';
    AppFonts.apple = p.apple;
    final radius = BorderRadius.circular(p.radius);
    final transitions = PageTransitionsTheme(builders: {
      for (final t in TargetPlatform.values)
        t: p.apple ? const CupertinoPageTransitionsBuilder() : const FadeForwardsPageTransitionsBuilder(),
    });

    return ThemeData(
      useMaterial3: true,
      brightness: b,
      colorScheme: scheme,
      fontFamily: font,
      scaffoldBackgroundColor: p.bg,
      canvasColor: p.panel,
      dividerColor: p.line,
      splashFactory: InkSparkle.splashFactory,
      pageTransitionsTheme: transitions,
      appBarTheme: AppBarTheme(backgroundColor: p.panel, foregroundColor: p.text, elevation: 0, surfaceTintColor: Colors.transparent),
      dialogTheme: DialogThemeData(backgroundColor: p.panel, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(p.radius + 6))),
      bottomSheetTheme: BottomSheetThemeData(backgroundColor: p.panel, showDragHandle: true, shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(p.radius + 8)))),
      popupMenuTheme: PopupMenuThemeData(color: p.raised, shape: RoundedRectangleBorder(borderRadius: radius)),
      tooltipTheme: TooltipThemeData(decoration: BoxDecoration(color: p.raised, borderRadius: BorderRadius.circular(6), border: Border.all(color: p.line)), textStyle: TextStyle(color: p.text, fontSize: 12)),
      snackBarTheme: SnackBarThemeData(backgroundColor: p.raised, contentTextStyle: TextStyle(color: p.text), behavior: SnackBarBehavior.floating),
      navigationBarTheme: NavigationBarThemeData(backgroundColor: p.panel, indicatorColor: p.accent.withValues(alpha: 0.2)),
      textSelectionTheme: TextSelectionThemeData(cursorColor: p.accent, selectionColor: p.accent.withValues(alpha: 0.3)),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: p.field,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(p.radius - 2), borderSide: BorderSide(color: p.line)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(p.radius - 2), borderSide: BorderSide(color: p.line)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(p.radius - 2), borderSide: BorderSide(color: p.accent, width: 1.8)),
      ),
      extensions: [_cockpit(p)],
    );
  }

  /// The older console widgets read their colours from Cockpit: give them the same look.
  static Cockpit _cockpit(QsPalette p) => Cockpit(
        bg: p.bg,
        panel: p.panel,
        bezel: p.raised,
        line: p.line,
        text: p.text,
        muted: p.muted,
        amber: p.orange,
        green: p.green,
        cyan: p.cyan,
        red: p.red,
        isDark: p.dark,
        apple: p.apple,
        radius: p.radius,
        brandColor: p.accent,
      );
}
