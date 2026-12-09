import 'package:flutter/material.dart';

/// The app's look, built from one brand colour (reused from UniVite).
class AppTheme {
  AppTheme._();

  static const Color fallback = Color(0xFF405189);
  static const Color gold = Color(0xFFF7B84B);
  static const Color success = Color(0xFF0AB39C);
  static const Color danger = Color(0xFFF06548);
  static const Color warning = Color(0xFFF7B84B);
  static const Color info = Color(0xFF299CDB);
  static const Color violet = Color(0xFF7C5CFC);
  static const Color pink = Color(0xFFE5578A);

  /// Colours for categories, picked from the name so an item keeps its colour on every screen.
  static const List<Color> palette = [
    Color(0xFF405189),
    Color(0xFF0AB39C),
    Color(0xFFE59A1A),
    Color(0xFF299CDB),
    Color(0xFFE5578A),
    Color(0xFF7C5CFC),
    Color(0xFF3D9970),
    Color(0xFFF06548),
  ];

  static Color tint(String key) => palette[key.codeUnits.fold<int>(0, (a, b) => a + b) % palette.length];

  static const double radius = 18;

  static Color parse(String? hex) {
    if (hex == null) return fallback;
    final h = hex.replaceAll('#', '');
    if (h.length != 6) return fallback;
    final v = int.tryParse(h, radix: 16);
    return v == null ? fallback : Color(0xFF000000 | v);
  }

  static ThemeData light(Color seed) => _build(seed, Brightness.light);
  static ThemeData dark(Color seed) => _build(seed, Brightness.dark);

  static ThemeData _build(Color seed, Brightness brightness) {
    final light = brightness == Brightness.light;
    final scheme = ColorScheme.fromSeed(seedColor: seed, brightness: brightness, primary: light ? seed : null);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(14));
    final background = light ? const Color(0xFFF3F5FA) : scheme.surface;
    final base = ThemeData(useMaterial3: true, colorScheme: scheme, fontFamily: 'Poppins', brightness: brightness);
    return base.copyWith(
      scaffoldBackgroundColor: background,
      textTheme: base.textTheme.copyWith(
        headlineSmall: base.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
        titleLarge: base.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -0.2),
        titleMedium: base.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      ),
      appBarTheme: AppBarTheme(
        backgroundColor: background,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0.5,
        centerTitle: false,
        titleTextStyle: TextStyle(fontFamily: 'Poppins', fontSize: 19, fontWeight: FontWeight.w600, color: scheme.onSurface),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 68,
        elevation: 0,
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        indicatorColor: scheme.primary.withValues(alpha: 0.14),
        labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
              fontFamily: 'Poppins',
              fontSize: 11.5,
              fontWeight: s.contains(WidgetState.selected) ? FontWeight.w600 : FontWeight.w500,
              color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant,
            )),
        iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(color: s.contains(WidgetState.selected) ? scheme.primary : scheme.onSurfaceVariant)),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.outlineVariant)),
        enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.outlineVariant)),
        focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide(color: scheme.primary, width: 1.6)),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(shape: shape, minimumSize: const Size(48, 48), textStyle: const TextStyle(fontFamily: 'Poppins', fontWeight: FontWeight.w600)),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(shape: shape, minimumSize: const Size(48, 48))),
      chipTheme: base.chipTheme.copyWith(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: scheme.surfaceContainerLowest,
        surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
      ),
      snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
      dividerTheme: DividerThemeData(color: scheme.outlineVariant.withValues(alpha: 0.5), space: 1),
    );
  }
}

/// Colours for statuses the portal sends (draft, submitted, approved, published, paid, overdue ...).
Color statusColor(BuildContext context, String status) {
  switch (status) {
    case 'published':
    case 'approved':
    case 'paid':
    case 'cleared':
    case 'checked_in':
    case 'allocated':
      return AppTheme.success;
    case 'submitted':
    case 'pending':
    case 'part_paid':
    case 'partly_paid':
    case 'waiting':
    case 'reserved':
      return AppTheme.warning;
    case 'rejected':
    case 'returned':
    case 'overdue':
    case 'unpaid':
    case 'refused':
      return AppTheme.danger;
    default:
      return Theme.of(context).colorScheme.outline;
  }
}
