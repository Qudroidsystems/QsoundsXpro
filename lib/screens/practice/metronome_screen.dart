import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../audio/audio_engine.dart';
import '../../audio/metronome.dart';
import '../../audio/pattern.dart';
import '../../controllers/player.dart';
import '../../core/cockpit.dart';
import '../../core/storage.dart';
import '../../widgets/cockpit_widgets.dart';
import 'practice_stats.dart';

/// The Practice tab: metronome with subdivisions, count-in, gap training and the tempo trainer.
class MetronomeScreen extends StatefulWidget {
  const MetronomeScreen({super.key});

  @override
  State<MetronomeScreen> createState() => _MetronomeScreenState();
}

class _MetronomeScreenState extends State<MetronomeScreen> {
  late MetronomeSettings _s = MetronomeSettings(bpm: Store.lastBpm.toDouble());
  final _tap = TapTempo();

  bool _gap = false;
  bool _trainerOn = false;
  double _trainStart = 70;
  double _trainTarget = 100;
  double _trainStep = 2;
  int _trainEvery = 4;

  Player get _p => Player.to;
  bool get _playingHere => _p.kind.value == PlayKind.metronome && AudioEngine.to.playing.value;

  MetronomeSettings get _settings => _s.copyWith(gapOnBars: _gap ? (_s.gapOnBars == 0 ? 3 : _s.gapOnBars) : 0, gapOffBars: _gap ? (_s.gapOffBars == 0 ? 1 : _s.gapOffBars) : 0);

  Future<void> _toggle() async {
    if (_playingHere) {
      await _p.stop();
      return;
    }
    _p.trainer.value = _trainerOn
        ? TempoTrainer(startBpm: _trainStart, targetBpm: _trainTarget, stepBpm: _trainStep, everyLoops: _trainEvery)
        : null;
    await _p.playMetronome(_settings);
  }

  Future<void> _change(MetronomeSettings s) async {
    setState(() => _s = s);
    if (_playingHere) await _p.updateMetronome(_settings);
  }

  Future<void> _setBpm(double v) async {
    final b = v.clamp(30, 300).roundToDouble();
    setState(() => _s = _s.copyWith(bpm: b));
    if (_playingHere) await _p.setBpm(b);
    Store.setLastBpm(b.round());
  }

  @override
  Widget build(BuildContext context) {
    final c = Cockpit.of(context);
    return Obx(() {
      final playing = _playingHere;
      final bpm = playing ? _p.bpm.value : _s.bpm;
      final step = AudioEngine.to.step.value;
      final countIn = AudioEngine.to.countInBeat.value;
      final spb = _settings.toPattern().stepsPerBeat;
      final beat = step == null ? null : (step ~/ spb) % _s.meter.beatsPerBar;

      return ListView(padding: const EdgeInsets.all(16), children: [
        CPanel(
          title: 'Metronome',
          trailing: playing && _p.trainer.value != null ? CTag('TRAINER ${_p.bpm.value.round()}', color: c.amber) : null,
          child: Column(children: [
            const SizedBox(height: 8),
            // Beat lights: beat 1 in the brand colour, the rest in white; the current one lit.
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              for (var i = 0; i < _s.meter.beatsPerBar; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 60),
                  margin: const EdgeInsets.symmetric(horizontal: 6),
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: beat == i ? (i == 0 ? c.brand : c.text) : c.bezel,
                    border: Border.all(color: i == 0 ? c.brand : c.line, width: 2),
                  ),
                ),
            ]),
            const SizedBox(height: 10),
            SizedBox(
              height: 22,
              child: countIn != null ? Text('Count-in: $countIn', style: TextStyle(color: c.amber, fontWeight: FontWeight.w600)) : null,
            ),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              IconButton.filledTonal(iconSize: 28, onPressed: () => _setBpm(bpm - 1), icon: const Icon(Icons.remove)),
              const SizedBox(width: 16),
              Column(children: [
                Text('${bpm.round()}', style: TextStyle(color: c.text, fontSize: 72, fontWeight: FontWeight.w700, height: 1)),
                Text('BPM', style: TextStyle(color: c.muted, letterSpacing: 2)),
              ]),
              const SizedBox(width: 16),
              IconButton.filledTonal(iconSize: 28, onPressed: () => _setBpm(bpm + 1), icon: const Icon(Icons.add)),
            ]),
            Slider(min: 30, max: 300, value: bpm.clamp(30, 300).toDouble(), onChanged: (v) => _setBpm(v)),
            Wrap(spacing: 10, runSpacing: 10, alignment: WrapAlignment.center, children: [
              CButton(playing ? 'Stop' : 'Start', icon: playing ? Icons.stop : Icons.play_arrow, filled: true, color: playing ? c.red : null, onPressed: _toggle),
              CButton('Tap', icon: Icons.touch_app, onPressed: () {
                final t = _tap.tap();
                if (t != null) _setBpm(t);
              }),
            ]),
            if (AudioEngine.to.error.value.isNotEmpty)
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(AudioEngine.to.error.value, style: TextStyle(color: c.red))),
          ]),
        ),
        const SizedBox(height: 16),
        CPanel(
          title: 'Feel',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _label(c, 'Time signature'),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final m in Meter.presets.where((m) => !m.label.contains('triplets')))
                ChoiceChip(label: Text(m.label), selected: _s.meter.label == m.label, onSelected: (_) => _change(_s.copyWith(meter: m))),
            ]),
            const SizedBox(height: 12),
            _label(c, 'Clicks per beat'),
            Wrap(spacing: 8, children: [
              for (final e in const {1: 'Beats', 2: '8ths', 3: 'Triplets', 4: '16ths'}.entries)
                ChoiceChip(label: Text(e.value), selected: _s.subdivision == e.key, onSelected: (_) => _change(_s.copyWith(subdivision: e.key))),
            ]),
            const SizedBox(height: 4),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Accent beat 1'),
              value: _s.accentFirst,
              onChanged: (v) => _change(_s.copyWith(accentFirst: v)),
            ),
            Row(children: [
              Expanded(child: _label(c, 'Count-in before starting')),
              DropdownButton<int>(
                value: Store.countInBars,
                items: const [
                  DropdownMenuItem(value: 0, child: Text('None')),
                  DropdownMenuItem(value: 1, child: Text('1 bar')),
                  DropdownMenuItem(value: 2, child: Text('2 bars')),
                ],
                onChanged: (v) => setState(() => Store.setCountInBars(v ?? 1)),
              ),
            ]),
          ]),
        ),
        const SizedBox(height: 16),
        CPanel(
          title: 'Gap training',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Click drops out so you keep time alone'),
              value: _gap,
              onChanged: (v) async {
                setState(() => _gap = v);
                if (_playingHere) await _p.updateMetronome(_settings);
              },
            ),
            if (_gap)
              Row(children: [
                Expanded(child: _stepper(c, 'Bars with click', _settings.gapOnBars, 1, 8, (v) => _change(_s.copyWith(gapOnBars: v)))),
                const SizedBox(width: 12),
                Expanded(child: _stepper(c, 'Bars silent', _settings.gapOffBars, 1, 8, (v) => _change(_s.copyWith(gapOffBars: v)))),
              ]),
          ]),
        ),
        const SizedBox(height: 16),
        CPanel(
          title: 'Tempo trainer',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Start slow and speed up as you go'),
              subtitle: Text('${_trainStart.round()} → ${_trainTarget.round()} BPM, +${_trainStep.round()} every $_trainEvery loops'),
              value: _trainerOn,
              onChanged: playing ? null : (v) => setState(() => _trainerOn = v),
            ),
            if (_trainerOn) ...[
              _label(c, 'From ${_trainStart.round()} to ${_trainTarget.round()} BPM'),
              RangeSlider(
                min: 30,
                max: 300,
                values: RangeValues(_trainStart, _trainTarget),
                onChanged: playing ? null : (r) => setState(() {
                      _trainStart = r.start.roundToDouble();
                      _trainTarget = r.end.roundToDouble();
                    }),
              ),
              Row(children: [
                Expanded(child: _stepper(c, 'Step (BPM)', _trainStep.round(), 1, 10, (v) => setState(() => _trainStep = v.toDouble()))),
                const SizedBox(width: 12),
                Expanded(child: _stepper(c, 'Every (loops)', _trainEvery, 1, 16, (v) => setState(() => _trainEvery = v))),
              ]),
            ],
          ]),
        ),
        const SizedBox(height: 16),
        const PracticeStats(),
      ]);
    });
  }

  Widget _label(Cockpit c, String t) => Padding(padding: const EdgeInsets.only(bottom: 6), child: Text(t, style: TextStyle(color: c.muted)));

  Widget _stepper(Cockpit c, String label, int value, int min, int max, ValueChanged<int> onChanged) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _label(c, label),
      Row(children: [
        IconButton(onPressed: value > min ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove_circle_outline)),
        Text('$value', style: TextStyle(color: c.text, fontSize: 18, fontWeight: FontWeight.w600)),
        IconButton(onPressed: value < max ? () => onChanged(value + 1) : null, icon: const Icon(Icons.add_circle_outline)),
      ]),
    ]);
  }
}
