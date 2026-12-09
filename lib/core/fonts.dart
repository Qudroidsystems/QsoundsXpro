import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Fonts for the display screens, and the console's label / readout styles.
///
/// Poppins and Coolvetica are inside the app (always work offline). The others come from Google Fonts:
/// downloaded the first time they are used with internet, then kept on the laptop.
class AppFonts {
  AppFonts._();

  static const bundled = ['Poppins', 'Coolvetica'];

  /// Apple theme chosen: labels and numbers use the system font (San Francisco) instead of
  /// the cockpit's condensed labels and monospaced readouts. Set by Cockpit.themeNamed().
  static bool apple = false;

  static const google = [
    'JetBrains Mono',
    'Roboto Mono',
    'Share Tech Mono',
    'Orbitron',
    'Bebas Neue',
    'Oswald',
    'Anton',
    'Rajdhani',
    'Barlow Condensed',
    'Montserrat',
    'Inter',
    'Roboto Slab',
    'Playfair Display',
  ];

  /// Every font offered for the second screen.
  static List<String> get all => [...google, ...bundled];

  /// [base] in the font called [family]; falls back to Poppins if it cannot be loaded.
  static TextStyle style(String family, TextStyle base) {
    if (bundled.contains(family)) return base.copyWith(fontFamily: family);
    try {
      return GoogleFonts.getFont(family, textStyle: base);
    } catch (_) {
      return base.copyWith(fontFamily: 'Poppins');
    }
  }

  /// Cockpit labels: condensed capitals, e.g. "SERVICE REMAINING".
  static TextStyle label(Color color, {double size = 12}) => apple
      ? TextStyle(fontSize: size + 1, fontWeight: FontWeight.w600, letterSpacing: 0, color: color)
      : style(
          'Barlow Condensed',
          TextStyle(fontSize: size, fontWeight: FontWeight.w600, letterSpacing: size * 0.12, color: color),
        );

  /// Cockpit readouts: monospaced numbers, e.g. "1:02:40".
  static TextStyle readout(Color color, {double size = 24, FontWeight weight = FontWeight.w700}) => apple
      ? TextStyle(fontSize: size, fontWeight: weight, color: color, letterSpacing: -0.3, fontFeatures: const [FontFeature.tabularFigures()])
      : style(
          'JetBrains Mono',
          TextStyle(fontSize: size, fontWeight: weight, color: color, fontFeatures: const [FontFeature.tabularFigures()]),
        );
}
