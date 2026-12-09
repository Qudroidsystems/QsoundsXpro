import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';

import 'app.dart';
import 'controllers/account.dart';
import 'core/config.dart';
import 'services/crash_log.dart';
import 'services/license_service.dart';
import 'services/quit_guard.dart';

/// QsoundsXpro — music practice for drummers and other musicians:
/// stem separation, song looper, pattern sequencer, groove library and practice tools.
///
/// Runs on iPhone, iPad, Android phones and tablets, macOS and Windows (Linux builds too).
/// Offline first: everything but separation, sync and the online library works without internet.
Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await CrashLog.init(folder: AppConfig.isMobile ? await getApplicationSupportDirectory() : null);
  CrashLog.install();
  await GetStorage.init();

  if (AppConfig.isDesktop) await _setUpWindow();

  if (AppConfig.isDesktop) {
    // Free trial and licence for the desktop editions (phones and tablets use store subscriptions).
    await Get.putAsync(() => LicenseService().start(), permanent: true);
  }
  await Get.putAsync(() => Account().start(), permanent: true);

  runApp(const QsoundsApp());
  if (AppConfig.isDesktop) QuitGuard.install();
}

Future<void> _setUpWindow() async {
  await windowManager.ensureInitialized();
  await windowManager.waitUntilReadyToShow(
    const WindowOptions(
      title: AppConfig.appName,
      size: Size(1280, 820),
      minimumSize: Size(900, 620),
      center: true,
    ),
    () async {
      await windowManager.show();
      await windowManager.focus();
    },
  );
  // The close button asks QuitGuard first (it only asks while something is playing or unsaved).
  await windowManager.setPreventClose(true);
  windowManager.addListener(_CloseGuard());
}

class _CloseGuard with WindowListener {
  @override
  void onWindowClose() async {
    if (await QuitGuard.confirm(why: 'close button')) await windowManager.destroy();
  }
}
