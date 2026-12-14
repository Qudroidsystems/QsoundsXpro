import 'dart:math';

import 'package:flutter/material.dart';

import '../../audio/keys/keys_fx.dart';
import '../../audio/keys/keys_service.dart';
import '../../ui/tokens.dart';
import '../../ui/widgets.dart';
import '../pro/panes.dart' show Segmented;

/// The sound shaping of one Keys layer: presets, then filter, LFO, drive, bit crusher, tone EQ,
/// chorus, delay and reverb, each with its own switch. Changes are heard straight away.
class KeysFxPanel extends StatefulWidget {
  const KeysFxPanel({super.key, required this.layer});

  final int layer;

  @override
  State<KeysFxPanel> createState() => _KeysFxPanelState();
}

class _KeysFxPanelState extends State<KeysFxPanel> {
  KeysService get _k => KeysService.to;

  late KeysFx _fx = _current();

  KeysFx _current() => widget.layer < _k.layers.length ? _k.layers[widget.layer].fx.copy() : KeysFx();

  @override
  void didUpdateWidget(KeysFxPanel old) {
    super.didUpdateWidget(old);
    if (old.layer != widget.layer) _fx = _current();
  }

  void _change(void Function(KeysFx f) edit) {
    setState(() => edit(_fx));
    _k.setFx(widget.layer, _fx.copy());
  }

  void _preset(KeysFx Function() make) {
    setState(() => _fx = make());
    _k.setFx(widget.layer, _fx.copy());
  }

  @override
  Widget build(BuildContext context) {
    final f = _fx;
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Qs.raised, borderRadius: BorderRadius.circular(10), border: Border.all(color: Qs.line)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.tune, size: 16, color: Qs.purple),
          const SizedBox(width: 8),
          Text('Effects · layer ${widget.layer + 1}', style: TextStyle(color: Qs.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
          const SizedBox(width: 10),
          Expanded(child: Text('Every note has its own filter and LFO; play while you turn the knobs', style: Qs.small, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 10),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final e in KeysFx.presets.entries) QsPill(e.key, dense: true, onTap: () => _preset(e.value)),
        ]),
        const SizedBox(height: 12),
        LayoutBuilder(builder: (context, box) {
          final cols = max(1, (box.maxWidth / 280).floor());
          final w = (box.maxWidth - (cols - 1) * 10) / cols;
          return Wrap(spacing: 10, runSpacing: 10, children: [
            _section(w, 'Filter', Icons.filter_alt_outlined, f.filterOn, (v) => _change((f) => f.filterOn = v), [
              Segmented(items: const ['Low-pass', 'High-pass', 'Band-pass'], index: f.filterType, itemWidth: 76, onChanged: (i) => _change((f) => f.filterType = i)),
              const SizedBox(height: 6),
              _slider('Cutoff', _logPos(f.cutoff, 20, 16000), (v) => _change((f) => f.cutoff = _logVal(v, 20, 16000)), _hz(f.cutoff)),
              _slider('Resonance', (f.resonance - 0.5) / 11.5, (v) => _change((f) => f.resonance = 0.5 + v * 11.5), f.resonance.toStringAsFixed(1)),
              _slider('Key track', f.keyTrack, (v) => _change((f) => f.keyTrack = v), '${(f.keyTrack * 100).round()}%'),
              _slider('Envelope', (f.envAmount + 1) / 2, (v) => _change((f) => f.envAmount = _snap(v * 2 - 1)), '${f.envAmount >= 0 ? '+' : ''}${(f.envAmount * 4).toStringAsFixed(1)} oct'),
              _slider('Env decay', _logPos(f.envDecay, 0.01, 4), (v) => _change((f) => f.envDecay = _logVal(v, 0.01, 4)), _secs(f.envDecay)),
            ]),
            _section(w, 'LFO', Icons.waves, f.lfoOn, (v) => _change((f) => f.lfoOn = v), [
              Segmented(items: [for (final t in LfoTarget.values) t.label], index: f.lfoTarget.index, itemWidth: 76, onChanged: (i) => _change((f) => f.lfoTarget = LfoTarget.values[i])),
              const SizedBox(height: 6),
              _slider('Rate', _logPos(f.lfoRate, 0.05, 12), (v) => _change((f) => f.lfoRate = _logVal(v, 0.05, 12)), '${f.lfoRate.toStringAsFixed(f.lfoRate < 1 ? 2 : 1)} Hz'),
              _slider('Depth', f.lfoDepth, (v) => _change((f) => f.lfoDepth = v), '${(f.lfoDepth * 100).round()}%'),
            ]),
            _section(w, 'Drive', Icons.local_fire_department_outlined, f.driveOn, (v) => _change((f) => f.driveOn = v), [
              _slider('Amount', f.drive / 0.95, (v) => _change((f) => f.drive = v * 0.95), '${(f.drive / 0.95 * 100).round()}%'),
            ]),
            _section(w, 'Bit crusher', Icons.grain, f.crushOn, (v) => _change((f) => f.crushOn = v), [
              _slider('Rate', _logPos(f.crushRate, 500, 22000), (v) => _change((f) => f.crushRate = _logVal(v, 500, 22000)), _hz(f.crushRate)),
              _slider('Bits', (f.crushBits - 2) / 14, (v) => _change((f) => f.crushBits = (2 + v * 14).roundToDouble()), '${f.crushBits.round()}'),
            ]),
            _section(w, 'Tone EQ', Icons.equalizer, f.eqOn, (v) => _change((f) => f.eqOn = v), [
              _slider('Low', f.eqLow / 2, (v) => _change((f) => f.eqLow = _snap(v * 2, to: 1)), _db(f.eqLow)),
              _slider('Mid', f.eqMid / 2, (v) => _change((f) => f.eqMid = _snap(v * 2, to: 1)), _db(f.eqMid)),
              _slider('High', f.eqHigh / 2, (v) => _change((f) => f.eqHigh = _snap(v * 2, to: 1)), _db(f.eqHigh)),
            ]),
            _section(w, 'Chorus', Icons.blur_on, f.chorusOn, (v) => _change((f) => f.chorusOn = v), [
              _slider('Rate', _logPos(f.chorusRate, 0.05, 5), (v) => _change((f) => f.chorusRate = _logVal(v, 0.05, 5)), '${f.chorusRate.toStringAsFixed(2)} Hz'),
              _slider('Mix', f.chorusMix, (v) => _change((f) => f.chorusMix = v), '${(f.chorusMix * 100).round()}%'),
            ]),
            _section(w, 'Delay', Icons.repeat, f.delayOn, (v) => _change((f) => f.delayOn = v), [
              _slider('Time', (f.delayTime - 0.05) / 1.45, (v) => _change((f) => f.delayTime = 0.05 + v * 1.45), '${(f.delayTime * 1000).round()} ms'),
              _slider('Feedback', f.delayFeedback / 0.9, (v) => _change((f) => f.delayFeedback = v * 0.9), '${(f.delayFeedback / 0.9 * 100).round()}%'),
              _slider('Mix', f.delayMix, (v) => _change((f) => f.delayMix = v), '${(f.delayMix * 100).round()}%'),
            ]),
            _section(w, 'Reverb', Icons.blur_circular, f.reverbOn, (v) => _change((f) => f.reverbOn = v), [
              _slider('Size', f.reverbSize, (v) => _change((f) => f.reverbSize = v), '${(f.reverbSize * 100).round()}%'),
              _slider('Damping', f.reverbDamp, (v) => _change((f) => f.reverbDamp = v), '${(f.reverbDamp * 100).round()}%'),
              _slider('Mix', f.reverbMix, (v) => _change((f) => f.reverbMix = v), '${(f.reverbMix * 100).round()}%'),
            ]),
          ]);
        }),
        if (f.hasTail) ...[
          const SizedBox(height: 8),
          Text('With delay or reverb on, this layer plays up to 28 notes at once.', style: TextStyle(color: Qs.faint, fontSize: 11)),
        ],
      ]),
    );
  }

  Widget _section(double width, String title, IconData icon, bool on, ValueChanged<bool> toggle, List<Widget> body) => AnimatedContainer(
        duration: QsMotion.d(160),
        width: width,
        padding: const EdgeInsets.fromLTRB(10, 4, 10, 8),
        decoration: BoxDecoration(color: Qs.panel, borderRadius: BorderRadius.circular(8), border: Border.all(color: on ? Qs.purple : Qs.line)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(icon, size: 15, color: on ? Qs.purple : Qs.faint),
            const SizedBox(width: 6),
            Expanded(child: Text(title, style: TextStyle(color: on ? Qs.text : Qs.muted, fontSize: 12.5, fontWeight: FontWeight.w700))),
            Transform.scale(scale: 0.75, child: Switch(value: on, onChanged: toggle, activeThumbColor: Qs.purple)),
          ]),
          // Settings stay adjustable while off, ready for when it is switched on.
          Opacity(opacity: on ? 1 : 0.55, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: body)),
        ]),
      );

  Widget _slider(String label, double pos, ValueChanged<double> onChanged, String value) => Row(children: [
        SizedBox(width: 70, child: Text(label, style: Qs.small)),
        Expanded(child: QsSlider(value: pos.clamp(0.0, 1.0), onChanged: onChanged)),
        SizedBox(width: 62, child: Text(value, textAlign: TextAlign.right, style: TextStyle(color: Qs.muted, fontSize: 11, fontFeatures: const [FontFeature.tabularFigures()]))),
      ]);

  // Slider positions (0…1) ↔ values on a log scale, for frequencies and times.
  static double _logPos(double v, double lo, double hi) => log(v.clamp(lo, hi) / lo) / log(hi / lo);
  static double _logVal(double p, double lo, double hi) => lo * pow(hi / lo, p.clamp(0.0, 1.0)).toDouble();

  /// Sticks to [to] (the "off" point) when near it.
  static double _snap(double v, {double to = 0}) => (v - to).abs() < 0.04 ? to : v;

  static String _hz(double v) => v >= 1000 ? '${(v / 1000).toStringAsFixed(v >= 10000 ? 1 : 2)} kHz' : '${v.round()} Hz';
  static String _secs(double v) => v < 1 ? '${(v * 1000).round()} ms' : '${v.toStringAsFixed(2)} s';
  static String _db(double g) => g <= 0.001 ? '−∞ dB' : '${g >= 1 ? '+' : ''}${(20 * log(g) / ln10).toStringAsFixed(1)} dB';
}
