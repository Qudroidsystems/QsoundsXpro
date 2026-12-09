import 'dart:io';

import 'package:flutter/foundation.dart';

/// App-wide settings for QsoundsXpro.
class AppConfig {
  AppConfig._();

  static const String appName = 'QsoundsXpro';

  /// The wordmark: "Qsounds", the X, then "pro".
  static const String nameMain = 'Qsounds';
  static const String nameEnd = 'pro';

  static const String vendor = 'Qudroid Systems'; // developed by
  static const String version = '0.1.0';

  /// The Qsounds server (the Laravel app). Set when building:
  ///   --dart-define=QSOUNDS_API=https://api.qsounds.app
  /// A debug build without it talks to the XAMPP copy on this computer.
  static const String _apiDefine = String.fromEnvironment('QSOUNDS_API');

  static String get serverUrl {
    if (_apiDefine.isNotEmpty) return _apiDefine;
    if (kReleaseMode) return 'https://api.qsounds.app';
    // The Android emulator reaches the computer's localhost at 10.0.2.2.
    final host = !kIsWeb && Platform.isAndroid ? '10.0.2.2' : 'localhost';
    return 'http://$host/Qsounds/public';
  }

  /// The licence website for the desktop editions (for example https://qsounds.app).
  /// Set when building: --dart-define=QSOUNDS_LICENSE_URL=https://… --dart-define=QSOUNDS_PUBLIC_KEY=…
  static const String licenseUrl = String.fromEnvironment('QSOUNDS_LICENSE_URL');

  /// The licence website's public key. Only that website can make licences this app accepts.
  static const String licensePublicKey = String.fromEnvironment('QSOUNDS_PUBLIC_KEY');

  static bool get isDesktop => !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);
  static bool get isMobile => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// "android", "ios", "macos", "windows" or "linux", as the server expects it.
  static String get platform => kIsWeb ? 'web' : Platform.operatingSystem;
}
