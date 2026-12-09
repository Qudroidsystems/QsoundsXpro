import 'dart:async';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import 'crash_log.dart';

/// On desktop, nothing quits the app without asking while it is busy: the red close button, ⌘Q, ⌘W
/// and any quit the system asks for come here first. Closing by accident mid-practice or mid-gig would
/// stop the click and the music. Set [busy] to say whether to ask (when it returns false, quit at once).
class QuitGuard {
  QuitGuard._();

  static bool _allowed = false;
  static bool _asking = false;
  static AppLifecycleListener? _listener;

  /// Ask only while this says the app is busy (playing, recording, unsaved pattern). Null = always ask.
  static bool Function()? busy;

  /// Run just before quitting (save work, stop the audio engine).
  static FutureOr<void> Function()? beforeQuit;

  /// Called by the window's close button handler, which then destroys the window when this returns true.
  static Future<bool> confirm({String why = 'close'}) async {
    if (_allowed) return true;
    if (_asking) return false;
    _asking = true;
    CrashLog.note('Quit requested ($why)');
    try {
      if (busy != null && !busy!()) return _allow();
      final ctx = Get.overlayContext ?? Get.context;
      if (ctx == null) return _allow();
      final ok = await showDialog<bool>(
        context: ctx,
        barrierDismissible: true,
        builder: (c) => AlertDialog(
          title: const Text('Quit QsoundsXpro?'),
          content: const Text('Playback, the click and any recording will stop.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(c).pop(false), child: const Text('Keep working')),
            FilledButton(onPressed: () => Navigator.of(c).pop(true), child: const Text('Quit')),
          ],
        ),
      );
      if (ok == true) return _allow();
      CrashLog.note('Quit cancelled');
      return false;
    } catch (e, s) {
      CrashLog.error(e, s, where: 'quit dialog');
      return false;
    } finally {
      _asking = false;
    }
  }

  static Future<bool> _allow() async {
    _allowed = true;
    try {
      await beforeQuit?.call();
    } catch (e, s) {
      CrashLog.error(e, s, where: 'before quit');
    }
    CrashLog.cleanExit();
    return true;
  }

  static void install() {
    _listener ??= AppLifecycleListener(
      onExitRequested: () async => await confirm(why: 'system') ? AppExitResponse.exit : AppExitResponse.cancel,
    );
  }
}
