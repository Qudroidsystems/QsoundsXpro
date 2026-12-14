import 'dart:math';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../audio/drum_voice.dart';
import '../audio/pattern.dart';
import '../audio/renderer.dart';
import '../audio/synth_kit.dart' show DrumKit;
import 'player.dart';
import 'sequencer.dart';

/// A part of the song: a name (Intro, Build, Drop…), how many bars, and which pattern of the
/// sequencer's bank plays in it.
class Section {
  Section({required this.name, required this.bars, required this.slot});

  String name;
  int bars;
  int slot;

  Map<String, dynamic> toJson() => {'name': name, 'bars': bars, 'slot': slot};

  factory Section.fromJson(Map j) => Section(name: '${j['name'] ?? 'Section'}', bars: (j['bars'] as num?)?.toInt() ?? 8, slot: (j['slot'] as num?)?.toInt() ?? 0);
}

/// One mixer channel: a kit piece's level, drive (saturation), mute and solo across the song.
class Channel {
  Channel({this.volume = 0.8, this.drive = 0, this.muted = false, this.solo = false});

  double volume;
  double drive;
  bool muted;
  bool solo;

  Map<String, dynamic> toJson() => {'volume': volume, 'drive': drive, 'muted': muted, 'solo': solo};

  factory Channel.fromJson(Map j) => Channel(
        volume: ((j['volume'] as num?) ?? 0.8).toDouble(),
        drive: ((j['drive'] as num?) ?? 0).toDouble(),
        muted: j['muted'] == true,
        solo: j['solo'] == true,
      );
}

/// The studio: an arrangement of the sequencer's bank patterns into a song, with a mixer.
///
/// The whole song is rendered to one buffer (every hit on its exact sample, as in the sequencer)
/// and played by the audio engine; mixer changes render again and swap in at the same point.
class Studio extends GetxService {
  static Studio get to => Get.find();

  final _box = GetStorage();

  final RxList<Section> sections = <Section>[].obs;
  final RxMap<DrumVoice, Channel> channels = <DrumVoice, Channel>{}.obs;
  final RxDouble bpm = 124.0.obs;
  final RxDouble masterVolume = 0.85.obs;
  final RxDouble masterDrive = 0.0.obs;

  /// The selected section (inspector), or null.
  final RxnInt selected = RxnInt();

  /// Bumped on every change, for redrawing.
  final RxInt version = 0.obs;

  /// Steps per bar used for the song's timeline (the playhead and meters).
  static const timelineStepsPerBar = 16;

  static const sectionNames = ['Intro', 'Verse', 'Build', 'Drop', 'Chorus', 'Break', 'Bridge', 'Outro'];

  Player get _player => Player.to;
  bool get playing => _player.kind.value == PlayKind.song && _player.isPlaying;

  Future<Studio> start() async {
    final j = _box.read<Map>('studio_song');
    if (j != null) {
      bpm.value = ((j['bpm'] as num?) ?? 124).toDouble();
      sections.assignAll([for (final s in (j['sections'] as List? ?? const [])) Section.fromJson(s as Map)]);
      final ch = j['channels'];
      if (ch is Map) {
        ch.forEach((k, v) {
          final voice = DrumVoice.byCode('$k');
          if (voice != null && v is Map) channels[voice] = Channel.fromJson(v);
        });
      }
      masterVolume.value = ((j['master'] as num?) ?? 0.85).toDouble();
      masterDrive.value = ((j['master_drive'] as num?) ?? 0).toDouble();
    }
    if (sections.isEmpty) {
      sections.assignAll([
        Section(name: 'Intro', bars: 8, slot: 0),
        Section(name: 'Build', bars: 8, slot: 0),
        Section(name: 'Drop', bars: 16, slot: 0),
        Section(name: 'Break', bars: 8, slot: 0),
        Section(name: 'Outro', bars: 8, slot: 0),
      ]);
    }
    return this;
  }

  void _save() {
    _box.write('studio_song', {
      'bpm': bpm.value,
      'sections': [for (final s in sections) s.toJson()],
      'channels': {for (final e in channels.entries) e.key.code: e.value.toJson()},
      'master': masterVolume.value,
      'master_drive': masterDrive.value,
    });
  }

  void _changed({bool rerender = true}) {
    _save();
    version.value++;
    if (rerender && playing) _player.songChanged();
  }

  // ------------------------------------------------------------------ arrangement

  int get totalBars => sections.fold(0, (a, s) => a + s.bars);

  /// The bar each section starts on (from 0).
  List<int> get starts {
    final out = <int>[];
    var at = 0;
    for (final s in sections) {
      out.add(at);
      at += s.bars;
    }
    return out;
  }

  /// The pattern in a bank slot (an empty one if the slot is empty).
  DrumPattern patternIn(int slot) {
    final seq = Sequencer.to;
    if (slot == seq.slot.value) return seq.pattern.value;
    final j = slot >= 0 && slot < seq.bank.length ? seq.bank[slot] : null;
    return j == null ? DrumPattern(name: 'Empty', tracks: {}) : DrumPattern.fromJson(j);
  }

  /// Every kit piece used anywhere in the song, in kit order.
  List<DrumVoice> get voices {
    final used = <DrumVoice>{};
    for (final s in sections) {
      used.addAll(patternIn(s.slot).tracks.entries.where((e) => e.value.isNotEmpty).map((e) => e.key));
    }
    return [for (final v in DrumVoice.values) if (used.contains(v)) v];
  }

  Channel channel(DrumVoice v) => channels.putIfAbsent(v, () => Channel());

  void select(int? i) {
    selected.value = i;
    version.value++;
  }

  void addSection() {
    final last = sections.isEmpty ? null : sections.last;
    sections.add(Section(name: sectionNames[sections.length % sectionNames.length], bars: last?.bars ?? 8, slot: last?.slot ?? Sequencer.to.slot.value));
    selected.value = sections.length - 1;
    _changed();
  }

  void removeSection(int i) {
    if (sections.length <= 1) return;
    sections.removeAt(i);
    selected.value = null;
    _changed();
  }

  void moveSection(int i, int by) {
    final j = i + by;
    if (j < 0 || j >= sections.length) return;
    final s = sections.removeAt(i);
    sections.insert(j, s);
    selected.value = j;
    _changed();
  }

  void updateSection(int i, {String? name, int? bars, int? slot}) {
    final s = sections[i];
    if (name != null) s.name = name;
    if (bars != null) s.bars = bars.clamp(1, 64);
    if (slot != null) s.slot = slot;
    sections.refresh();
    _changed();
  }

  void setBpm(double v) {
    bpm.value = v.clamp(40, 250).roundToDouble();
    _changed();
  }

  // ------------------------------------------------------------------ mixer

  void setVolume(DrumVoice v, double x) {
    channel(v).volume = x.clamp(0.0, 1.0);
    _changed();
  }

  void setDrive(DrumVoice v, double x) {
    channel(v).drive = x.clamp(0.0, 1.0);
    _changed();
  }

  void toggleMute(DrumVoice v) {
    channel(v).muted = !channel(v).muted;
    _changed();
  }

  void toggleSolo(DrumVoice v) {
    channel(v).solo = !channel(v).solo;
    _changed();
  }

  void setMaster(double x) {
    masterVolume.value = x.clamp(0.0, 1.0);
    _changed();
  }

  void setMasterDrive(double x) {
    masterDrive.value = x.clamp(0.0, 1.0);
    _changed();
  }

  bool audible(DrumVoice v) {
    final anySolo = channels.values.any((c) => c.solo);
    final c = channel(v);
    return anySolo ? c.solo : !c.muted;
  }

  // ------------------------------------------------------------------ playback

  Future<void> togglePlay() async {
    if (playing) {
      await _player.stop();
    } else {
      await _player.playSong(render, bpm: bpm.value);
    }
  }

  /// The whole song as one buffer.
  RenderedLoop render() {
    final kit = _kitWithDrive(_player.kit.value);
    final rate = kit.sampleRate;
    final samplesPerBar = rate * 60.0 / bpm.value * 4; // bars of four beats on the timeline
    final total = (samplesPerBar * totalBars).round();
    final out = Float32List(max(1, total));
    final volumes = <DrumVoice, double>{for (final v in DrumVoice.values) v: channel(v).volume / 0.8};
    final muted = {for (final v in DrumVoice.values) if (!audible(v)) v};

    var bar = 0;
    for (final s in sections) {
      final p = patternIn(s.slot).copy();
      p.bpm = bpm.value;
      if (p.isEmpty) {
        bar += s.bars;
        continue;
      }
      final loop = PatternRenderer.render(p, kit, RenderOptions(volumes: volumes, muted: muted, masterGain: 1.0));
      final from = (bar * samplesPerBar).round();
      final to = min(out.length, ((bar + s.bars) * samplesPerBar).round());
      // Tile the pattern's loop across the section.
      for (var i = from, k = 0; i < to; i++, k++) {
        out[i] += loop.samples[k % loop.loopSamples];
      }
      bar += s.bars;
    }

    // Master: drive and level, then a soft limit.
    final g = masterVolume.value / 0.85;
    final d = masterDrive.value;
    for (var i = 0; i < out.length; i++) {
      var x = out[i] * g;
      if (d > 0) x = _sat(x, d);
      out[i] = x.abs() < 0.95 ? x : x.sign * (0.95 + 0.05 * _tanh((x.abs() - 0.95) / 0.05));
    }

    return RenderedLoop(
      samples: out,
      sampleRate: rate,
      countInSamples: 0,
      loopSamples: out.length,
      totalSteps: max(1, totalBars * timelineStepsPerBar),
      stepsPerBeat: 4,
      bpm: bpm.value,
    );
  }

  final Map<(Float32List, double), Float32List> _driven = {};

  /// The kit with each channel's drive applied to its sound (cached).
  DrumKit _kitWithDrive(DrumKit k) {
    final samples = <DrumVoice, Float32List>{};
    k.samples.forEach((v, s) {
      final d = channel(v).drive;
      if (d <= 0.001) {
        samples[v] = s;
        return;
      }
      final key = (s, (d * 100).roundToDouble() / 100);
      samples[v] = _driven.putIfAbsent(key, () => Float32List.fromList([for (final x in s) _sat(x, d)]));
    });
    if (_driven.length > 120) _driven.clear();
    return DrumKit(k.id, k.name, k.sampleRate, samples, gains: k.gains);
  }

  /// Saturation: louder and rounder as [d] goes up, same peak level.
  static double _sat(double x, double d) {
    final drive = 1 + d * 8;
    return _tanh(x * drive) / _tanh(drive);
  }

  static double _tanh(double x) {
    if (x > 10) return 1;
    if (x < -10) return -1;
    final e = exp(2 * x);
    return (e - 1) / (e + 1);
  }

  /// Where the playhead is: bar (from 0) and 16th within it, or null when not playing the song.
  (int, int)? position(int? step) => step == null ? null : (step ~/ timelineStepsPerBar, step % timelineStepsPerBar);

  /// Level 0–1 a channel's meter shows at a timeline step: the hit playing there, if any.
  double hitLevel(DrumVoice v, int step) {
    if (!audible(v)) return 0;
    final bar = step ~/ timelineStepsPerBar;
    final st = starts;
    for (var i = 0; i < sections.length; i++) {
      if (bar >= st[i] && bar < st[i] + sections[i].bars) {
        final p = patternIn(sections[i].slot);
        final barInPattern = (bar - st[i]) % max(1, p.bars);
        // Map the 16th on the timeline to the pattern's own grid.
        final pos = (step % timelineStepsPerBar) / timelineStepsPerBar * p.stepsPerBar;
        // FIX: force an int; one of the operands was widening to num.
        final int s = (barInPattern * p.stepsPerBar + pos.floor()).toInt();
        if ((pos - pos.floor()).abs() > 0.01) return 0;
        final vel = p.hit(v, s);
        return vel == null ? 0 : (vel / 127) * channel(v).volume / 0.8;
      }
    }
    return 0;
  }
}