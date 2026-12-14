import 'package:flutter/material.dart';

import '../audio/drum_voice.dart';

/// One look of the app: every colour the screens use, plus a few style choices.
@immutable
class QsPalette {
  const QsPalette({
    required this.id,
    required this.name,
    required this.dark,
    required this.bg,
    required this.panel,
    required this.raised,
    required this.field,
    required this.line,
    required this.lineSoft,
    required this.text,
    required this.muted,
    required this.faint,
    required this.accent,
    required this.accentDeep,
    required this.orange,
    required this.green,
    required this.cyan,
    required this.magenta,
    required this.red,
    required this.yellow,
    required this.cell,
    required this.cellAlt,
    required this.waveBg,
    this.apple = false,
    this.radius = 10,
  });

  final String id;
  final String name;
  final bool dark;
  final Color bg, panel, raised, field, line, lineSoft;
  final Color text, muted, faint;

  /// The brand colour: selection, play, focus.
  final Color accent, accentDeep;
  final Color orange, green, cyan, magenta, red, yellow;
  final Color cell, cellAlt;

  /// Behind big waveforms.
  final Color waveBg;

  /// Apple look: the system font, system colours, rounder corners.
  final bool apple;
  final double radius;
}

/// The looks the user can choose from (Settings › Appearance).
class QsThemes {
  QsThemes._();

  static const qsoundsDark = QsPalette(
    id: 'qsounds-dark', name: 'QsoundsXpro Dark', dark: true,
    bg: Color(0xFF0D0C15), panel: Color(0xFF14131E), raised: Color(0xFF1B1A28), field: Color(0xFF211F31),
    line: Color(0xFF2B2940), lineSoft: Color(0xFF221F33),
    text: Color(0xFFEDEBF7), muted: Color(0xFF8D89A6), faint: Color(0xFF5E5A78),
    accent: Color(0xFF7C5CFF), accentDeep: Color(0xFF4B2FC9),
    orange: Color(0xFFFF8A3D), green: Color(0xFF3EE07A), cyan: Color(0xFF38C8FF), magenta: Color(0xFFC04BD8), red: Color(0xFFFF5A6A), yellow: Color(0xFFF2C14E),
    cell: Color(0xFF262537), cellAlt: Color(0xFF2E2D42), waveBg: Color(0xFF241A4A),
  );

  static const qsoundsLight = QsPalette(
    id: 'qsounds-light', name: 'QsoundsXpro Light', dark: false,
    bg: Color(0xFFF1EFF8), panel: Color(0xFFFFFFFF), raised: Color(0xFFF6F4FC), field: Color(0xFFECE9F6),
    line: Color(0xFFDAD5EC), lineSoft: Color(0xFFE8E4F4),
    text: Color(0xFF1B1830), muted: Color(0xFF6B6688), faint: Color(0xFFA19CBC),
    accent: Color(0xFF6A47F5), accentDeep: Color(0xFF4B2FC9),
    orange: Color(0xFFE56D1F), green: Color(0xFF15A452), cyan: Color(0xFF0B8FD0), magenta: Color(0xFFA537BD), red: Color(0xFFE23D50), yellow: Color(0xFFC9940E),
    cell: Color(0xFFE6E2F2), cellAlt: Color(0xFFDCD7EC), waveBg: Color(0xFFE7E1FB),
  );

  static const appleDark = QsPalette(
    id: 'apple-dark', name: 'Apple Dark', dark: true, apple: true, radius: 12,
    bg: Color(0xFF000000), panel: Color(0xFF1C1C1E), raised: Color(0xFF2C2C2E), field: Color(0xFF3A3A3C),
    line: Color(0xFF38383A), lineSoft: Color(0xFF2C2C2E),
    text: Color(0xFFFFFFFF), muted: Color(0xFF98989F), faint: Color(0xFF636366),
    accent: Color(0xFF0A84FF), accentDeep: Color(0xFF0060DF),
    orange: Color(0xFFFF9F0A), green: Color(0xFF30D158), cyan: Color(0xFF64D2FF), magenta: Color(0xFFBF5AF2), red: Color(0xFFFF453A), yellow: Color(0xFFFFD60A),
    cell: Color(0xFF2C2C2E), cellAlt: Color(0xFF3A3A3C), waveBg: Color(0xFF1C2A3E),
  );

  static const appleLight = QsPalette(
    id: 'apple-light', name: 'Apple Light', dark: false, apple: true, radius: 12,
    bg: Color(0xFFF2F2F7), panel: Color(0xFFFFFFFF), raised: Color(0xFFF2F2F7), field: Color(0xFFE5E5EA),
    line: Color(0xFFD1D1D6), lineSoft: Color(0xFFE5E5EA),
    text: Color(0xFF000000), muted: Color(0xFF6C6C70), faint: Color(0xFFAEAEB2),
    accent: Color(0xFF007AFF), accentDeep: Color(0xFF0051D5),
    orange: Color(0xFFFF9500), green: Color(0xFF34C759), cyan: Color(0xFF32ADE6), magenta: Color(0xFFAF52DE), red: Color(0xFFFF3B30), yellow: Color(0xFFFFCC00),
    cell: Color(0xFFE5E5EA), cellAlt: Color(0xFFD8D8DE), waveBg: Color(0xFFE3EEFD),
  );

  static const midnight = QsPalette(
    id: 'midnight', name: 'Midnight Studio', dark: true,
    bg: Color(0xFF0B111B), panel: Color(0xFF111A27), raised: Color(0xFF172233), field: Color(0xFF1D2A3E),
    line: Color(0xFF26364D), lineSoft: Color(0xFF1B2738),
    text: Color(0xFFE4ECF7), muted: Color(0xFF8798B1), faint: Color(0xFF55657E),
    accent: Color(0xFF3DC8F0), accentDeep: Color(0xFF1E8FB8),
    orange: Color(0xFFFFA24B), green: Color(0xFF45E0A0), cyan: Color(0xFF3DC8F0), magenta: Color(0xFFC04BD8), red: Color(0xFFFF5D73), yellow: Color(0xFFF4CC5A),
    cell: Color(0xFF1A2638), cellAlt: Color(0xFF213049), waveBg: Color(0xFF12304A),
  );

  static const graphite = QsPalette(
    id: 'graphite', name: 'Graphite', dark: true,
    bg: Color(0xFF1E1F22), panel: Color(0xFF2A2B2F), raised: Color(0xFF34353A), field: Color(0xFF3C3D42),
    line: Color(0xFF46474D), lineSoft: Color(0xFF38393E),
    text: Color(0xFFECECEE), muted: Color(0xFF9D9EA6), faint: Color(0xFF6C6D75),
    accent: Color(0xFFEF6461), accentDeep: Color(0xFFC94744),
    orange: Color(0xFFF2A65A), green: Color(0xFF7BC96F), cyan: Color(0xFF8BE3F5), magenta: Color(0xFFE06A8A), red: Color(0xFFEF6461), yellow: Color(0xFFF2C14E),
    cell: Color(0xFF3A3B40), cellAlt: Color(0xFF434449), waveBg: Color(0xFF34353A),
  );

  static const sunset = QsPalette(
    id: 'sunset', name: 'Lagos Sunset', dark: true,
    bg: Color(0xFF160D12), panel: Color(0xFF21131A), raised: Color(0xFF2B1922), field: Color(0xFF35202B),
    line: Color(0xFF452A37), lineSoft: Color(0xFF32202A),
    text: Color(0xFFF8EAEE), muted: Color(0xFFB4909E), faint: Color(0xFF7D5E6B),
    accent: Color(0xFFFF6B4A), accentDeep: Color(0xFFD9452A),
    orange: Color(0xFFFFA24B), green: Color(0xFF7FE08A), cyan: Color(0xFF5ED3E8), magenta: Color(0xFFFF5FA2), red: Color(0xFFFF4D6A), yellow: Color(0xFFFFCB57),
    cell: Color(0xFF33202A), cellAlt: Color(0xFF3D2632), waveBg: Color(0xFF3A1B24),
  );

  static const forest = QsPalette(
    id: 'forest', name: 'Forest', dark: true,
    bg: Color(0xFF0B130F), panel: Color(0xFF111C16), raised: Color(0xFF17251D), field: Color(0xFF1D2E24),
    line: Color(0xFF27402F), lineSoft: Color(0xFF1C2D22),
    text: Color(0xFFE6F2EA), muted: Color(0xFF8AA897), faint: Color(0xFF587463),
    accent: Color(0xFF3FD07A), accentDeep: Color(0xFF239C55),
    orange: Color(0xFFF0A04B), green: Color(0xFF3FD07A), cyan: Color(0xFF5CC8D6), magenta: Color(0xFFC77DDB), red: Color(0xFFF06363), yellow: Color(0xFFE8D15A),
    cell: Color(0xFF1A2A20), cellAlt: Color(0xFF213428), waveBg: Color(0xFF15301F),
  );

  static const neon = QsPalette(
    id: 'neon', name: 'Neon Night', dark: true,
    bg: Color(0xFF07060D), panel: Color(0xFF0E0C18), raised: Color(0xFF151227), field: Color(0xFF1B1733),
    line: Color(0xFF2A2350), lineSoft: Color(0xFF1C1836),
    text: Color(0xFFF3F0FF), muted: Color(0xFF9B92C9), faint: Color(0xFF5E5687),
    accent: Color(0xFFFF2BD6), accentDeep: Color(0xFFC300A5),
    orange: Color(0xFFFF9E2B), green: Color(0xFF2BFF9C), cyan: Color(0xFF2BE4FF), magenta: Color(0xFFFF2BD6), red: Color(0xFFFF3B6B), yellow: Color(0xFFFFE62B),
    cell: Color(0xFF17142C), cellAlt: Color(0xFF1F1A3A), waveBg: Color(0xFF210E3A),
  );

  static const contrast = QsPalette(
    id: 'contrast', name: 'High Contrast', dark: true,
    bg: Color(0xFF000000), panel: Color(0xFF0A0A0A), raised: Color(0xFF161616), field: Color(0xFF202020),
    line: Color(0xFF5A5A5A), lineSoft: Color(0xFF333333),
    text: Color(0xFFFFFFFF), muted: Color(0xFFCCCCCC), faint: Color(0xFF8A8A8A),
    accent: Color(0xFFFFD400), accentDeep: Color(0xFFCCAA00),
    orange: Color(0xFFFF9900), green: Color(0xFF00FF66), cyan: Color(0xFF00E5FF), magenta: Color(0xFFFF4DFF), red: Color(0xFFFF3333), yellow: Color(0xFFFFD400),
    cell: Color(0xFF1C1C1C), cellAlt: Color(0xFF2A2A2A), waveBg: Color(0xFF151515),
  );

  /// A studio look in the style of pro audio software: neutral greys that keep the colour
  /// for regions, meters and what is playing, and a bright display in the control bar.
  static const proStudio = QsPalette(
    id: 'pro-studio', name: 'Pro Studio', dark: true,
    bg: Color(0xFF1B1B1D), panel: Color(0xFF242426), raised: Color(0xFF2D2D30), field: Color(0xFF353538),
    line: Color(0xFF3A3A3E), lineSoft: Color(0xFF2E2E31),
    text: Color(0xFFE4E4E7), muted: Color(0xFF9A9AA2), faint: Color(0xFF66666E),
    accent: Color(0xFF7C8CFF), accentDeep: Color(0xFF4E5BD6),
    orange: Color(0xFFFF8A3D), green: Color(0xFF52D273), cyan: Color(0xFF4FC3F7), magenta: Color(0xFFD06BE0), red: Color(0xFFFF5A5F), yellow: Color(0xFFF5C84C),
    cell: Color(0xFF2F2F33), cellAlt: Color(0xFF38383D), waveBg: Color(0xFF26262A),
    radius: 6,
  );

  static const proStudioLight = QsPalette(
    id: 'pro-studio-light', name: 'Pro Studio Light', dark: false,
    bg: Color(0xFFDADADD), panel: Color(0xFFE8E8EA), raised: Color(0xFFF3F3F5), field: Color(0xFFFFFFFF),
    line: Color(0xFFC3C3C8), lineSoft: Color(0xFFD3D3D7),
    text: Color(0xFF1D1D20), muted: Color(0xFF5E5E66), faint: Color(0xFF8E8E96),
    accent: Color(0xFF4E5BD6), accentDeep: Color(0xFF3540B0),
    orange: Color(0xFFE5651C), green: Color(0xFF2FA552), cyan: Color(0xFF1E9BD7), magenta: Color(0xFFB04BC4), red: Color(0xFFD93A3F), yellow: Color(0xFFC79A10),
    cell: Color(0xFFD0D0D5), cellAlt: Color(0xFFC6C6CC), waveBg: Color(0xFFE0E0E4),
    radius: 6,
  );

  static const all = [proStudio, proStudioLight, qsoundsDark, qsoundsLight, appleDark, appleLight, midnight, graphite, sunset, forest, neon, contrast];

  static QsPalette byId(String id) => all.firstWhere((p) => p.id == id, orElse: () => proStudio);
}

/// The colours and text styles of the current look. Read them anywhere (Qs.panel, Qs.text…);
/// they change when the user picks another look, and the app redraws.
class Qs {
  Qs._();

  static QsPalette p = QsThemes.proStudio;

  static Color get bg => p.bg;
  static Color get panel => p.panel;
  static Color get raised => p.raised;
  static Color get field => p.field;
  static Color get line => p.line;
  static Color get lineSoft => p.lineSoft;
  static Color get text => p.text;
  static Color get muted => p.muted;
  static Color get faint => p.faint;
  static Color get purple => p.accent;
  static Color get purpleDeep => p.accentDeep;
  static Color get purpleWash => p.accent.withValues(alpha: p.dark ? 0.2 : 0.12);
  static Color get orange => p.orange;
  static Color get green => p.green;
  static Color get greenDeep => Color.lerp(p.green, p.bg, 0.55)!;
  static Color get cyan => p.cyan;
  static Color get magenta => p.magenta;
  static Color get red => p.red;
  static Color get yellow => p.yellow;
  static Color get cell => p.cell;
  static Color get cellAlt => p.cellAlt;
  static Color get waveBg => p.waveBg;
  static bool get dark => p.dark;

  /// The control bar's display (bar, beat, tempo…): a recessed screen with bright digits.
  static Color get lcdBg => p.dark ? Color.lerp(p.bg, Colors.black, 0.45)! : const Color(0xFF1F2230);
  static Color get lcdText => p.dark ? Color.lerp(p.accent, Colors.white, 0.55)! : const Color(0xFFD9E0FF);
  static Color get lcdDim => lcdText.withValues(alpha: 0.5);

  /// Text on a coloured fill (white on dark fills, near-black on light ones).
  static Color on(Color fill) => fill.computeLuminance() > 0.5 ? const Color(0xFF141217) : Colors.white;

  // Stem lanes
  static Color stem(String name) => switch (name.toLowerCase()) {
        'vocals' => const Color(0xFF8E5CF0),
        'drums' => const Color(0xFF5577E8),
        'bass' => const Color(0xFF79B861),
        'guitar' => const Color(0xFFE0717A),
        'piano' => const Color(0xFF4FC9C9),
        'mix' => p.accent,
        _ => const Color(0xFFE2B24C),
      };

  static IconData stemIcon(String name) => switch (name.toLowerCase()) {
        'vocals' => Icons.mic_none,
        'drums' => Icons.album_outlined,
        'bass' => Icons.graphic_eq,
        'guitar' => Icons.music_note,
        'piano' => Icons.piano,
        _ => Icons.queue_music,
      };

  /// Each kit piece keeps its own colour on every screen (track tabs, rows, cells, mixer).
  static Color voice(DrumVoice v) => switch (v) {
        DrumVoice.kick => const Color(0xFFEF6461),
        DrumVoice.snare => const Color(0xFFF2C14E),
        DrumVoice.sideStick => const Color(0xFFE8A94C),
        DrumVoice.clap => const Color(0xFFF5D06B),
        DrumVoice.hatClosed => const Color(0xFF6FD6EE),
        DrumVoice.hatPedal => const Color(0xFF5CC4DA),
        DrumVoice.hatOpen => const Color(0xFF4FC0E6),
        DrumVoice.ride => const Color(0xFF7FA8F5),
        DrumVoice.rideBell => const Color(0xFF9DB7F7),
        DrumVoice.crash => const Color(0xFF7BC96F),
        DrumVoice.tomHigh => const Color(0xFFE77FA6),
        DrumVoice.tomMid => const Color(0xFFDC6A93),
        DrumVoice.tomFloor => const Color(0xFFC85B83),
        DrumVoice.shaker => const Color(0xFF7AD3C0),
        DrumVoice.cowbell => const Color(0xFFE3B05C),
        DrumVoice.talkingDrum => const Color(0xFFB07CF2),
        DrumVoice.conga => const Color(0xFFE5866B),
        DrumVoice.click => const Color(0xFF9E9AB8),
        DrumVoice.clickAccent => const Color(0xFFB9B5D3),
      };

  // Text styles
  static TextStyle get title => TextStyle(color: text, fontSize: 18, fontWeight: FontWeight.w700);
  static TextStyle get body => TextStyle(color: text, fontSize: 13.5);
  static TextStyle get small => TextStyle(color: muted, fontSize: 12);
  static TextStyle get mono => TextStyle(color: text, fontSize: 13, fontFeatures: const [FontFeature.tabularFigures()]);

  /// Small capitals with letter spacing, for section and column labels ("SAMPLE CATEGORIES").
  static TextStyle caps({Color? color, double size = 11.5, FontWeight weight = FontWeight.w600}) =>
      TextStyle(color: color ?? muted, fontSize: size, fontWeight: weight, letterSpacing: p.apple ? 0.4 : 1.4);

  static double get radius => p.radius;
  static BorderRadius get r => BorderRadius.circular(radius);
}
