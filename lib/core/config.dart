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
  ///   --dart-define=QSOUNDS_API=https://qsounds.qudroids.com
  /// A release build without it uses https://qsounds.qudroids.com.
  /// A debug build without it talks to the XAMPP copy on this computer.
  static const String _apiDefine = String.fromEnvironment('QSOUNDS_API');
  static const String releaseServer = 'https://qsounds.qudroids.com';

  static String get serverUrl {
    if (_apiDefine.isNotEmpty) return _apiDefine;
    if (kReleaseMode) return releaseServer;
    // The Android emulator reaches the computer's localhost at 10.0.2.2.
    final host = !kIsWeb && Platform.isAndroid ? '10.0.2.2' : 'localhost';
    return 'http://$host/Qsounds/public';
  }

  /// Where songs are split into stems when the user hasn't chosen: 'device' (this computer, where
  /// it can) or 'server'. Set when building: --dart-define=QSOUNDS_SEPARATE=server once the
  /// server separates songs for everyone. Users can still pick either in Account › Stems.
  static const String separateDefault = String.fromEnvironment('QSOUNDS_SEPARATE', defaultValue: 'device');

  /// The licence website for the desktop editions (for example https://qsounds.app).
  /// Set when building: --dart-define=QSOUNDS_LICENSE_URL=https://… --dart-define=QSOUNDS_PUBLIC_KEY=…
  static const String licenseUrl = String.fromEnvironment('QSOUNDS_LICENSE_URL');

  /// The licence website's public key. Only that website can make licences this app accepts.
  static const String licensePublicKey = String.fromEnvironment('QSOUNDS_PUBLIC_KEY');

  /// Google sign-in: the OAuth client id for iOS / macOS, and the web ("server") client id the
  /// server checks tokens against. --dart-define=GOOGLE_CLIENT_ID=… --dart-define=GOOGLE_SERVER_CLIENT_ID=…
  static const String googleClientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
  static const String googleServerClientId = String.fromEnvironment('GOOGLE_SERVER_CLIENT_ID');

  static bool get isDesktop => !kIsWeb && (Platform.isMacOS || Platform.isWindows || Platform.isLinux);
  static bool get isMobile => !kIsWeb && (Platform.isIOS || Platform.isAndroid);

  /// "android", "ios", "macos", "windows" or "linux", as the server expects it.
  static String get platform => kIsWeb ? 'web' : Platform.operatingSystem;
}
