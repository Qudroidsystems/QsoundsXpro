import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../controllers/nav.dart';
import '../../controllers/player.dart';
import '../../controllers/sequencer.dart';
import '../../core/cockpit.dart';
import '../../data/grooves.dart';
import '../../services/sync_service.dart';
import '../../widgets/cockpit_widgets.dart';
import '../../widgets/common.dart';

/// The groove library: built-in grooves (offline) plus the online library once signed in.
class GroovesScreen extends StatefulWidget {
  const GroovesScreen({super.key});

  @override
  State<GroovesScreen> createState() => _GroovesScreenState();
}

class _GroovesScreenState extends State<GroovesScreen> {
  String _genre = '';
  String _level = '';
  String _query = '';

  static const _levels = {'beginner': 'Beginner', 'intermediate': 'Intermediate', 'advanced': 'Advanced'};

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    return Obx(() {
      // Online grooves replace built-in ones with the same slug (newer versions).
      final online = SyncService.to.grooves.toList();
      final bySlug = {for (final g in StarterGrooves.all) g.slug: g, for (final g in online) g.slug: g};
      final all = bySlug.values.toList()..sort((a, b) => a.genre == b.genre ? a.name.compareTo(b.name) : a.genre.compareTo(b.genre));
      final genres = {for (final g in all) g.genre}.toList()..sort();
      final shown = all.where((g) {
        if (_genre.isNotEmpty && g.genre != _genre) return false;
        if (_level.isNotEmpty && g.difficulty != _level) return false;
        if (_query.isNotEmpty && !'${g.name} ${g.genre}'.toLowerCase().contains(_query.toLowerCase())) return false;
        return true;
      }).toList();

      return Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search grooves'),
            onChanged: (v) => setState(() => _query = v.trim()),
          ),
        ),
        SizedBox(
          height: 48,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            Padding(
              padding: const EdgeInsets.all(4),
              child: ChoiceChip(label: const Text('All'), selected: _genre.isEmpty, onSelected: (_) => setState(() => _genre = '')),
            ),
            for (final g in genres)
              Padding(
                padding: const EdgeInsets.all(4),
                child: ChoiceChip(label: Text(g), selected: _genre == g, onSelected: (_) => setState(() => _genre = _genre == g ? '' : g)),
              ),
          ]),
        ),
        SizedBox(
          height: 44,
          child: ListView(scrollDirection: Axis.horizontal, padding: const EdgeInsets.symmetric(horizontal: 12), children: [
            for (final e in _levels.entries)
              Padding(
                padding: const EdgeInsets.all(4),
                child: FilterChip(label: Text(e.value), selected: _level == e.key, onSelected: (_) => setState(() => _level = _level == e.key ? '' : e.key)),
              ),
          ]),
        ),
        Expanded(
          child: shown.isEmpty
              ? const EmptyState(icon: Icons.library_music, title: 'No grooves match', message: 'Try another genre or level.')
              : RefreshIndicator(
                  onRefresh: SyncService.to.refreshGrooves,
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
                    itemCount: shown.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) => _GrooveTile(groove: shown[i]),
                  ),
                ),
        ),
        if (!SyncService.to.signedIn)
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text('Sign in to get new grooves from the online library.', style: TextStyle(color: c.muted, fontSize: 12)),
          ),
      ]);
    });
  }
}

class _GrooveTile extends StatelessWidget {
  const _GrooveTile({required this.groove});

  final Groove groove;

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    final g = groove;
    final levelColor = switch (g.difficulty) { 'advanced' => c.red, 'intermediate' => c.amber, _ => c.green };
    return Material(
      color: c.panel,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => _open(context),
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(g.name, style: TextStyle(color: c.text, fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('${g.genre} · ${g.bpm.round()} BPM · ${g.toPattern().meter.label}', style: TextStyle(color: c.muted, fontSize: 12)),
              ]),
            ),
            CTag(g.difficulty.toUpperCase(), color: levelColor, outline: true),
            const SizedBox(width: 8),
            _PlayButton(groove: g),
          ]),
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    final c = Cockpit.of(context);
    final g = groove;
    showModalBottomSheet<void>(
      context: context,
      builder: (sheet) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(g.name, style: TextStyle(color: c.text, fontSize: 20, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text('${g.genre} · ${g.bpmMin.round()}–${g.bpmMax.round()} BPM', style: TextStyle(color: c.muted)),
            const SizedBox(height: 12),
            Text(g.notes, style: TextStyle(color: c.text)),
            const SizedBox(height: 20),
            Wrap(spacing: 10, runSpacing: 10, children: [
              CButton('Play along', icon: Icons.play_arrow, filled: true, onPressed: () {
                Navigator.pop(sheet);
                Player.to.playPattern(g.toPattern(), itemId: 'groove:${g.slug}', itemName: g.name);
              }),
              CButton('Open in sequencer', icon: Icons.grid_on, onPressed: () {
                Navigator.pop(sheet);
                Player.to.stop();
                Sequencer.to.open(g.toPattern());
                Nav.go(Nav.sequencer);
              }),
            ]),
          ]),
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.groove});

  final Groove groove;

  @override
  Widget build(BuildContext context) {
    final p = Player.to;
    final id = 'groove:${groove.slug}';
    return Obx(() {
      final playingThis = p.kind.value == PlayKind.pattern && p.playingItem.value == id;
      return IconButton.filledTonal(
        tooltip: playingThis ? 'Stop' : 'Play',
        icon: Icon(playingThis ? Icons.stop : Icons.play_arrow),
        onPressed: () => playingThis ? p.stop() : p.playPattern(groove.toPattern(), itemId: id, itemName: groove.name),
      );
    });
  }
}
