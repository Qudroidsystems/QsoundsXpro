import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'core/cockpit.dart';
import 'core/config.dart';
import 'core/storage.dart';
import 'screens/home_screen.dart';

/// The app shell: theme (one of the six looks) and the home screen.
class QsoundsApp extends StatefulWidget {
  const QsoundsApp({super.key});

  /// Rebuild with a new look (Settings › Appearance).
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
  }

  @override
  void dispose() {
    if (_current == this) _current = null;
    super.dispose();
  }

  void _restyle() => setState(() {});

  @override
  Widget build(BuildContext context) {
    return GetMaterialApp(
      title: AppConfig.appName,
      debugShowCheckedModeBanner: false,
      theme: Cockpit.themeNamed(Store.themeName),
      home: const HomeScreen(),
    );
  }
}
