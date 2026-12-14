import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';

/// A file the user chose: its name and contents.
class ChosenFile {
  const ChosenFile(this.name, this.bytes);

  final String name;
  final Uint8List bytes;

  String get extension => name.contains('.') ? name.split('.').last.toLowerCase() : '';
}

/// Opens the computer's "choose a file" window.
///
/// On a Mac it uses the system's own Open dialog (through AppleScript), which always appears;
/// on Windows and Linux it uses the file_picker package.
class FileChooser {
  FileChooser._();

  /// [extensions] without dots, e.g. ['pdf'] or ['jpg', 'jpeg', 'png'].
  /// Returns null if the user cancels.
  static Future<ChosenFile?> pick({required List<String> extensions, required String prompt}) async {
    if (Platform.isMacOS) {
      final paths = await _pickMacPaths(extensions, prompt, multiple: false);
      if (paths.isEmpty) return null;
      return ChosenFile(paths.first.split('/').last, await File(paths.first).readAsBytes());
    }
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: extensions);
    if (f == null) return null;
    return ChosenFile(f.name, await f.readAsBytes());
  }

  /// Paths of one or more files on the computer (videos can be large, so they are not read here).
  /// On Windows / Linux one file is chosen and copied to a temporary folder first.
  static Future<List<String>> pickPaths({required List<String> extensions, required String prompt, bool multiple = true}) async {
    if (Platform.isMacOS) return _pickMacPaths(extensions, prompt, multiple: multiple);
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: extensions);
    if (f == null) return const [];
    final dir = await Directory.systemTemp.createTemp('qsounds_pick_');
    final safe = f.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
    final copy = File('${dir.path}${Platform.pathSeparator}$safe');
    await copy.writeAsBytes(await f.readAsBytes(), flush: true);
    return [copy.path];
  }

  /// Audio files a user can pick.
  static const audioExtensions = ['wav', 'mp3', 'aif', 'aiff', 'flac', 'ogg', 'm4a', 'aac'];

  /// A folder on the computer (desktop), or null when cancelled.
  static Future<String?> pickFolder({required String prompt}) async {
    final safe = prompt.replaceAll('"', "'");
    ProcessResult r;
    if (Platform.isMacOS) {
      r = await Process.run('/usr/bin/osascript', ['-e', 'POSIX path of (choose folder with prompt "$safe")']);
      if (r.exitCode != 0) {
        if ('${r.stderr}'.contains('-128')) return null;
        throw Exception('The folder window could not open: ${'${r.stderr}'.trim()}');
      }
    } else if (Platform.isWindows) {
      r = await Process.run('powershell', [
        '-NoProfile',
        '-Command',
        'Add-Type -AssemblyName System.Windows.Forms; \$d = New-Object System.Windows.Forms.FolderBrowserDialog; \$d.Description = "$safe"; if (\$d.ShowDialog() -eq "OK") { \$d.SelectedPath }',
      ]);
    } else {
      r = await Process.run('zenity', ['--file-selection', '--directory', '--title=$safe']);
    }
    final path = '${r.stdout}'.trim();
    if (path.isEmpty) return null;
    return path.length > 1 && path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  }

  static Future<List<String>> _pickMacPaths(List<String> extensions, String prompt, {required bool multiple}) async {
    final types = extensions.map((e) => '"${e.replaceAll('"', '')}"').join(', ');
    final safePrompt = prompt.replaceAll('"', "'");
    final lines = [
      'set fs to (choose file with prompt "$safePrompt" of type {$types}${multiple ? ' with multiple selections allowed' : ''})',
      if (!multiple) 'set fs to {fs}',
      'set out to ""',
      'repeat with f in fs',
      'set out to out & (POSIX path of f) & linefeed',
      'end repeat',
      'return out',
    ];
    final r = await Process.run('/usr/bin/osascript', [for (final l in lines) ...['-e', l]]);
    if (r.exitCode != 0) {
      final err = '${r.stderr}';
      if (err.contains('-128')) return const []; // the user pressed Cancel
      throw Exception('The file window could not open: ${err.trim()}');
    }
    return '${r.stdout}'.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  }

  /// Opens the computer's Save window with [name] filled in, and writes [bytes] where the user
  /// chose. Returns the path, or null when cancelled.
  static Future<String?> save({required String name, required Uint8List bytes, required String prompt, String mime = 'application/octet-stream'}) async {
    if (Platform.isMacOS) {
      final safeName = name.replaceAll('"', "'");
      final safePrompt = prompt.replaceAll('"', "'");
      final r = await Process.run('/usr/bin/osascript', [
        '-e',
        'POSIX path of (choose file name with prompt "$safePrompt" default name "$safeName" default location (path to documents folder))',
      ]);
      if (r.exitCode != 0) {
        if ('${r.stderr}'.contains('-128')) return null; // Cancel
        throw Exception('The save window could not open: ${'${r.stderr}'.trim()}');
      }
      var path = '${r.stdout}'.trim();
      if (path.isEmpty) return null;
      final ext = name.contains('.') ? name.substring(name.lastIndexOf('.')) : '';
      if (ext.isNotEmpty && !path.toLowerCase().endsWith(ext.toLowerCase())) path = '$path$ext';
      await File(path).writeAsBytes(bytes, flush: true);
      return path;
    }
    final uri = await FilePicker.saveFile(fileName: name, bytes: bytes, mimeType: mime, dialogTitle: prompt);
    if (uri == null) return null;
    if (uri.scheme == 'file') {
      final f = File.fromUri(uri);
      // Some platforms only return the path: make sure the file holds the bytes.
      if (!f.existsSync() || f.lengthSync() == 0) await f.writeAsBytes(bytes, flush: true);
      return f.path;
    }
    return uri.toString();
  }
}
