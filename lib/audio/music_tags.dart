import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// What a music file's tags say, and how long it is, read without decoding the audio.
///
/// Reads ID3v2 (2.2, 2.3, 2.4) and ID3v1 in MP3s, Vorbis comments in FLAC and Ogg, and the
/// LIST/INFO chunk in WAV. Pure Dart with plain file reads, so it runs in a background isolate.
class MusicTagInfo {
  String title = '';
  String artist = '';
  String album = '';
  String albumArtist = '';
  String genre = '';
  int trackNo = 0;
  int discNo = 0;
  int year = 0;
  int durationMs = 0;
  bool hasArt = false;

  Map<String, dynamic> toJson() => {
        'title': title,
        'artist': artist,
        'album': album,
        'albumArtist': albumArtist,
        'genre': genre,
        'track': trackNo,
        'disc': discNo,
        'year': year,
        'ms': durationMs,
        'art': hasArt,
      };
}

class MusicTags {
  MusicTags._();

  /// Reads the tags of [path]. Never throws: a file it cannot read gives empty tags.
  static MusicTagInfo read(String path) {
    final info = MusicTagInfo();
    RandomAccessFile? f;
    try {
      f = File(path).openSync();
      final ext = path.contains('.') ? path.substring(path.lastIndexOf('.') + 1).toLowerCase() : '';
      switch (ext) {
        case 'mp3':
          _mp3(f, info);
        case 'flac':
          _flac(f, info);
        case 'ogg' || 'oga' || 'opus':
          _ogg(f, info);
        case 'wav' || 'wave':
          _wav(f, info);
      }
    } catch (_) {
      // Unreadable or odd file: keep whatever was found.
    } finally {
      f?.closeSync();
    }
    return info;
  }

  /// The cover picture in [path]'s tags (JPEG or PNG bytes), or null.
  static Uint8List? readArt(String path) {
    RandomAccessFile? f;
    try {
      f = File(path).openSync();
      final ext = path.contains('.') ? path.substring(path.lastIndexOf('.') + 1).toLowerCase() : '';
      if (ext == 'mp3') {
        final art = _Art();
        _id3v2(f, MusicTagInfo(), art: art);
        return art.bytes;
      }
      if (ext == 'flac') {
        final art = _Art();
        _flac(f, MusicTagInfo(), art: art);
        return art.bytes;
      }
      if (ext == 'ogg' || ext == 'oga' || ext == 'opus') {
        final art = _Art();
        _ogg(f, MusicTagInfo(), art: art);
        return art.bytes;
      }
    } catch (_) {
    } finally {
      f?.closeSync();
    }
    return null;
  }

  // ------------------------------------------------------------------ helpers

  static Uint8List _readAt(RandomAccessFile f, int at, int n) {
    f.setPositionSync(at);
    return f.readSync(n);
  }

  static int _be32(Uint8List b, int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  static int _le32(Uint8List b, int o) => b[o] | (b[o + 1] << 8) | (b[o + 2] << 16) | (b[o + 3] << 24);
  static int _le16(Uint8List b, int o) => b[o] | (b[o + 1] << 8);
  static int _synchsafe(Uint8List b, int o) => (b[o] & 0x7f) << 21 | (b[o + 1] & 0x7f) << 14 | (b[o + 2] & 0x7f) << 7 | (b[o + 3] & 0x7f);

  static String _latin1(List<int> b) => latin1.decode(b, allowInvalid: true);

  /// "3/12" → 3.
  static int _num(String s) => int.tryParse(RegExp(r'\d+').firstMatch(s)?.group(0) ?? '') ?? 0;

  static int _year(String s) {
    final m = RegExp(r'(\d{4})').firstMatch(s);
    return m == null ? 0 : int.parse(m.group(1)!);
  }

  /// ID3v1 genre numbers ("(17)" or "17") are left as written except the common ones.
  static String _genre(String g) {
    final m = RegExp(r'^\(?(\d+)\)?$').firstMatch(g.trim());
    if (m == null) return g;
    const names = {0: 'Blues', 1: 'Classic Rock', 2: 'Country', 3: 'Dance', 4: 'Disco', 5: 'Funk', 6: 'Grunge', 7: 'Hip-Hop', 8: 'Jazz', 9: 'Metal', 10: 'New Age', 11: 'Oldies', 12: 'Other', 13: 'Pop', 14: 'R&B', 15: 'Rap', 16: 'Reggae', 17: 'Rock', 18: 'Techno', 20: 'Alternative', 24: 'Soundtrack', 32: 'Classical', 52: 'Electronic', 80: 'Folk', 98: 'Easy Listening'};
    return names[int.parse(m.group(1)!)] ?? '';
  }

  // ------------------------------------------------------------------ MP3

  static void _mp3(RandomAccessFile f, MusicTagInfo info) {
    final audioStart = _id3v2(f, info);
    if (info.title.isEmpty && info.artist.isEmpty) _id3v1(f, info);
    info.durationMs = _mp3Duration(f, audioStart);
  }

  /// Reads an ID3v2 tag at the start of the file; returns where the audio begins.
  static int _id3v2(RandomAccessFile f, MusicTagInfo info, {_Art? art}) {
    final h = _readAt(f, 0, 10);
    if (h.length < 10 || h[0] != 0x49 || h[1] != 0x44 || h[2] != 0x33) return 0; // "ID3"
    final ver = h[3];
    final flags = h[5];
    final size = _synchsafe(h, 6);
    final end = 10 + size + ((flags & 0x10) != 0 ? 10 : 0);
    if (ver < 2 || ver > 4) return end;
    var body = _readAt(f, 10, size);
    // Whole-tag unsynchronisation (2.3): undo FF 00 → FF.
    if ((flags & 0x80) != 0 && ver < 4) body = _unsync(body);
    var p = 0;
    // Extended header.
    if ((flags & 0x40) != 0 && body.length >= 4) {
      p = ver == 4 ? _synchsafe(body, 0) : _be32(body, 0) + 4;
    }
    final idLen = ver == 2 ? 3 : 4;
    final hdrLen = ver == 2 ? 6 : 10;
    String? tpe2;
    while (p + hdrLen <= body.length) {
      if (body[p] == 0) break; // padding
      final id = _latin1(body.sublist(p, p + idLen));
      final int fsize;
      if (ver == 2) {
        fsize = (body[p + 3] << 16) | (body[p + 4] << 8) | body[p + 5];
      } else if (ver == 4) {
        fsize = _synchsafe(body, p + 4);
      } else {
        fsize = _be32(body, p + 4);
      }
      final fflags = ver == 2 ? 0 : body[p + 9];
      final start = p + hdrLen;
      if (fsize <= 0 || start + fsize > body.length) break;
      var data = body.sublist(start, start + fsize);
      if (ver == 4 && (fflags & 0x02) != 0) data = _unsync(data);
      // Frames with a data-length indicator (2.4) carry 4 extra bytes first.
      if (ver == 4 && (fflags & 0x01) != 0 && data.length > 4) data = data.sublist(4);
      // Compressed or encrypted frames are skipped.
      final skip = ver == 3 ? (fflags & 0xc0) != 0 : ver == 4 && (fflags & 0x0c) != 0;
      if (!skip) {
        switch (id) {
          case 'TIT2' || 'TT2':
            info.title = _id3Text(data);
          case 'TPE1' || 'TP1':
            info.artist = _id3Text(data);
          case 'TALB' || 'TAL':
            info.album = _id3Text(data);
          case 'TPE2' || 'TP2':
            tpe2 = _id3Text(data);
          case 'TCON' || 'TCO':
            info.genre = _genre(_id3Text(data));
          case 'TRCK' || 'TRK':
            info.trackNo = _num(_id3Text(data));
          case 'TPOS' || 'TPA':
            info.discNo = _num(_id3Text(data));
          case 'TYER' || 'TYE' || 'TDRC' || 'TDOR':
            if (info.year == 0) info.year = _year(_id3Text(data));
          case 'APIC' || 'PIC':
            info.hasArt = true;
            if (art != null && art.bytes == null) art.bytes = _apic(data, v2: ver == 2);
        }
      }
      p = start + fsize;
    }
    if (tpe2 != null) info.albumArtist = tpe2;
    return end;
  }

  static Uint8List _unsync(Uint8List b) {
    final out = BytesBuilder(copy: false);
    for (var i = 0; i < b.length; i++) {
      out.addByte(b[i]);
      if (b[i] == 0xff && i + 1 < b.length && b[i + 1] == 0) i++;
    }
    return out.takeBytes();
  }

  /// A text frame: an encoding byte, then the text (maybe several values split by NUL).
  static String _id3Text(Uint8List d) {
    if (d.isEmpty) return '';
    return _decode(d.sublist(1), d[0]).split('\u0000').where((s) => s.trim().isNotEmpty).join(', ').trim();
  }

  static String _decode(List<int> b, int enc) {
    switch (enc) {
      case 1: // UTF-16 with BOM
        if (b.length >= 2) {
          final le = b[0] == 0xff && b[1] == 0xfe;
          final be = b[0] == 0xfe && b[1] == 0xff;
          return _utf16(b.sublist(le || be ? 2 : 0), littleEndian: !be);
        }
        return '';
      case 2: // UTF-16BE
        return _utf16(b, littleEndian: false);
      case 3:
        return utf8.decode(b, allowMalformed: true);
      default:
        return _latin1(b);
    }
  }

  static String _utf16(List<int> b, {required bool littleEndian}) {
    final units = <int>[];
    for (var i = 0; i + 1 < b.length; i += 2) {
      units.add(littleEndian ? b[i] | (b[i + 1] << 8) : (b[i] << 8) | b[i + 1]);
    }
    // A BOM in the middle (several values) is dropped.
    return String.fromCharCodes(units.where((u) => u != 0xfeff));
  }

  /// An attached picture frame → the image bytes.
  static Uint8List? _apic(Uint8List d, {required bool v2}) {
    if (d.length < 4) return null;
    final enc = d[0];
    var p = 1;
    if (v2) {
      p += 3; // image format, e.g. "JPG"
    } else {
      while (p < d.length && d[p] != 0) {
        p++; // MIME type
      }
      p++;
    }
    p++; // picture type
    // Description, ending in a NUL (two NULs for UTF-16).
    final wide = enc == 1 || enc == 2;
    while (p < d.length) {
      if (wide) {
        if (p + 1 < d.length && d[p] == 0 && d[p + 1] == 0) {
          p += 2;
          break;
        }
        p += 2;
      } else {
        if (d[p] == 0) {
          p++;
          break;
        }
        p++;
      }
    }
    if (p >= d.length) return null;
    return Uint8List.fromList(d.sublist(p));
  }

  static void _id3v1(RandomAccessFile f, MusicTagInfo info) {
    final len = f.lengthSync();
    if (len < 128) return;
    final t = _readAt(f, len - 128, 128);
    if (t[0] != 0x54 || t[1] != 0x41 || t[2] != 0x47) return; // "TAG"
    String field(int a, int n) => _latin1(t.sublist(a, a + n)).split('\u0000').first.trim();
    info.title = field(3, 30);
    info.artist = field(33, 30);
    info.album = field(63, 30);
    info.year = _year(field(93, 4));
    if (t[125] == 0 && t[126] != 0) info.trackNo = t[126];
    if (info.genre.isEmpty) info.genre = _genre('${t[127]}');
  }

  static const _bitrates = [
    // MPEG-1 layer III
    [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0],
    // MPEG-2/2.5 layer III
    [0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0],
  ];
  static const _rates = [
    [44100, 48000, 32000], // MPEG-1
    [22050, 24000, 16000], // MPEG-2
    [11025, 12000, 8000], // MPEG-2.5
  ];

  /// From the Xing/Info or VBRI header if there is one, otherwise from the first frame's bitrate.
  static int _mp3Duration(RandomAccessFile f, int start) {
    final len = f.lengthSync();
    final buf = _readAt(f, start, min(65536, max(0, len - start)));
    for (var i = 0; i + 4 < buf.length; i++) {
      if (buf[i] != 0xff || (buf[i + 1] & 0xe0) != 0xe0) continue;
      final verBits = (buf[i + 1] >> 3) & 3; // 3 = MPEG-1, 2 = MPEG-2, 0 = MPEG-2.5
      final layer = (buf[i + 1] >> 1) & 3; // 1 = layer III
      final brIdx = buf[i + 2] >> 4;
      final srIdx = (buf[i + 2] >> 2) & 3;
      if (verBits == 1 || layer != 1 || brIdx == 0 || brIdx == 15 || srIdx == 3) continue;
      final mpeg1 = verBits == 3;
      final rate = _rates[mpeg1 ? 0 : (verBits == 2 ? 1 : 2)][srIdx];
      final kbps = _bitrates[mpeg1 ? 0 : 1][brIdx];
      final mono = (buf[i + 3] >> 6) == 3;
      final samplesPerFrame = mpeg1 ? 1152 : 576;
      // A real frame is followed by another: skips stray FF bytes in other data.
      final padding = (buf[i + 2] >> 1) & 1;
      final frameLen = (mpeg1 ? 144 : 72) * kbps * 1000 ~/ rate + padding;
      final nx = i + frameLen;
      if (nx + 1 < buf.length && (buf[nx] != 0xff || (buf[nx + 1] & 0xe0) != 0xe0)) continue;
      // Xing / Info header sits after the side info.
      final side = mpeg1 ? (mono ? 17 : 32) : (mono ? 9 : 17);
      final x = i + 4 + side;
      if (x + 12 <= buf.length) {
        final tag = _latin1(buf.sublist(x, x + 4));
        if ((tag == 'Xing' || tag == 'Info') && (buf[x + 7] & 1) != 0) {
          final frames = _be32(buf, x + 8);
          if (frames > 0) return (frames * samplesPerFrame * 1000 / rate).round();
        }
      }
      // VBRI header (Fraunhofer) at a fixed place.
      final v = i + 4 + 32;
      if (v + 18 <= buf.length && _latin1(buf.sublist(v, v + 4)) == 'VBRI') {
        final frames = _be32(buf, v + 14);
        if (frames > 0) return (frames * samplesPerFrame * 1000 / rate).round();
      }
      // Constant bitrate: the size of the audio over the bitrate.
      final audioBytes = len - start - i;
      return (audioBytes * 8 / kbps).round();
    }
    return 0;
  }

  // ------------------------------------------------------------------ FLAC

  static void _flac(RandomAccessFile f, MusicTagInfo info, {_Art? art}) {
    var p = 0;
    var h = _readAt(f, 0, 4);
    // An ID3 tag in front of a FLAC file happens; skip it.
    if (h.length == 4 && h[0] == 0x49 && h[1] == 0x44 && h[2] == 0x33) {
      final id3 = _readAt(f, 0, 10);
      p = 10 + _synchsafe(id3, 6);
      h = _readAt(f, p, 4);
    }
    if (h.length < 4 || _latin1(h) != 'fLaC') return;
    p += 4;
    final len = f.lengthSync();
    while (p + 4 <= len) {
      final bh = _readAt(f, p, 4);
      final last = (bh[0] & 0x80) != 0;
      final type = bh[0] & 0x7f;
      final size = (bh[1] << 16) | (bh[2] << 8) | bh[3];
      final at = p + 4;
      if (type == 0 && size >= 18) {
        final si = _readAt(f, at, 18);
        final rate = (si[10] << 12) | (si[11] << 4) | (si[12] >> 4);
        final total = ((si[13] & 0x0f) << 32) | (si[14] << 24) | (si[15] << 16) | (si[16] << 8) | si[17];
        if (rate > 0) info.durationMs = (total * 1000 / rate).round();
      } else if (type == 4) {
        _vorbisComments(_readAt(f, at, size), info);
      } else if (type == 6) {
        info.hasArt = true;
        if (art != null && art.bytes == null) art.bytes = _flacPicture(_readAt(f, at, size));
      }
      p = at + size;
      if (last) break;
    }
  }

  static Uint8List? _flacPicture(Uint8List d) {
    try {
      var p = 4; // picture type
      final mimeLen = _be32(d, p);
      p += 4 + mimeLen;
      final descLen = _be32(d, p);
      p += 4 + descLen + 16; // width, height, depth, colours
      final n = _be32(d, p);
      p += 4;
      return Uint8List.fromList(d.sublist(p, p + n));
    } catch (_) {
      return null;
    }
  }

  static void _vorbisComments(Uint8List d, MusicTagInfo info, {_Art? art}) {
    var p = 0;
    final vendor = _le32(d, p);
    p += 4 + vendor;
    final n = _le32(d, p);
    p += 4;
    for (var i = 0; i < n && p + 4 <= d.length; i++) {
      final l = _le32(d, p);
      p += 4;
      if (p + l > d.length) break;
      final s = utf8.decode(d.sublist(p, p + l), allowMalformed: true);
      p += l;
      final eq = s.indexOf('=');
      if (eq <= 0) continue;
      final k = s.substring(0, eq).toUpperCase();
      final v = s.substring(eq + 1).trim();
      switch (k) {
        case 'TITLE':
          info.title = v;
        case 'ARTIST':
          info.artist = info.artist.isEmpty ? v : '${info.artist}, $v';
        case 'ALBUM':
          info.album = v;
        case 'ALBUMARTIST' || 'ALBUM ARTIST':
          info.albumArtist = v;
        case 'GENRE':
          info.genre = v;
        case 'TRACKNUMBER':
          info.trackNo = _num(v);
        case 'DISCNUMBER':
          info.discNo = _num(v);
        case 'DATE' || 'YEAR':
          if (info.year == 0) info.year = _year(v);
        case 'METADATA_BLOCK_PICTURE':
          info.hasArt = true;
          if (art != null && art.bytes == null) {
            try {
              art.bytes = _flacPicture(base64.decode(v));
            } catch (_) {}
          }
      }
    }
  }

  // ------------------------------------------------------------------ Ogg (Vorbis, Opus)

  static void _ogg(RandomAccessFile f, MusicTagInfo info, {_Art? art}) {
    final len = f.lengthSync();
    // Put the packets of the first pages back together (the comment packet can span pages;
    // with a cover inside it can be large).
    final packets = <BytesBuilder>[BytesBuilder(copy: false)];
    var p = 0;
    var rate = 0;
    var preSkip = 0;
    var opus = false;
    while (p + 27 <= len && packets.length <= 3) {
      final h = _readAt(f, p, 27);
      if (_latin1(h.sublist(0, 4)) != 'OggS') break;
      final segs = h[26];
      final table = _readAt(f, p + 27, segs);
      var at = p + 27 + segs;
      for (final s in table) {
        if (s > 0) packets.last.add(_readAt(f, at, s));
        at += s;
        if (s < 255) packets.add(BytesBuilder(copy: false));
      }
      p = at;
      if (p > 32 * 1024 * 1024) break; // far too big to be the header
    }
    final done = [for (final b in packets) b.takeBytes()].where((b) => b.isNotEmpty).toList();
    if (done.isNotEmpty) {
      final id = done.first;
      if (id.length >= 16 && _latin1(id.sublist(1, 7)) == 'vorbis') {
        rate = _le32(id, 12);
      } else if (id.length >= 12 && _latin1(id.sublist(0, 8)) == 'OpusHead') {
        opus = true;
        rate = 48000;
        preSkip = _le16(id, 10);
      }
    }
    if (done.length >= 2) {
      final c = done[1];
      if (c.length > 7 && _latin1(c.sublist(1, 7)) == 'vorbis') {
        _vorbisComments(c.sublist(7), info, art: art);
      } else if (c.length > 8 && _latin1(c.sublist(0, 8)) == 'OpusTags') {
        _vorbisComments(c.sublist(8), info, art: art);
      }
    }
    // Length: the granule position of the last page.
    if (rate > 0) {
      final tailLen = min(len, 65536);
      final tail = _readAt(f, len - tailLen, tailLen);
      for (var i = tail.length - 27; i >= 0; i--) {
        if (tail[i] == 0x4f && tail[i + 1] == 0x67 && tail[i + 2] == 0x67 && tail[i + 3] == 0x53) {
          var g = 0;
          for (var k = 7; k >= 0; k--) {
            g = (g << 8) | tail[i + 6 + k];
          }
          if (g > 0) info.durationMs = ((g - (opus ? preSkip : 0)) * 1000 / rate).round();
          break;
        }
      }
    }
  }

  // ------------------------------------------------------------------ WAV

  static void _wav(RandomAccessFile f, MusicTagInfo info) {
    final len = f.lengthSync();
    final h = _readAt(f, 0, 12);
    if (h.length < 12 || _latin1(h.sublist(0, 4)) != 'RIFF' || _latin1(h.sublist(8, 12)) != 'WAVE') return;
    var p = 12;
    var byteRate = 0;
    while (p + 8 <= len) {
      final ch = _readAt(f, p, 8);
      final id = _latin1(ch.sublist(0, 4));
      final size = _le32(ch, 4);
      final at = p + 8;
      if (id == 'fmt ' && size >= 16) {
        byteRate = _le32(_readAt(f, at, 16), 8);
      } else if (id == 'data') {
        if (byteRate > 0) info.durationMs = (min(size, len - at) * 1000 / byteRate).round();
      } else if (id == 'LIST' && size >= 4 && size < 1 << 20) {
        final d = _readAt(f, at, size);
        if (_latin1(d.sublist(0, 4)) == 'INFO') {
          var q = 4;
          while (q + 8 <= d.length) {
            final k = _latin1(d.sublist(q, q + 4));
            final n = _le32(d, q + 4);
            if (q + 8 + n > d.length) break;
            final v = utf8.decode(d.sublist(q + 8, q + 8 + n), allowMalformed: true).replaceAll('\u0000', '').trim();
            switch (k) {
              case 'INAM':
                info.title = v;
              case 'IART':
                info.artist = v;
              case 'IPRD':
                info.album = v;
              case 'IGNR':
                info.genre = v;
              case 'ICRD':
                info.year = _year(v);
              case 'ITRK':
                info.trackNo = _num(v);
            }
            q += 8 + n + (n & 1);
          }
        }
      }
      p = at + size + (size & 1);
    }
  }
}

class _Art {
  Uint8List? bytes;
}
