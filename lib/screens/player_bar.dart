import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../audio/audio_engine.dart';
import '../audio/renderer.dart';
import '../audio/sample_player.dart';
import '../audio/stem_player.dart';
import '../controllers/player.dart';
import '../ui/tokens.dart';
import '../ui/waveform.dart';
import '../ui/widgets.dart';

/// The bar along the bottom: what is playing (a sample, a song's stems, a pattern, the
/// metronome or the studio song), its waveform and progress, and the transport.
class PlayerBar extends StatelessWidget {
  const PlayerBar({super.key, this.compact = false});

  final bool compact;

  static RenderedLoop? _peaksFor;
  static List<double> _loopPeaks = const [];

  static List<double> _peaksOf(RenderedLoop? l) {
    if (l == null) return [];
    if (!identical(l, _peaksFor)) {
      _peaksFor = l;
      _loopPeaks = Peaks.of(l.samples, count: 300);
    }
    return _loopPeaks;
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final sp = SamplePlayer.to;
      final stems = StemPlayer.to;
      final player = Player.to;
      final engine = AudioEngine.to;

      String title = 'Nothing playing';
      String sub = 'Pick a groove, a pattern, a song or a sample';
      double? progress;
      List<double> peaks = const [];
      VoidCallback? toggle;
      VoidCallback? stop;
      bool playing = false;
      String time = '';

      if (sp.playing.value && sp.current.value != null) {
        final s = sp.current.value!;
        title = s.name;
        sub = s.pack;
        final total = sp.length.value.inMicroseconds;
        progress = total == 0 ? null : sp.position.value.inMicroseconds / total;
        playing = true;
        toggle = sp.toggle;
        stop = sp.stop;
        time = '${formatTime(sp.position.value)} / ${formatTime(sp.length.value)}';
      } else if (player.kind.value != null && engine.playing.value) {
        final loop = player.loop;
        title = switch (player.kind.value!) {
          PlayKind.metronome => 'Metronome',
          PlayKind.song => 'Studio song',
          PlayKind.pattern => player.pattern?.name ?? 'Pattern',
        };
        sub = '${player.bpm.value.round()} BPM${player.trainer.value != null ? ' · tempo trainer' : ''}';
        peaks = _peaksOf(loop);
        final step = engine.step.value;
        progress = step == null || loop == null ? null : step / loop.totalSteps;
        playing = true;
        toggle = player.stop;
        stop = player.stop;
        time = engine.countInBeat.value != null ? 'Count-in ${engine.countInBeat.value}' : 'Loop ${engine.loopsDone.value + 1}';
      } else if (stems.song.value != null) {
        final s = stems.song.value!;
        title = s.title;
        sub = '${s.stems.length} stems${s.bpm != null ? ' · ${s.bpm!.round()} BPM' : ''}';
        final total = stems.length.value.inMilliseconds;
        progress = total == 0 ? null : stems.position.value.inMilliseconds / total;
        peaks = s.stems.isEmpty ? [] : s.stems.first.peaks;
        playing = stems.playing.value;
        toggle = stems.toggle;
        stop = stems.stop;
        time = '${formatTime(stems.position.value)} / ${formatTime(stems.length.value)}';
      }

      return Container(
        height: compact ? 64 : 84,
        padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 24),
        decoration: BoxDecoration(color: Qs.panel, border: Border(top: BorderSide(color: Qs.line))),
        child: Row(children: [
          SizedBox(
            width: compact ? 140 : 260,
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontWeight: FontWeight.w700, fontSize: 15)),
              Text(sub, overflow: TextOverflow.ellipsis, style: Qs.small),
            ]),
          ),
          if (!compact) ...[
            SizedBox(width: 12),
            Expanded(flex: 3, child: WaveformView(peaks: peaks, color: Qs.green, height: 46, progress: progress)),
            SizedBox(width: 20),
          ] else
            Spacer(),
          QsIconButton(Icons.stop_rounded, round: true, size: 42, onPressed: stop, color: Qs.raised),
          SizedBox(width: 10),
          QsIconButton(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, round: true, size: 50, iconSize: 26, active: toggle != null, onPressed: toggle),
          if (!compact) ...[
            SizedBox(width: 18),
            SizedBox(width: 150, child: Text(time, style: TextStyle(color: Qs.muted, fontSize: 13, fontFeatures: [FontFeature.tabularFigures()]))),
            Spacer(),
            Icon(Icons.volume_up_outlined, color: Qs.muted, size: 20),
            QsSlider(width: 150, value: engine.masterVolume.value, onChanged: engine.setMasterVolume),
            Text('${(engine.masterVolume.value * 100).round()}%', style: Qs.small),
          ],
        ]),
      );
    });
  }
}
