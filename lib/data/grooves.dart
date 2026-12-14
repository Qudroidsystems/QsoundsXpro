import 'dart:convert';

import '../audio/pattern.dart';

/// A groove from the library: a pattern with notes on how to play it.
class Groove {
  const Groove({
    required this.slug,
    required this.name,
    required this.genre,
    required this.difficulty,
    required this.bpm,
    required this.bpmMin,
    required this.bpmMax,
    required this.notes,
    required this.patternJson,
    this.builtIn = true,
  });

  final String slug;
  final String name;
  final String genre;

  /// beginner | intermediate | advanced
  final String difficulty;
  final double bpm;
  final double bpmMin;
  final double bpmMax;
  final String notes;
  final Map<String, dynamic> patternJson;

  /// Shipped with the app (works offline) rather than downloaded from the library.
  final bool builtIn;

  /// A fresh, editable copy of the groove's pattern.
  DrumPattern toPattern() => DrumPattern.fromJson({...patternJson, 'id': DrumPattern.newId(), 'name': name});

  factory Groove.fromJson(Map<String, dynamic> j, {bool builtIn = false}) => Groove(
        slug: j['slug'] as String,
        name: j['name'] as String? ?? '',
        genre: j['genre'] as String? ?? '',
        difficulty: j['difficulty'] as String? ?? 'beginner',
        bpm: ((j['bpm'] as num?) ?? 100).toDouble(),
        bpmMin: ((j['bpm_min'] as num?) ?? 60).toDouble(),
        bpmMax: ((j['bpm_max'] as num?) ?? 160).toDouble(),
        notes: j['notes'] as String? ?? '',
        patternJson: Map<String, dynamic>.from(j['pattern'] as Map),
        builtIn: builtIn,
      );
}

/// The grooves that ship with the app, so the library works offline from the first start.
/// The same list seeds the server's library (database/seeders/data/grooves.json).
class StarterGrooves {
  StarterGrooves._();

  static final List<Groove> all = [
    for (final j in jsonDecode(_json) as List) Groove.fromJson(Map<String, dynamic>.from(j as Map), builtIn: true),
  ];

  static List<String> get genres => {for (final g in all) g.genre}.toList()..sort();

  static const String _json = r'''[{"slug":"rock-basic","name":"Basic rock beat","genre":"Rock","difficulty":"beginner","bpm":100,"bpm_min":70,"bpm_max":140,"notes":"Hi-hat 8ths, kick on 1 and 3, snare on 2 and 4. Keep the hi-hat even.","pattern":{"name":"Basic rock beat","bpm":100,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Rock","tracks":{"hihat_closed":[[0,96],[2,96],[4,96],[6,96],[8,96],[10,96],[12,96],[14,96]],"snare":[[4,124],[12,124]],"kick":[[0,96],[8,96]]}}},{"slug":"rock-push","name":"Rock with kick pushes","genre":"Rock","difficulty":"beginner","bpm":110,"bpm_min":80,"bpm_max":150,"notes":"Adds kicks on the \"and\" of 3. Lock the kick with the bass player.","pattern":{"name":"Rock with kick pushes","bpm":110,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Rock","tracks":{"hihat_closed":[[0,96],[2,96],[4,96],[6,96],[8,96],[10,96],[12,96],[14,96]],"snare":[[4,124],[12,124]],"kick":[[0,96],[8,96],[10,96]]}}},{"slug":"pop-16ths","name":"Pop 16th-note groove","genre":"Pop","difficulty":"intermediate","bpm":96,"bpm_min":80,"bpm_max":120,"notes":"One-handed 16ths on the hi-hat, accent the quarter notes.","pattern":{"name":"Pop 16th-note groove","bpm":96,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Pop","tracks":{"hihat_closed":[[0,124],[1,96],[2,96],[3,96],[4,124],[5,96],[6,96],[7,96],[8,124],[9,96],[10,96],[11,96],[12,124],[13,96],[14,96],[15,96]],"snare":[[4,124],[12,124]],"kick":[[0,96],[6,96],[10,96]]}}},{"slug":"funk-ghost","name":"Funk with ghost notes","genre":"Funk","difficulty":"intermediate","bpm":98,"bpm_min":80,"bpm_max":115,"notes":"Ghost notes on the snare stay very soft; the backbeat is loud.","pattern":{"name":"Funk with ghost notes","bpm":98,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Funk","tracks":{"hihat_closed":[[0,96],[2,96],[4,96],[6,96],[8,96],[10,96],[12,96],[14,96]],"snare":[[2,38],[4,124],[7,38],[9,38],[12,124],[15,38]],"kick":[[0,96],[3,96],[10,96]]}}},{"slug":"afrobeat-1","name":"Afrobeat groove","genre":"Afrobeat","difficulty":"intermediate","bpm":112,"bpm_min":100,"bpm_max":125,"notes":"In the spirit of Tony Allen: busy, relaxed, the hi-hat opens on the \"and\" of 4.","pattern":{"name":"Afrobeat groove","bpm":112,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Afrobeat","tracks":{"hihat_closed":[[0,96],[2,96],[4,96],[6,96],[8,96],[10,96],[12,96]],"hihat_open":[[14,96]],"snare":[[4,124],[7,38],[9,38],[12,124],[15,38]],"kick":[[0,96],[6,96],[8,96],[14,96]]}}},{"slug":"highlife-1","name":"Highlife groove","genre":"Highlife","difficulty":"beginner","bpm":120,"bpm_min":105,"bpm_max":135,"notes":"Bright and bouncy: the bell pattern carries the time.","pattern":{"name":"Highlife groove","bpm":120,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Highlife","tracks":{"cowbell":[[0,96],[2,96],[5,96],[7,96],[9,96],[12,96],[14,96]],"snare":[[4,96],[12,96]],"kick":[[0,96],[3,96],[8,96],[11,96]],"shaker":[[0,96],[1,96],[2,96],[3,96],[4,96],[5,96],[6,96],[7,96],[8,96],[9,96],[10,96],[11,96],[12,96],[13,96],[14,96],[15,96]]}}},{"slug":"juju-1","name":"Jùjú groove","genre":"Jùjú","difficulty":"intermediate","bpm":104,"bpm_min":90,"bpm_max":118,"notes":"Talking drum answers between the beats; keep the kick light.","pattern":{"name":"Jùjú groove","bpm":104,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Jùjú","tracks":{"hihat_closed":[[0,96],[2,96],[4,96],[6,96],[8,96],[10,96],[12,96],[14,96]],"talking_drum":[[3,96],[6,96],[11,96],[13,96]],"snare":[[4,96],[12,96]],"kick":[[0,96],[8,96]]}}},{"slug":"fuji-1","name":"Fuji groove","genre":"Fuji","difficulty":"intermediate","bpm":118,"bpm_min":105,"bpm_max":130,"notes":"Driving percussion; conga and talking drum lock together.","pattern":{"name":"Fuji groove","bpm":118,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Fuji","tracks":{"conga":[[0,96],[2,96],[3,96],[5,96],[7,96],[8,96],[10,96],[11,96],[13,96],[15,96]],"talking_drum":[[2,96],[6,96],[10,96],[14,96]],"shaker":[[0,96],[1,96],[2,96],[3,96],[4,96],[5,96],[6,96],[7,96],[8,96],[9,96],[10,96],[11,96],[12,96],[13,96],[14,96],[15,96]],"kick":[[0,96],[4,96],[8,96],[12,96]]}}},{"slug":"amapiano-1","name":"Amapiano groove","genre":"Amapiano","difficulty":"beginner","bpm":112,"bpm_min":108,"bpm_max":116,"notes":"Shaker 16ths, the log-drum line is played on the floor tom here.","pattern":{"name":"Amapiano groove","bpm":112,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Amapiano","tracks":{"shaker":[[0,96],[1,38],[2,96],[3,38],[4,96],[5,38],[6,96],[7,38],[8,96],[9,38],[10,96],[11,38],[12,96],[13,38],[14,96],[15,38]],"clap":[[4,96],[12,96]],"kick":[[0,96],[4,96],[8,96],[12,96]],"tom_floor":[[6,96],[9,96],[14,96]]}}},{"slug":"reggae-one-drop","name":"Reggae one drop","genre":"Reggae","difficulty":"beginner","bpm":76,"bpm_min":65,"bpm_max":90,"notes":"Kick and side-stick together on beat 3 only. Lots of space.","pattern":{"name":"Reggae one drop","bpm":76,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0.33,"kit":"studio","genre":"Reggae","tracks":{"hihat_closed":[[0,96],[2,96],[4,96],[6,96],[8,96],[10,96],[12,96],[14,96]],"side_stick":[[8,124]],"kick":[[8,96]]}}},{"slug":"rnb-1","name":"R&B groove","genre":"R&B","difficulty":"intermediate","bpm":88,"bpm_min":70,"bpm_max":100,"notes":"Laid back: swing the 16ths a little and keep the snare late.","pattern":{"name":"R&B groove","bpm":88,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0.2,"kit":"studio","genre":"R&B","tracks":{"hihat_closed":[[0,96],[2,96],[4,96],[6,96],[8,96],[10,96],[12,96],[14,96]],"snare":[[4,124],[12,124],[15,38]],"kick":[[0,96],[3,96],[9,96],[10,96]]}}},{"slug":"disco-1","name":"Disco / four on the floor","genre":"Pop","difficulty":"beginner","bpm":120,"bpm_min":110,"bpm_max":128,"notes":"Kick on every beat, open hi-hat on every \"and\".","pattern":{"name":"Disco / four on the floor","bpm":120,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Pop","tracks":{"hihat_closed":[[0,96],[4,96],[8,96],[12,96]],"hihat_open":[[2,96],[6,96],[10,96],[14,96]],"snare":[[4,124],[12,124]],"kick":[[0,96],[4,96],[8,96],[12,96]]}}},{"slug":"gospel-12-8","name":"Gospel 12/8 shuffle","genre":"Gospel","difficulty":"intermediate","bpm":72,"bpm_min":58,"bpm_max":90,"notes":"The praise-and-worship 12/8: ride on every 8th, snare on beats 2 and 4.","pattern":{"name":"Gospel 12/8 shuffle","bpm":72,"beats_per_bar":4,"beat_unit":8,"steps_per_beat":3,"bars":1,"swing":0,"kit":"studio","genre":"Gospel","tracks":{"ride":[[0,96],[1,96],[2,96],[3,96],[4,96],[5,96],[6,96],[7,96],[8,96],[9,96],[10,96],[11,96]],"snare":[[3,124],[9,124]],"kick":[[0,96],[6,96],[8,96]]}}},{"slug":"gospel-praise","name":"Praise groove (fast)","genre":"Gospel","difficulty":"advanced","bpm":132,"bpm_min":118,"bpm_max":150,"notes":"Up-tempo praise: hi-hat 16ths with an open hat lift on the \"and\" of 4.","pattern":{"name":"Praise groove (fast)","bpm":132,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Gospel","tracks":{"hihat_closed":[[0,96],[1,96],[2,96],[3,96],[4,96],[5,96],[6,96],[7,96],[8,96],[9,96],[10,96],[11,96],[12,96],[13,96]],"hihat_open":[[14,96]],"snare":[[4,124],[7,38],[12,124],[14,38]],"kick":[[0,96],[2,96],[6,96],[8,96],[10,96],[14,96]]}}},{"slug":"jazz-swing","name":"Jazz swing ride","genre":"Jazz","difficulty":"intermediate","bpm":140,"bpm_min":100,"bpm_max":220,"notes":"Ride \"ding, ding-a ding\", hi-hat foot on 2 and 4, feather the kick.","pattern":{"name":"Jazz swing ride","bpm":140,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":3,"bars":1,"swing":0,"kit":"studio","genre":"Jazz","tracks":{"ride":[[0,96],[3,96],[5,96],[6,96],[9,96],[11,96]],"hihat_pedal":[[3,96],[9,96]],"kick":[[0,38],[3,38],[6,38],[9,38]]}}},{"slug":"6-8-ballad","name":"6/8 ballad","genre":"Pop","difficulty":"beginner","bpm":60,"bpm_min":50,"bpm_max":72,"notes":"Two felt beats per bar: kick on 1, snare on 4 of the six.","pattern":{"name":"6/8 ballad","bpm":60,"beats_per_bar":2,"beat_unit":8,"steps_per_beat":3,"bars":1,"swing":0,"kit":"studio","genre":"Pop","tracks":{"hihat_closed":[[0,96],[1,96],[2,96],[3,96],[4,96],[5,96]],"snare":[[3,124]],"kick":[[0,96]]}}},{"slug":"rudiment-paradiddle","name":"Single paradiddle (RLRR LRLL)","genre":"Rudiments","difficulty":"beginner","bpm":80,"bpm_min":60,"bpm_max":140,"notes":"Play on the snare with an accent on each first note: RLRR LRLL.","pattern":{"name":"Single paradiddle (RLRR LRLL)","bpm":80,"beats_per_bar":4,"beat_unit":4,"steps_per_beat":4,"bars":1,"swing":0,"kit":"studio","genre":"Rudiments","tracks":{"snare":[[0,124],[1,96],[2,96],[3,96],[4,124],[5,96],[6,96],[7,96],[8,124],[9,96],[10,96],[11,96],[12,124],[13,96],[14,96],[15,96]]}}}]''';
}
