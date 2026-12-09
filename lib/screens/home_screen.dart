import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../controllers/account.dart';
import '../core/cockpit.dart';
import '../core/config.dart';
import '../widgets/common.dart';
import 'account/account_screen.dart';

/// One part of the app in the navigation.
class _Section {
  const _Section(this.label, this.icon, this.selectedIcon, this.build);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
  final Widget Function() build;
}

/// The home of the app: a side rail on tablets and desktops, a bottom bar on phones.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _index = 0;

  static final _sections = <_Section>[
    _Section('Practice', Icons.speed_outlined, Icons.speed, () => const _ComingSoon(
          icon: Icons.speed,
          title: 'Practice',
          message: 'Metronome, tempo trainer, gap training, rudiments and your practice stats.',
        )),
    _Section('Looper', Icons.repeat_outlined, Icons.repeat, () => const _ComingSoon(
          icon: Icons.repeat,
          title: 'Song looper',
          message: 'Loop any part of a song, slow it down, and mute the drums to play along.',
        )),
    _Section('Sequencer', Icons.grid_on_outlined, Icons.grid_on, () => const _ComingSoon(
          icon: Icons.grid_on,
          title: 'Pattern sequencer',
          message: 'Build your own drum loops, then chain them into full songs.',
        )),
    _Section('Grooves', Icons.library_music_outlined, Icons.library_music, () => const _ComingSoon(
          icon: Icons.library_music,
          title: 'Groove library',
          message: 'Afrobeat, highlife, gospel, jùjú, funk, rock and more, ready to play along with.',
        )),
    _Section('Account', Icons.person_outline, Icons.person, () => const AccountScreen()),
  ];

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    final wide = MediaQuery.sizeOf(context).width >= 720;
    final body = KeyedSubtree(key: ValueKey(_index), child: _sections[_index].build());

    if (wide) {
      return Scaffold(
        backgroundColor: c.bg,
        body: Row(children: [
          NavigationRail(
            backgroundColor: c.panel,
            selectedIndex: _index,
            onDestinationSelected: (i) => setState(() => _index = i),
            labelType: NavigationRailLabelType.all,
            leading: const Padding(padding: EdgeInsets.symmetric(vertical: 16), child: _Wordmark()),
            destinations: [
              for (final s in _sections)
                NavigationRailDestination(icon: Icon(s.icon), selectedIcon: Icon(s.selectedIcon), label: Text(s.label)),
            ],
          ),
          VerticalDivider(width: 1, color: c.line),
          Expanded(child: body),
        ]),
      );
    }

    return Scaffold(
      backgroundColor: c.bg,
      appBar: AppBar(title: const _Wordmark(), centerTitle: false, actions: const [_OfflineBadge()]),
      body: body,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (i) => setState(() => _index = i),
        destinations: [
          for (final s in _sections) NavigationDestination(icon: Icon(s.icon), selectedIcon: Icon(s.selectedIcon), label: s.label),
        ],
      ),
    );
  }
}

/// "Qsounds" + a brand-coloured X + "pro".
class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    final base = TextStyle(fontFamily: 'Coolvetica', fontSize: 22, color: c.text, letterSpacing: 0.5);
    return Text.rich(TextSpan(children: [
      TextSpan(text: AppConfig.nameMain, style: base),
      TextSpan(text: 'X', style: base.copyWith(color: c.brand)),
      TextSpan(text: AppConfig.nameEnd, style: base.copyWith(color: c.muted)),
    ]));
  }
}

/// Shown while signed in but the server cannot be reached.
class _OfflineBadge extends StatelessWidget {
  const _OfflineBadge();

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    return Obx(() => Account.to.offline.value
        ? Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Tooltip(message: 'Offline: your work is saved on this device', child: Icon(Icons.cloud_off, color: c.amber)),
          )
        : const SizedBox.shrink());
  }
}

class _ComingSoon extends StatelessWidget {
  const _ComingSoon({required this.icon, required this.title, required this.message});

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) => EmptyState(icon: icon, title: title, message: message);
}
