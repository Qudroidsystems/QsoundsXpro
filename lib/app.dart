import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'core/config.dart';
import 'core/storage.dart';
import 'screens/boot_screen.dart';
import 'ui/qs_theme.dart';
import 'ui/scale.dart';
import 'ui/tokens.dart';

/// The app: the chosen look, and the animated start (the boot screen hands over to home).
class QsoundsApp extends StatefulWidget {
  const QsoundsApp({super.key});

  /// Redraws everything in the look saved in Settings › Appearance.
  static void restyle() => _QsoundsAppState._current?._restyle();

  @override
  State<QsoundsApp> createState() => _QsoundsAppState();
}

class _QsoundsAppState extends State<QsoundsApp> {
  static _QsoundsAppState? _current;

  @override
  void initState() {
    super.initState();
    _current = this;
    Qs.p = QsThemes.byId(Store.themeName);
  }

  @override
  void dispose() {
    if (_current == this) _current = null;
    super.dispose();
  }

  void _restyle() => setState(() => Qs.p = QsThemes.byId(Store.themeName));

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: QsTheme.build(Qs.p),
      // Settings › Appearance › Interface size: the whole app is drawn smaller or larger.
      builder: (context, child) => QsScaled(child: child ?? const SizedBox.shrink()),
      // The look is read from Qs everywhere: a new key redraws the whole tree in the new colours.
      home: KeyedSubtree(key: ValueKey(Qs.p.id), child: const BootScreen()),
    );
  }
}
