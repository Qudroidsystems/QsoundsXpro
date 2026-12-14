import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/music_player.dart';
import '../../core/config.dart';
import '../../data/music_track.dart';
import '../../services/music_library.dart';
import '../../ui/toast.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import 'music_mini_bar.dart';
import 'music_widgets.dart';
import 'now_playing.dart';

enum _View { songs, albums, artists, favorites, recent, playlist }

enum _Sort { title, artist, album, added }

/// The music player: the user's songs by title, album and artist, favourites, recently played
/// and playlists, with Now Playing and the queue beside them on a wide window.
class MusicScreen extends StatefulWidget {
  const MusicScreen({super.key});

  @override
  State<MusicScreen> createState() => _MusicScreenState();
}

class _MusicScreenState extends State<MusicScreen> {
  _View _view = _View.songs;
  _Sort _sort = _Sort.title;
  String? _playlistId;
  MusicAlbum? _album;
  String? _artist;
  String _query = '';
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _go(_View v, {String? playlist}) => setState(() {
        _view = v;
        _playlistId = playlist;
        _album = null;
        _artist = null;
      });

  Future<void> _addFolder() async {
    try {
      final n = await MusicLibrary.to.chooseFolder();
      if (n != null) QsToast.show(n == 0 ? 'No new songs in that folder' : '$n new song${n == 1 ? '' : 's'} in your library', icon: Icons.library_music_outlined);
    } catch (e) {
      QsToast.error(e);
    }
  }

  Future<void> _addFiles() async {
    try {
      final n = await MusicLibrary.to.chooseFiles();
      if (n != null) QsToast.show(n == 0 ? 'Those songs are already in your library' : '$n song${n == 1 ? '' : 's'} added', icon: Icons.library_music_outlined);
    } catch (e) {
      QsToast.error(e);
    }
  }

  Future<void> _newPlaylist() async {
    final name = await askName(context, title: 'New playlist', initial: '');
    if (name == null) return;
    final p = MusicLibrary.to.createPlaylist(name);
    _go(_View.playlist, playlist: p.id);
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w >= 1080;
    final medium = w >= 720;
    return Container(
      color: Qs.bg,
      child: Obx(() {
        // Rebuild on library changes.
        MusicLibrary.to.version.value;
        MusicLibrary.to.playlists.length;
        final content = Column(children: [
          if (!medium) _phoneTabs(),
          Expanded(child: _content(medium)),
          if (!wide) const MusicMiniBar(always: true),
        ]);
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          if (medium) SizedBox(width: 232, child: _sidebar()),
          if (medium) VerticalDivider(width: 1, color: Qs.line),
          Expanded(child: content),
          if (wide) ...[
            VerticalDivider(width: 1, color: Qs.line),
            SizedBox(width: 340, child: _rightPane()),
          ],
        ]);
      }),
    );
  }

  // ------------------------------------------------------------------ sidebar

  Widget _sidebar() {
    final lib = MusicLibrary.to;
    Widget nav(_View v, IconData icon, String label, {String? playlist, int? count, Color? color}) {
      final on = _view == v && (playlist == null || _playlistId == playlist);
      return Padding(
        padding: const EdgeInsets.only(bottom: 2),
        child: Material(
          color: on ? Qs.purpleWash : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _go(v, playlist: playlist),
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              decoration: on ? BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: Qs.purple, width: 3))) : null,
              child: Row(children: [
                Icon(icon, size: 18, color: color ?? (on ? Qs.text : Qs.muted)),
                const SizedBox(width: 12),
                Expanded(child: Text(label, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text.withValues(alpha: on ? 1 : 0.85), fontSize: 14, fontWeight: on ? FontWeight.w600 : FontWeight.w400))),
                if (count != null) Text('$count', style: Qs.small),
              ]),
            ),
          ),
        ),
      );
    }

    return Container(
      color: Qs.panel,
      child: Column(children: [
        Expanded(
          child: ListView(padding: const EdgeInsets.all(14), children: [
            QsCaps('Music', padding: const EdgeInsets.only(bottom: 10, left: 4)),
            nav(_View.songs, Icons.music_note_rounded, 'Songs', count: lib.tracks.length),
            nav(_View.albums, Icons.album_outlined, 'Albums'),
            nav(_View.artists, Icons.mic_external_on_outlined, 'Artists'),
            nav(_View.favorites, Icons.favorite_rounded, 'Favourites', count: lib.favorites.length, color: Qs.magenta),
            nav(_View.recent, Icons.history_rounded, 'Recently played'),
            const SizedBox(height: 18),
            Row(children: [
              QsCaps('Playlists', padding: const EdgeInsets.only(left: 4)),
              const Spacer(),
              QsIconButton(Icons.add, size: 26, iconSize: 15, tooltip: 'New playlist', onPressed: _newPlaylist),
            ]),
            const SizedBox(height: 6),
            for (final p in lib.playlists) nav(_View.playlist, Icons.queue_music_rounded, p.name, playlist: p.id, count: p.paths.length),
            if (lib.playlists.isEmpty) Padding(padding: const EdgeInsets.only(left: 4, top: 2), child: Text('No playlists yet.', style: Qs.small)),
            if (AppConfig.isDesktop && lib.folders.isNotEmpty) ...[
              const SizedBox(height: 18),
              QsCaps('Folders', padding: const EdgeInsets.only(left: 4, bottom: 6)),
              for (final f in lib.folders)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Row(children: [
                    Icon(Icons.folder_outlined, size: 15, color: Qs.muted),
                    const SizedBox(width: 8),
                    Expanded(child: Tooltip(message: f, child: Text(f.split(RegExp(r'[\\/]')).last, overflow: TextOverflow.ellipsis, style: Qs.small))),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      tooltip: 'Forget this folder',
                      icon: Icon(Icons.close_rounded, size: 14, color: Qs.faint),
                      onPressed: () async {
                        final gone = MusicLibrary.to.tracks.where((t) => t.path.startsWith(f)).map((t) => t.path).toSet();
                        await MusicPlayer.to.forget(gone);
                        await MusicLibrary.to.removeFolder(f);
                      },
                    ),
                  ]),
                ),
            ],
          ]),
        ),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: Qs.line))),
          child: Column(children: [
            if (AppConfig.isDesktop) ...[
              Obx(() => QsButton(
                    lib.scanning.value ? (lib.scanStatus.value.isEmpty ? 'Scanning…' : lib.scanStatus.value) : 'Refresh library',
                    icon: Icons.sync,
                    outlined: true,
                    expand: true,
                    height: 36,
                    onPressed: lib.scanning.value || lib.folders.isEmpty ? null : () => lib.scan(),
                  )),
              const SizedBox(height: 8),
              QsButton('Add a music folder', icon: Icons.create_new_folder_outlined, expand: true, height: 36, onPressed: _addFolder),
              const SizedBox(height: 8),
            ],
            QsButton('Add songs', icon: Icons.add, expand: true, height: 36, outlined: AppConfig.isDesktop, onPressed: _addFiles),
          ]),
        ),
      ]),
    );
  }

  Widget _phoneTabs() {
    final lib = MusicLibrary.to;
    final items = <(String, VoidCallback, bool)>[
      ('Songs', () => _go(_View.songs), _view == _View.songs),
      ('Albums', () => _go(_View.albums), _view == _View.albums),
      ('Artists', () => _go(_View.artists), _view == _View.artists),
      ('Favourites', () => _go(_View.favorites), _view == _View.favorites),
      ('Recent', () => _go(_View.recent), _view == _View.recent),
      for (final p in lib.playlists) (p.name, () => _go(_View.playlist, playlist: p.id), _view == _View.playlist && _playlistId == p.id),
    ];
    return Container(
      height: 50,
      decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line))),
      child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), children: [
        for (final it in items) Padding(padding: const EdgeInsets.only(right: 6), child: QsPill(it.$1, dense: true, selected: it.$3, onTap: it.$2)),
        Padding(padding: const EdgeInsets.only(right: 6), child: QsPill('New playlist', dense: true, icon: Icons.add, onTap: _newPlaylist)),
        QsPill('Add songs', dense: true, icon: Icons.library_add_outlined, onTap: _addFiles),
      ]),
    );
  }

  // ------------------------------------------------------------------ right pane

  Widget _rightPane() => Container(
        color: Qs.panel,
        child: DefaultTabController(
          length: 2,
          child: Column(children: [
            TabBar(
              labelColor: Qs.text,
              unselectedLabelColor: Qs.muted,
              indicatorColor: Qs.purple,
              dividerColor: Qs.line,
              labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              tabs: const [Tab(text: 'Now playing', height: 40), Tab(text: 'Queue', height: 40)],
            ),
            const Expanded(
              child: TabBarView(children: [
                SingleChildScrollView(padding: EdgeInsets.fromLTRB(20, 20, 20, 20), child: NowPlayingPanel(artSize: 230)),
                QueueView(),
              ]),
            ),
          ]),
        ),
      );

  // ------------------------------------------------------------------ content

  Widget _content(bool medium) {
    final lib = MusicLibrary.to;
    if (lib.tracks.isEmpty) return _empty();
    final q = _query.toLowerCase().trim();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: EdgeInsets.fromLTRB(medium ? 22 : 14, 14, medium ? 22 : 14, 6),
        child: TextField(
          controller: _search,
          style: Qs.body,
          onChanged: (v) => setState(() => _query = v),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search songs, artists and albums',
            hintStyle: Qs.small,
            prefixIcon: Icon(Icons.search_rounded, size: 18, color: Qs.muted),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: Icon(Icons.close_rounded, size: 16, color: Qs.muted),
                    onPressed: () => setState(() {
                      _search.clear();
                      _query = '';
                    }),
                  ),
            filled: true,
            fillColor: Qs.field,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Qs.line)),
            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: Qs.line)),
          ),
        ),
      ),
      Expanded(
        child: AnimatedSwitcher(
          duration: QsMotion.d(220),
          child: KeyedSubtree(
            key: ValueKey('$_view$_playlistId${_album?.name}$_artist'),
            child: _album != null
                ? _albumDetail(_album!, q, medium)
                : _artist != null
                    ? _artistDetail(_artist!, q, medium)
                    : switch (_view) {
                        _View.songs => _songs(q, medium),
                        _View.albums => _albums(q, medium),
                        _View.artists => _artists(q, medium),
                        _View.favorites => _list('Favourites', lib.resolve(lib.favorites).where((t) => t.matches(q)).toList(), medium, empty: 'Press the heart on a song to keep it here.'),
                        _View.recent => _list('Recently played', lib.resolve(lib.recent).where((t) => t.matches(q)).toList(), medium, empty: 'Songs you play show up here.'),
                        _View.playlist => _playlist(q, medium),
                      },
          ),
        ),
      ),
    ]);
  }

  Widget _empty() => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.library_music_outlined, size: 64, color: Qs.faint),
            const SizedBox(height: 16),
            Text('Your music, right next to your practice', style: Qs.title, textAlign: TextAlign.center),
            const SizedBox(height: 6),
            Text(
              AppConfig.isDesktop
                  ? 'Add the folder where you keep your music. Qsounds reads the songs\' names, albums and covers, and keeps the folder up to date.'
                  : 'Add songs from your phone. They are copied into Qsounds so they are always here.',
              style: Qs.small,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 6),
            Text('MP3, WAV, FLAC and OGG files play.', style: Qs.small, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            Obx(() => MusicLibrary.to.scanning.value
                ? Column(children: [
                    SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Qs.purple)),
                    const SizedBox(height: 8),
                    Text(MusicLibrary.to.scanStatus.value, style: Qs.small),
                  ])
                : Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
                    if (AppConfig.isDesktop) QsButton('Add a music folder', icon: Icons.create_new_folder_outlined, onPressed: _addFolder),
                    QsButton('Add songs', icon: Icons.add, outlined: AppConfig.isDesktop, onPressed: _addFiles),
                  ])),
          ]),
        ),
      );

  /// A title, its counts and Play / Shuffle buttons.
  Widget _header(String title, List<MusicTrack> list, bool medium, {Widget? leading, List<Widget> actions = const [], VoidCallback? back, String? subtitle}) {
    final mp = MusicPlayer.to;
    return Padding(
      padding: EdgeInsets.fromLTRB(medium ? 22 : 14, 8, medium ? 22 : 14, 8),
      child: Row(children: [
        if (back != null) ...[QsIconButton(Icons.arrow_back_rounded, size: 32, tooltip: 'Back', onPressed: back), const SizedBox(width: 12)],
        if (leading != null) ...[leading, const SizedBox(width: 16)],
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
            Text(title, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: medium ? 22 : 19, fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text(subtitle ?? musicSummary(list), style: Qs.small),
          ]),
        ),
        ...actions,
        if (list.isNotEmpty) ...[
          const SizedBox(width: 8),
          medium
              ? QsButton('Play', icon: Icons.play_arrow_rounded, height: 36, onPressed: () => musicRun(() => mp.playList(list, shuffled: false)))
              : QsIconButton(Icons.play_arrow_rounded, round: true, active: true, size: 38, tooltip: 'Play', onPressed: () => musicRun(() => mp.playList(list, shuffled: false))),
          const SizedBox(width: 8),
          medium
              ? QsButton('Shuffle', icon: Icons.shuffle_rounded, height: 36, outlined: true, onPressed: () => musicRun(() => mp.playList(list, start: (DateTime.now().microsecond) % list.length, shuffled: true)))
              : QsIconButton(Icons.shuffle_rounded, round: true, size: 38, tooltip: 'Shuffle', onPressed: () => musicRun(() => mp.playList(list, start: (DateTime.now().microsecond) % list.length, shuffled: true))),
        ],
      ]),
    );
  }

  Widget _trackList(List<MusicTrack> list, bool medium, {bool numbered = false, bool showAlbum = true, List<MusicMenuItem> Function(int)? extra}) => ListView.builder(
        padding: EdgeInsets.fromLTRB(medium ? 14 : 6, 0, medium ? 14 : 6, 16),
        itemCount: list.length,
        itemExtent: 58,
        itemBuilder: (c, i) => TrackRow(
          track: list[i],
          number: numbered ? (list[i].trackNo > 0 ? '${list[i].trackNo}' : '${i + 1}') : null,
          showAlbum: showAlbum,
          extraMenu: extra?.call(i) ?? const [],
          onTap: () => musicRun(() => MusicPlayer.to.playList(list, start: i)),
        ),
      );

  Widget _list(String title, List<MusicTrack> list, bool medium, {String empty = 'Nothing here yet.'}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        _header(title, list, medium),
        Expanded(child: list.isEmpty ? Center(child: Text(_query.isEmpty ? empty : 'No songs match "$_query".', style: Qs.small)) : _trackList(list, medium)),
      ]);

  // songs

  Widget _songs(String q, bool medium) {
    final list = MusicLibrary.to.tracks.where((t) => t.matches(q)).toList();
    int byText(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());
    list.sort(switch (_sort) {
      _Sort.title => (a, b) => byText(a.title, b.title),
      _Sort.artist => (a, b) {
          final c = byText(a.artistOrUnknown, b.artistOrUnknown);
          return c != 0 ? c : byText(a.title, b.title);
        },
      _Sort.album => (a, b) {
          final c = byText(a.albumOrUnknown, b.albumOrUnknown);
          return c != 0 ? c : MusicLibrary.albumOrder(a, b);
        },
      _Sort.added => (a, b) => b.addedMs.compareTo(a.addedMs),
    });
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header('Songs', list, medium, actions: [
        PopupMenuButton<_Sort>(
          tooltip: 'Sort',
          color: Qs.raised,
          initialValue: _sort,
          onSelected: (s) => setState(() => _sort = s),
          itemBuilder: (_) => [
            for (final s in _Sort.values)
              PopupMenuItem(value: s, child: Text(switch (s) { _Sort.title => 'By title', _Sort.artist => 'By artist', _Sort.album => 'By album', _Sort.added => 'Recently added' }, style: Qs.body)),
          ],
          child: Padding(padding: const EdgeInsets.all(6), child: Icon(Icons.sort_rounded, color: Qs.muted)),
        ),
      ]),
      Expanded(child: list.isEmpty ? Center(child: Text('No songs match "$_query".', style: Qs.small)) : _trackList(list, medium)),
    ]);
  }

  // albums

  Widget _albums(String q, bool medium) {
    final albums = MusicLibrary.to.albums().where((a) => q.isEmpty || a.name.toLowerCase().contains(q) || a.artist.toLowerCase().contains(q)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header('Albums', const [], medium, subtitle: '${albums.length} album${albums.length == 1 ? '' : 's'}'),
      Expanded(
        child: GridView.builder(
          padding: EdgeInsets.fromLTRB(medium ? 22 : 14, 4, medium ? 22 : 14, 20),
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(maxCrossAxisExtent: medium ? 190 : 170, mainAxisSpacing: 16, crossAxisSpacing: 16, childAspectRatio: 0.76),
          itemCount: albums.length,
          itemBuilder: (c, i) {
            final a = albums[i];
            return QsPressable(
              onTap: () => setState(() => _album = a),
              child: LayoutBuilder(
                builder: (c, box) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  CoverArt(track: a.artTrack ?? a.tracks.first, size: box.maxWidth, radius: 10),
                  const SizedBox(height: 8),
                  Text(a.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 13.5, fontWeight: FontWeight.w600)),
                  Text(a.artist, maxLines: 1, overflow: TextOverflow.ellipsis, style: Qs.small),
                ]),
              ),
            );
          },
        ),
      ),
    ]);
  }

  Widget _albumDetail(MusicAlbum a, String q, bool medium) {
    final list = a.tracks.where((t) => t.matches(q)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(
        a.name,
        list,
        medium,
        back: () => setState(() => _album = null),
        leading: CoverArt(track: a.artTrack ?? a.tracks.first, size: medium ? 88 : 64, radius: 8),
        subtitle: '${a.artist}${a.year > 0 ? ' · ${a.year}' : ''} · ${musicSummary(a.tracks)}',
        actions: [QsIconButton(Icons.playlist_add_rounded, size: 34, tooltip: 'Add the album to a playlist', onPressed: () => addToPlaylistDialog(context, a.tracks))],
      ),
      Expanded(child: _trackList(list, medium, numbered: true, showAlbum: false)),
    ]);
  }

  // artists

  Widget _artists(String q, bool medium) {
    final all = MusicLibrary.to.artists();
    final names = all.keys.where((n) => q.isEmpty || n.toLowerCase().contains(q)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header('Artists', const [], medium, subtitle: '${names.length} artist${names.length == 1 ? '' : 's'}'),
      Expanded(
        child: ListView.builder(
          padding: EdgeInsets.fromLTRB(medium ? 14 : 6, 0, medium ? 14 : 6, 16),
          itemCount: names.length,
          itemExtent: 58,
          itemBuilder: (c, i) {
            final n = names[i];
            final songs = all[n]!;
            final albums = songs.map((t) => t.albumKey).toSet().length;
            return Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: () => setState(() => _artist = n),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(children: [
                    ClipOval(child: CoverArt(track: songs.firstWhere((t) => t.hasArt, orElse: () => songs.first), size: 42, radius: 0)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                        Text(n, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 14, fontWeight: FontWeight.w600)),
                        Text('${songs.length} song${songs.length == 1 ? '' : 's'} · $albums album${albums == 1 ? '' : 's'}', style: Qs.small),
                      ]),
                    ),
                    Icon(Icons.chevron_right_rounded, color: Qs.faint),
                  ]),
                ),
              ),
            );
          },
        ),
      ),
    ]);
  }

  Widget _artistDetail(String name, String q, bool medium) {
    final list = (MusicLibrary.to.artists()[name] ?? const <MusicTrack>[]).where((t) => t.matches(q)).toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      _header(name, list, medium, back: () => setState(() => _artist = null)),
      Expanded(child: _trackList(list, medium)),
    ]);
  }

  // playlists

  Widget _playlist(String q, bool medium) {
    final lib = MusicLibrary.to;
    final p = lib.playlists.firstWhereOrNull((x) => x.id == _playlistId);
    if (p == null) return Center(child: Text('This playlist was deleted.', style: Qs.small));
    final all = lib.resolve(p.paths);
    final filtering = q.isNotEmpty;
    final list = filtering ? all.where((t) => t.matches(q)).toList() : all;
    final header = _header(p.name, list, medium, actions: [
      PopupMenuButton<String>(
        tooltip: 'Playlist',
        color: Qs.raised,
        onSelected: (v) async {
          if (v == 'rename') {
            final n = await askName(context, title: 'Rename playlist', initial: p.name);
            if (n != null) lib.renamePlaylist(p, n);
          } else if (v == 'queue') {
            MusicPlayer.to.addToQueue(all);
            QsToast.show('Added "${p.name}" to the queue', icon: Icons.queue_music_rounded);
          } else if (v == 'delete') {
            final ok = await showDialog<bool>(
              context: context,
              builder: (c) => AlertDialog(
                backgroundColor: Qs.panel,
                title: Text('Delete "${p.name}"?', style: Qs.title),
                content: Text('The songs stay in your library.', style: Qs.body),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(c, false), child: Text('Cancel', style: TextStyle(color: Qs.muted))),
                  QsButton('Delete', height: 36, color: Qs.red, onPressed: () => Navigator.pop(c, true)),
                ],
              ),
            );
            if (ok == true) {
              lib.deletePlaylist(p);
              _go(_View.songs);
            }
          }
        },
        itemBuilder: (_) => [
          PopupMenuItem(value: 'queue', child: Text('Add to queue', style: Qs.body)),
          PopupMenuItem(value: 'rename', child: Text('Rename', style: Qs.body)),
          PopupMenuItem(value: 'delete', child: Text('Delete playlist', style: TextStyle(color: Qs.red))),
        ],
        child: Padding(padding: const EdgeInsets.all(6), child: Icon(Icons.more_horiz, color: Qs.muted)),
      ),
    ]);
    if (all.isEmpty) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        header,
        Expanded(child: Center(child: Text('Add songs from their menu (•••) with "Add to playlist".', style: Qs.small, textAlign: TextAlign.center))),
      ]);
    }
    if (filtering) {
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [header, Expanded(child: _trackList(list, medium))]);
    }
    // In order: drag to reorder.
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      header,
      Expanded(
        child: ReorderableListView.builder(
          padding: EdgeInsets.fromLTRB(medium ? 14 : 6, 0, medium ? 14 : 6, 16),
          buildDefaultDragHandles: false,
          itemCount: list.length,
          onReorder: (from, to) {
            // Indexes in the list of songs still in the library → indexes in the playlist.
            final fromPath = list[from].path;
            final pf = p.paths.indexOf(fromPath);
            final target = to > from ? to - 1 : to;
            final pt = p.paths.indexOf(list[target].path);
            lib.movePlaylistItem(p, pf, pt);
          },
          itemBuilder: (c, i) => Row(key: ValueKey('pl$i${list[i].path}'), children: [
            ReorderableDragStartListener(index: i, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 4), child: Icon(Icons.drag_indicator_rounded, size: 18, color: Qs.faint))),
            Expanded(
              child: TrackRow(
                track: list[i],
                onTap: () => musicRun(() => MusicPlayer.to.playList(list, start: i)),
                extraMenu: [MusicMenuItem('Remove from this playlist', Icons.playlist_remove_rounded, () => lib.removeFromPlaylist(p, p.paths.indexOf(list[i].path)))],
              ),
            ),
          ]),
        ),
      ),
    ]);
  }
}
