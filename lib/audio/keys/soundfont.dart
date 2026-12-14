import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'sampler.dart';

/// One preset (sound) of a SoundFont.
class Sf2Preset {
  const Sf2Preset(this.index, this.name, this.bank, this.program);

  final int index;
  final String name;
  final int bank;
  final int program;

  String get label => '${bank.toString().padLeft(3, '0')}:${program.toString().padLeft(3, '0')}  $name';
}

class _Gen {
  const _Gen(this.op, this.lo, this.hi, this.value);

  final int op;
  final int lo; // range generators (keys, velocities): low byte
  final int hi; //                                     high byte
  final int value; // signed 16-bit amount
}

class _Shdr {
  const _Shdr(this.name, this.start, this.end, this.loopStart, this.loopEnd, this.rate, this.pitch, this.correction, this.type);

  final String name;
  final int start, end, loopStart, loopEnd, rate, pitch, correction, type;
}

/// SoundFont 2 (.sf2) files: reads the presets, and builds a sampled instrument from one of them.
///
/// Only the preset's own samples are read from the file, so even large SoundFonts open quickly.
/// Supported: key and velocity splits, root key and tuning, loops, volume, attack and release.
class SoundFont {
  SoundFont._(this.path, this.name, this.presets, this._pdta, this._smplOffset, this._smplLength);

  final String path;
  final String name;
  final List<Sf2Preset> presets;

  final Map<String, ByteData> _pdta;
  final int _smplOffset;
  final int _smplLength;

  // Generator numbers (SoundFont 2.04 spec, section 8.1.2).
  static const _startOffset = 0, _endOffset = 1, _loopStartOffset = 2, _loopEndOffset = 3, _startCoarse = 4;
  static const _attackVol = 34, _releaseVol = 38, _instrument = 41, _keyRange = 43, _velRange = 44;
  static const _endCoarse = 12, _loopStartCoarse = 45, _attenuation = 48, _loopEndCoarse = 50;
  static const _coarseTune = 51, _fineTune = 52, _sampleId = 53, _sampleModes = 54, _rootKey = 58;

  static Future<SoundFont> open(String path) async {
    final f = await File(path).open();
    try {
      final head = await f.read(12);
      if (head.length < 12 || String.fromCharCodes(head.sublist(0, 4)) != 'RIFF' || String.fromCharCodes(head.sublist(8, 12)) != 'sfbk') {
        throw 'This is not a SoundFont (.sf2) file.';
      }
      final fileLen = await f.length();
      var pos = 12;
      var name = path.split(RegExp(r'[\\/]')).last.replaceAll(RegExp(r'\.sf2$', caseSensitive: false), '');
      int smplOffset = -1, smplLength = 0;
      final pdta = <String, ByteData>{};
      while (pos + 8 <= fileLen) {
        await f.setPosition(pos);
        final h = await f.read(12);
        final id = String.fromCharCodes(h.sublist(0, 4));
        final size = ByteData.sublistView(h).getUint32(4, Endian.little);
        if (id == 'LIST') {
          final type = String.fromCharCodes(h.sublist(8, 12));
          var sub = pos + 12;
          final end = pos + 8 + size;
          while (sub + 8 <= end) {
            await f.setPosition(sub);
            final sh = await f.read(8);
            final sid = String.fromCharCodes(sh.sublist(0, 4));
            final ssize = ByteData.sublistView(sh).getUint32(4, Endian.little);
            if (type == 'sdta' && sid == 'smpl') {
              smplOffset = sub + 8;
              smplLength = ssize;
            } else if (type == 'pdta') {
              pdta[sid] = ByteData.sublistView(await f.read(ssize));
            } else if (type == 'INFO' && sid == 'INAM') {
              final b = await f.read(ssize);
              final n = String.fromCharCodes(b.takeWhile((c) => c != 0)).trim();
              if (n.isNotEmpty) name = n;
            }
            sub += 8 + ssize + (ssize & 1);
          }
        }
        pos += 8 + size + (size & 1);
      }
      for (final need in const ['phdr', 'pbag', 'pgen', 'inst', 'ibag', 'igen', 'shdr']) {
        if (!pdta.containsKey(need)) throw 'This SoundFont is damaged (no $need).';
      }
      if (smplOffset < 0) throw 'This SoundFont has no samples.';
      final phdr = pdta['phdr']!;
      final presets = <Sf2Preset>[];
      final count = phdr.lengthInBytes ~/ 38 - 1; // the last one is the terminal record
      for (var i = 0; i < count; i++) {
        final o = i * 38;
        presets.add(Sf2Preset(i, _str(phdr, o, 20), phdr.getUint16(o + 22, Endian.little), phdr.getUint16(o + 20, Endian.little)));
      }
      presets.sort((a, b) => a.bank != b.bank ? a.bank - b.bank : a.program - b.program);
      return SoundFont._(path, name, presets, pdta, smplOffset, smplLength);
    } finally {
      await f.close();
    }
  }

  static String _str(ByteData d, int o, int len) {
    final codes = <int>[];
    for (var i = 0; i < len; i++) {
      final c = d.getUint8(o + i);
      if (c == 0) break;
      codes.add(c);
    }
    return String.fromCharCodes(codes).trim();
  }

  List<_Gen> _gens(String chunk, int from, int to) {
    final d = _pdta[chunk]!;
    return [
      for (var g = from; g < to && g * 4 + 4 <= d.lengthInBytes; g++)
        _Gen(d.getUint16(g * 4, Endian.little), d.getUint8(g * 4 + 2), d.getUint8(g * 4 + 3), d.getInt16(g * 4 + 2, Endian.little)),
    ];
  }

  /// Zones of bag list [bagChunk] from bag [a] to [b]: (gens) each.
  List<List<_Gen>> _zones(String bagChunk, String genChunk, int a, int b) {
    final bags = _pdta[bagChunk]!;
    return [
      for (var z = a; z < b; z++) _gens(genChunk, bags.getUint16(z * 4, Endian.little), bags.getUint16(z * 4 + 4, Endian.little)),
    ];
  }

  _Shdr _sample(int i) {
    final d = _pdta['shdr']!;
    final o = i * 46;
    return _Shdr(
      _str(d, o, 20),
      d.getUint32(o + 20, Endian.little),
      d.getUint32(o + 24, Endian.little),
      d.getUint32(o + 28, Endian.little),
      d.getUint32(o + 32, Endian.little),
      d.getUint32(o + 36, Endian.little),
      d.getUint8(o + 40),
      d.getInt8(o + 41),
      d.getUint16(o + 44, Endian.little),
    );
  }

  /// The sampled instrument of [preset].
  Future<SamplerInstrument> instrument(Sf2Preset preset) async {
    final phdr = _pdta['phdr']!, inst = _pdta['inst']!;
    final pa = phdr.getUint16(preset.index * 38 + 24, Endian.little);
    final pb = phdr.getUint16((preset.index + 1) * 38 + 24, Endian.little);
    final pZones = _zones('pbag', 'pgen', pa, pb);

    Map<int, _Gen> asMap(List<_Gen> l) => {for (final g in l) g.op: g};
    Map<int, _Gen> pGlobal = {};
    final file = await File(path).open();
    final cache = <String, (Float32List, int?)>{};
    final zones = <SampleZone>[];
    try {
      for (var zi = 0; zi < pZones.length; zi++) {
        final pz = asMap(pZones[zi]);
        if (!pz.containsKey(_instrument)) {
          if (zi == 0) pGlobal = pz;
          continue;
        }
        final pgen = {...pGlobal, ...pz};
        final instIdx = pgen[_instrument]!.value & 0xFFFF;
        final ia = inst.getUint16(instIdx * 22 + 20, Endian.little);
        final ib = inst.getUint16((instIdx + 1) * 22 + 20, Endian.little);
        final iZones = _zones('ibag', 'igen', ia, ib);
        Map<int, _Gen> iGlobal = {};
        for (var zj = 0; zj < iZones.length; zj++) {
          final iz = asMap(iZones[zj]);
          if (!iz.containsKey(_sampleId)) {
            if (zj == 0) iGlobal = iz;
            continue;
          }
          final g = {...iGlobal, ...iz};
          int v(int op, [int def = 0]) => g[op]?.value ?? def;
          int pv(int op) => pgen[op]?.value ?? 0;

          // Key and velocity ranges: where the instrument zone and preset zone overlap.
          final kLo = max(g[_keyRange]?.lo ?? 0, pgen[_keyRange]?.lo ?? 0), kHi = min(g[_keyRange]?.hi ?? 127, pgen[_keyRange]?.hi ?? 127);
          final vLo = max(g[_velRange]?.lo ?? 0, pgen[_velRange]?.lo ?? 0), vHi = min(g[_velRange]?.hi ?? 127, pgen[_velRange]?.hi ?? 127);
          if (kLo > kHi || vLo > vHi) continue;

          final sh = _sample(v(_sampleId) & 0xFFFF);
          if (sh.type & 0x8000 != 0) continue; // ROM samples: not in the file
          if (sh.type == 2) continue; // the right half of a stereo pair: the left one plays
          final start = sh.start + v(_startOffset) + 32768 * v(_startCoarse);
          final end = sh.end + v(_endOffset) + 32768 * v(_endCoarse);
          final loopStart = sh.loopStart + v(_loopStartOffset) + 32768 * v(_loopStartCoarse);
          final loopEnd = sh.loopEnd + v(_loopEndOffset) + 32768 * v(_loopEndCoarse);
          final mode = v(_sampleModes) & 3;
          final loops = (mode == 1 || mode == 3) && loopEnd > loopStart + 8 && loopEnd <= end;

          final key = '$start:$end:${loops ? '$loopStart:$loopEnd' : ''}';
          var data = cache[key];
          if (data == null) {
            final last = loops ? loopEnd : end;
            data = (await _read(file, start, last), loops ? loopStart - start : null);
            cache[key] = data;
          }
          if (data.$1.isEmpty) continue;

          final root = (g[_rootKey]?.value ?? -1) >= 0 ? g[_rootKey]!.value : sh.pitch;
          final tune = (v(_coarseTune) + pv(_coarseTune)) * 100.0 + v(_fineTune) + pv(_fineTune) + sh.correction;
          final attenCb = (v(_attenuation) + pv(_attenuation)).clamp(0, 1440);
          final gain = pow(10, -attenCb * 0.4 / 200).toDouble(); // most SoundFonts are voiced for the 0.4 factor
          double secs(int op, double def) {
            final tc = (g[op]?.value ?? -12000) + pv(op);
            if (g[op] == null && pgen[op] == null) return def;
            return pow(2, tc / 1200).toDouble().clamp(0.001, 20.0);
          }

          zones.add(SampleZone(
            audio: data.$1,
            rate: sh.rate,
            root: root,
            loKey: kLo,
            hiKey: kHi,
            loVel: vLo,
            hiVel: vHi,
            tuneCents: tune, // tune generators raise the pitch
            loopStart: data.$2,
            gain: gain,
            attack: secs(_attackVol, 0.001),
            release: max(0.05, secs(_releaseVol, 0.3)),
          ));
        }
      }
    } finally {
      await file.close();
    }
    if (zones.isEmpty) throw 'The preset "${preset.name}" has no samples this app can play.';
    return SamplerInstrument(name: '$name · ${preset.name}', source: 'soundfont', zones: zones);
  }

  /// Samples [a, b) (16-bit) as floats.
  Future<Float32List> _read(RandomAccessFile f, int a, int b) async {
    final total = _smplLength ~/ 2;
    a = a.clamp(0, total);
    b = b.clamp(a, total);
    if (b <= a) return Float32List(0);
    await f.setPosition(_smplOffset + a * 2);
    final bytes = await f.read((b - a) * 2);
    final d = ByteData.sublistView(bytes);
    final out = Float32List(bytes.length ~/ 2);
    for (var i = 0; i < out.length; i++) {
      out[i] = d.getInt16(i * 2, Endian.little) / 32768;
    }
    return out;
  }
}
