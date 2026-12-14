import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// A small diary of what the console did, so a sudden quit can be traced.
///
/// - Every Dart error (in widgets, timers, futures) is written here instead of being lost.
/// - Each click is noted with the words under the pointer ("click Start transcribing").
/// - A flag file marks a running session; if it is still there at the next start, the app
///   closed unexpectedly, and the console says so.
/// - On a Mac, the native side (AppDelegate.swift) writes crashes from plugins to native-crash.log
///   in the same folder.
///
/// The folder: ~/Library/Logs/QsoundsXpro on a Mac, ~/.qsoundsxpro/logs elsewhere (desktop);
/// the app's support folder on phones and tablets.
class CrashLog {
  CrashLog._();

  static Directory? _dir;
  static File? _log;

  /// Set at start when the last session did not end normally: when it started and what it did last.
  static String? lastCrash;

  static String get folder => _dir?.path ?? '';
  static File? get file => _log;

  static Directory _folder() {
    final home = Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'] ?? Directory.systemTemp.path;
    if (Platform.isMacOS) return Directory('$home/Library/Logs/QsoundsXpro');
    return Directory('$home${Platform.pathSeparator}.qsoundsxpro${Platform.pathSeparator}logs');
  }

  /// [folder]: where to keep the log on phones and tablets (the app's support folder); desktop uses [_folder].
  static Future<void> init({String role = 'app', Directory? folder}) async {
    try {
      final d = (folder ?? _folder())..createSync(recursive: true);
      _dir = d;
      final log = File('${d.path}/qsoundsxpro.log');
      if (log.existsSync() && log.lengthSync() > 2 * 1024 * 1024) {
        log.renameSync('${d.path}/qsoundsxpro.old.log');
      }
      _log = log;
      final flag = File('${d.path}/running-$role.flag');
      if (role == 'app' && flag.existsSync()) {
        lastCrash = _describeLastCrash(flag.readAsStringSync());
        note('The last session ended unexpectedly.');
      }
      if (role == 'app') flag.writeAsStringSync(DateTime.now().toIso8601String());
      note('Start ($role), pid $pid, ${Platform.operatingSystem} ${Platform.operatingSystemVersion}');
    } catch (_) {}
  }

  static String _describeLastCrash(String started) {
    final lines = <String>[];
    try {
      final all = _log?.existsSync() == true ? _log!.readAsLinesSync() : <String>[];
      lines.addAll(all.length > 12 ? all.sublist(all.length - 12) : all);
    } catch (_) {}
    final native = File('${_dir!.path}/native-crash.log');
    String? nativeLine;
    try {
      if (native.existsSync()) {
        final when = DateTime.tryParse(started);
        if (when == null || native.lastModifiedSync().isAfter(when)) {
          nativeLine = native.readAsLinesSync().firstWhere((l) => l.contains('Reason') || l.contains('Name'), orElse: () => '');
        }
      }
    } catch (_) {}
    final lastClick = lines.lastWhere((l) => l.contains(' click '), orElse: () => '');
    return [
      if (lastClick.isNotEmpty) 'Last click: ${lastClick.split(' click ').last}',
      if (nativeLine != null && nativeLine.isNotEmpty) nativeLine.trim(),
    ].join('\n');
  }

  /// One line in the diary.
  static void note(String message) {
    final f = _log;
    if (f == null) return;
    try {
      f.writeAsStringSync('${DateTime.now().toIso8601String()} $message\n', mode: FileMode.append, flush: true);
    } catch (_) {}
  }

  static void error(Object e, StackTrace? stack, {String where = ''}) {
    final top = (stack?.toString() ?? '').split('\n').where((l) => l.trim().isNotEmpty).take(8).join('\n    ');
    note('ERROR${where.isEmpty ? '' : ' ($where)'}: $e\n    $top');
  }

  /// A normal quit: the next start will not report a crash.
  static void cleanExit({String role = 'app'}) {
    note('Quit ($role)');
    try {
      File('${_dir!.path}/running-$role.flag').deleteSync();
    } catch (_) {}
  }

  /// Catches every Dart error and notes every click.
  static void install() {
    final previous = FlutterError.onError;
    FlutterError.onError = (details) {
      error(_withPlace(details), details.stack, where: details.library ?? 'flutter');
      previous?.call(details);
    };
    PlatformDispatcher.instance.onError = (e, s) {
      error(e, s, where: 'async');
      return true; // handled: keep running
    };
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
  }

  /// The error plus which widget caused it, so a layout error in the log says where it is.
  static Object _withPlace(FlutterErrorDetails details) {
    try {
      final lines = details.toString().split('\n');
      final place = <String>[];
      for (var i = 0; i < lines.length; i++) {
        final l = lines[i].trim();
        if (l.startsWith('The relevant error-causing widget was')) {
          // The widget's name, then usually "Name:file:///…dart:LINE:COL" on the next line: keep the one with the file.
          final next = lines.skip(i + 1).take(3).map((x) => x.trim()).where((x) => x.isNotEmpty).toList();
          final withFile = next.where((x) => x.contains('file://'));
          if (next.isNotEmpty) place.add('at ${withFile.isNotEmpty ? withFile.first : next.first}');
        }
        if (l.startsWith('creator:')) place.add(l + (i + 1 < lines.length ? ' ${lines[i + 1].trim()}' : ''));
      }
      if (place.isEmpty) return details.exception;
      return '${details.exception}\n    ${place.join('\n    ')}';
    } catch (_) {
      return details.exception;
    }
  }

  static void _onPointer(PointerEvent e) {
    if (e is! PointerDownEvent) return;
    note(' click ${_labelAt(e.position, e.viewId)} at ${e.position.dx.round()},${e.position.dy.round()}');
  }

  /// The words nearest the pointer (the button's label), so the diary says what was clicked.
  static String _labelAt(Offset at, int viewId) {
    try {
      final result = HitTestResult();
      WidgetsBinding.instance.hitTestInView(result, at, viewId);
      // From the innermost thing hit outwards: the first small box that holds some words.
      for (final entry in result.path) {
        final t = entry.target;
        if (t is! RenderBox || !t.hasSize) continue;
        if (t.size.width > 420 || t.size.height > 120) break;
        final found = _words(t);
        if (found != null) return '"$found"';
      }
    } catch (_) {}
    return '(no label)';
  }

  static String? _words(RenderObject o) {
    if (o is RenderParagraph) {
      final s = o.text.toPlainText().trim();
      // Icons are drawn as one private-use character: skip those.
      final words = s.runes.where((r) => r < 0xE000 || (r > 0xF8FF && r < 0xF0000)).length;
      if (words > 0) return s.length > 40 ? s.substring(0, 40) : s;
      return null;
    }
    String? hit;
    o.visitChildren((c) => hit ??= _words(c));
    return hit;
  }
}
