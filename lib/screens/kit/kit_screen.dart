import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../audio/drum_pads.dart';
import '../../audio/drum_voice.dart';
import '../../audio/flashback.dart';
import '../../audio/recorder.dart';
import '../../controllers/nav.dart';
import '../../controllers/player.dart';
import '../../controllers/sequencer.dart';
import '../../services/midi_input.dart';
import '../../ui/keys.dart';
import '../../ui/tokens.dart';
import '../../ui/toast.dart';
import '../../ui/widgets.dart';

/// The drum kit: connect an electronic kit or pads (MIDI), play the on-screen pads or the
/// computer keyboard, record into the pattern or as a take, map notes, and Flashback.
class KitScreen extends StatefulWidget {
  const KitScreen({super.key});

  /// Computer keys → kit pieces (while this screen has the keyboard).
  static final keys = <LogicalKeyboardKey, DrumVoice>{
    LogicalKeyboardKey.keyZ: DrumVoice.kick,
    LogicalKeyboardKey.keyX: DrumVoice.snare,
    LogicalKeyboardKey.keyC: DrumVoice.sideStick,
    LogicalKeyboardKey.keyV: DrumVoice.clap,
    LogicalKeyboardKey.keyA: DrumVoice.hatClosed,
    LogicalKeyboardKey.keyS: DrumVoice.hatPedal,
    LogicalKeyboardKey.keyD: DrumVoice.hatOpen,
    LogicalKeyboardKey.keyF: DrumVoice.tomHigh,
    LogicalKeyboardKey.keyG: DrumVoice.tomMid,
    LogicalKeyboardKey.keyH: DrumVoice.tomFloor,
    LogicalKeyboardKey.keyQ: DrumVoice.crash,
    LogicalKeyboardKey.keyW: DrumVoice.ride,
    LogicalKeyboardKey.keyE: DrumVoice.rideBell,
    LogicalKeyboardKey.keyR: DrumVoice.cowbell,
    LogicalKeyboardKey.keyT: DrumVoice.shaker,
    LogicalKeyboardKey.keyY: DrumVoice.conga,
    LogicalKeyboardKey.keyU: DrumVoice.talkingDrum,
  };

  @override
  State<KitScreen> createState() => _KitScreenState();
}

class _KitScreenState extends State<KitScreen> {
  double? _takeFrom; // recording a played take since this time
  bool _busy = false;

  static const _padOrder = [
    DrumVoice.crash, DrumVoice.ride, DrumVoice.rideBell, DrumVoice.hatOpen,
    DrumVoice.tomHigh, DrumVoice.tomMid, DrumVoice.tomFloor, DrumVoice.hatClosed,
    DrumVoice.snare, DrumVoice.sideStick, DrumVoice.clap, DrumVoice.hatPedal,
    DrumVoice.kick, DrumVoice.cowbell, DrumVoice.shaker, DrumVoice.conga,
  ];

  String _keyFor(DrumVoice v) {
    for (final e in KitScreen.keys.entries) {
      if (e.value == v) return e.key.keyLabel.toUpperCase();
    }
    return '';
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    if (HardwareKeyboard.instance.isMetaPressed || HardwareKeyboard.instance.isControlPressed) return KeyEventResult.ignored;
    final v = KitScreen.keys[e.logicalKey];
    if (v == null) return KeyEventResult.ignored;
    DrumPads.to.hit(v, HardwareKeyboard.instance.isShiftPressed ? 127 : 100);
    return KeyEventResult.handled;
  }

  Future<void> _toggleTake() async {
    final pads = DrumPads.to;
    if (_takeFrom == null) {
      setState(() => _takeFrom = pads.now);
      return;
    }
    final hits = pads.between(_takeFrom!, pads.now);
    setState(() => _takeFrom = null);
    if (hits.isEmpty) {
      QsToast.show('Nothing was played.', icon: Icons.info_outline, color: Qs.muted);
      return;
    }
    setState(() => _busy = true);
    try {
      final audio = DrumPads.render(hits, Player.to.kit.value);
      final t = await RecorderService.to.addTake(audio, 'Played take ${RecorderService.to.takes.length + 1}', open: false);
      QsToast.show('"${t.name}" saved in Recorder.', action: 'Make it a pattern', onAction: () {
        final p = DrumPads.toPattern(hits, name: t.name);
        Sequencer.to.open(p);
        Nav.go(Nav.sequencer);
      });
    } catch (e) {
      QsToast.error(e);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final pads = _pads();
    final side = [_devices(), const SizedBox(height: 12), _record(), const SizedBox(height: 12), _flashback()];
    return QsKeys(
      onKey: _onKey,
      child: Container(
        color: Qs.bg,
        child: wide
            ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                SizedBox(width: 300, child: ListView(padding: const EdgeInsets.all(12), children: side)),
                Expanded(child: Padding(padding: const EdgeInsets.all(12), child: pads)),
                SizedBox(width: 280, child: _mapping()),
              ])
            : ListView(padding: const EdgeInsets.all(12), children: [
                SizedBox(height: 420, child: pads),
                const SizedBox(height: 12),
                ...side,
                const SizedBox(height: 12),
                SizedBox(height: 480, child: _mapping()),
              ]),
      ),
    );
  }

  // ---------------------------------------------------------------- pads

  Widget _pads() => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Text('Pads', style: TextStyle(color: Qs.text, fontSize: 15, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Text('Tap, play your kit, or use the keyboard (Shift = accent)', style: TextStyle(color: Qs.faint, fontSize: 11.5)),
        ]),
        const SizedBox(height: 10),
        Expanded(
          child: LayoutBuilder(builder: (context, box) {
            const cols = 4;
            final rows = (_padOrder.length / cols).ceil();
            final w = (box.maxWidth - (cols - 1) * 10) / cols;
            final h = ((box.maxHeight - (rows - 1) * 10) / rows).clamp(60.0, 180.0);
            return Wrap(spacing: 10, runSpacing: 10, children: [
              for (final v in _padOrder) _Pad(voice: v, width: w, height: h, keyLabel: _keyFor(v)),
            ]);
          }),
        ),
      ]);

  // ---------------------------------------------------------------- devices

  Widget _devices() {
    final midi = MidiInput.to;
    return QsBox(
      color: Qs.panel,
      child: Obx(() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.cable, size: 17, color: Qs.purple),
              const SizedBox(width: 8),
              Expanded(child: Text('MIDI devices', style: TextStyle(color: Qs.text, fontWeight: FontWeight.w700))),
              _ActivityLight(),
              const SizedBox(width: 6),
              QsIconButton(Icons.refresh, size: 26, iconSize: 15, tooltip: 'Look for devices', onPressed: midi.refreshDevices),
            ]),
            const SizedBox(height: 8),
            if (midi.devices.isEmpty)
              Text('Plug in your electronic kit, pads or keyboard with USB (or a USB-MIDI cable), then tap refresh.', style: Qs.small),
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text('Auto: channel 10 plays the drums (e-kits use it), every other channel plays Keys.', style: Qs.small),
            ),
            for (final d in midi.devices)
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(children: [
                  AnimatedContainer(
                    duration: QsMotion.d(200),
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(color: midi.isConnected(d) ? Qs.green : Qs.faint, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 8),
                  Expanded(child: Text(d.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 12.5))),
                  QsDropdown<String>(
                    value: midi.roleOf(d.id),
                    items: const {'auto': 'Auto', 'drums': 'Drums', 'keys': 'Keys', 'loops': 'Live Loops'},
                    onChanged: (r) => midi.setRole(d.id, r),
                  ),
                  const SizedBox(width: 6),
                  QsPill(midi.isConnected(d) ? 'Connected' : 'Connect', dense: true, selected: midi.isConnected(d), onTap: () => midi.isConnected(d) ? midi.disconnect(d) : midi.connect(d)),
                ]),
              ),
            if (midi.error.value.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text(midi.error.value, style: TextStyle(color: Qs.red, fontSize: 11.5))),
            const SizedBox(height: 10),
            Text('Notes play', style: Qs.small),
            const SizedBox(height: 6),
            Row(children: [
              QsPill('The kit', dense: true, selected: midi.target.value == 'drums', onTap: () => midi.setTarget('drums')),
              const SizedBox(width: 6),
              QsPill('Live Loops cells', dense: true, selected: midi.target.value == 'loops', onTap: () => midi.setTarget('loops')),
            ]),
          ])),
    );
  }

  // ---------------------------------------------------------------- recording

  Widget _record() {
    final seq = Sequencer.to;
    return QsBox(
      color: Qs.panel,
      child: Obx(() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.fiber_manual_record, size: 15, color: Qs.red),
              const SizedBox(width: 8),
              Text('Record what you play', style: TextStyle(color: Qs.text, fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 10),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: seq.midiRec.value,
              onChanged: (_) => seq.toggleMidiRec(),
              title: Text('Into the pattern', style: Qs.body),
              subtitle: Text('"${seq.pattern.value.name}" plays; your hits land on the nearest step (overdub). One undo takes the pass back.', style: Qs.small),
            ),
            const SizedBox(height: 4),
            QsButton(
              _takeFrom == null ? 'Record a take' : 'Stop and keep the take',
              icon: _takeFrom == null ? Icons.fiber_manual_record_outlined : Icons.stop_rounded,
              color: _takeFrom == null ? null : Qs.red,
              expand: true,
              onPressed: _busy ? null : _toggleTake,
            ),
            const SizedBox(height: 6),
            Text('The take is made with your kit\'s sounds and can be edited in Recorder.', style: Qs.small),
          ])),
    );
  }

  Widget _flashback() {
    final fb = Flashback.to;
    return QsBox(
      color: Qs.panel,
      child: Obx(() => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Icon(Icons.history, size: 17, color: Qs.yellow),
              const SizedBox(width: 8),
              Expanded(child: Text('Flashback', style: TextStyle(color: Qs.text, fontWeight: FontWeight.w700))),
              if (fb.active.value) _Listening(),
            ]),
            const SizedBox(height: 6),
            Text('Played something great without recording? Press Flashback: what you just played on the kit becomes a take and a pattern.', style: Qs.small),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: fb.listening.value,
              onChanged: (v) async {
                try {
                  await fb.setListening(v);
                } catch (e) {
                  QsToast.error(e);
                }
              },
              title: Text('Also keep the microphone', style: Qs.body),
              subtitle: Text('Keeps the last ${fb.seconds.value} s in memory only, until you press Flashback.', style: Qs.small),
            ),
            Row(children: [
              Text('Keep', style: Qs.small),
              const SizedBox(width: 8),
              QsDropdown<int>(value: fb.seconds.value, items: const {30: '30 s', 60: '1 min', 120: '2 min', 300: '5 min'}, onChanged: fb.setSeconds),
            ]),
            const SizedBox(height: 10),
            QsButton('Flashback  (⇧R)', icon: Icons.history, expand: true, color: Qs.yellow, onPressed: () => runFlashback()),
          ])),
    );
  }

  // ---------------------------------------------------------------- mapping

  Widget _mapping() {
    final midi = MidiInput.to;
    return Container(
      margin: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Qs.panel, borderRadius: BorderRadius.circular(Qs.radius), border: Border.all(color: Qs.line)),
      child: Obx(() {
        midi.custom.length;
        final learning = midi.learning.value;
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 8, 6),
            child: Row(children: [
              Expanded(child: Text('Note map', style: TextStyle(color: Qs.text, fontWeight: FontWeight.w700))),
              TextButton(onPressed: midi.custom.isEmpty ? null : midi.resetMap, child: const Text('Reset')),
            ]),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Text('General MIDI, plus the rim and edge notes of Roland and Alesis kits. Tap Learn, then hit the pad.', style: Qs.small),
          ),
          const SizedBox(height: 6),
          Expanded(
            child: ListView(children: [
              for (final v in DrumVoice.kitVoices)
                AnimatedContainer(
                  duration: QsMotion.d(200),
                  color: learning == v ? Qs.yellow.withValues(alpha: 0.15) : Colors.transparent,
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  child: Row(children: [
                    Container(width: 8, height: 8, decoration: BoxDecoration(color: Qs.voice(v), borderRadius: BorderRadius.circular(2))),
                    const SizedBox(width: 8),
                    Expanded(child: Text(v.label, style: TextStyle(color: Qs.text, fontSize: 12))),
                    Text(midi.notesFor(v).take(4).join(', '), style: TextStyle(color: Qs.faint, fontSize: 11)),
                    const SizedBox(width: 6),
                    QsPill(learning == v ? 'Hit a pad…' : 'Learn', dense: true, selected: learning == v, onTap: () => midi.learn(learning == v ? null : v)),
                  ]),
                ),
            ]),
          ),
        ]);
      }),
    );
  }
}

/// Flashback from anywhere (the control bar button, ⇧R, the kit screen).
Future<void> runFlashback() async {
  try {
    final r = await Flashback.to.capture();
    if (r.isEmpty) {
      QsToast.show(
        Flashback.to.listening.value ? 'Nothing to keep: it has been quiet.' : 'Nothing was played on the kit or pads lately. Turn on "Also keep the microphone" to catch acoustic playing.',
        icon: Icons.info_outline,
        color: Qs.muted,
      );
      return;
    }
    final parts = [
      if (r.audio != null) 'the microphone',
      if (r.played != null) 'what you played',
    ];
    QsToast.show(
      'Flashback kept ${parts.join(' and ')}${r.patternSlot != null ? ', and made pattern slot ${r.patternSlot! + 1}' : ''}.',
      icon: Icons.history,
      color: Qs.yellow,
      action: 'Open',
      onAction: () => Nav.go(Nav.recorder),
    );
  } catch (e) {
    QsToast.error(e);
  }
}

class _Pad extends StatefulWidget {
  const _Pad({required this.voice, required this.width, required this.height, required this.keyLabel});

  final DrumVoice voice;
  final double width;
  final double height;
  final String keyLabel;

  @override
  State<_Pad> createState() => _PadState();
}

class _PadState extends State<_Pad> with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(vsync: this, duration: const Duration(milliseconds: 260));
  Worker? _w;

  @override
  void initState() {
    super.initState();
    _last = DrumPads.to.flash[widget.voice] ?? 0;
    // Each hit on this kit piece lights the pad, then it fades.
    _w = ever<Map<DrumVoice, int>>(DrumPads.to.flash, (_) {
      if (mounted) _fire();
    });
  }

  int _last = 0;

  @override
  void dispose() {
    _w?.dispose();
    _glow.dispose();
    super.dispose();
  }

  void _fire() {
    final now = DrumPads.to.flash[widget.voice] ?? 0;
    if (now != _last) {
      _last = now;
      _glow.value = 1;
      _glow.reverse();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Qs.voice(widget.voice);
    return GestureDetector(
        onTapDown: (d) {
          // Harder towards the top of the pad, like playing nearer the centre.
          final vel = (127 - 60 * (d.localPosition.dy / widget.height)).round().clamp(40, 127);
          DrumPads.to.hit(widget.voice, vel);
        },
        child: AnimatedBuilder(
          animation: _glow,
          builder: (context, _) {
            final g = _glow.value;
            return Transform.scale(
              scale: 1 - 0.04 * g,
              child: Container(
                width: widget.width,
                height: widget.height,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color.lerp(Qs.raised, c, 0.18 + 0.6 * g)!, Color.lerp(Qs.panel, c, 0.08 + 0.4 * g)!],
                  ),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Color.lerp(c.withValues(alpha: 0.4), c, g)!, width: 1.5),
                  boxShadow: [BoxShadow(color: c.withValues(alpha: 0.45 * g), blurRadius: 22 * g)],
                ),
                padding: const EdgeInsets.all(10),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Text(widget.voice.short, style: TextStyle(color: c, fontSize: 12, fontWeight: FontWeight.w800)),
                    const Spacer(),
                    if (widget.keyLabel.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                        decoration: BoxDecoration(border: Border.all(color: Qs.line), borderRadius: BorderRadius.circular(4)),
                        child: Text(widget.keyLabel, style: TextStyle(color: Qs.faint, fontSize: 10)),
                      ),
                  ]),
                  const Spacer(),
                  Text(widget.voice.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: Qs.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
                ]),
              ),
            );
          },
        ),
      );
  }
}

/// Lights up with each incoming note, and shows the last one.
class _ActivityLight extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Obx(() {
        final n = MidiInput.to.last.value;
        return Tooltip(
          message: n == null ? 'No notes yet' : 'Last note ${n.note}, velocity ${n.velocity}, channel ${n.channel}',
          child: TweenAnimationBuilder<double>(
            key: ValueKey(n?.at),
            tween: Tween(begin: n == null ? 0.0 : 1.0, end: 0.0),
            duration: QsMotion.d(400),
            builder: (context, v, _) => Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Color.lerp(Qs.field, Qs.green, v),
                boxShadow: [BoxShadow(color: Qs.green.withValues(alpha: 0.6 * v), blurRadius: 8)],
              ),
            ),
          ),
        );
      });
}

class _Listening extends StatelessWidget {
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 7, height: 7, decoration: BoxDecoration(color: Qs.red, shape: BoxShape.circle)),
        const SizedBox(width: 5),
        Text('listening', style: TextStyle(color: Qs.muted, fontSize: 10.5)),
      ]);
}
