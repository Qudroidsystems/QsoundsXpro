import 'dart:math';

/// Microtuning from Scala scale files (.scl), the format most tunings are shared in.
///
/// The scale starts at middle C (MIDI 60, 261.63 Hz in equal temperament) and repeats at its last
/// degree (usually the octave), up and down the keyboard: one key per scale degree.
class Tuning {
  Tuning._();

  /// The name and 128 frequencies of the scale in [scl]. Throws a readable message if it is not
  /// a Scala file.
  static (String, List<double>) fromScala(String scl, {double middleC = 261.6255653}) {
    final lines = scl.split(RegExp(r'\r?\n')).where((l) => !l.trimLeft().startsWith('!')).toList();
    if (lines.length < 2) throw 'This is not a Scala tuning (.scl) file.';
    final name = lines[0].trim().isEmpty ? 'Tuning' : lines[0].trim();
    final count = int.tryParse(lines[1].trim().split(RegExp(r'\s+')).first);
    if (count == null || count < 1 || count > 128) throw 'This Scala file has no number of notes.';
    final cents = <double>[];
    for (final raw in lines.skip(2)) {
      final t = raw.trim().split(RegExp(r'\s+')).first;
      if (t.isEmpty) continue;
      cents.add(_cents(t));
      if (cents.length == count) break;
    }
    if (cents.length < count) throw 'This Scala file lists ${cents.length} of its $count notes.';
    final period = cents.last;
    if (period <= 0) throw 'This Scala file does not repeat upwards.';
    return (name, [
      for (var n = 0; n < 128; n++) _hz(n, cents, period, middleC),
    ]);
  }

  static double _hz(int note, List<double> cents, double period, double middleC) {
    final size = cents.length;
    final steps = note - 60;
    final rounds = (steps / size).floor();
    final degree = steps - rounds * size;
    final c = rounds * period + (degree == 0 ? 0 : cents[degree - 1]);
    return middleC * pow(2, c / 1200).toDouble();
  }

  /// A pitch line: cents if it has a dot ("701.955"), otherwise a ratio ("3/2" or "2").
  static double _cents(String t) {
    if (t.contains('.')) {
      final c = double.tryParse(t);
      if (c == null) throw 'Not a pitch: $t';
      return c;
    }
    final parts = t.split('/');
    final a = double.tryParse(parts[0]), b = parts.length > 1 ? double.tryParse(parts[1]) : 1.0;
    if (a == null || b == null || a <= 0 || b <= 0) throw 'Not a pitch: $t';
    return 1200 * log(a / b) / ln2;
  }

  /// Equal temperament, A4 = [a4].
  static List<double> equal({double a4 = 440}) => [for (var n = 0; n < 128; n++) a4 * pow(2, (n - 69) / 12).toDouble()];
}
