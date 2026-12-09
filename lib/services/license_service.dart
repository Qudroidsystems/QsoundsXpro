import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';

import '../core/config.dart';
import '../core/ed25519.dart';

enum LicenseKind {
  /// A debug build with no licence website set: everything on, nothing shown.
  developer,

  /// Starting up / asking the website for the first time.
  checking,
  trial,
  trialEnded,
  licensed,

  /// No trial or licence for this computer (or one that has run out without checking in).
  unlicensed,
}

/// What this copy of QsoundsXpro may do, as the user sees it.
class LicenseStatus {
  const LicenseStatus(this.kind,
      {this.daysLeft = 0, this.licensee = '', this.planName = '', this.key = '', this.seats = 0, this.updatesUntil = '', this.needsCheck = false, this.note = ''});

  final LicenseKind kind;
  final int daysLeft; // trial days left
  final String licensee;
  final String planName;
  final String key;
  final int seats;
  final String updatesUntil; // yyyy-mm-dd
  final bool needsCheck; // licensed, but past its check-in date (works on until valid_until)
  final String note;

  /// What the screens show: '' none, 'trial' a small corner mark, 'expired' a large mark.
  String get watermark => switch (kind) {
        LicenseKind.trial || LicenseKind.checking => 'trial',
        LicenseKind.trialEnded || LicenseKind.unlicensed => 'expired',
        _ => '',
      };

  bool get isLicensed => kind == LicenseKind.licensed;

  String get badge => switch (kind) {
        LicenseKind.developer => 'Developer build',
        LicenseKind.checking => 'Starting trial…',
        LicenseKind.trial => 'Trial · $daysLeft day${daysLeft == 1 ? '' : 's'} left',
        LicenseKind.trialEnded => 'Trial ended · Activate',
        LicenseKind.licensed => planName.isEmpty ? 'Licensed' : 'Licensed · $planName',
        LicenseKind.unlicensed => 'Not activated',
      };
}

/// The signed licence and trial tokens the website hands out: base64url(JSON) "." base64url(Ed25519 signature).
class LicenseToken {
  LicenseToken._();

  /// The token's contents when its signature is genuine, else null.
  static Map<String, dynamic>? read(String token, List<int> publicKey) {
    final parts = token.split('.');
    if (parts.length != 2) return null;
    try {
      final body = base64Url.decode(base64Url.normalize(parts[0]));
      final sig = base64Url.decode(base64Url.normalize(parts[1]));
      if (!Ed25519.verify(publicKey, body, sig)) return null;
      final j = jsonDecode(utf8.decode(body));
      return j is Map ? Map<String, dynamic>.from(j) : null;
    } catch (_) {
      return null;
    }
  }

  static int _int(Object? v) => v is num ? v.toInt() : 0;

  /// This app on the licence website (other Qudroid products have their own).
  static const String product = 'qsounds';

  /// What a genuine token means on [machine] at [now] (seconds since 1970).
  static LicenseStatus judge(Map<String, dynamic>? p, {required String machine, required int now}) {
    if (p == null || p['machine'] != machine) return const LicenseStatus(LicenseKind.unlicensed);
    if ((p['product'] ?? product) != product) return const LicenseStatus(LicenseKind.unlicensed); // a licence for another Qudroid product
    if (p['kind'] == 'license') {
      final until = _int(p['valid_until']);
      final s = LicenseStatus(
        now < until ? LicenseKind.licensed : LicenseKind.unlicensed,
        licensee: '${p['licensee'] ?? ''}',
        planName: '${p['plan_name'] ?? ''}',
        key: '${p['key'] ?? ''}',
        seats: _int(p['seats']),
        updatesUntil: '${p['updates_until'] ?? ''}',
        needsCheck: now >= _int(p['check_by']),
        note: now < until ? '' : 'QsoundsXpro has not reached the internet for a long time. Connect once to confirm the licence.',
      );
      return s;
    }
    if (p['kind'] == 'trial') {
      final left = _int(p['expires']) - now;
      if (left <= 0) return const LicenseStatus(LicenseKind.trialEnded);
      return LicenseStatus(LicenseKind.trial, daysLeft: (left / 86400).ceil());
    }
    return const LicenseStatus(LicenseKind.unlicensed);
  }
}

/// A problem talking to the licence website, with a message for the user.
class LicenseError implements Exception {
  const LicenseError(this.status, this.message);
  final int status; // 0 = could not reach the website
  final String message;
  @override
  String toString() => message;
}

/// Trial and licence for this computer. On first run it asks the website for a 30-day trial; after
/// activation it keeps a signed licence, checks in now and then, and keeps working offline for months.
class LicenseService extends GetxService {
  static LicenseService get to => Get.find();

  final status = const LicenseStatus(LicenseKind.checking).obs;

  /// A newer version on the website: (version, download address).
  final update = Rxn<(String, String)>();

  static const _kLicense = 'xpro_license_token';
  static const _kTrial = 'xpro_trial_token';
  static const _kKey = 'xpro_license_key';
  static const _kFallbackId = 'xpro_machine_fallback';

  final GetStorage _box = GetStorage();
  String machine = '';
  List<int> _pk = const [];
  Timer? _timer;

  bool get configured => AppConfig.licenseUrl.isNotEmpty && _pk.length == 32;
  String get pricingUrl => '${_site()}/pricing';
  String get accountUrl => '${_site()}/account';
  String get platform => Platform.isMacOS ? 'macos' : (Platform.isWindows ? 'windows' : Platform.operatingSystem);

  static String _site() => AppConfig.licenseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  Future<LicenseService> start() async {
    try {
      _pk = base64.decode(AppConfig.licensePublicKey.trim());
    } catch (_) {
      _pk = const [];
    }
    machine = await machineId();
    if (!configured) {
      // A debug build is free to use; a release built without the website is shown as not activated.
      status.value = kReleaseMode
          ? const LicenseStatus(LicenseKind.unlicensed, note: 'This copy was built without the licence website.')
          : const LicenseStatus(LicenseKind.developer);
      return this;
    }
    _evaluate();
    unawaited(refresh());
    _timer = Timer.periodic(const Duration(hours: 6), (_) => refresh());
    return this;
  }

  @override
  void onClose() {
    _timer?.cancel();
    super.onClose();
  }

  static int get _now => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// Works out the status from the tokens kept on this computer (no internet needed).
  void _evaluate() {
    final lic = _box.read<String>(_kLicense);
    if (lic != null) {
      final s = LicenseToken.judge(LicenseToken.read(lic, _pk), machine: machine, now: _now);
      if (s.kind == LicenseKind.licensed || _box.read<String>(_kTrial) == null) {
        status.value = s;
        return;
      }
    }
    final trial = _box.read<String>(_kTrial);
    if (trial == null) {
      if (status.value.kind != LicenseKind.checking) status.value = const LicenseStatus(LicenseKind.unlicensed);
      return;
    }
    status.value = LicenseToken.judge(LicenseToken.read(trial, _pk), machine: machine, now: _now);
  }

  Map<String, dynamic> get _who => {'machine': machine, 'platform': platform, 'version': AppConfig.version, 'product': LicenseToken.product};

  /// Checks in with the website: renews the licence, or starts / refreshes the trial. Quiet when offline.
  Future<void> refresh() async {
    if (!configured) return;
    final key = _box.read<String>(_kKey);
    try {
      if (key != null && key.isNotEmpty) {
        final r = await _post('/check', {'key': key, ..._who});
        await _box.write(_kLicense, r['token']);
      } else {
        final r = await _post('/trial', _who);
        await _box.write(_kTrial, r['token']);
      }
    } on LicenseError catch (e) {
      if (key != null && key.isNotEmpty && (e.status == 410 || e.status == 404)) {
        // Removed from the licence on the website (or the licence ended): back to the trial.
        await _box.remove(_kLicense);
        await _box.remove(_kKey);
        _evaluate();
        return refresh();
      }
    } catch (_) {}
    if (status.value.kind == LicenseKind.checking && _box.read<String>(_kTrial) == null && _box.read<String>(_kLicense) == null) {
      status.value = const LicenseStatus(LicenseKind.checking, note: 'Connect to the internet once to start the free trial.');
    } else {
      _evaluate();
    }
    unawaited(_checkUpdate());
  }

  /// Activates [typedKey] on this computer. Throws [LicenseError] with a message to show.
  Future<void> activate(String typedKey) async {
    final key = typedKey.trim().toUpperCase();
    if (key.isEmpty) throw const LicenseError(422, 'Type the licence key from your email or your account.');
    final r = await _post('/activate', {'key': key, 'name': Platform.localHostname, ..._who});
    final token = '${r['token'] ?? ''}';
    final s = LicenseToken.judge(LicenseToken.read(token, _pk), machine: machine, now: _now);
    if (s.kind != LicenseKind.licensed) throw const LicenseError(0, 'The website sent a licence this copy cannot check. Update QsoundsXpro.');
    await _box.write(_kKey, s.key.isEmpty ? key : s.key);
    await _box.write(_kLicense, token);
    status.value = s;
  }

  /// Frees this computer's place on the licence (to move QsoundsXpro to another computer).
  Future<void> deactivate() async {
    final key = _box.read<String>(_kKey);
    if (key != null) await _post('/deactivate', {'key': key, ..._who});
    await _box.remove(_kLicense);
    await _box.remove(_kKey);
    _evaluate();
  }

  Future<void> _checkUpdate() async {
    try {
      final r = await _send('GET', '/releases/latest?platform=$platform&product=${LicenseToken.product}');
      final v = '${r['version'] ?? ''}';
      if (v.isNotEmpty && isNewer(v, AppConfig.version)) update.value = (v, '${r['url'] ?? ''}');
    } catch (_) {}
  }

  /// "1.10.0" is newer than "1.9.3".
  static bool isNewer(String a, String b) {
    List<int> parts(String v) => v.split('.').map((x) => int.tryParse(x.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
    final x = parts(a), y = parts(b);
    for (var i = 0; i < max(x.length, y.length); i++) {
      final m = i < x.length ? x[i] : 0, n = i < y.length ? y[i] : 0;
      if (m != n) return m > n;
    }
    return false;
  }

  Future<Map<String, dynamic>> _post(String path, Map<String, dynamic> body) => _send('POST', path, body);

  static final HttpClient _http = HttpClient()..connectionTimeout = const Duration(seconds: 10);

  Future<Map<String, dynamic>> _send(String method, String path, [Map<String, dynamic>? body]) async {
    try {
      final req = await _http.openUrl(method, Uri.parse('${_site()}/api/v1$path')).timeout(const Duration(seconds: 12));
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      if (body != null) {
        final bytes = utf8.encode(jsonEncode(body));
        req.headers.contentType = ContentType.json;
        req.contentLength = bytes.length;
        req.add(bytes);
      }
      final res = await req.close().timeout(const Duration(seconds: 20));
      final text = await res.transform(utf8.decoder).join();
      Map<String, dynamic> j = const {};
      try {
        final d = jsonDecode(text);
        if (d is Map) j = Map<String, dynamic>.from(d);
      } catch (_) {}
      if (res.statusCode >= 200 && res.statusCode < 300) return j;
      throw LicenseError(res.statusCode, '${j['message'] ?? 'The licence website answered with an error (${res.statusCode}).'}');
    } on LicenseError {
      rethrow;
    } catch (_) {
      throw const LicenseError(0, 'Could not reach the licence website. Check the internet connection.');
    }
  }

  /// A stable, private id for this computer: a hash of the hardware id (never sent as it is).
  Future<String> machineId() async {
    var raw = '';
    try {
      if (Platform.isMacOS) {
        final r = await Process.run('ioreg', ['-rd1', '-c', 'IOPlatformExpertDevice']);
        raw = RegExp(r'"IOPlatformUUID"\s*=\s*"([^"]+)"').firstMatch('${r.stdout}')?.group(1) ?? '';
      } else if (Platform.isWindows) {
        final r = await Process.run('reg', ['query', r'HKLM\SOFTWARE\Microsoft\Cryptography', '/v', 'MachineGuid']);
        raw = RegExp(r'MachineGuid\s+REG_SZ\s+(\S+)').firstMatch('${r.stdout}')?.group(1) ?? '';
      } else if (Platform.isLinux) {
        raw = File('/etc/machine-id').readAsStringSync().trim();
      }
    } catch (_) {}
    if (raw.isEmpty) {
      raw = _box.read<String>(_kFallbackId) ?? '';
      if (raw.isEmpty) {
        final r = Random.secure();
        raw = List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
        await _box.write(_kFallbackId, raw);
      }
    }
    return idFor(raw);
  }

  static String idFor(String raw) => 'm${sha256.convert(utf8.encode('qsounds-xpro|$raw')).toString().substring(0, 40)}';
}
