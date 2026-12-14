import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/music_player.dart';
import '../../audio/stem_player.dart';
import '../../controllers/nav.dart';
import '../../core/config.dart';
import '../../data/music_track.dart';
import '../../services/music_library.dart';
import '../../services/stems_service.dart';
import '../../ui/toast.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

/// "3:07" or "1:02:45".
String musicTime(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes % 60;
  final s = (d.inSeconds % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

/// "12 songs · 48 min".
String musicSummary(List<MusicTrack> list) {
  final ms = list.fold<int>(0, (a, t) => a + t.durationMs);
  final min = (ms / 60000).round();
  final len = min >= 60 ? '${min ~/ 60} h ${min % 60} min' : '$min min';
  return '${list.length} song${list.length == 1 ? '' : 's'}${ms > 0 ? ' · $len' : ''}';
}

/// A song's cover from its tags, or a coloured square with a note when it has none.
class CoverArt extends StatefulWidget {
  const CoverArt({super.key, required this.track, this.size = 44, this.radius = 6});

  final MusicTrack? track;
  final double size;
  final double radius;

  @override
  State<CoverArt> createState() => _CoverArtState();
}

class _CoverArtState extends State<CoverArt> {
  Uint8List? _bytes;
  String? _for;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(CoverArt old) {
    super.didUpdateWidget(old);
    if (old.track?.path != widget.track?.path) _load();
  }

  void _load() {
    final t = widget.track;
    _for = t?.path;
    _bytes = t == null ? null : MusicLibrary.to.artNow(t);
    if (t == null || _bytes != null || !t.hasArt) return;
    MusicLibrary.to.art(t).then((b) {
      if (mounted && _for == t.path) setState(() => _bytes = b);
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = widget.track;
    final colors = [Qs.purple, Qs.cyan, Qs.orange, Qs.magenta, Qs.green, Qs.yellow];
    final c = colors[((t?.album.isNotEmpty == true ? t!.album : t?.title ?? '').hashCode).abs() % colors.length];
    final r = BorderRadius.circular(widget.radius);
    return ClipRRect(
      borderRadius: r,
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: _bytes != null
            ? Image.memory(_bytes!, fit: BoxFit.cover, gaplessPlayback: true, cacheWidth: (widget.size * 2).round(), errorBuilder: (_, _, _) => _blank(c))
            : _blank(c),
      ),
    );
  }

  Widget _blank(Color c) => DecoratedBox(
        decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight, colors: [c.withValues(alpha: 0.55), c.withValues(alpha: 0.18)])),
        child: Center(child: Icon(Icons.music_note_rounded, size: widget.size * 0.42, color: Colors.white.withValues(alpha: 0.85))),
      );
}

/// One song in a list: cover, title, artist and album, length, favourite and a menu.
class TrackRow extends StatelessWidget {
  const TrackRow({super.key, required this.track, required this.onTap, this.number, this.showAlbum = true, this.showArt = true, this.extraMenu = const [], this.dense = false});

  final MusicTrack track;
  final VoidCallback onTap;

  /// Shown in place of the cover (album track numbers, queue positions).
  final String? number;
  final bool showAlbum;
  final bool showArt;
  final bool dense;

  /// More menu entries for this list (e.g. "Remove from playlist").
  final List<MusicMenuItem> extraMenu;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final mp = MusicPlayer.to;
      final isCurrent = mp.current?.path == track.path;
      final fav = MusicLibrary.to.favorites.contains(track.path);
      final sub = [track.artistOrUnknown, if (showAlbum && track.album.isNotEmpty) track.album].join(' · ');
      return Material(
        color: isCurrent ? Qs.purpleWash : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          onSecondaryTapDown: (d) => showTrackMenu(context, track, at: d.globalPosition, extra: extraMenu),
          onLongPress: () => showTrackMenu(context, track, extra: extraMenu),
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 8, vertical: dense ? 4 : 6),
            child: Row(children: [
              if (number != null)
                SizedBox(
                  width: 34,
                  child: isCurrent
                      ? Icon(mp.playing.value ? Icons.graphic_eq_rounded : Icons.pause_rounded, size: 18, color: Qs.purple)
                      : Text(number!, textAlign: TextAlign.center, style: TextStyle(color: Qs.muted, fontSize: 13, fontFeatures: const [FontFeature.tabularFigures()])),
                )
              else if (showArt)
                Stack(alignment: Alignment.center, children: [
                  CoverArt(track: track, size: dense ? 36 : 42),
                  if (isCurrent)
                    Container(
                      width: dense ? 36 : 42,
                      height: dense ? 36 : 42,
                      decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(6)),
                      child: Icon(mp.playing.value ? Icons.graphic_eq_rounded : Icons.pause_rounded, color: Colors.white, size: 20),
                    ),
                ]),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(track.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: isCurrent ? Qs.purple : Qs.text, fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: Qs.small),
                ]),
              ),
              const SizedBox(width: 8),
              IconButton(
                visualDensity: VisualDensity.compact,
                tooltip: fav ? 'Remove from favourites' : 'Add to favourites',
                icon: Icon(fav ? Icons.favorite_rounded : Icons.favorite_border_rounded, size: 18, color: fav ? Qs.magenta : Qs.faint),
                onPressed: () => MusicLibrary.to.toggleFavorite(track.path),
              ),
              SizedBox(
                width: 48,
                child: Text(track.durationMs > 0 ? musicTime(track.duration) : '', textAlign: TextAlign.right, style: TextStyle(color: Qs.muted, fontSize: 12.5, fontFeatures: const [FontFeature.tabularFigures()])),
              ),
              Builder(
                builder: (c) => IconButton(
                  visualDensity: VisualDensity.compact,
                  tooltip: 'More',
                  icon: Icon(Icons.more_horiz, size: 19, color: Qs.muted),
                  onPressed: () {
                    final box = c.findRenderObject() as RenderBox?;
                    final at = box?.localToGlobal(box.size.bottomRight(Offset.zero));
                    showTrackMenu(context, track, at: at, extra: extraMenu);
                  },
                ),
              ),
            ]),
          ),
        ),
      );
    });
  }
}

/// An extra entry in a song's menu.
class MusicMenuItem {
  const MusicMenuItem(this.label, this.icon, this.onTap);

  final String label;
  final IconData icon;
  final VoidCallback onTap;
}

/// The song menu: play next, add to queue or a playlist, open in Stems, show the file, remove.
Future<void> showTrackMenu(BuildContext context, MusicTrack t, {Offset? at, List<MusicMenuItem> extra = const []}) async {
  final items = <(String, IconData, Future<void> Function())>[
    ('Play next', Icons.playlist_play_rounded, () async {
      MusicPlayer.to.playNext([t]);
      QsToast.show('"${t.title}" plays next', icon: Icons.playlist_play_rounded);
    }),
    ('Add to queue', Icons.queue_music_rounded, () async {
      MusicPlayer.to.addToQueue([t]);
      QsToast.show('Added to the queue', icon: Icons.queue_music_rounded);
    }),
    ('Add to playlist…', Icons.playlist_add_rounded, () => addToPlaylistDialog(context, [t])),
    (MusicLibrary.to.isFavorite(t.path) ? 'Remove from favourites' : 'Add to favourites', Icons.favorite_border_rounded, () async => MusicLibrary.to.toggleFavorite(t.path)),
    ('Practise in Stems', Icons.call_split, () => openInStems(t)),
    if (AppConfig.isDesktop) ('Show the file', Icons.folder_open_outlined, () async => revealFile(t.path)),
    for (final e in extra) (e.label, e.icon, () async => e.onTap()),
    ('Remove from library', Icons.remove_circle_outline, () async {
      await MusicPlayer.to.forget({t.path});
      await MusicLibrary.to.remove([t.path]);
    }),
  ];
  final wide = MediaQuery.sizeOf(context).width >= 700;
  int? chosen;
  if (wide) {
    final overlay = Overlay.of(context).context.findRenderObject() as RenderBox;
    final p = at ?? overlay.size.center(Offset.zero);
    chosen = await showMenu<int>(
      context: context,
      color: Qs.raised,
      position: RelativeRect.fromLTRB(p.dx, p.dy, overlay.size.width - p.dx, overlay.size.height - p.dy),
      items: [
        for (var i = 0; i < items.length; i++)
          PopupMenuItem<int>(
            value: i,
            height: 38,
            child: Row(children: [Icon(items[i].$2, size: 17, color: Qs.muted), const SizedBox(width: 12), Text(items[i].$1, style: Qs.body)]),
          ),
      ],
    );
  } else {
    chosen = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Qs.panel,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ListTile(
              leading: CoverArt(track: t, size: 40),
              title: Text(t.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontWeight: FontWeight.w600)),
              subtitle: Text(t.artistOrUnknown, style: Qs.small),
            ),
            Divider(color: Qs.line, height: 1),
            for (var i = 0; i < items.length; i++)
              ListTile(leading: Icon(items[i].$2, color: Qs.text), title: Text(items[i].$1, style: Qs.body), onTap: () => Navigator.pop(c, i)),
          ]),
        ),
      ),
    );
  }
  if (chosen == null) return;
  try {
    await items[chosen].$3();
  } catch (e) {
    QsToast.error(e);
  }
}

/// Picks a playlist (or makes a new one) and adds [tracks] to it.
Future<void> addToPlaylistDialog(BuildContext context, List<MusicTrack> tracks) async {
  if (tracks.isEmpty) return;
  final lib = MusicLibrary.to;
  final choice = await showDialog<Object>(
    context: context,
    builder: (c) => SimpleDialog(
      backgroundColor: Qs.panel,
      title: Text('Add to playlist', style: Qs.title),
      children: [
        SimpleDialogOption(
          onPressed: () => Navigator.pop(c, 'new'),
          child: Row(children: [Icon(Icons.add, color: Qs.purple, size: 20), const SizedBox(width: 12), Text('New playlist…', style: TextStyle(color: Qs.purple, fontWeight: FontWeight.w600))]),
        ),
        for (final p in lib.playlists)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(c, p),
            child: Row(children: [
              Icon(Icons.queue_music_rounded, color: Qs.muted, size: 20),
              const SizedBox(width: 12),
              Expanded(child: Text(p.name, overflow: TextOverflow.ellipsis, style: Qs.body)),
              Text('${p.paths.length}', style: Qs.small),
            ]),
          ),
      ],
    ),
  );
  if (choice == null || !context.mounted) return;
  MusicPlaylist? p = choice is MusicPlaylist ? choice : null;
  if (choice == 'new') {
    final name = await askName(context, title: 'New playlist', initial: '');
    if (name == null) return;
    p = lib.createPlaylist(name);
  }
  if (p == null) return;
  final n = lib.addToPlaylist(p, tracks.map((t) => t.path));
  QsToast.show(n == 0 ? 'Already on "${p.name}"' : 'Added ${n == 1 ? '1 song' : '$n songs'} to "${p.name}"', icon: Icons.playlist_add_check_rounded);
}

/// A one-line name box (new or renamed playlist).
Future<String?> askName(BuildContext context, {required String title, required String initial}) async {
  final ctrl = TextEditingController(text: initial);
  final name = await showDialog<String>(
    context: context,
    builder: (c) => AlertDialog(
      backgroundColor: Qs.panel,
      title: Text(title, style: Qs.title),
      content: TextField(
        controller: ctrl,
        autofocus: true,
        style: Qs.body,
        decoration: const InputDecoration(hintText: 'Name'),
        onSubmitted: (v) => Navigator.pop(c, v),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c), child: Text('Cancel', style: TextStyle(color: Qs.muted))),
        QsButton('Save', height: 36, onPressed: () => Navigator.pop(c, ctrl.text)),
      ],
    ),
  );
  ctrl.dispose();
  return name == null || name.trim().isEmpty ? null : name.trim();
}

/// Opens a song in the stem player (as its full mix) to loop, slow down or separate it.
Future<void> openInStems(MusicTrack t) async {
  await MusicPlayer.to.pause();
  QsToast.show('Opening "${t.title}" in Stems…', icon: Icons.call_split);
  final song = await StemsService.to.openMix(t.path);
  song.title = t.title;
  if (t.artist.isNotEmpty) song.artist = t.artist;
  await StemsService.to.save(song);
  await StemPlayer.to.load(song);
  Nav.go(Nav.stems);
}

Future<void> revealFile(String path) async {
  try {
    if (Platform.isMacOS) {
      await Process.run('open', ['-R', path]);
    } else if (Platform.isWindows) {
      await Process.run('explorer', ['/select,', path]);
    } else if (Platform.isLinux) {
      await Process.run('xdg-open', [File(path).parent.path]);
    }
  } catch (_) {}
}
