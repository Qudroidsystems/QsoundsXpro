import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../audio/audio_engine.dart';
import '../../audio/flashback.dart';
import '../../audio/metronome.dart';
import '../../audio/music_player.dart';
import '../../audio/recorder.dart';
import '../../audio/sample_player.dart';
import '../../audio/stem_player.dart';
import '../../controllers/record_studio.dart';
import '../../controllers/account.dart';
import '../../controllers/nav.dart';
import '../../controllers/player.dart';
import '../../controllers/sequencer.dart';
import '../../controllers/studio.dart';
import '../../core/storage.dart';
import '../../services/midi_input.dart';
import '../../ui/dock.dart';
import '../../ui/tokens.dart';
import '../../ui/waveform.dart';
import '../../ui/widgets.dart';
import '../account/account_screen.dart';
import '../breaker/beat_breaker_screen.dart';
import '../grooves/grooves_screen.dart';
import '../keys/keys_screen.dart';
import '../kit/kit_screen.dart';
import '../library/library_screen.dart';
import '../live/live_loops_screen.dart';
import '../music/music_mini_bar.dart';
import '../music/music_screen.dart';
import '../practice/metronome_screen.dart';
import '../record_studio/record_studio_screen.dart';
import '../recorder/recorder_screen.dart';
import '../sequencer/sequencer_screen.dart';
import '../stems/stems_screen.dart';
import '../studio/studio_screen.dart';
import 'panes.dart';

/// One view of the Pro window's main area.
class ProSpace {
  const ProSpace(this.nav, this.key, this.label, this.icon, this.build);

  final int nav;
  final String key;
  final String label;
  final IconData icon;
  final Widget Function() build;
}

/// The Pro window for computers and tablets, laid out like a desktop audio workstation:
///
///   control bar: transport · display (bar, beat, tempo, time signature, key) · views · View menu
///   dock:   a strip down the left edge to show or hide every panel and bar group (D folds it away)
///   left:   Library (Y) and Inspector (I)
///   centre: the main view (tracks, step sequencer, stems, recorder, practice, sounds)
///   bottom: Smart Controls (B), Mixer (X) and Step Editor (E)
///   right:  Browser of loops and songs (O)
///
/// Every panel docks in and out with an animation, and the window remembers what was open.
class ProShell extends StatefulWidget {
  const ProShell({super.key});

  static final spaces = <ProSpace>[
    ProSpace(Nav.studio, 'tracks', 'Tracks', Icons.view_stream_outlined, () => StudioScreen()),
    ProSpace(Nav.sequencer, 'sequencer', 'Step Sequencer', Icons.grid_on, () => SequencerScreen()),
    ProSpace(Nav.live, 'live', 'Live Loops', Icons.apps_rounded, () => const LiveLoopsScreen()),
    ProSpace(Nav.kit, 'kit', 'Drum Kit', Icons.blur_circular, () => const KitScreen()),
    ProSpace(Nav.keys, 'keys', 'Keys', Icons.piano, () => const KeysScreen()),
    ProSpace(Nav.stems, 'stems', 'Stems', Icons.call_split, () => StemsScreen()),
    ProSpace(Nav.recordStudio, 'record_studio', 'Record Studio', Icons.multitrack_audio, () => const RecordStudioScreen()),
    ProSpace(Nav.recorder, 'recorder', 'Recorder', Icons.mic_none, () => RecorderScreen()),
    ProSpace(Nav.breaker, 'breaker', 'Beat Breaker', Icons.content_cut, () => const BeatBreakerScreen()),
    ProSpace(Nav.practice, 'practice', 'Practice', Icons.speed, () => MetronomeScreen()),
    ProSpace(Nav.library, 'sounds', 'Sounds', Icons.folder_outlined, () => LibraryScreen()),
    ProSpace(Nav.grooves, 'grooves', 'Grooves', Icons.library_music_outlined, () => GroovesScreen()),
    ProSpace(Nav.music, 'music', 'Music', Icons.headphones_rounded, () => const MusicScreen()),
  ];

  static final account = ProSpace(Nav.account, 'account', 'Account', Icons.person_outline, () => AccountScreen());

  static ProSpace current() => spaces.firstWhere((s) => s.nav == Nav.tab.value, orElse: () => Nav.tab.value == Nav.account ? account : spaces.first);

  /// The panels and their keys (also shown in the View menu).
  static const panelItems = [
    PanelItem('pro.library', 'Library  (Y)', Icons.view_sidebar_outlined),
    PanelItem('pro.inspector', 'Inspector  (I)', Icons.info_outline),
    PanelItem('pro.smart', 'Smart Controls  (B)', Icons.tune, byDefault: false),
    PanelItem('pro.mixer', 'Mixer  (X)', Icons.equalizer),
    PanelItem('pro.editor', 'Step Editor / Drum roll  (E)', Icons.grid_view, byDefault: false),
    PanelItem('pro.browser', 'Loop & song browser  (O)', Icons.library_music_outlined),
  ];

  /// The control bar's groups, which the dock can hide too.
  static const barItems = [
    PanelItem('bar.transport', 'Transport buttons', Icons.play_circle_outline),
    PanelItem('bar.lcd', 'Display (bar, tempo, key)', Icons.tv_outlined),
    PanelItem('bar.modes', 'Cycle, count-in, click', Icons.loop_rounded),
    PanelItem('bar.views', 'View switcher', Icons.view_carousel_outlined),
  ];

  /// The dock strip on the left edge (D shows or hides it).
  static const dockId = 'pro.dock';

  static bool shown(String id) => Panels.shown(id, byDefault: [...panelItems, ...barItems].firstWhere((p) => p.id == id).byDefault);
  static void toggle(String id) => Panels.set(id, !shown(id));

  static bool get dockShown => Panels.shown(dockId);
  static void toggleDock() => Panels.toggle(dockId);

  /// Back to the default layout: every panel, bar group and the dock as they first were.
  static void resetLayout() => Panels.reset([...panelItems.map((p) => p.id), ...barItems.map((p) => p.id), dockId]);

  @override
  State<ProShell> createState() => _ProShellState();
}

class _ProShellState extends State<ProShell> {
  Worker? _save;

  @override
  void initState() {
    super.initState();
    // Start in the view used last time.
    final saved = ProShell.spaces.where((s) => s.key == Store.workspace);
    if (saved.isNotEmpty) Nav.tab.value = saved.first.nav;
    _save = ever<int>(Nav.tab, (_) => Store.setWorkspace(ProShell.current().key));
    // The studio's own mixer and inspector duplicate the window's: hidden unless chosen.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final id in ['studio.mixer', 'studio.inspector']) {
        if (!Panels.has(id)) Panels.set(id, false);
      }
    });
  }

  @override
  void dispose() {
    _save?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return CallbackShortcuts(
      bindings: Transport.shortcuts(),
      child: Focus(
        autofocus: true,
        child: Scaffold(
          backgroundColor: Qs.bg,
          body: Column(children: [
            const ControlBar(),
            Expanded(
              child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const DockStrip(),
                QsDock(id: 'pro.library', child: const SizedBox(width: 232, child: LibraryPane())),
                if (w > 1100) QsDock(id: 'pro.inspector', child: const SizedBox(width: 214, child: InspectorPane())),
                Expanded(
                  child: Column(children: [
                    Expanded(child: _MainArea()),
                    const MusicMiniBar(),
                    QsDock(id: 'pro.smart', axis: Axis.vertical, end: true, byDefault: false, child: const SizedBox(height: 112, child: SmartControlsPane())),
                    Obx(() => Nav.tab.value == Nav.sequencer
                        ? const SizedBox.shrink()
                        : QsDock(id: 'pro.editor', axis: Axis.vertical, end: true, byDefault: false, child: const SizedBox(height: 250, child: StepEditorPane()))),
                    QsDock(id: 'pro.mixer', axis: Axis.vertical, end: true, child: const SizedBox(height: 252, child: MixerPane())),
                  ]),
                ),
                QsDock(id: 'pro.browser', end: true, child: const SizedBox(width: 256, child: BrowserPane())),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}

/// The main view. Views slide and fade into each other.
///
/// Each view is told the size of this area as its screen size, so a view that chooses its
/// layout from the screen width ("wide" or not) chooses it from the room it really has
/// beside the docks, and never lays out for more room than it gets.
class _MainArea extends StatelessWidget {
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, c) {
        final mq = MediaQuery.of(context);
        final size = c.hasBoundedWidth && c.hasBoundedHeight ? c.biggest : mq.size;
        return MediaQuery(data: mq.copyWith(size: size), child: _views());
      });

  Widget _views() => Obx(() {
        final s = ProShell.current();
        return AnimatedSwitcher(
          duration: QsMotion.d(320),
          switchInCurve: QsMotion.curve,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: 0.985, end: 1.0).animate(a), child: child),
          ),
          child: KeyedSubtree(key: ValueKey(s.key), child: s.build()),
        );
      });
}

// ============================================================================== transport

/// One transport for the whole window: what Play starts depends on the view.
class Transport {
  Transport._();

  static bool get anyPlaying =>
      Player.to.isPlaying || StemPlayer.to.playing.value || SamplePlayer.to.playing.value || RecorderService.to.playing.value || RecordStudio.to.playing.value || MusicPlayer.to.playing.value;

  static Future<void> stopAll() async {
    if (Player.to.isPlaying) await Player.to.stop();
    if (StemPlayer.to.playing.value) await StemPlayer.to.pause();
    if (SamplePlayer.to.playing.value) await SamplePlayer.to.stop();
    if (RecorderService.to.playing.value) await RecorderService.to.stopPlayback();
    if (RecordStudio.to.playing.value) await RecordStudio.to.stop();
    if (MusicPlayer.to.playing.value) await MusicPlayer.to.pause();
  }

  /// Space bar: stop whatever plays, or start the current view.
  static Future<void> playPause() async {
    if (anyPlaying) return stopAll();
    switch (Nav.tab.value) {
      case Nav.studio:
        await Studio.to.togglePlay();
      case Nav.stems:
        if (StemPlayer.to.song.value != null) await StemPlayer.to.play();
      case Nav.recorder:
        await RecorderService.to.play();
      case Nav.recordStudio:
        await RecordStudio.to.play();
      case Nav.music:
        if (MusicPlayer.to.hasSong) await MusicPlayer.to.play();
      case Nav.practice:
        await Player.to.playMetronome(MetronomeSettings(bpm: Player.to.bpm.value), countInBars: 0);
      case Nav.library:
        await SamplePlayer.to.toggle();
      default:
        await Sequencer.to.togglePlay();
    }
  }

  /// Stop, and back to the start.
  static Future<void> stop() async {
    await stopAll();
    if (StemPlayer.to.song.value != null) StemPlayer.to.seekTo(0);
  }

  static Future<void> record() async {
    if (Nav.tab.value == Nav.recordStudio || RecordStudio.to.recording.value) return RecordStudio.to.record();
    final r = RecorderService.to;
    if (r.recording.value) {
      await r.stopRecording();
      return;
    }
    await stopAll();
    Nav.go(Nav.recorder);
    await r.startRecording();
  }

  static void cycle() {
    if (StemPlayer.to.song.value != null) StemPlayer.to.toggleLoop();
  }

  static Future<void> click() => Sequencer.to.toggleClick();

  static void countIn() {
    Store.setCountInBars(Store.countInBars > 0 ? 0 : 1);
    _countIn.value = Store.countInBars;
  }

  static final RxInt _countIn = Store.countInBars.obs;
  static int get countInBars => _countIn.value;

  /// The tempo shown in the display, for the current view.
  static double get bpm {
    if (Player.to.isPlaying) return Player.to.bpm.value;
    return switch (Nav.tab.value) {
      Nav.studio => Studio.to.bpm.value,
      Nav.recordStudio => RecordStudio.to.p.bpm,
      Nav.sequencer => Sequencer.to.pattern.value.bpm,
      Nav.stems => StemPlayer.to.song.value?.bpm ?? Player.to.bpm.value,
      _ => Player.to.bpm.value,
    };
  }

  static void setBpm(double v) {
    final b = v.clamp(30.0, 300.0).roundToDouble();
    switch (Nav.tab.value) {
      case Nav.studio:
        Studio.to.setBpm(b);
      case Nav.recordStudio:
        RecordStudio.to.setBpm(b);
      case Nav.sequencer:
        Sequencer.to.setBpm(b);
      default:
        Player.to.setBpm(b);
    }
  }

  static Map<ShortcutActivator, VoidCallback> shortcuts() => {
        const SingleActivator(LogicalKeyboardKey.space): playPause,
        const SingleActivator(LogicalKeyboardKey.enter): stop,
        const SingleActivator(LogicalKeyboardKey.keyR): record,
        const SingleActivator(LogicalKeyboardKey.keyR, shift: true): runFlashback,
        const SingleActivator(LogicalKeyboardKey.keyC): cycle,
        const SingleActivator(LogicalKeyboardKey.keyK): click,
        const SingleActivator(LogicalKeyboardKey.keyY): () => ProShell.toggle('pro.library'),
        const SingleActivator(LogicalKeyboardKey.keyI): () => ProShell.toggle('pro.inspector'),
        const SingleActivator(LogicalKeyboardKey.keyB): () => ProShell.toggle('pro.smart'),
        const SingleActivator(LogicalKeyboardKey.keyX): () => ProShell.toggle('pro.mixer'),
        const SingleActivator(LogicalKeyboardKey.keyE): () => ProShell.toggle('pro.editor'),
        const SingleActivator(LogicalKeyboardKey.keyO): () => ProShell.toggle('pro.browser'),
        const SingleActivator(LogicalKeyboardKey.keyD): ProShell.toggleDock,
        for (var i = 0; i < ProShell.spaces.length && i < 9; i++) ...{
          SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), meta: true): () => Nav.go(ProShell.spaces[i].nav),
          SingleActivator(LogicalKeyboardKey(LogicalKeyboardKey.digit1.keyId + i), control: true): () => Nav.go(ProShell.spaces[i].nav),
        },
      };
}

// ============================================================================== control bar

class ControlBar extends StatelessWidget {
  const ControlBar({super.key});

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    final roomy = w > 1500;
    return Container(
      height: 50,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Qs.raised, Qs.panel]),
        border: Border(bottom: BorderSide(color: Qs.line)),
      ),
      child: Row(children: [
        Image.asset('assets/logos/qsounds_icon.png', width: 26, height: 26),
        const SizedBox(width: 10),
        // The panel buttons live in the dock; while the dock is hidden they come back up here.
        Obx(() => ProShell.dockShown
            ? const SizedBox.shrink()
            : Row(mainAxisSize: MainAxisSize.min, children: [
                _ViewToggle('pro.library', Icons.view_sidebar_outlined, 'Library (Y)'),
                if (w > 1100) _ViewToggle('pro.inspector', Icons.info_outline, 'Inspector (I)'),
                _ViewToggle('pro.smart', Icons.tune, 'Smart Controls (B)'),
                _ViewToggle('pro.mixer', Icons.equalizer, 'Mixer (X)'),
                if (Nav.tab.value != Nav.sequencer) _ViewToggle('pro.editor', Icons.grid_view, 'Step Editor (E)'),
              ])),
        const Spacer(),
        Obx(() => Row(mainAxisSize: MainAxisSize.min, children: [
              if (ProShell.shown('bar.transport')) ...[const _TransportButtons(), const SizedBox(width: 10)],
              if (ProShell.shown('bar.lcd')) ...[const Lcd(), const SizedBox(width: 10)],
              if (ProShell.shown('bar.modes')) const _ModeButtons(),
            ])),
        // The view switcher takes the room that is left: names when they all fit, icons when they
        // don't, and a little smaller still on a narrow window — never past the account button.
        Obx(() => !ProShell.shown('bar.views')
            ? const Spacer(flex: 3)
            : Expanded(
                flex: 3,
                child: LayoutBuilder(builder: (context, box) {
                  final n = ProShell.spaces.length;
                  final labels = box.maxWidth >= _SpaceSwitcher.labelW * n + 6;
                  return Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(fit: BoxFit.scaleDown, alignment: Alignment.centerRight, child: _SpaceSwitcher(labels: labels)),
                  );
                }),
              )),
        const SizedBox(width: 8),
        Obx(() => ProShell.dockShown ? const SizedBox.shrink() : _ViewToggle('pro.browser', Icons.library_music_outlined, 'Loop & song browser (O)')),
        const SizedBox(width: 6),
        QsPanelMenu(items: const [...ProShell.panelItems, ...ProShell.barItems], label: 'View', compact: !roomy, onReset: ProShell.resetLayout),
        const SizedBox(width: 6),
        const _AccountButton(),
      ]),
    );
  }
}

// ============================================================================== dock strip

/// The dock: a slim strip down the left edge with a button for every panel and for each group of
/// the control bar. A lit button means it is shown. The strip folds away to a thin handle (D).
class DockStrip extends StatelessWidget {
  const DockStrip({super.key});

  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.sizeOf(context).width;
    return Obx(() {
      final open = ProShell.dockShown;
      return AnimatedContainer(
        duration: QsMotion.d(260),
        curve: QsMotion.curve,
        width: open ? 46 : 14,
        decoration: BoxDecoration(color: Qs.panel, border: Border(right: BorderSide(color: Qs.line))),
        child: ClipRect(
          child: OverflowBox(
            alignment: Alignment.topLeft,
            minWidth: 46,
            maxWidth: 46,
            child: open
                ? Column(children: [
                    const SizedBox(height: 8),
                    for (final p in ProShell.panelItems)
                      if ((p.id != 'pro.inspector' || w > 1100) && (p.id != 'pro.editor' || Nav.tab.value != Nav.sequencer))
                        _DockButton(p.id, p.icon, p.label.replaceAll(RegExp(r'\s+\('), ' (')),
                    Padding(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8), child: Divider(height: 1, color: Qs.line)),
                    for (final p in ProShell.barItems) _DockButton(p.id, p.icon, 'Control bar: ${p.label}'),
                    const Spacer(),
                    _DockAction(Icons.restart_alt_rounded, 'Reset layout', ProShell.resetLayout),
                    _DockAction(Icons.keyboard_double_arrow_left_rounded, 'Hide the dock (D)', ProShell.toggleDock),
                    const SizedBox(height: 8),
                  ])
                : Align(
                    alignment: Alignment.centerLeft,
                    child: Tooltip(
                      message: 'Show the dock (D)',
                      waitDuration: const Duration(milliseconds: 400),
                      child: QsPressable(
                        onTap: ProShell.toggleDock,
                        child: SizedBox(width: 14, height: 64, child: Icon(Icons.chevron_right_rounded, size: 14, color: Qs.muted)),
                      ),
                    ),
                  ),
          ),
        ),
      );
    });
  }
}

class _DockButton extends StatelessWidget {
  const _DockButton(this.id, this.icon, this.tip);

  final String id;
  final IconData icon;
  final String tip;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Center(child: _ViewToggle(id, icon, tip)),
      );
}

class _DockAction extends StatelessWidget {
  const _DockAction(this.icon, this.tip, this.onTap);

  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tip,
        preferBelow: false,
        waitDuration: const Duration(milliseconds: 400),
        child: QsPressable(
          onTap: onTap,
          child: SizedBox(width: 32, height: 30, child: Icon(icon, size: 17, color: Qs.muted)),
        ),
      );
}

/// A view button: lights up while its panel is shown.
class _ViewToggle extends StatelessWidget {
  const _ViewToggle(this.id, this.icon, this.tip);

  final String id;
  final IconData icon;
  final String tip;

  @override
  Widget build(BuildContext context) => Obx(() {
        final on = ProShell.shown(id);
        return Tooltip(
          message: tip,
          waitDuration: const Duration(milliseconds: 500),
          child: QsPressable(
            onTap: () => ProShell.toggle(id),
            child: AnimatedContainer(
              duration: QsMotion.d(180),
              curve: QsMotion.curve,
              width: 32,
              height: 28,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                color: on ? Qs.purple.withValues(alpha: 0.22) : Qs.field.withValues(alpha: 0.6),
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: on ? Qs.purple.withValues(alpha: 0.7) : Qs.line),
              ),
              child: AnimatedSwitcher(
                duration: QsMotion.d(180),
                child: Icon(icon, key: ValueKey(on), size: 16, color: on ? Qs.text : Qs.muted),
              ),
            ),
          ),
        );
      });
}

class _TransportButtons extends StatelessWidget {
  const _TransportButtons();

  @override
  Widget build(BuildContext context) => Obx(() {
        // Read everything the buttons depend on, so they update.
        final playing = Transport.anyPlaying;
        final rec = RecorderService.to.recording.value;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          _TBtn(Icons.skip_previous_rounded, 'Stop and go to start (Return)', onTap: Transport.stop),
          _TBtn(Icons.stop_rounded, 'Stop', onTap: Transport.stopAll),
          _TBtn(playing ? Icons.pause_rounded : Icons.play_arrow_rounded, 'Play / stop (Space)', onTap: Transport.playPause, on: playing, color: Qs.green, wide: true),
          _TBtn(Icons.fiber_manual_record_rounded, 'Record (R)', onTap: Transport.record, on: rec, color: Qs.red, pulse: rec),
          _TBtn(Icons.history_rounded, Flashback.to.active.value ? 'Flashback (⇧R) · keeping the microphone and your kit' : 'Flashback (⇧R) · keep what you just played on the kit',
              onTap: runFlashback, on: Flashback.to.active.value, color: Qs.yellow),
          const SizedBox(width: 4),
          const _MidiLight(),
        ]);
      });
}

class _ModeButtons extends StatelessWidget {
  const _ModeButtons();

  @override
  Widget build(BuildContext context) => Obx(() {
        final cycle = StemPlayer.to.loopOn.value;
        final hasSong = StemPlayer.to.song.value != null;
        final click = Sequencer.to.click.value;
        final countIn = Transport.countInBars > 0;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          _TBtn(Icons.loop_rounded, 'Cycle the song\'s A–B loop (C)', onTap: hasSong ? Transport.cycle : null, on: cycle, color: Qs.yellow),
          _TBtn(Icons.av_timer_rounded, 'Count-in', onTap: Transport.countIn, on: countIn, color: Qs.cyan),
          _TBtn(Icons.music_note_outlined, 'Metronome click (K)', onTap: Transport.click, on: click, color: Qs.purple),
        ]);
      });
}

/// A transport button. [pulse] makes it glow on and off (recording).
class _TBtn extends StatefulWidget {
  const _TBtn(this.icon, this.tip, {this.onTap, this.on = false, this.color, this.wide = false, this.pulse = false});

  final IconData icon;
  final String tip;
  final VoidCallback? onTap;
  final bool on;
  final Color? color;
  final bool wide;
  final bool pulse;

  @override
  State<_TBtn> createState() => _TBtnState();
}

class _TBtnState extends State<_TBtn> with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 700));

  @override
  void initState() {
    super.initState();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _TBtn old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    if (widget.pulse && QsMotion.d(100) > Duration.zero) {
      if (!_glow.isAnimating) _glow.repeat(reverse: true);
    } else {
      _glow.stop();
      _glow.value = 0;
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.color ?? Qs.purple;
    final enabled = widget.onTap != null;
    return Tooltip(
      message: widget.tip,
      waitDuration: const Duration(milliseconds: 500),
      child: QsPressable(
        onTap: widget.onTap,
        scale: 0.88,
        child: AnimatedBuilder(
          animation: _glow,
          builder: (context, child) => AnimatedContainer(
            duration: QsMotion.d(160),
            width: widget.wide ? 44 : 32,
            height: 30,
            margin: const EdgeInsets.symmetric(horizontal: 2),
            decoration: BoxDecoration(
              color: widget.on ? c.withValues(alpha: 0.2 + 0.25 * _glow.value) : Qs.field.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: widget.on ? c : Qs.line),
              boxShadow: widget.on ? [BoxShadow(color: c.withValues(alpha: 0.25 + 0.3 * _glow.value), blurRadius: 10)] : null,
            ),
            child: child,
          ),
          child: Icon(widget.icon, size: widget.wide ? 22 : 18, color: !enabled ? Qs.faint : (widget.on ? c : Qs.text)),
        ),
      ),
    );
  }
}

// ============================================================================== the display

/// The control bar's display: position (bar · beat · division, or time), tempo, time signature
/// and key. Values roll when they change; drag or scroll on the tempo to change it.
class Lcd extends StatelessWidget {
  const Lcd({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Qs.lcdBg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Colors.black.withValues(alpha: 0.4)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.35), blurRadius: 4, offset: const Offset(0, 1), spreadRadius: -1)],
      ),
      child: Obx(() {
        final engine = AudioEngine.to;
        final player = Player.to;
        final stems = StemPlayer.to;
        final rec = RecorderService.to;
        engine.step.value;
        Studio.to.version.value;
        Sequencer.to.version.value;
        Transport._countIn.value;

        // Position.
        Widget position;
        String sig = '4/4';
        if (Nav.tab.value == Nav.sequencer) sig = Sequencer.to.pattern.value.meter.label;
        if (rec.recording.value) {
          position = _Field('REC', formatTime(rec.recorded.value), wide: true, color: Qs.red);
        } else if (player.isPlaying && player.loop != null) {
          final loop = player.loop!;
          final spb = loop.stepsPerBeat;
          final bpb = player.kind.value == PlayKind.pattern ? (player.pattern?.beatsPerBar ?? 4) : 4;
          if (player.kind.value == PlayKind.pattern && player.pattern != null) sig = player.pattern!.meter.label;
          final countIn = engine.countInBeat.value;
          final step = engine.step.value;
          if (countIn != null) {
            position = _Field('COUNT-IN', '–  $countIn', wide: true, color: Qs.cyan);
          } else if (step != null) {
            final bar = step ~/ (spb * bpb) + 1;
            final beat = (step ~/ spb) % bpb + 1;
            final div = step % spb + 1;
            position = Row(mainAxisSize: MainAxisSize.min, children: [
              _Field('BAR', '$bar', width: 34),
              _Field('BEAT', '$beat', width: 30),
              _Field('DIV', '$div', width: 26, dim: true),
            ]);
          } else {
            position = _Field('BAR', '1  1  1', wide: true);
          }
        } else if (stems.song.value != null) {
          position = _Field(stems.playing.value ? 'TIME' : 'TIME · PAUSED', formatTime(stems.position.value), wide: true);
        } else {
          position = Row(mainAxisSize: MainAxisSize.min, children: [
            _Field('BAR', '1', width: 34),
            _Field('BEAT', '1', width: 30),
            _Field('DIV', '1', width: 26, dim: true),
          ]);
        }

        final key = stems.song.value?.key;
        return Row(mainAxisSize: MainAxisSize.min, children: [
          position,
          _sep(),
          const _TempoField(),
          _sep(),
          _Field('SIGNATURE', sig, width: 56),
          if (key != null && key.isNotEmpty) ...[_sep(), _Field('KEY', key, width: 46)],
        ]);
      }),
    );
  }

  Widget _sep() => Container(width: 1, height: 26, margin: const EdgeInsets.symmetric(horizontal: 10), color: Qs.lcdDim.withValues(alpha: 0.25));
}

/// A label over a value. The value rolls up when it changes.
class _Field extends StatelessWidget {
  const _Field(this.label, this.value, {this.width, this.wide = false, this.dim = false, this.color});

  final String label;
  final String value;
  final double? width;
  final bool wide;
  final bool dim;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? (dim ? Qs.lcdDim : Qs.lcdText);
    return SizedBox(
      width: wide ? 104 : width,
      child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.center, children: [
        Text(label, maxLines: 1, style: TextStyle(color: Qs.lcdDim, fontSize: 8.5, letterSpacing: 1.1, fontWeight: FontWeight.w600)),
        const SizedBox(height: 1),
        ClipRect(
          child: AnimatedSwitcher(
            duration: QsMotion.d(140),
            transitionBuilder: (child, a) => SlideTransition(
              position: Tween(begin: const Offset(0, 0.6), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: QsMotion.curve)),
              child: FadeTransition(opacity: a, child: child),
            ),
            child: Text(
              value,
              key: ValueKey(value),
              maxLines: 1,
              style: TextStyle(color: c, fontSize: 17, height: 1.1, fontWeight: FontWeight.w600, fontFeatures: const [FontFeature.tabularFigures()]),
            ),
          ),
        ),
      ]),
    );
  }
}

/// The tempo: drag up or down, or scroll, to change it; double-tap to type it.
class _TempoField extends StatefulWidget {
  const _TempoField();

  @override
  State<_TempoField> createState() => _TempoFieldState();
}

class _TempoFieldState extends State<_TempoField> {
  double _drag = 0;
  bool _hover = false;

  void _nudge(double by) => Transport.setBpm(Transport.bpm + by);

  Future<void> _type() async {
    final ctl = TextEditingController(text: Transport.bpm.round().toString());
    final v = await showDialog<double>(
      context: context,
      builder: (c) => AlertDialog(
        backgroundColor: Qs.raised,
        title: Text('Tempo', style: Qs.title),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: Qs.body,
          decoration: const InputDecoration(suffixText: 'BPM'),
          onSubmitted: (s) => Navigator.pop(c, double.tryParse(s)),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(c, double.tryParse(ctl.text)), child: const Text('Set')),
        ],
      ),
    );
    if (v != null) Transport.setBpm(v);
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
        cursor: SystemMouseCursors.resizeUpDown,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: Listener(
          onPointerSignal: (e) {
            if (e is PointerScrollEvent) _nudge(e.scrollDelta.dy < 0 ? 1 : -1);
          },
          child: GestureDetector(
            onDoubleTap: _type,
            onVerticalDragStart: (_) => _drag = 0,
            onVerticalDragUpdate: (d) {
              _drag -= d.delta.dy;
              while (_drag.abs() >= 4) {
                _nudge(_drag.sign);
                _drag -= _drag.sign * 4;
              }
            },
            child: AnimatedContainer(
              duration: QsMotion.d(160),
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(color: _hover ? Qs.lcdText.withValues(alpha: 0.08) : Colors.transparent, borderRadius: BorderRadius.circular(4)),
              child: Obx(() {
                Studio.to.bpm.value;
                Sequencer.to.version.value;
                Player.to.bpm.value;
                Nav.tab.value;
                return _Field('TEMPO', Transport.bpm.round().toString(), width: 50);
              }),
            ),
          ),
        ),
      );
}

// ============================================================================== views

/// The main views, with a highlight that slides to the chosen one.
class _SpaceSwitcher extends StatelessWidget {
  const _SpaceSwitcher({required this.labels});

  final bool labels;

  static const labelW = 104.0;

  @override
  Widget build(BuildContext context) {
    final spaces = ProShell.spaces;
    final itemW = labels ? labelW : 34.0;
    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: Qs.field.withValues(alpha: 0.7), borderRadius: BorderRadius.circular(8), border: Border.all(color: Qs.line)),
      child: Obx(() {
        final i = spaces.indexWhere((s) => s.nav == Nav.tab.value);
        return SizedBox(
          width: itemW * spaces.length,
          child: Stack(children: [
            if (i >= 0)
              AnimatedPositioned(
                duration: QsMotion.d(260),
                curve: QsMotion.curve,
                left: itemW * i,
                top: 0,
                bottom: 0,
                width: itemW,
                child: Container(
                  decoration: BoxDecoration(
                    color: Qs.purple.withValues(alpha: 0.28),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: Qs.purple.withValues(alpha: 0.75)),
                  ),
                ),
              ),
            Row(children: [
              for (var k = 0; k < spaces.length; k++)
                Tooltip(
                  message: '${spaces[k].label}  (⌘${k + 1})',
                  waitDuration: const Duration(milliseconds: 500),
                  child: QsPressable(
                    onTap: () => Nav.go(spaces[k].nav),
                    hoverLift: false,
                    child: SizedBox(
                      width: itemW,
                      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                        Icon(spaces[k].icon, size: 15, color: k == i ? Qs.text : Qs.muted),
                        if (labels) ...[
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(spaces[k].label.replaceAll('Step ', ''),
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: k == i ? Qs.text : Qs.muted, fontSize: 12, fontWeight: k == i ? FontWeight.w600 : FontWeight.w500)),
                          ),
                        ],
                      ]),
                    ),
                  ),
                ),
            ]),
          ]),
        );
      }),
    );
  }
}

class _AccountButton extends StatelessWidget {
  const _AccountButton();

  @override
  Widget build(BuildContext context) => Obx(() {
        final u = Account.to.user.value;
        final offline = Account.to.offline.value;
        final on = Nav.tab.value == Nav.account;
        return Tooltip(
          message: u == null ? 'Sign in' : '${u.firstName} · account and settings',
          child: QsPressable(
            onTap: () => Nav.go(Nav.account),
            child: AnimatedContainer(
              duration: QsMotion.d(180),
              width: 30,
              height: 30,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: on ? Qs.purple : Qs.field,
                border: Border.all(color: offline ? Qs.orange : Qs.line),
              ),
              alignment: Alignment.center,
              child: u == null
                  ? Icon(Icons.person_outline, size: 16, color: Qs.text)
                  : Text(u.firstName.isEmpty ? '?' : u.firstName.substring(0, 1).toUpperCase(),
                      style: TextStyle(color: on ? Colors.white : Qs.text, fontWeight: FontWeight.w700, fontSize: 13)),
            ),
          ),
        );
      });
}

/// Lights up with every note from an e-kit or pads; tap for the Drum Kit view.
class _MidiLight extends StatelessWidget {
  const _MidiLight();

  @override
  Widget build(BuildContext context) => Obx(() {
        final m = MidiInput.to;
        final n = m.last.value;
        final count = m.connected.length;
        return Tooltip(
          message: count == 0 ? 'No MIDI kit connected · open Drum Kit' : '$count MIDI device${count == 1 ? '' : 's'} connected${n == null ? '' : ' · last note ${n.note}'}',
          child: QsPressable(
            onTap: () => Nav.go(Nav.kit),
            child: TweenAnimationBuilder<double>(
              key: ValueKey(n?.at),
              tween: Tween(begin: n == null ? 0.0 : 1.0, end: 0.0),
              duration: QsMotion.d(350),
              builder: (context, v, _) => Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Qs.field.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: count > 0 ? Qs.green.withValues(alpha: 0.5 + 0.5 * v) : Qs.line),
                  boxShadow: v > 0 ? [BoxShadow(color: Qs.green.withValues(alpha: 0.5 * v), blurRadius: 10)] : null,
                ),
                child: Icon(Icons.piano, size: 15, color: count > 0 ? Color.lerp(Qs.green, Colors.white, v) : Qs.faint),
              ),
            ),
          ),
        );
      });
}
