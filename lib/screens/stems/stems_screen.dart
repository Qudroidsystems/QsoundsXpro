import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/separator/separator_model.dart';
import '../../audio/stem_player.dart';
import '../../controllers/player.dart';
import '../../data/song.dart';
import '../../services/cloud_api.dart';
import '../../services/file_chooser.dart';
import '../../services/stems_service.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/waveform.dart';
import '../../ui/widgets.dart';
import '../../widgets/toast.dart';
import 'chord_lane.dart';

/// The stem player: import a song, separate it into stems, then practise with it: mute or solo
/// stems (drumless!), loop A–B by dragging on the ruler, slow down, zoom in.
class StemsScreen extends StatefulWidget {
  const StemsScreen({super.key});

  @override
  State<StemsScreen> createState() => _StemsScreenState();
}

class _StemsScreenState extends State<StemsScreen> {
  double _zoom = 1; // 1 = whole song
  double _center = 0.5;

  // FIX: the speed options live in a final map instead of a const one (double keys can't be const).
  static final Map<double, String> _speedItems = {
    0.5: 'Speed 50%',
    0.6: 'Speed 60%',
    0.7: 'Speed 70%',
    0.75: 'Speed 75%',
    0.8: 'Speed 80%',
    0.9: 'Speed 90%',
    1.0: 'Speed 100%',
  };

  StemPlayer get _p => StemPlayer.to;

  (double, double) get _view {
    final span = 1 / _zoom;
    final start = (_center - span / 2).clamp(0.0, 1 - span);
    return (start, start + span);
  }

  void _separationFailed(CloudError e) {
    if (mounted) Toaster.show(context, 'Not separated: ${e.message} The song is still here to play; separate it again from its menu.');
  }

  /// Separates a song that is only its mix (new, after a failed try, or one opened to loop): on
  /// this computer or on the server, as chosen in Settings (or asked each time).
  Future<void> _separate(Song s, int stems) async {
    var where = StemsService.whereToSeparate();
    if (where == 'ask') {
      final pick = await _askWhere();
      if (pick == null) return;
      where = pick;
    }
    if (where == 'device') {
      final sep = SeparatorModel.forStems(stems);
      if (!await sep.present() && !await _confirmModelDownload(sep, stems)) return;
      StemsService.to.separateHere(s, stemCount: stems).catchError((Object e) {
        if (mounted) Toaster.show(context, 'Not separated: ${'$e'.replaceFirst('Exception: ', '')}');
      });
      return;
    }
    try {
      await StemsService.to.separate(s, stemCount: stems);
      if (mounted) Toaster.show(context, 'Uploaded. The stems will replace the mix when they are ready.');
    } on CloudError catch (e) {
      _separationFailed(e);
    }
  }

  Future<String?> _askWhere() => showDialog<String>(
        context: context,
        builder: (c) => SimpleDialog(
          backgroundColor: Qs.raised,
          title: Text('Separate where?', style: TextStyle(color: Qs.text)),
          children: [
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, 'device'),
              child: ListTile(
                leading: Icon(Icons.computer, color: Qs.purple),
                title: Text('On this computer'),
                subtitle: Text('Works offline · a few minutes', style: Qs.small),
              ),
            ),
            SimpleDialogOption(
              onPressed: () => Navigator.pop(c, 'server'),
              child: ListTile(
                leading: Icon(Icons.cloud_outlined, color: Qs.cyan),
                title: Text('On the Qsounds server'),
                subtitle: Text('Needs internet and an account', style: Qs.small),
              ),
            ),
          ],
        ),
      );

  Future<bool> _confirmModelDownload(SeparatorModel sep, int stems) async =>
      await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          backgroundColor: Qs.raised,
          title: Text('Download the separator?', style: TextStyle(color: Qs.text)),
          content: Text(
            '${stems == 6 ? 'Separating into 6 stems' : 'Separating'} on this computer needs a ${sep.size} model, '
            'downloaded once and kept for every song after. '
            'You can keep playing the song while it downloads.',
            style: TextStyle(color: Qs.muted),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Not now')),
            TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Download')),
          ],
        ),
      ) ==
      true;

  Future<void> _open(Song s) async {
    if (!s.ready) return;
    await Player.to.stop();
    try {
      await _p.load(s);
      setState(() {
        _zoom = 1;
        _center = 0.5;
      });
    } catch (e) {
      if (mounted) Toaster.show(context, 'Could not open the stems: $e');
    }
  }

  Future<void> _import() async {
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Qs.panel,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: EdgeInsets.all(16), child: QsCaps('Import audio')),
          ListTile(
            leading: Icon(Icons.call_split, color: Qs.purple),
            title: Text('Separate a song into 4 stems'),
            subtitle: Text('Vocals, drums, bass, other · takes a few minutes', style: Qs.small),
            onTap: () => Navigator.pop(c, 'sep4'),
          ),
          ListTile(
            leading: Icon(Icons.call_split, color: Qs.magenta),
            title: Text('Separate into 6 stems'),
            subtitle: Text('Adds guitar and piano · takes longer', style: Qs.small),
            onTap: () => Navigator.pop(c, 'sep6'),
          ),
          ListTile(
            leading: Icon(Icons.call_split, color: Qs.cyan),
            title: Text('Separate into vocals + instrumental'),
            subtitle: Text('2 stems · faster', style: Qs.small),
            onTap: () => Navigator.pop(c, 'sep2'),
          ),
          ListTile(
            leading: Icon(Icons.library_music_outlined, color: Qs.green),
            title: Text('Open stems I already have'),
            subtitle: Text('Several files, one per stem · works offline', style: Qs.small),
            onTap: () => Navigator.pop(c, 'stems'),
          ),
          ListTile(
            leading: Icon(Icons.repeat, color: Qs.orange),
            title: Text('Just loop a song'),
            subtitle: Text('No separation · works offline', style: Qs.small),
            onTap: () => Navigator.pop(c, 'mix'),
          ),
        ]),
      ),
    );
    if (choice == null) return;
    final multi = choice == 'stems';
    final List<String> paths;
    try {
      paths = await FileChooser.pickPaths(extensions: FileChooser.audioExtensions, prompt: multi ? 'Choose the stem files' : 'Choose a song', multiple: multi);
    } catch (e) {
      if (mounted) Toaster.show(context, '$e');
      return;
    }
    if (paths.isEmpty) return;
    try {
      switch (choice) {
        case 'sep6':
        case 'sep4':
        case 'sep2':
          // Open it here at once; the separation runs in the background and swaps in the stems.
          final song = await StemsService.to.openMix(paths.first);
          await _open(song);
          unawaited(_separate(song, int.parse(choice.substring(3))));
        case 'stems':
          await _open(await StemsService.to.openStems(paths));
        case 'mix':
          await _open(await StemsService.to.openMix(paths.first));
      }
    } on CloudError catch (e) {
      if (mounted) Toaster.show(context, e.message);
    } catch (e) {
      if (mounted) Toaster.show(context, 'Could not import: $e');
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) => _build(c.maxWidth > 900));

  Widget _build(bool wide) {
    return Container(
      color: Qs.bg,
      padding: EdgeInsets.all(wide ? 16 : 8),
      child: Container(
        decoration: BoxDecoration(color: Qs.panel, borderRadius: BorderRadius.circular(16), border: Border.all(color: Qs.line)),
        clipBehavior: Clip.antiAlias,
        child: Obx(() {
          _p.version.value;
          final song = _p.song.value;
          return Column(children: [
            _TopBar(song: song, onExport: song == null ? null : () => _export(song), onSeparate: song == null ? null : (n) => _separate(song, n)),
            Divider(height: 1, color: Qs.line),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                QsDock(id: 'stems.side', child: SizedBox(width: wide ? 340 : 150, child: _sidePanel(song, wide))),
                Expanded(child: song == null ? _empty() : _lanes(song)),
              ]),
            ),
            QsDock(id: 'stems.transport', axis: Axis.vertical, end: true, child: _transport(song, wide)),
          ]);
        }),
      ),
    );
  }

  Widget _empty() => LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          padding: const EdgeInsets.all(12),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: (c.maxHeight - 24).clamp(0.0, double.infinity), minWidth: (c.maxWidth - 24).clamp(0.0, double.infinity)),
            child: Center(child: _emptyBody()),
          ),
        ),
      );

  Widget _emptyBody() => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.graphic_eq, size: 56, color: Qs.faint),
          SizedBox(height: 12),
          Text('Import a song to start', style: Qs.title),
          SizedBox(height: 6),
          Text('Separate it into vocals, drums, bass and other, then mute the drums and play along.', style: Qs.small, textAlign: TextAlign.center),
          SizedBox(height: 18),
          QsButton('Import Audio', icon: Icons.cloud_upload_outlined, onPressed: _import),
        ]),
      );

  // ---------------------------------------------------------------------------------- side panel

  Widget _sidePanel(Song? song, bool wide) {
    return ListView(padding: EdgeInsets.all(16), children: [
      QsButton(wide ? 'Import Audio' : 'Import', icon: Icons.cloud_upload_outlined, outlined: true, expand: true, height: 46, onPressed: _import),
      SizedBox(height: 24),
      if (song != null) ...[
        Row(children: [
          QsCaps('Stems', size: 12.5),
          SizedBox(width: 6),
          Tooltip(
            message: 'Mute (M) or solo (S) stems. Drag on the timeline to loop a part.',
            child: Container(
              width: 16,
              height: 16,
              decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Qs.muted)),
              child: Center(child: Text('?', style: TextStyle(color: Qs.muted, fontSize: 10))),
            ),
          ),
        ]),
        SizedBox(height: 14),
        for (var i = 0; i < song.stems.length; i++) _StemControls(index: i, stem: song.stems[i], wide: wide),
        SizedBox(height: 12),
      ],
      QsCaps('Songs', size: 12.5),
      SizedBox(height: 10),
      Obx(() {
        final list = StemsService.to.songs;
        StemsService.to.uploads.values.toList(); // redraw while uploading
        if (list.isEmpty) return Text('No songs yet.', style: Qs.small);
        return Column(children: [
          for (final s in list) _SongTile(song: s, current: s.id == song?.id, onOpen: () => _open(s)),
        ]);
      }),
    ]);
  }

  // ---------------------------------------------------------------------------------- lanes

  Widget _lanes(Song song) {
    final (vs, ve) = _view;
    return Column(children: [
      Obx(() {
        final total = _p.length.value.inMilliseconds;
        final prog = total == 0 ? 0.0 : _p.position.value.inMilliseconds / total;
        return Padding(
          padding: EdgeInsets.symmetric(horizontal: 16),
          child: TimeRuler(
            duration: _p.length.value,
            progress: prog,
            viewStart: vs,
            viewEnd: ve,
            onSeek: _p.seekTo,
            loopStart: _p.loopOn.value ? song.loopStart : null,
            loopEnd: _p.loopOn.value ? song.loopEnd : null,
            onLoop: (a, b) => _p.setLoop(a, b),
          ),
        );
      }),
      // Chord ID: the chords of the song, lined up with the waveforms.
      ChordLane(song: song, viewStart: vs, viewEnd: ve),
      Expanded(
        child: LayoutBuilder(builder: (context, box) {
          final n = max(1, song.stems.length);
          final laneH = ((box.maxHeight - 8) / n).clamp(70.0, 200.0);
          return SingleChildScrollView(
            child: Obx(() {
              final total = _p.length.value.inMilliseconds;
              final prog = total == 0 ? 0.0 : _p.position.value.inMilliseconds / total;
              return Column(children: [
                for (var i = 0; i < song.stems.length; i++)
                  Container(
                    height: laneH,
                    margin: EdgeInsets.fromLTRB(16, 2, 16, 2),
                    decoration: BoxDecoration(color: i.isEven ? Qs.panel : Qs.raised, borderRadius: BorderRadius.circular(6)),
                    child: _lane(song, i, laneH, prog, vs, ve),
                  ),
              ]);
            }),
          );
        }),
      ),
    ]);
  }

  Widget _lane(Song song, int i, double h, double prog, double vs, double ve) {
    final st = song.stems[i];
    final anySolo = song.stems.any((x) => x.solo);
    final silent = anySolo ? !st.solo : st.muted;
    final color = Qs.stem(st.name).withValues(alpha: silent ? 0.25 : 1);
    return Stack(children: [
      WaveformView(
        peaks: st.peaks,
        color: color,
        style: WaveStyle.filled,
        height: h,
        progress: prog,
        viewStart: vs,
        viewEnd: ve,
        regionStart: _p.loopOn.value ? song.loopStart : null,
        regionEnd: _p.loopOn.value ? song.loopEnd : null,
        dimOutsideRegion: false,
        onSeek: _p.seekTo,
      ),
      if (st.peaks.isEmpty)
        Center(child: Text('${st.name}: no waveform', style: Qs.small)),
    ]);
  }

  // ---------------------------------------------------------------------------------- transport

  Widget _transport(Song? song, bool _) => LayoutBuilder(builder: (context, c) {
        final w = c.maxWidth;
        return _transportBar(song, showSpeed: w >= 560, showVolume: w >= 760, showZoom: w >= 940, roomy: w >= 480);
      });

  Widget _transportBar(Song? song, {required bool showSpeed, required bool showVolume, required bool showZoom, required bool roomy}) {
    return Container(
      height: 76,
      padding: EdgeInsets.symmetric(horizontal: roomy ? 20 : 8),
      child: Row(children: [
        if (showVolume) ...[
          Icon(Icons.volume_up_outlined, color: Qs.muted, size: 22),
          Obx(() => QsSlider(width: 170, value: _p.song.value == null ? 0.8 : _masterOf(_p.song.value!), onChanged: song == null ? null : _setAll)),
          SizedBox(width: 6),
        ],
        Obx(() => QsIconButton(Icons.repeat, tooltip: 'Loop A–B (drag on the timeline to set it)', active: _p.loopOn.value, onPressed: song == null ? null : _p.toggleLoop)),
        Spacer(),
        IconButton(onPressed: song == null ? null : _p.restart, icon: Icon(Icons.skip_previous_rounded, color: Qs.text, size: 30)),
        SizedBox(width: roomy ? 12 : 4),
        Obx(() => Material(
              color: Qs.purple,
              shape: CircleBorder(),
              child: InkWell(
                customBorder: CircleBorder(),
                onTap: song == null ? null : _p.toggle,
                child: SizedBox(
                  width: 60,
                  height: 60,
                  child: Icon(_p.playing.value ? Icons.pause_rounded : Icons.play_arrow_rounded, color: Colors.white, size: 34),
                ),
              ),
            )),
        SizedBox(width: roomy ? 12 : 4),
        IconButton(
          onPressed: song == null ? null : () => _p.seek(_p.position.value + Duration(seconds: 5)),
          icon: Icon(Icons.skip_next_rounded, color: Qs.text, size: 30),
        ),
        Spacer(),
        Obx(() => Text('${formatTime(_p.position.value)}  /  ${formatTime(_p.length.value)}', style: TextStyle(color: Qs.text, fontSize: roomy ? 15 : 12, fontFeatures: [FontFeature.tabularFigures()]))),
        if (showSpeed) ...[
          SizedBox(width: 18),
          Obx(() => QsDropdown<double>(
                value: _p.speed.value,
                items: _speedItems, // FIX: no longer a const map literal
                onChanged: _p.setSpeed,
              )),
        ],
        if (showZoom) ...[
          SizedBox(width: 14),
          QsIconButton(Icons.remove, size: 30, onPressed: () => setState(() => _zoom = max(1, _zoom / 1.5))),
          QsSlider(width: 120, value: log(_zoom) / log(32), onChanged: (v) => setState(() => _zoom = pow(32, v).toDouble().clamp(1, 32))),
          QsIconButton(Icons.add, size: 30, onPressed: () => setState(() {
                _zoom = min(32, _zoom * 1.5);
                final t = _p.length.value.inMilliseconds;
                if (t > 0) _center = _p.position.value.inMilliseconds / t;
              })),
        ],
      ]),
    );
  }

  double _masterOf(Song s) => s.stems.isEmpty ? 0.8 : s.stems.map((x) => x.volume).reduce(max);

  void _setAll(double v) {
    final s = _p.song.value;
    if (s == null) return;
    final m = _masterOf(s);
    for (var i = 0; i < s.stems.length; i++) {
      final ratio = m == 0 ? 1.0 : s.stems[i].volume / m;
      _p.setStemVolume(i, v * ratio);
    }
  }

  /// Copies the stem files to a folder the user picks (desktop) or saves them one by one (phones).
  Future<void> _export(Song s) async {
    try {
      if (Platform.isAndroid || Platform.isIOS) {
        for (final st in s.stems) {
          final ext = st.path.split('.').last;
          await FileChooser.save(name: '${s.title} - ${st.name}.$ext', bytes: await File(st.path).readAsBytes(), prompt: 'Save ${st.name}', mime: 'audio/mpeg');
        }
      } else {
        final dir = await FileChooser.pickFolder(prompt: 'Export stems to…');
        if (dir == null) return;
        for (final st in s.stems) {
          final ext = st.path.split('.').last;
          await File(st.path).copy('$dir${Platform.pathSeparator}${s.title} - ${st.name}.$ext');
        }
      }
      if (mounted) Toaster.show(context, 'Stems exported');
    } catch (e) {
      if (mounted) Toaster.show(context, 'Could not export: $e');
    }
  }
}

// ---------------------------------------------------------------------------------- top bar

/// Under the song's title: how its separation is going, or why it did not happen (with Retry).
class _SeparationLine extends StatelessWidget {
  const _SeparationLine({required this.song, this.onSeparate});

  final Song song;
  final void Function(int stems)? onSeparate;

  @override
  Widget build(BuildContext context) => Obx(() {
        StemsService.to.songs.length; // follow changes to the songs
        final s = StemsService.to.songs.firstWhereOrNull((x) => x.id == song.id) ?? song;
        final up = StemsService.to.uploads[s.id];
        final (text, color) = switch (s.status) {
          'uploading' => ('Uploading for separation ${((up ?? 0) * 100).round()}% · playing the mix meanwhile', Qs.orange),
          'processing' => ('${s.message ?? 'Separating…'} · playing the mix meanwhile', Qs.orange),
          'failed' => (s.message ?? 'Not separated', Qs.red),
          _ => StemsService.canSeparate(s)
              ? ('Mix only · not separated into stems', Qs.muted)
              : (s.artist.isEmpty ? '${s.stems.length} stems' : s.artist, Qs.muted),
        };
        final retry = onSeparate != null && StemsService.canSeparate(s);
        final here = StemsService.to.separatingHere(s);
        return Row(children: [
          Flexible(child: Text(text, overflow: TextOverflow.ellipsis, style: TextStyle(color: color, fontSize: 13.5))),
          if (here) ...[
            const SizedBox(width: 10),
            QsPressable(
              onTap: () => StemsService.to.cancelHere(s),
              child: Text('Cancel', style: TextStyle(color: Qs.purple, fontSize: 13.5, fontWeight: FontWeight.w600)),
            ),
          ],
          if (retry) ...[
            const SizedBox(width: 10),
            QsPressable(
              onTap: () => onSeparate!(StemsService.to.stemsAskedFor(s)),
              child: Text(s.status == 'failed' ? 'Try again' : 'Separate', style: TextStyle(color: Qs.purple, fontSize: 13.5, fontWeight: FontWeight.w600)),
            ),
          ],
        ]);
      });
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.song, required this.onExport, this.onSeparate});

  final Song? song;
  final VoidCallback? onExport;

  /// Separate the song (only its mix so far) into this many stems.
  final void Function(int stems)? onSeparate;

  static const keys = [
    'C Major', 'C Minor', 'C# Major', 'C# Minor', 'D Major', 'D Minor', 'Eb Major', 'Eb Minor', 'E Major', 'E Minor',
    'F Major', 'F Minor', 'F# Major', 'F# Minor', 'G Major', 'G Minor', 'Ab Major', 'Ab Minor', 'A Major', 'A Minor',
    'Bb Major', 'Bb Minor', 'B Major', 'B Minor',
  ];

  @override
  Widget build(BuildContext context) {
    final s = song;
    return LayoutBuilder(builder: (context, c) => _bar(context, s, c.maxWidth > 640));
  }

  Widget _bar(BuildContext context, Song? s, bool wide) {
    return Container(
      height: 74,
      padding: EdgeInsets.symmetric(horizontal: 20),
      child: Row(children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: RadialGradient(colors: [Qs.field, Qs.raised]),
            border: Border.all(color: Qs.line),
          ),
          child: Icon(Icons.album, color: Qs.text, size: 22),
        ),
        SizedBox(width: 14),
        Expanded(
          child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(s?.title ?? 'Stem player', overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 16, fontWeight: FontWeight.w600)),
            if (s == null)
              Text('Separate a song and play along', style: TextStyle(color: Qs.muted, fontSize: 13.5))
            else
              _SeparationLine(song: s, onSeparate: onSeparate),
          ]),
        ),
        if (s != null && wide) ...[
          QsDropdown<int>(
            value: (s.bpm ?? 0).round(),
            label: 'BPM',
            items: {
              if (s.bpm != null) ...{
                (s.bpm! / 2).round(): '${(s.bpm! / 2).round()} BPM',
                s.bpm!.round(): '${s.bpm!.round()} BPM',
                (s.bpm! * 2).round(): '${(s.bpm! * 2).round()} BPM',
              } else
                0: 'BPM —',
            },
            onChanged: (v) {
              if (v <= 0) return;
              s.bpm = v.toDouble();
              StemsService.to.save(s);
              StemPlayer.to.version.value++;
            },
          ),
          SizedBox(width: 10),
          QsDropdown<String>(
            value: s.key ?? '',
            label: 'Key —',
            items: {for (final k in keys) k: k},
            onChanged: (v) {
              s.key = v;
              StemsService.to.save(s);
              StemPlayer.to.version.value++;
            },
          ),
          SizedBox(width: 10),
        ],
        QsButton('Export', icon: Icons.ios_share, onPressed: onExport),
        SizedBox(width: 6),
        PopupMenuButton<String>(
          icon: Icon(Icons.more_horiz, color: Qs.text),
          color: Qs.raised,
          enabled: s != null,
          onSelected: (v) async {
            final p = StemPlayer.to;
            switch (v) {
              case 'drumless':
                p.without('Drums');
              case 'drums':
                p.only('Drums');
              case 'karaoke':
                p.without('Vocals');
              case 'all':
                for (var i = 0; i < (s?.stems.length ?? 0); i++) {
                  s!.stems[i].muted = false;
                  s.stems[i].solo = false;
                }
                p.setStemVolume(0, s!.stems.first.volume);
              case 'sep6':
                onSeparate?.call(6);
              case 'sep4':
                onSeparate?.call(4);
              case 'sep2':
                onSeparate?.call(2);
              case 'delete':
                if (await confirmDeleteSong(context, s!)) await StemsService.to.delete(s);
            }
          },
          itemBuilder: (c) => [
            if (s != null && StemsService.canSeparate(s)) ...[
              PopupMenuItem(value: 'sep6', child: Text('Separate into 6 stems (adds guitar, piano)')),
              PopupMenuItem(value: 'sep4', child: Text('Separate into 4 stems')),
              PopupMenuItem(value: 'sep2', child: Text('Separate into vocals + instrumental')),
              PopupMenuDivider(),
            ],
            PopupMenuItem(value: 'drumless', child: Text('Drumless (mute drums)')),
            PopupMenuItem(value: 'drums', child: Text('Drums only')),
            PopupMenuItem(value: 'karaoke', child: Text('No vocals')),
            PopupMenuItem(value: 'all', child: Text('All stems on')),
            PopupMenuDivider(),
            PopupMenuItem(value: 'delete', child: Text('Delete this song')),
          ],
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------------- stem controls

class _StemControls extends StatelessWidget {
  const _StemControls({required this.index, required this.stem, required this.wide});

  final int index;
  final Stem stem;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final p = StemPlayer.to;
    final c = Qs.stem(stem.name);
    return Padding(
      padding: EdgeInsets.only(bottom: 22),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: wide ? 58 : 40,
            height: wide ? 58 : 40,
            decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(8)),
            child: Icon(Qs.stemIcon(stem.name), color: Colors.white.withValues(alpha: 0.9), size: wide ? 28 : 20),
          ),
          SizedBox(width: 14),
          Expanded(child: Text(stem.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 16, fontWeight: FontWeight.w500))),
        ]),
        SizedBox(height: 10),
        Row(children: [
          Container(
            padding: EdgeInsets.all(3),
            decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(6)),
            child: Row(children: [
              QsToggleBox('M', on: stem.muted, color: Qs.red, onTap: () => p.toggleMute(index), size: 30),
              SizedBox(width: 3),
              QsToggleBox('S', on: stem.solo, color: Qs.yellow, onTap: () => p.toggleSolo(index), size: 30),
            ]),
          ),
          if (wide) Expanded(child: QsSlider(value: stem.volume, color: c, onChanged: (v) => p.setStemVolume(index, v))),
          if (wide)
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, color: Qs.muted, size: 20),
              color: Qs.raised,
              onSelected: (v) => v == 'only' ? p.only(stem.name) : p.without(stem.name),
              itemBuilder: (c) => [
                PopupMenuItem(value: 'only', child: Text('Only ${stem.name}')),
                PopupMenuItem(value: 'without', child: Text('Without ${stem.name}')),
              ],
            ),
        ]),
      ]),
    );
  }
}

/// Asks before a song (its stems and its copy of the file) is removed from this device and,
/// when it was separated there, from the Qsounds server.
Future<bool> confirmDeleteSong(BuildContext context, Song song) async =>
    await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: Qs.raised,
        title: Text('Delete "${song.title}"?', style: TextStyle(color: Qs.text)),
        content: Text(
          'Its stems and the copy of the song kept by Qsounds are removed${song.serverId != null ? ', on this device and on the server' : ''}. '
          'The file you imported it from is not touched.',
          style: TextStyle(color: Qs.muted),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, true), child: Text('Delete', style: TextStyle(color: Qs.red))),
        ],
      ),
    ) ==
    true;

class _SongTile extends StatelessWidget {
  const _SongTile({required this.song, required this.current, required this.onOpen});

  final Song song;
  final bool current;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final up = StemsService.to.uploads[song.id];
    final sub = switch (song.status) {
      'uploading' => 'Uploading ${((up ?? 0) * 100).round()}%',
      'processing' => song.message ?? 'Separating…',
      'failed' => song.message ?? 'Not separated',
      _ => '${song.stems.length} stem${song.stems.length == 1 ? '' : 's'}${song.bpm != null ? ' · ${song.bpm!.round()} BPM' : ''}',
    };
    return Material(
      color: current ? Qs.purpleWash : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: song.ready ? onOpen : null,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 8, horizontal: 8),
          child: Row(children: [
            Icon(
              song.status == 'failed' ? Icons.error_outline : (song.ready && !song.separating ? Icons.music_note : Icons.hourglass_top),
              size: 18,
              color: song.status == 'failed' ? Qs.red : (song.ready && !song.separating ? Qs.purple : Qs.orange),
            ),
            SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(song.title, overflow: TextOverflow.ellipsis, style: Qs.body),
                Text(sub, overflow: TextOverflow.ellipsis, style: Qs.small),
              ]),
            ),
            Tooltip(
              message: 'Delete this song',
              child: QsPressable(
                onTap: () async {
                  if (await confirmDeleteSong(context, song)) await StemsService.to.delete(song);
                },
                child: Padding(padding: EdgeInsets.all(4), child: Icon(Icons.delete_outline, size: 18, color: Qs.muted)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}