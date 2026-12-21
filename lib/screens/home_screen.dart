import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/account.dart';
import '../controllers/nav.dart';
import '../core/config.dart';
import '../core/storage.dart';
import '../ui/dock.dart';
import '../ui/tokens.dart';
import '../ui/widgets.dart';
import 'account/account_screen.dart';
import 'grooves/grooves_screen.dart';
import 'library/library_screen.dart';
import 'music/music_mini_bar.dart';
import 'music/music_screen.dart';
import 'player_bar.dart';
import 'pro/pro_shell.dart';
import 'record_studio/record_studio_screen.dart';
import 'recorder/recorder_screen.dart';
import 'practice/metronome_screen.dart';
import 'sequencer/sequencer_screen.dart';
import 'stems/stems_screen.dart';
import 'studio/studio_screen.dart';
import 'breaker/beat_breaker_screen.dart';
import 'keys/keys_screen.dart';
import 'kit/kit_screen.dart';
import 'live/live_loops_screen.dart';

/// One main section of the app.
class _Section {
  const _Section(this.id, this.label, this.icon, this.build);

  final int id;
  final String label;
  final IconData icon;
  final Widget Function() build;
}

/// The app shell. Computers and tablets: the Pro window (one studio window with docked panels,
/// see ProShell), or, if chosen in Settings, section tabs across the top with the player bar
/// along the bottom. Phones: the sections in a bottom bar.
class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  static final _sections = <_Section>[
    _Section(Nav.library, 'Library', Icons.folder_outlined, () => LibraryScreen()),
    _Section(Nav.grooves, 'Grooves', Icons.library_music_outlined, () => GroovesScreen()),
    _Section(Nav.sequencer, 'Sequencer', Icons.grid_on, () => SequencerScreen()),
    _Section(Nav.stems, 'Stems', Icons.call_split, () => StemsScreen()),
    _Section(Nav.music, 'Music', Icons.headphones_rounded, () => const MusicScreen()),
    _Section(Nav.studio, 'Studio', Icons.tune, () => StudioScreen()),
    _Section(Nav.recorder, 'Record', Icons.mic_none, () => RecorderScreen()),
    _Section(Nav.recordStudio, 'Record Studio', Icons.multitrack_audio, () => const RecordStudioScreen()),
    _Section(Nav.live, 'Live Loops', Icons.apps_rounded, () => const LiveLoopsScreen()),
    _Section(Nav.kit, 'Drum Kit', Icons.blur_circular, () => const KitScreen()),
    _Section(Nav.keys, 'Keys', Icons.piano, () => const KeysScreen()),
    _Section(Nav.breaker, 'Beat Breaker', Icons.content_cut, () => const BeatBreakerScreen()),
    _Section(Nav.practice, 'Practice', Icons.speed, () => MetronomeScreen()),
    _Section(Nav.account, 'Account', Icons.person_outline, () => AccountScreen()),
  ];

  /// The docked panels each section can show or hide (the "Panels" menu in the top bar).
  static final Map<int, List<PanelItem>> panels = {
    Nav.library: const [
      PanelItem('lib.sidebar', 'Library sidebar', Icons.view_sidebar_outlined),
      PanelItem('lib.preview', 'Waveform preview', Icons.graphic_eq),
      PanelItem('lib.inspector', 'Inspector', Icons.info_outline),
    ],
    Nav.sequencer: const [
      PanelItem('seq.modes', 'Edit modes', Icons.tune),
      PanelItem('seq.global', 'Global bar', Icons.horizontal_split_outlined),
      PanelItem('seq.transport', 'Transport & steps', Icons.play_circle_outline),
    ],
    Nav.stems: const [
      PanelItem('stems.side', 'Stems & songs', Icons.view_sidebar_outlined),
      PanelItem('stems.transport', 'Transport', Icons.play_circle_outline),
    ],
    Nav.studio: const [
      PanelItem('studio.browser', 'Pattern bank', Icons.view_sidebar_outlined),
      PanelItem('studio.mixer', 'Mixer', Icons.tune),
      PanelItem('studio.inspector', 'Inspector', Icons.info_outline),
    ],
    Nav.recordStudio: const [
      PanelItem('rs.mixer', 'Mixer', Icons.tune),
    ],
    Nav.recorder: const [
      PanelItem('rec.takes', 'Takes', Icons.list_alt),
      PanelItem('rec.smart', 'Smart tools & AI', Icons.auto_awesome),
      PanelItem('rec.status', 'Status bar', Icons.horizontal_rule),
    ],
  };

  /// Settings › Appearance › Window layout ('pro' or 'tabs'); changing it swaps the window.
  static final RxString layout = Store.layout.obs;

  static _Section _byId(int id) => _sections.firstWhere((s) => s.id == id, orElse: () => _sections[2]);

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 900;
    return Obx(() {
      if (wide && layout.value == 'pro') return const ProShell();
      final current = _byId(Nav.tab.value);
      // Sections slide and fade into each other.
      final body = AnimatedSwitcher(
        duration: QsMotion.d(380),
        switchInCurve: QsMotion.curve,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, a) => FadeTransition(
          opacity: a,
          child: SlideTransition(position: Tween(begin: const Offset(0, 0.025), end: Offset.zero).animate(a), child: child),
        ),
        child: KeyedSubtree(key: ValueKey(current.id), child: current.build()),
      );
      if (wide) {
        return Scaffold(
          backgroundColor: Qs.bg,
          body: Column(children: [
            _TopBar(),
            Expanded(child: body),
            const MusicMiniBar(),
            PlayerBar(),
          ]),
        );
      }
      return Scaffold(
        backgroundColor: Qs.bg,
        appBar: AppBar(
          backgroundColor: Qs.panel,
          titleSpacing: 12,
          title: _Brand(size: 18),
          actions: [
            IconButton(icon: Icon(Icons.person_outline, color: Qs.text), onPressed: () => Nav.go(Nav.account)),
          ],
        ),
        body: Column(children: [Expanded(child: body), const MusicMiniBar(), PlayerBar(compact: true)]),
        bottomNavigationBar: _PhoneNav(current: current.id),
      );
    });
  }
}

/// Logo + "QsoundsXpro".
class _Brand extends StatelessWidget {
  const _Brand({this.size = 17});

  final double size;

  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Image.asset('assets/logos/qsounds_icon.png', width: size * 1.9, height: size * 1.9),
        SizedBox(width: 10),
        Text.rich(TextSpan(children: [
          TextSpan(text: AppConfig.nameMain.toUpperCase(), style: TextStyle(color: Qs.text, fontWeight: FontWeight.w800, fontSize: size, letterSpacing: 1.6)),
          TextSpan(text: 'X', style: TextStyle(color: Qs.orange, fontWeight: FontWeight.w800, fontSize: size, letterSpacing: 1.6)),
          TextSpan(text: AppConfig.nameEnd.toUpperCase(), style: TextStyle(color: Qs.muted, fontWeight: FontWeight.w700, fontSize: size, letterSpacing: 1.6)),
        ])),
      ]);
}

class _TopBar extends StatelessWidget {
  const _TopBar();

  @override
  Widget build(BuildContext context) {
    final tabs = HomeScreen._sections.where((s) => s.id != Nav.account).toList();
    return Container(
      height: 56,
      padding: EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(color: Qs.panel, border: Border(bottom: BorderSide(color: Qs.line))),
      child: Row(children: [
        _Brand(),
        SizedBox(width: 24),
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(children: [
                for (final s in tabs)
                  Obx(() {
                    final on = Nav.tab.value == s.id;
                    return Padding(
                      padding: EdgeInsets.symmetric(horizontal: 3),
                      child: Material(
                        color: on ? Qs.purpleWash : Colors.transparent,
                        borderRadius: BorderRadius.circular(10),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => Nav.go(s.id),
                          child: Container(
                            height: 36,
                            padding: EdgeInsets.symmetric(horizontal: 14),
                            decoration: on ? BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: Qs.purple)) : null,
                            child: Row(children: [
                              Icon(s.icon, size: 18, color: on ? Qs.text : Qs.muted),
                              SizedBox(width: 8),
                              Text(s.label, style: TextStyle(color: on ? Qs.text : Qs.muted, fontSize: 13.5, fontWeight: on ? FontWeight.w700 : FontWeight.w500)),
                            ]),
                          ),
                        ),
                      ),
                    );
                  }),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 12),
        Obx(() {
          final items = HomeScreen.panels[Nav.tab.value];
          return AnimatedSwitcher(
            duration: QsMotion.d(220),
            child: items == null ? const SizedBox.shrink() : QsPanelMenu(key: ValueKey(Nav.tab.value), items: items),
          );
        }),
        const SizedBox(width: 10),
        Obx(() {
          final u = Account.to.user.value;
          final offline = Account.to.offline.value;
          return Material(
            color: Nav.tab.value == Nav.account ? Qs.purpleWash : Qs.raised,
            borderRadius: BorderRadius.circular(10),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () => Nav.go(Nav.account),
              child: Container(
                height: 44,
                padding: EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), border: Border.all(color: Qs.line)),
                child: Row(children: [
                  Icon(offline ? Icons.cloud_off : Icons.person_outline, size: 18, color: offline ? Qs.orange : Qs.text),
                  SizedBox(width: 8),
                  Text(u == null ? 'Sign in' : u.firstName, style: TextStyle(color: Qs.text, fontWeight: FontWeight.w600)),
                ]),
              ),
            ),
          );
        }),
      ]),
    );
  }
}

class _PhoneNav extends StatelessWidget {
  const _PhoneNav({required this.current});

  final int current;

  static const _main = [Nav.sequencer, Nav.grooves, Nav.stems, Nav.practice];

  @override
  Widget build(BuildContext context) {
    final idx = _main.indexOf(current);
    return NavigationBar(
      backgroundColor: Qs.panel,
      indicatorColor: Qs.purpleWash,
      selectedIndex: idx < 0 ? 4 : idx,
      onDestinationSelected: (i) {
        if (i < 4) {
          Nav.go(_main[i]);
        } else {
          _more(context);
        }
      },
      destinations: [
        for (final id in _main)
          NavigationDestination(icon: Icon(HomeScreen._byId(id).icon), label: HomeScreen._byId(id).label),
        NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
      ],
    );
  }

  void _more(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Qs.panel,
      isScrollControlled: true,
      builder: (c) => SafeArea(
        child: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final id in [Nav.music, Nav.live, Nav.kit, Nav.keys, Nav.recordStudio, Nav.recorder, Nav.breaker, Nav.library, Nav.studio, Nav.account])
            ListTile(
              leading: Icon(HomeScreen._byId(id).icon, color: Qs.text),
              title: Text(HomeScreen._byId(id).label, style: Qs.body),
              onTap: () {
                Navigator.pop(c);
                Nav.go(id);
              },
            ),
        ])),
      ),
    );
  }
}
