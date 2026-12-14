import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/music_player.dart';
import '../../controllers/nav.dart';
import '../../data/music_track.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import 'music_widgets.dart';
import 'now_playing.dart';

/// A slim bar with the song playing, shown under the other sections so the music can be paused
/// or skipped from anywhere. Tapping it opens the music player (or Now Playing on a phone).
///
/// Hidden while nothing is queued, and in the music section itself unless [always].
class MusicMiniBar extends StatelessWidget {
  const MusicMiniBar({super.key, this.always = false});

  final bool always;

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<MusicPlayer>()) return const SizedBox.shrink();
    final mp = MusicPlayer.to;
    return Obx(() {
      final t = mp.current;
      final show = t != null && (always || Nav.tab.value != Nav.music);
      return AnimatedSize(
        duration: QsMotion.d(220),
        curve: QsMotion.curve,
        child: !show
            ? const SizedBox(width: double.infinity)
            : _bar(context, mp, t),
      );
    });
  }

  Widget _bar(BuildContext context, MusicPlayer mp, MusicTrack t) {
    final narrow = MediaQuery.sizeOf(context).width < 720;
    final total = mp.length.value.inMilliseconds;
    final share = total <= 0 ? 0.0 : (mp.position.value.inMilliseconds / total).clamp(0.0, 1.0);
    return Material(
      color: Qs.panel,
      child: InkWell(
        onTap: () => always || narrow ? openNowPlaying(context) : Nav.go(Nav.music),
        child: Container(
          height: 56,
          decoration: BoxDecoration(border: Border(top: BorderSide(color: Qs.line))),
          child: Stack(children: [
            Positioned(left: 0, right: 0, top: 0, child: LinearProgressIndicator(value: share, minHeight: 2, backgroundColor: Colors.transparent, color: Qs.purple)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(children: [
                CoverArt(track: t, size: 38, radius: 5),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                    Text(t.artistOrUnknown, maxLines: 1, overflow: TextOverflow.ellipsis, style: Qs.small),
                  ]),
                ),
                if (!narrow) ...[
                  Text('${musicTime(mp.position.value)} / ${musicTime(mp.length.value)}', style: TextStyle(color: Qs.muted, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
                  const SizedBox(width: 16),
                ],
                const MusicTransport(compact: true),
                if (!narrow) ...[
                  const SizedBox(width: 12),
                  Icon(Icons.volume_up_rounded, size: 17, color: Qs.muted),
                  QsSlider(width: 110, value: mp.volume.value, onChanged: mp.setVolume),
                ],
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}
