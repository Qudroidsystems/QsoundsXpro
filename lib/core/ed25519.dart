import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Ed25519 signature checking (RFC 8032), in plain Dart: the app checks that a licence really came
/// from the Qsounds licence website. Only verifying is needed here; signing happens on the website.
class Ed25519 {
  Ed25519._();

  static final BigInt _p = BigInt.two.pow(255) - BigInt.from(19);
  static final BigInt _l = BigInt.two.pow(252) + BigInt.parse('27742317777372353535851937790883648493');
  static final BigInt _d = (BigInt.from(-121665) * _inv(BigInt.from(121666))) % _p;
  static final BigInt _sqrtM1 = BigInt.two.modPow((_p - BigInt.one) ~/ BigInt.from(4), _p);
  static final List<BigInt> _base = _point(
    BigInt.parse('15112221349535400772501151409588531511454012693041857206046113283949847762202'),
    BigInt.parse('46316835694926478169428394003475163141307993866256225615783033603165251855960'),
  );

  static BigInt _inv(BigInt x) => x.modPow(_p - BigInt.two, _p);

  static List<BigInt> _point(BigInt x, BigInt y) => [x, y, BigInt.one, (x * y) % _p];

  static BigInt _le(List<int> b) {
    var r = BigInt.zero;
    for (var i = b.length - 1; i >= 0; i--) {
      r = (r << 8) | BigInt.from(b[i]);
    }
    return r;
  }

  // Extended coordinates (X, Y, Z, T), x = X/Z, y = Y/Z, x*y = T/Z.
  static List<BigInt> _add(List<BigInt> a, List<BigInt> b) {
    final p = _p;
    final aa = ((a[1] - a[0]) * (b[1] - b[0])) % p;
    final bb = ((a[1] + a[0]) * (b[1] + b[0])) % p;
    final c = (a[3] * BigInt.two * _d * b[3]) % p;
    final dd = (a[2] * BigInt.two * b[2]) % p;
    final e = bb - aa, f = dd - c, g = dd + c, h = bb + aa;
    return [(e * f) % p, (g * h) % p, (f * g) % p, (e * h) % p];
  }

  static List<BigInt> _mul(BigInt s, List<BigInt> pt) {
    var q = [BigInt.zero, BigInt.one, BigInt.one, BigInt.zero];
    var add = pt;
    while (s > BigInt.zero) {
      if (s.isOdd) q = _add(q, add);
      add = _add(add, add);
      s = s >> 1;
    }
    return q;
  }

  static bool _same(List<BigInt> a, List<BigInt> b) =>
      (a[0] * b[2] - b[0] * a[2]) % _p == BigInt.zero && (a[1] * b[2] - b[1] * a[2]) % _p == BigInt.zero;

  static List<BigInt>? _decode(List<int> s) {
    if (s.length != 32) return null;
    final bytes = Uint8List.fromList(s);
    final sign = bytes[31] >> 7;
    bytes[31] &= 0x7f;
    final y = _le(bytes);
    if (y >= _p) return null;
    final y2 = (y * y) % _p;
    final x2 = ((y2 - BigInt.one) * _inv(_d * y2 + BigInt.one)) % _p;
    if (x2 == BigInt.zero) return sign == 1 ? null : _point(BigInt.zero, y);
    var x = x2.modPow((_p + BigInt.from(3)) ~/ BigInt.from(8), _p);
    if ((x * x - x2) % _p != BigInt.zero) x = (x * _sqrtM1) % _p;
    if ((x * x - x2) % _p != BigInt.zero) return null;
    if ((x.isOdd ? 1 : 0) != sign) x = _p - x;
    return _point(x, y);
  }

  /// True when [signature] (64 bytes) is a valid signature of [message] by [publicKey] (32 bytes).
  static bool verify(List<int> publicKey, List<int> message, List<int> signature) {
    if (publicKey.length != 32 || signature.length != 64) return false;
    final a = _decode(publicKey);
    final r = _decode(signature.sublist(0, 32));
    if (a == null || r == null) return false;
    final s = _le(signature.sublist(32));
    if (s >= _l) return false;
    final h = _le(sha512.convert([...signature.sublist(0, 32), ...publicKey, ...message]).bytes) % _l;
    return _same(_mul(s, _base), _add(r, _mul(h, a)));
  }
}
