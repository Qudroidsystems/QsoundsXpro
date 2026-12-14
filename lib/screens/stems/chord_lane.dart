import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/stem_player.dart';
import '../../data/song.dart';
import '../../services/stems_service.dart';
import '../../ui/tokens.dart';
import '../../ui/toast.dart';
import '../../ui/widgets.dart';

/// Chord ID in the Stems view: the chord playing now (big) and the next one, over a lane of the
/// song's chords lined up with the waveforms. Tap a chord to jump to it.
class ChordLane extends StatelessWidget {
  const ChordLane({super.key, required this.song, required this.viewStart, required this.viewEnd});

  final Song song;
  final double viewStart;
  final double viewEnd;

  @override
  Widget build(BuildContext context) {
    final sp = StemPlayer.to;
    final svc = StemsService.to;
    return Obx(() {
      svc.songs.length;
      final finding = svc.findingChords.contains(song.id);
      final total = sp.length.value.inMilliseconds;
      final share = total == 0 ? 0.0 : sp.position.value.inMilliseconds / total;
      if (song.chords.isEmpty) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
          child: Row(children: [
            Icon(Icons.music_note, size: 15, color: Qs.faint),
            const SizedBox(width: 8),
            Expanded(child: Text('Chords: not found yet', style: Qs.small)),
            QsButton(
              finding ? 'Finding chords…' : 'Find the chords',
              icon: Icons.auto_awesome,
              height: 28,
              outlined: true,
              onPressed: finding
                  ? null
                  : () async {
                      try {
                        await svc.findChords(song);
                        if (song.chords.isEmpty) QsToast.show('No clear chords were found in this song.', icon: Icons.info_outline, color: Qs.muted);
                      } catch (e) {
                        QsToast.error('The chords could not be found: $e');
                      }
                    },
            ),
          ]),
        );
      }
      final now = song.chordAt(share);
      final idx = now?.$2 ?? _nextIndex(share);
      final next = idx + (now == null ? 0 : 1) < song.chords.length ? song.chords[idx + (now == null ? 0 : 1)] : null;
      return Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Row(children: [
          // Now / next.
          SizedBox(
            width: 118,
            child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
              AnimatedSwitcher(
                duration: QsMotion.d(180),
                transitionBuilder: (c, a) => ScaleTransition(scale: Tween(begin: 0.8, end: 1.0).animate(a), child: FadeTransition(opacity: a, child: c)),
                child: Text(now?.$1.name ?? '–',
                    key: ValueKey('${now?.$2}'), style: TextStyle(color: Qs.text, fontSize: 26, fontWeight: FontWeight.w800, height: 1)),
              ),
              const SizedBox(width: 8),
              if (next != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 2),
                  child: Text('→ ${next.name}', style: TextStyle(color: Qs.muted, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ),
            ]),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SizedBox(
              height: 26,
              child: LayoutBuilder(builder: (context, box) {
                final secs = song.durationMs / 1000;
                final span = viewEnd - viewStart;
                if (secs <= 0 || span <= 0) return const SizedBox.shrink();
                double x(double t) => ((t / secs - viewStart) / span) * box.maxWidth;
                return Stack(clipBehavior: Clip.hardEdge, children: [
                  for (var i = 0; i < song.chords.length; i++)
                    if (x(song.chords[i].end) > 0 && x(song.chords[i].start) < box.maxWidth)
                      Positioned(
                        left: x(song.chords[i].start),
                        width: (x(song.chords[i].end) - x(song.chords[i].start)).clamp(2.0, double.infinity),
                        top: 0,
                        bottom: 0,
                        child: GestureDetector(
                          onTap: () => sp.seekTo(song.chords[i].start / secs),
                          child: AnimatedContainer(
                            duration: QsMotion.d(160),
                            margin: const EdgeInsets.only(right: 1),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            alignment: Alignment.centerLeft,
                            decoration: BoxDecoration(
                              color: now?.$2 == i ? Qs.purple.withValues(alpha: 0.45) : _tint(song.chords[i].name).withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(3),
                              border: Border.all(color: now?.$2 == i ? Qs.purple : Colors.transparent),
                            ),
                            child: Text(song.chords[i].name,
                                maxLines: 1, overflow: TextOverflow.clip, style: TextStyle(color: Qs.text, fontSize: 11, fontWeight: FontWeight.w600)),
                          ),
                        ),
                      ),
                  // Playhead.
                  if (x(share * secs) >= 0 && x(share * secs) <= box.maxWidth)
                    Positioned(left: x(share * secs), top: 0, bottom: 0, child: Container(width: 1.5, color: Qs.yellow)),
                ]);
              }),
            ),
          ),
        ]),
      );
    });
  }

  int _nextIndex(double share) {
    final t = share * song.durationMs / 1000;
    for (var i = 0; i < song.chords.length; i++) {
      if (song.chords[i].start > t) return i;
    }
    return song.chords.length;
  }

  /// A colour per root note, so repeated chords are easy to spot.
  static Color _tint(String name) {
    const roots = ['C', 'C#', 'D', 'Eb', 'E', 'F', 'F#', 'G', 'Ab', 'A', 'Bb', 'B'];
    final r = name.length > 1 && (name[1] == '#' || name[1] == 'b') ? name.substring(0, 2) : name.substring(0, 1);
    final i = roots.indexOf(r);
    return HSLColor.fromAHSL(1, (i < 0 ? 0 : i) * 30.0, 0.6, 0.55).toColor();
  }
}
