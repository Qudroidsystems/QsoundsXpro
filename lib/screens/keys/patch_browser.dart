import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/keys/keys_service.dart';
import '../../audio/keys/patch_file.dart';
import '../../audio/keys/synth_patch.dart';
import '../../services/file_chooser.dart';
import '../../ui/toast.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';

/// The synth patches: narrowed by category, favourites or the player's own, and by [query], with
/// arrows that step through what is listed.
class PatchBrowser extends StatefulWidget {
  const PatchBrowser({super.key, required this.layer, required this.query, required this.onPick, required this.onNew});

  /// The layer a patch is put on (its patch is marked in the list); past the last one: a new layer.
  final int layer;
  final String query;
  final Future<void> Function(SynthPatch p) onPick;
  final VoidCallback onNew;

  @override
  State<PatchBrowser> createState() => _PatchBrowserState();
}

class _PatchBrowserState extends State<PatchBrowser> {
  static const _all = 'All', _favourites = 'Favourites', _mine = 'Mine';

  KeysService get _k => KeysService.to;
  String _show = _all;

  bool _in(SynthPatch p) => switch (_show) {
        _all => true,
        _favourites => _k.synthFavourites.contains(p.id),
        _mine => !p.factory,
        _ => p.group == _show,
      };

  /// What is listed, by category.
  Map<String, List<SynthPatch>> _groups() {
    final found = _k.synthPatches.where((p) => _in(p) && p.matches(widget.query)).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return {
      for (final c in SynthPatch.categories)
        if (found.any((p) => p.group == c)) c: [for (final p in found) if (p.group == c) p],
    };
  }

  void _step(List<SynthPatch> list, String? playing, int by) {
    if (list.isEmpty) return;
    final at = list.indexWhere((p) => p.sound == playing);
    widget.onPick(list[at < 0 ? (by > 0 ? 0 : list.length - 1) : (at + by) % list.length]);
  }

  /// Adds patch files to the player's patches and plays the first.
  Future<void> _load() async {
    final paths = await FileChooser.pickPaths(extensions: const [PatchFile.extension], prompt: 'Choose Qsounds patch files');
    SynthPatch? first;
    Object? problem;
    for (final path in paths) {
      try {
        if (await File(path).length() > 100 << 20) throw 'This file is too big to be a patch.';
        final p = await _k.importSynth(await File(path).readAsBytes());
        first ??= p;
      } catch (e) {
        problem = e;
      }
    }
    if (!mounted) return;
    if (first != null) {
      setState(() => _show = _mine);
      await widget.onPick(first);
    }
    if (problem != null) QsToast.error(problem);
  }

  Future<void> _delete(SynthPatch p) async {
    if (_k.layers.any((l) => l.sound == p.sound)) {
      QsToast.show('A layer is playing this patch: choose another sound for it first.', icon: Icons.info_outline, color: Qs.muted);
      return;
    }
    _k.deleteSynth(p.id);
  }

  @override
  Widget build(BuildContext context) => Obx(() {
        _k.version.value;
        final groups = _groups();
        final list = [for (final g in groups.values) ...g];
        final playing = widget.layer < _k.layers.length ? _k.layers[widget.layer].sound : null;
        // Only the categories that have patches.
        final used = {for (final p in _k.synthPatches) p.group};
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 2, 10, 6),
            child: Wrap(spacing: 5, runSpacing: 5, children: [
              for (final c in [_all, _favourites, _mine, ...SynthPatch.categories.where(used.contains)])
                QsPill(c, dense: true, selected: _show == c, onTap: () => setState(() => _show = c)),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(children: [
              Expanded(child: Text(list.length == 1 ? '1 patch' : '${list.length} patches', style: Qs.small)),
              QsIconButton(Icons.chevron_left, size: 28, iconSize: 18, tooltip: 'Previous patch', onPressed: list.isEmpty ? null : () => _step(list, playing, -1)),
              QsIconButton(Icons.chevron_right, size: 28, iconSize: 18, tooltip: 'Next patch', onPressed: list.isEmpty ? null : () => _step(list, playing, 1)),
              QsIconButton(Icons.file_open_outlined, size: 28, iconSize: 15, tooltip: 'Load patch files', onPressed: _load),
              QsIconButton(Icons.add, size: 28, iconSize: 16, tooltip: 'New synth patch', onPressed: widget.onNew),
            ]),
          ),
          Expanded(
            child: list.isEmpty
                ? Padding(padding: const EdgeInsets.all(14), child: Text(_nothing, style: Qs.small))
                // Its own Material, or the panel's colour would hide the marked row.
                : Material(
                    type: MaterialType.transparency,
                    child: ListView(children: [
                    for (final g in groups.entries) ...[
                      Padding(padding: const EdgeInsets.fromLTRB(14, 10, 14, 2), child: QsCaps(g.key)),
                      for (final p in g.value) _row(p, p.sound == playing),
                    ],
                  ])),
          ),
        ]);
      });

  String get _nothing {
    if (widget.query.trim().isNotEmpty) return 'No patch matches “${widget.query.trim()}”${_show == _all ? '' : ' in $_show'}.';
    return _show == _favourites ? 'Tap the star next to a patch to keep it here.' : 'No patches of your own yet. Change any factory patch and your copy appears here.';
  }

  Widget _row(SynthPatch p, bool playing) {
    final star = _k.synthFavourites.contains(p.id);
    return ListTile(
      dense: true,
      visualDensity: VisualDensity.compact,
      contentPadding: const EdgeInsets.only(left: 14, right: 4),
      horizontalTitleGap: 10,
      selected: playing,
      selectedTileColor: Qs.purple.withValues(alpha: 0.16),
      leading: Icon(playing ? Icons.volume_up : Icons.graphic_eq, size: 17, color: Qs.purple),
      title: Text(p.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 12.5, fontWeight: playing ? FontWeight.w700 : FontWeight.w400)),
      subtitle: Text([p.factory ? 'Factory' : 'Mine', ...p.waves].join(' · '), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.faint, fontSize: 10.5)),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        if (!p.factory) QsIconButton(Icons.close, size: 26, iconSize: 14, tooltip: 'Delete this patch', onPressed: () => _delete(p)),
        QsIconButton(star ? Icons.star : Icons.star_border, size: 26, iconSize: 16, tooltip: star ? 'Remove from favourites' : 'Add to favourites', onPressed: () => _k.toggleSynthFavourite(p.id)),
      ]),
      onTap: () => widget.onPick(p),
      hoverColor: Qs.raised,
    );
  }
}
