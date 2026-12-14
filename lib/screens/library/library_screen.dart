import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../audio/drum_voice.dart';
import '../../audio/sample_player.dart';
import '../../controllers/nav.dart';
import '../../core/config.dart';
import '../../data/local_db.dart';
import '../../data/sample.dart';
import '../../services/file_chooser.dart';
import '../../services/library_service.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/waveform.dart';
import '../../ui/widgets.dart';
import '../../widgets/toast.dart';

/// The sample library: the user's own sounds, browsed by category and pack, previewed with a
/// waveform, cropped, rated, tagged, and put on kit pieces for the sequencer.
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({super.key});

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen> {
  String _view = 'all'; // all | favorites | recent | trash
  String _category = '';
  String _pack = '';
  String _query = '';
  List<Sample> _list = [];
  Map<String, int> _cats = {};
  Map<String, int> _packs = {};
  int _total = 0;
  Sample? _sel;
  List<double> _peaks = const [];
  late final Worker _watch;
  final _search = TextEditingController();

  static const _chips = {
    'Kick': 'Kicks', 'Snare': 'Snares', 'Clap': 'Claps', 'Hat': 'Hats', 'Cymbal': 'Cymbals', 'Perc': 'Perc', 'Tom': 'Toms',
    'Loop': 'Loops', 'Bass': 'Bass', 'Synth': 'Synth', 'Vocal': 'Vocals', 'FX': 'FX', 'Atmosphere': 'Atmosphere',
  };

  static List<Color> get _catColors => [Qs.cyan, Qs.purple, Qs.green, Qs.orange, Qs.magenta, Qs.yellow, const Color(0xFF5577E8), const Color(0xFFE5866B)];

  @override
  void initState() {
    super.initState();
    _watch = ever(LibraryService.to.version, (_) => _load());
    _load();
  }

  @override
  void dispose() {
    _watch.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final db = LocalDb.instance;
    final list = await db.samples(view: _view, category: _category, pack: _pack, query: _query);
    final (cats, packs, total) = await db.sampleCounts();
    if (!mounted) return;
    setState(() {
      _list = list;
      _cats = cats;
      _packs = packs;
      _total = total;
      if (_sel != null) _sel = list.where((s) => s.id == _sel!.id).firstOrNull ?? _sel;
    });
  }

  Future<void> _select(Sample s, {bool play = true}) async {
    setState(() {
      _sel = s;
      _peaks = const [];
    });
    if (play && SamplePlayer.to.autoPreview.value) {
      SamplePlayer.to.play(s);
      LibraryService.to.markPlayed(s);
    }
    final p = await LibraryService.to.peaks(s);
    if (mounted && _sel?.id == s.id) setState(() => _peaks = p);
  }

  void _filter({String? view, String? category, String? pack}) {
    setState(() {
      if (view != null) _view = view;
      if (category != null) _category = category;
      if (pack != null) _pack = pack;
    });
    _load();
  }

  void _reset() {
    _search.clear();
    setState(() {
      _view = 'all';
      _category = '';
      _pack = '';
      _query = '';
    });
    _load();
  }

  Future<void> _addSounds() async {
    final lib = LibraryService.to;
    int added;
    if (AppConfig.isDesktop) {
      final dir = await FileChooser.pickFolder(prompt: 'Choose a folder of samples');
      if (dir == null) return;
      added = await lib.addFolder(dir);
    } else {
      final paths = await FileChooser.pickPaths(extensions: FileChooser.audioExtensions, prompt: 'Choose sounds', multiple: true);
      if (paths.isEmpty) return;
      added = await lib.importFiles(paths);
    }
    if (mounted) Toaster.show(context, '$added new sample${added == 1 ? '' : 's'} in the library');
  }

  Future<void> _putOnKit(Sample s) async {
    final v = await showModalBottomSheet<DrumVoice>(
      context: context,
      backgroundColor: Qs.panel,
      builder: (c) => SafeArea(
        child: ListView(shrinkWrap: true, children: [
          Padding(padding: EdgeInsets.all(16), child: QsCaps('Put "${s.name}" on…')),
          for (final f in DrumVoice.kitVoices)
            ListTile(
              leading: Container(width: 14, height: 14, decoration: BoxDecoration(color: Qs.voice(f), borderRadius: BorderRadius.circular(3))),
              title: Text(f.label, style: Qs.body),
              trailing: LibraryService.to.kitMap[f] == s.id ? Icon(Icons.check, color: Qs.green) : null,
              onTap: () => Navigator.pop(c, f),
            ),
        ]),
      ),
    );
    if (v == null) return;
    try {
      await LibraryService.to.assign(v, s);
      if (mounted) Toaster.show(context, '${s.name} is now your ${v.label}');
      setState(() {});
    } catch (e) {
      if (mounted) Toaster.show(context, '$e');
    }
  }

  Future<void> _reveal(Sample s) async {
    try {
      if (Platform.isMacOS) {
        await Process.run('open', ['-R', s.path]);
      } else if (Platform.isWindows) {
        await Process.run('explorer', ['/select,', s.path]);
      } else if (Platform.isLinux) {
        await Process.run('xdg-open', [File(s.path).parent.path]);
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final wide = w > 1150;
    final medium = w > 760;
    return Container(
      color: Qs.bg,
      child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        if (medium) QsDock(id: 'lib.sidebar', child: SizedBox(width: 260, child: _sidebar())),
        Expanded(child: _center(medium)),
        if (wide) QsDock(id: 'lib.inspector', end: true, child: SizedBox(width: 330, child: _inspector())),
      ]),
    );
  }

  // ---------------------------------------------------------------------------------- sidebar

  Widget _sidebar() {
    Widget nav(String view, IconData icon, Color color, String label) {
      final on = _view == view && _category.isEmpty && _pack.isEmpty;
      return Padding(
        padding: EdgeInsets.only(bottom: 4),
        child: Material(
          color: on ? Qs.purpleWash : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          child: InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () => _filter(view: view, category: '', pack: ''),
            child: Container(
              height: 44,
              padding: EdgeInsets.symmetric(horizontal: 12),
              decoration: on ? BoxDecoration(borderRadius: BorderRadius.circular(8), border: Border(left: BorderSide(color: Qs.purple, width: 3))) : null,
              child: Row(children: [
                Icon(icon, size: 19, color: color),
                SizedBox(width: 12),
                Text(label, style: TextStyle(color: on ? Qs.text : Qs.text.withValues(alpha: 0.85), fontSize: 15)),
              ]),
            ),
          ),
        ),
      );
    }

    Widget countRow(String label, int n, Color dot, bool on, VoidCallback onTap) => InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Container(
            height: 40,
            padding: EdgeInsets.symmetric(horizontal: 10),
            decoration: on ? BoxDecoration(color: Qs.purpleWash, borderRadius: BorderRadius.circular(6)) : null,
            child: Row(children: [
              Container(width: 9, height: 9, decoration: BoxDecoration(color: dot, borderRadius: BorderRadius.circular(2))),
              SizedBox(width: 12),
              Expanded(child: Text(label.isEmpty ? '—' : label, overflow: TextOverflow.ellipsis, style: TextStyle(color: on ? Qs.text : Qs.text.withValues(alpha: 0.9), fontSize: 14))),
              Text('$n', style: TextStyle(color: Qs.muted, fontSize: 13)),
            ]),
          ),
        );

    final cats = _cats.entries.toList();
    final packs = _packs.entries.toList();
    return Container(
      color: Qs.panel,
      child: Column(children: [
        Expanded(
          child: ListView(padding: EdgeInsets.all(16), children: [
            QsCaps('Library', padding: EdgeInsets.only(bottom: 12)),
            nav('all', Icons.folder, Qs.yellow, 'All Samples'),
            nav('favorites', Icons.star_rounded, Qs.yellow, 'Favorites'),
            nav('recent', Icons.schedule, Qs.text, 'Recent'),
            nav('trash', Icons.delete_outline, Qs.muted, 'Trash'),
            SizedBox(height: 12),
            Obx(() => QsButton(
                  LibraryService.to.scanning.value ? (LibraryService.to.scanStatus.value.isEmpty ? 'Scanning…' : LibraryService.to.scanStatus.value) : 'Refresh library',
                  icon: Icons.sync,
                  outlined: true,
                  expand: true,
                  onPressed: LibraryService.to.scanning.value ? null : () => LibraryService.to.scan(),
                )),
            SizedBox(height: 8),
            QsButton(AppConfig.isDesktop ? 'Add a folder' : 'Import sounds', icon: Icons.add, expand: true, onPressed: _addSounds),
            SizedBox(height: 24),
            QsCaps('Sample categories', padding: EdgeInsets.only(bottom: 8)),
            for (var i = 0; i < cats.length; i++)
              countRow(cats[i].key, cats[i].value, _catColors[i % _catColors.length], _category == cats[i].key,
                  () => _filter(view: 'all', category: _category == cats[i].key ? '' : cats[i].key)),
            if (cats.isEmpty) Text('No samples yet.', style: Qs.small),
            SizedBox(height: 24),
            QsCaps('Installed packs', padding: EdgeInsets.only(bottom: 8)),
            for (final e in packs)
              countRow(e.key, e.value, Qs.cyan, _pack == e.key, () => _filter(view: 'all', pack: _pack == e.key ? '' : e.key)),
          ]),
        ),
        Container(
          padding: EdgeInsets.all(16),
          decoration: BoxDecoration(border: Border(top: BorderSide(color: Qs.line))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Obx(() => Text('Total samples: $_total · On my kit: ${LibraryService.to.kitMap.length}', style: Qs.small)),
            SizedBox(height: 10),
            QsButton('Open my kit in the sequencer', icon: Icons.grid_on, expand: true, height: 44, color: Qs.purpleDeep, onPressed: () => Nav.go(Nav.sequencer)),
          ]),
        ),
      ]),
    );
  }

  // ---------------------------------------------------------------------------------- centre

  Widget _center(bool medium) {
    final s = _sel;
    return Column(children: [
      if (s != null) QsDock(id: 'lib.preview', axis: Axis.vertical, divider: false, child: _preview(s, medium)),
      Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Row(children: [
          _crumb('All Samples', () => _reset(), active: _pack.isEmpty && _category.isEmpty),
          if (_pack.isNotEmpty) ...[_sep(), _crumb(_pack, () => _filter(category: ''), active: _category.isEmpty)],
          if (_category.isNotEmpty) ...[_sep(), _crumb(_category, () {}, active: true)],
          if (_view != 'all') ...[_sep(), _crumb(_view[0].toUpperCase() + _view.substring(1), () {}, active: true)],
        ]),
      ),
      Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 0),
        child: Row(children: [
          Expanded(
            child: SizedBox(
              height: 46,
              child: TextField(
                controller: _search,
                style: Qs.body,
                decoration: InputDecoration(
                  hintText: 'Search samples…',
                  hintStyle: TextStyle(color: Qs.faint),
                  prefixIcon: Icon(Icons.search, color: Qs.muted, size: 20),
                  filled: true,
                  fillColor: Qs.panel,
                  contentPadding: EdgeInsets.symmetric(horizontal: 14),
                ),
                onChanged: (v) {
                  _query = v;
                  _load();
                },
              ),
            ),
          ),
          SizedBox(width: 12),
          Obx(() => QsPill('Kit: ${LibraryService.to.kitMap.isEmpty ? 'Built-in' : '${LibraryService.to.kitMap.length} own'}', dense: true, selected: true, color: Qs.cyan, onTap: () => Nav.go(Nav.sequencer))),
          SizedBox(width: 12),
          Text('${_list.length} samples', style: Qs.small),
        ]),
      ),
      SizedBox(
        height: 54,
        child: ListView(scrollDirection: Axis.horizontal, padding: EdgeInsets.fromLTRB(20, 10, 20, 4), children: [
          for (final e in _chips.entries)
            Padding(
              padding: EdgeInsets.only(right: 8),
              child: QsPill(e.key, dense: false, selected: _category == e.value, onTap: () => _filter(category: _category == e.value ? '' : e.value)),
            ),
        ]),
      ),
      Container(
        margin: EdgeInsets.fromLTRB(20, 8, 20, 6),
        padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(color: Qs.greenDeep.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.greenDeep)),
        child: Row(children: [
          Text('Showing: ${_list.length} results', style: TextStyle(color: Qs.green, fontSize: 13.5)),
          Spacer(),
          GestureDetector(
            onTap: _reset,
            child: Text('Reset all filters', style: TextStyle(color: Qs.green, fontSize: 13.5, decoration: TextDecoration.underline, decorationColor: Qs.green)),
          ),
        ]),
      ),
      Expanded(child: _list.isEmpty ? _emptyList() : (medium ? _table() : _phoneList())),
    ]);
  }

  Widget _crumb(String t, VoidCallback onTap, {bool active = false}) => GestureDetector(
        onTap: onTap,
        child: Text(t, style: TextStyle(color: active ? Qs.text : Qs.green, fontSize: 14, fontWeight: active ? FontWeight.w600 : FontWeight.w400)),
      );

  Widget _sep() => Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Text('›', style: TextStyle(color: Qs.faint)));

  Widget _emptyList() => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.library_music_outlined, size: 50, color: Qs.faint),
          SizedBox(height: 10),
          Text(_total == 0 ? 'Your sample library is empty' : 'No samples match', style: Qs.title),
          SizedBox(height: 6),
          Text(_total == 0 ? (AppConfig.isDesktop ? 'Add a folder of samples to start.' : 'Import some sounds to start.') : 'Try another search or category.', style: Qs.small),
          SizedBox(height: 16),
          if (_total == 0) QsButton(AppConfig.isDesktop ? 'Add a folder' : 'Import sounds', icon: Icons.add, onPressed: _addSounds),
        ]),
      );

  // The big preview: name, details, waveform with crop handles, transport.
  Widget _preview(Sample s, bool medium) {
    final sp = SamplePlayer.to;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 16, 20, 12),
      decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(s.name, style: Qs.title, overflow: TextOverflow.ellipsis),
        SizedBox(height: 12),
        Container(
          padding: EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.line)),
          child: Wrap(spacing: medium ? 48 : 20, runSpacing: 10, children: [
            QsStat('Duration', s.durationMs == 0 ? '—' : '${(s.durationMs / 1000).toStringAsFixed(2)}s'),
            QsStat('Sample rate', s.sampleRate == 0 ? '—' : '${(s.sampleRate / 1000).toStringAsFixed(1)}kHz'),
            QsStat('Bit depth', s.bitDepth == 0 ? '—' : '${s.bitDepth}-bit'),
            QsStat('Channels', switch (s.channels) { 0 => '—', 1 => 'Mono', 2 => 'Stereo', _ => '${s.channels} ch' }),
            QsStat('BPM', s.bpm?.round().toString() ?? '—'),
            QsStat('Key', s.key ?? '—'),
          ]),
        ),
        SizedBox(height: 10),
        Obx(() {
          final total = sp.length.value.inMicroseconds;
          final playingThis = sp.current.value?.id == s.id && sp.playing.value;
          final prog = total == 0 || !playingThis ? null : sp.position.value.inMicroseconds / total;
          return Column(children: [
            WaveformView(peaks: _peaks, color: Qs.purple.withValues(alpha: 0.8), height: 26, style: WaveStyle.filled, background: Qs.purple.withValues(alpha: 0.25), progress: prog),
            SizedBox(height: 6),
            WaveformView(
              peaks: _peaks,
              color: Qs.green,
              height: medium ? 110 : 80,
              background: Qs.waveBg,
              progress: prog,
              regionStart: s.cropStart,
              regionEnd: s.cropEnd,
              onRegionChanged: (a, b) {
                setState(() {
                  s.cropStart = a;
                  s.cropEnd = b;
                });
              },
              onSeek: (_) => sp.play(s),
            ),
          ]);
        }),
        SizedBox(height: 10),
        Row(children: [
          Obx(() => QsIconButton(sp.playing.value ? Icons.pause : Icons.play_arrow, tooltip: 'Play', onPressed: () => sp.playing.value ? sp.stop() : sp.play(s))),
          SizedBox(width: 8),
          QsIconButton(Icons.stop, tooltip: 'Stop', onPressed: sp.stop),
          SizedBox(width: 8),
          Obx(() => QsIconButton(Icons.repeat, tooltip: 'Loop', active: sp.loop.value, color: Qs.green, onPressed: () => sp.loop.value = !sp.loop.value)),
          SizedBox(width: 8),
          QsIconButton(Icons.save_outlined, tooltip: 'Keep this crop', onPressed: () async {
            await LibraryService.to.update(s);
            if (LibraryService.to.voicesOf(s).isNotEmpty) await LibraryService.to.rebuildKit();
            if (mounted) Toaster.show(context, 'Crop saved');
          }),
          SizedBox(width: 12),
          if (medium) Expanded(child: Text('Drag START / END on the waveform to crop', style: Qs.small)) else Spacer(),
          Obx(() => Row(children: [
                Checkbox(value: sp.autoPreview.value, activeColor: Qs.purple, onChanged: (v) => sp.autoPreview.value = v ?? true),
                Text('Auto preview', style: Qs.small),
              ])),
        ]),
      ]),
    );
  }

  // ---------------------------------------------------------------------------------- table

  static const _cols = [('ACTIONS', 120.0), ('FILENAME', 0.0), ('PACK', 170.0), ('CATEGORY', 110.0), ('LENGTH', 80.0), ('SAMPLE RATE', 100.0), ('KEY', 60.0), ('BPM', 60.0), ('RATING', 100.0)];

  Widget _table() {
    return Column(children: [
      Container(
        height: 40,
        margin: EdgeInsets.symmetric(horizontal: 20),
        child: Row(children: [
          for (final c in _cols)
            c.$2 == 0 ? Expanded(child: Text(c.$1, style: Qs.caps(size: 12))) : SizedBox(width: c.$2, child: Text(c.$1, style: Qs.caps(size: 12))),
        ]),
      ),
      Divider(height: 1, color: Qs.line),
      Expanded(
        child: ListView.builder(
          padding: EdgeInsets.only(bottom: 20),
          itemCount: _list.length,
          itemExtent: 52,
          itemBuilder: (context, i) => _row(_list[i]),
        ),
      ),
    ]);
  }

  Widget _row(Sample s) {
    final on = _sel?.id == s.id;
    final sp = SamplePlayer.to;
    final onKit = LibraryService.to.voicesOf(s).isNotEmpty;
    return Material(
      color: on ? Qs.purpleWash : Colors.transparent,
      child: InkWell(
        onTap: () => _select(s),
        onDoubleTap: () => _putOnKit(s),
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: on ? Qs.purple : Colors.transparent, width: 3), bottom: BorderSide(color: Qs.lineSoft)),
          ),
          child: Row(children: [
            SizedBox(
              width: 120,
              child: Row(children: [
                QsIconButton(Icons.play_arrow, size: 30, iconSize: 16, onPressed: () {
                  _select(s, play: false);
                  sp.play(s);
                }),
                SizedBox(width: 6),
                QsIconButton(Icons.stop, size: 30, iconSize: 14, onPressed: sp.stop),
                SizedBox(width: 6),
                QsIconButton(onKit ? Icons.check : Icons.add, size: 30, iconSize: 15, active: onKit, color: Qs.green, tooltip: 'Put on a kit piece', onPressed: () => _putOnKit(s)),
              ]),
            ),
            Expanded(
              child: Row(children: [
                Icon(Icons.graphic_eq, size: 15, color: Qs.muted),
                SizedBox(width: 8),
                Expanded(child: Text(s.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontWeight: FontWeight.w600, fontSize: 14))),
              ]),
            ),
            SizedBox(width: 170, child: Text(s.pack, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 13))),
            SizedBox(width: 110, child: Text(s.category, style: Qs.body)),
            SizedBox(width: 80, child: Text(_len(s.durationMs), style: Qs.body)),
            SizedBox(width: 100, child: Text(s.sampleRate == 0 ? '—' : '${s.sampleRate}', style: Qs.body)),
            SizedBox(width: 60, child: Text(s.key ?? '—', style: Qs.body)),
            SizedBox(width: 60, child: Text(s.bpm?.round().toString() ?? '—', style: Qs.body)),
            SizedBox(width: 100, child: QsStars(value: s.rating, size: 15, onChanged: (v) {
              s.rating = v;
              LibraryService.to.update(s);
            })),
          ]),
        ),
      ),
    );
  }

  Widget _phoneList() => ListView.builder(
        itemCount: _list.length,
        itemBuilder: (context, i) {
          final s = _list[i];
          final on = _sel?.id == s.id;
          return ListTile(
            selected: on,
            selectedTileColor: Qs.purpleWash,
            leading: QsIconButton(Icons.play_arrow, size: 34, onPressed: () => SamplePlayer.to.play(s)),
            title: Text(s.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontWeight: FontWeight.w600)),
            subtitle: Text('${s.category} · ${_len(s.durationMs)}${s.key != null ? ' · ${s.key}' : ''}', style: Qs.small),
            trailing: IconButton(icon: Icon(Icons.more_vert, color: Qs.muted), onPressed: () => _phoneInspector(s)),
            onTap: () => _select(s),
          );
        },
      );

  void _phoneInspector(Sample s) {
    _select(s, play: false);
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Qs.panel,
      isScrollControlled: true,
      builder: (c) => SizedBox(height: MediaQuery.sizeOf(c).height * 0.8, child: _inspector()),
    );
  }

  static String _len(int ms) => ms == 0 ? '—' : (ms < 1000 ? '${ms}ms' : '${(ms / 1000).toStringAsFixed(1)}s');

  // ---------------------------------------------------------------------------------- inspector

  Widget _inspector() {
    final s = _sel;
    if (s == null) {
      return Container(color: Qs.panel, child: Center(child: Text('Select a sample', style: Qs.small)));
    }
    final sp = SamplePlayer.to;
    final lib = LibraryService.to;
    Widget kv(String k, String v) => Padding(
          padding: EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 96, child: Text(k, style: TextStyle(color: Qs.muted, fontSize: 14))),
            Expanded(child: Text(v, textAlign: TextAlign.right, style: TextStyle(color: Qs.text, fontSize: 14))),
          ]),
        );
    return Container(
      color: Qs.panel,
      child: ListView(padding: EdgeInsets.all(18), children: [
        Obx(() {
          final total = sp.length.value.inMicroseconds;
          final playingThis = sp.current.value?.id == s.id && sp.playing.value;
          return WaveformView(
            peaks: _peaks,
            color: Qs.green,
            height: 100,
            background: Qs.waveBg,
            progress: total == 0 || !playingThis ? null : sp.position.value.inMicroseconds / total,
            onSeek: (_) => sp.play(s),
          );
        }),
        SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          QsIconButton(Icons.play_arrow, size: 42, onPressed: () => sp.play(s)),
          QsIconButton(Icons.stop, size: 42, onPressed: sp.stop),
          SizedBox(
            height: 42,
            child: QsButton(lib.voicesOf(s).isEmpty ? 'KIT' : '✓ KIT', icon: Icons.grid_on, onPressed: () => _putOnKit(s)),
          ),
          QsIconButton(s.favorite ? Icons.star_rounded : Icons.star_outline_rounded, size: 42, active: s.favorite, color: Qs.yellow, tooltip: 'Favourite', onPressed: () {
            setState(() => s.favorite = !s.favorite);
            lib.update(s);
          }),
          QsIconButton(Icons.content_copy, size: 42, tooltip: 'Copy file path', onPressed: () {
            Clipboard.setData(ClipboardData(text: s.path));
            Toaster.show(context, 'Path copied');
          }),
          if (AppConfig.isDesktop) QsIconButton(Icons.folder_open, size: 42, tooltip: 'Show in folder', color: Qs.yellow, onPressed: () => _reveal(s)),
          QsIconButton(s.trashed ? Icons.restore_from_trash : Icons.delete_outline, size: 42, tooltip: s.trashed ? 'Restore' : 'Move to trash', onPressed: () {
            setState(() => s.trashed = !s.trashed);
            lib.update(s);
          }),
        ]),
        SizedBox(height: 18),
        kv('Pack', s.pack),
        Padding(
          padding: EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            SizedBox(width: 96, child: Text('Category', style: TextStyle(color: Qs.muted, fontSize: 14))),
            Spacer(),
            DropdownButton<String>(
              value: LibraryService.categories.contains(s.category) ? s.category : 'Other',
              dropdownColor: Qs.raised,
              underline: SizedBox.shrink(),
              style: TextStyle(color: Qs.text, fontSize: 14),
              items: [for (final c in LibraryService.categories) DropdownMenuItem(value: c, child: Text(c))],
              onChanged: (v) {
                if (v == null) return;
                setState(() => s.category = v);
                lib.update(s);
              },
            ),
          ]),
        ),
        kv('Type', s.type),
        kv('Length', _len(s.durationMs)),
        kv('Sample rate', s.sampleRate == 0 ? '—' : '${s.sampleRate} Hz'),
        kv('Bit depth', s.bitDepth == 0 ? '—' : '${s.bitDepth} bit'),
        kv('BPM', s.bpm?.round().toString() ?? '—'),
        kv('Key', s.key ?? '—'),
        kv('Size', s.sizeBytes < 1024 * 1024 ? '${(s.sizeBytes / 1024).toStringAsFixed(1)} KB' : '${(s.sizeBytes / 1048576).toStringAsFixed(1)} MB'),
        kv('On kit', lib.voicesOf(s).isEmpty ? '—' : lib.voicesOf(s).map((v) => v.label).join(', ')),
        Padding(
          padding: EdgeInsets.symmetric(vertical: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 96, child: Text('File path', style: TextStyle(color: Qs.muted, fontSize: 14))),
            Expanded(child: SelectableText(s.path, style: TextStyle(color: Qs.text, fontSize: 12))),
          ]),
        ),
        SizedBox(height: 16),
        QsCaps('Tags'),
        SizedBox(height: 10),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final t in [s.category, if (s.key != null) s.key!, ...s.tags])
            InputChip(
              label: Text(t),
              backgroundColor: Qs.purpleWash,
              labelStyle: TextStyle(color: Qs.text),
              side: BorderSide(color: Qs.purple),
              onDeleted: s.tags.contains(t)
                  ? () {
                      setState(() => s.tags.remove(t));
                      lib.update(s);
                    }
                  : null,
            ),
          ActionChip(
            avatar: Icon(Icons.add, size: 16, color: Qs.muted),
            label: Text('Tag'),
            backgroundColor: Qs.raised,
            labelStyle: TextStyle(color: Qs.muted),
            onPressed: () => _addTag(s),
          ),
        ]),
        SizedBox(height: 14),
        QsStars(value: s.rating, size: 24, onChanged: (v) {
          setState(() => s.rating = v);
          lib.update(s);
        }),
      ]),
    );
  }

  Future<void> _addTag(Sample s) async {
    final t = TextEditingController();
    final tag = await showDialog<String>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text('Add a tag'),
        content: TextField(controller: t, autofocus: true, decoration: InputDecoration(hintText: 'Punchy, Dark, Afro…'), onSubmitted: (v) => Navigator.pop(c, v)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, t.text), child: Text('Add')),
        ],
      ),
    );
    final v = tag?.trim() ?? '';
    if (v.isEmpty || s.tags.contains(v)) return;
    setState(() => s.tags.add(v));
    await LibraryService.to.update(s);
  }
}
