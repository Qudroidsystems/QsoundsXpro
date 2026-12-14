import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/music_player.dart';
import '../../ui/toast.dart';
import '../../ui/tokens.dart';
import '../../ui/waveform.dart';
import '../../ui/widgets.dart';
import 'music_widgets.dart';

/// Plays or pauses, showing errors (a file that moved or cannot be read).
Future<void> musicToggle() async {
  try {
    await MusicPlayer.to.toggle();
  } catch (e) {
    QsToast.show('Could not play this song: $e', icon: Icons.error_outline, color: Qs.red);
  }
}

Future<void> musicRun(Future<void> Function() f) async {
  try {
    await f();
  } catch (e) {
    QsToast.show('Could not play this song: $e', icon: Icons.error_outline, color: Qs.red);
  }
}

/// The song playing: cover, names, waveform to seek and loop on, the transport, volume and the
/// practice tools (speed and A–B loop).
class NowPlayingPanel extends StatelessWidget {
  const NowPlayingPanel({super.key, this.artSize = 220});

  final double artSize;

  @override
  Widget build(BuildContext context) {
    final mp = MusicPlayer.to;
    return Obx(() {
      final t = mp.current;
      if (t == null) {
        return Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.album_outlined, size: 56, color: Qs.faint),
              const SizedBox(height: 12),
              Text('Nothing playing', style: Qs.title),
              const SizedBox(height: 4),
              Text('Pick a song to start.', style: Qs.small, textAlign: TextAlign.center),
            ]),
          ),
        );
      }
      final total = mp.length.value;
      final pos = mp.position.value;
      final share = total.inMilliseconds <= 0 ? 0.0 : (pos.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0);
      final a = mp.loopA.value, b = mp.loopB.value;
      final ms = total.inMilliseconds;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Center(
          child: Container(
            decoration: BoxDecoration(borderRadius: BorderRadius.circular(14), boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 24, offset: const Offset(0, 10), spreadRadius: -6)]),
            child: CoverArt(track: t, size: artSize, radius: 14),
          ),
        ),
        const SizedBox(height: 18),
        Text(t.title, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 18, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text([t.artistOrUnknown, if (t.album.isNotEmpty) t.album].join(' · '), textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: Qs.small),
        const SizedBox(height: 14),
        WaveformView(
          peaks: mp.peaks.toList(),
          height: 54,
          style: WaveStyle.filled,
          color: Qs.purple,
          progress: share,
          onSeek: mp.seekShare,
          regionStart: a != null && b != null && ms > 0 ? a.inMilliseconds / ms : null,
          regionEnd: a != null && b != null && ms > 0 ? b.inMilliseconds / ms : null,
          onRegionChanged: mp.setLoopShares,
          regionLabels: const ('A', 'B'),
          dimOutsideRegion: false,
        ),
        const SizedBox(height: 4),
        Row(children: [
          Text(musicTime(pos), style: TextStyle(color: Qs.muted, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
          const Spacer(),
          if (mp.loading.value) SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6, color: Qs.muted)),
          const Spacer(),
          Text(musicTime(total), style: TextStyle(color: Qs.muted, fontSize: 12, fontFeatures: const [FontFeature.tabularFigures()])),
        ]),
        const SizedBox(height: 8),
        const MusicTransport(),
        const SizedBox(height: 12),
        Row(children: [
          Icon(Icons.volume_down_rounded, size: 18, color: Qs.muted),
          Expanded(child: QsSlider(value: mp.volume.value, onChanged: mp.setVolume)),
          Icon(Icons.volume_up_rounded, size: 18, color: Qs.muted),
        ]),
        const SizedBox(height: 10),
        const _PracticeTools(),
      ]);
    });
  }
}

/// Shuffle · previous · play/pause · next · repeat.
class MusicTransport extends StatelessWidget {
  const MusicTransport({super.key, this.compact = false});

  final bool compact;

  @override
  Widget build(BuildContext context) {
    final mp = MusicPlayer.to;
    return Obx(() {
      final has = mp.current != null;
      final rep = mp.repeat.value;
      return Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (!compact) ...[
          QsIconButton(Icons.shuffle_rounded, tooltip: mp.shuffle.value ? 'Shuffle is on' : 'Shuffle', active: mp.shuffle.value, size: 34, onPressed: mp.toggleShuffle),
          const SizedBox(width: 14),
        ],
        QsIconButton(Icons.skip_previous_rounded, tooltip: 'Previous', round: true, size: compact ? 34 : 42, iconSize: compact ? 20 : 24, onPressed: has ? () => musicRun(mp.previous) : null),
        SizedBox(width: compact ? 8 : 14),
        QsIconButton(
          mp.playing.value ? Icons.pause_rounded : Icons.play_arrow_rounded,
          tooltip: mp.playing.value ? 'Pause' : 'Play',
          round: true,
          active: has,
          size: compact ? 42 : 56,
          iconSize: compact ? 24 : 30,
          onPressed: has ? musicToggle : null,
        ),
        SizedBox(width: compact ? 8 : 14),
        QsIconButton(Icons.skip_next_rounded, tooltip: 'Next', round: true, size: compact ? 34 : 42, iconSize: compact ? 20 : 24, onPressed: has ? () => musicRun(mp.next) : null),
        if (!compact) ...[
          const SizedBox(width: 14),
          QsIconButton(
            rep == MusicRepeat.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
            tooltip: switch (rep) { MusicRepeat.off => 'Repeat', MusicRepeat.all => 'Repeating the queue', MusicRepeat.one => 'Repeating this song' },
            active: rep != MusicRepeat.off,
            size: 34,
            onPressed: mp.cycleRepeat,
          ),
        ],
      ]);
    });
  }
}

/// Speed and the A–B loop, for learning a song.
class _PracticeTools extends StatelessWidget {
  const _PracticeTools();

  @override
  Widget build(BuildContext context) {
    final mp = MusicPlayer.to;
    return Obx(() {
      final a = mp.loopA.value, b = mp.loopB.value;
      return QsBox(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            QsCaps('Practice'),
            const Spacer(),
            Text('Speed ${(mp.speed.value * 100).round()}%', style: Qs.small),
            if (mp.speed.value != 1.0)
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: 'Normal speed',
                icon: Icon(Icons.restart_alt_rounded, size: 16, color: Qs.muted),
                onPressed: () => mp.setSpeed(1),
              ),
          ]),
          QsSlider(value: mp.speed.value, min: 0.5, max: 1.5, color: Qs.cyan, onChanged: mp.setSpeed),
          const SizedBox(height: 4),
          Row(children: [
            QsPill(a == null ? 'Set A' : 'A ${musicTime(a)}', dense: true, icon: Icons.first_page_rounded, selected: a != null, color: Qs.orange, onTap: () => mp.setLoopA()),
            const SizedBox(width: 6),
            QsPill(b == null ? 'Set B' : 'B ${musicTime(b)}', dense: true, icon: Icons.last_page_rounded, selected: b != null, color: Qs.orange, onTap: a == null ? null : () => mp.setLoopB()),
            const Spacer(),
            if (a != null || b != null) QsPill('Clear', dense: true, icon: Icons.close_rounded, onTap: mp.clearLoop),
          ]),
          if (a != null && b == null) Padding(padding: const EdgeInsets.only(top: 6), child: Text('Press "Set B" where the loop should end.', style: Qs.small)),
        ]),
      );
    });
  }
}

/// The play queue: drag to reorder, swipe or press × to remove.
class QueueView extends StatelessWidget {
  const QueueView({super.key, this.padding = const EdgeInsets.all(12)});

  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final mp = MusicPlayer.to;
    return Obx(() {
      final q = mp.queue.toList();
      final cur = mp.index.value;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Padding(
          padding: EdgeInsets.fromLTRB(padding.left + 4, padding.top, padding.right, 6),
          child: Row(children: [
            QsCaps('Queue'),
            const SizedBox(width: 8),
            Text(q.isEmpty ? '' : musicSummary(q.sublist(cur < 0 ? 0 : cur)), style: Qs.small),
            const Spacer(),
            if (q.length > 1) TextButton(onPressed: mp.clearUpcoming, child: Text('Clear', style: TextStyle(color: Qs.muted, fontSize: 12.5))),
          ]),
        ),
        Expanded(
          child: q.isEmpty
              ? Center(child: Text('The queue is empty.', style: Qs.small))
              : ReorderableListView.builder(
                  padding: EdgeInsets.fromLTRB(padding.left, 0, padding.right, padding.bottom),
                  buildDefaultDragHandles: false,
                  itemCount: q.length,
                  onReorder: (from, to) => mp.move(from, to > from ? to - 1 : to),
                  itemBuilder: (c, i) {
                    final t = q[i];
                    final isCur = i == cur;
                    final past = cur >= 0 && i < cur;
                    return Dismissible(
                      key: ValueKey('q$i${t.path}'),
                      direction: DismissDirection.endToStart,
                      background: Container(alignment: Alignment.centerRight, padding: const EdgeInsets.only(right: 16), color: Qs.red.withValues(alpha: 0.2), child: Icon(Icons.delete_outline, color: Qs.red)),
                      onDismissed: (_) => mp.removeAt(i),
                      child: Opacity(
                        opacity: past ? 0.5 : 1,
                        child: Material(
                          color: isCur ? Qs.purpleWash : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: () => musicRun(() => mp.jumpTo(i)),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                              child: Row(children: [
                                ReorderableDragStartListener(index: i, child: Icon(Icons.drag_indicator_rounded, size: 18, color: Qs.faint)),
                                const SizedBox(width: 6),
                                CoverArt(track: t, size: 34, radius: 5),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                                    Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: isCur ? Qs.purple : Qs.text, fontSize: 13, fontWeight: FontWeight.w600)),
                                    Text(t.artistOrUnknown, maxLines: 1, overflow: TextOverflow.ellipsis, style: Qs.small),
                                  ]),
                                ),
                                IconButton(
                                  visualDensity: VisualDensity.compact,
                                  tooltip: 'Remove from the queue',
                                  icon: Icon(Icons.close_rounded, size: 16, color: Qs.faint),
                                  onPressed: () => mp.removeAt(i),
                                ),
                              ]),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
        ),
      ]);
    });
  }
}

/// Phones: Now Playing over the whole screen, with the queue a swipe away.
Future<void> openNowPlaying(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Qs.bg,
    builder: (c) => DefaultTabController(
      length: 2,
      child: SizedBox(
        height: MediaQuery.sizeOf(c).height,
        child: Column(children: [
          Row(children: [
            IconButton(icon: Icon(Icons.keyboard_arrow_down_rounded, color: Qs.text, size: 28), onPressed: () => Navigator.pop(c)),
            Expanded(
              child: TabBar(
                labelColor: Qs.text,
                unselectedLabelColor: Qs.muted,
                indicatorColor: Qs.purple,
                dividerColor: Colors.transparent,
                tabs: const [Tab(text: 'Now playing'), Tab(text: 'Queue')],
              ),
            ),
            const SizedBox(width: 48),
          ]),
          Expanded(
            child: TabBarView(children: [
              SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(22, 18, 22, 28),
                child: NowPlayingPanel(artSize: (MediaQuery.sizeOf(c).width - 120).clamp(160.0, 320.0)),
              ),
              const QueueView(),
            ]),
          ),
        ]),
      ),
    ),
  );
}
