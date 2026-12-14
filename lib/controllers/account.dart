import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:sign_in_with_apple/sign_in_with_apple.dart';
import 'package:get_storage/get_storage.dart';

import '../core/config.dart';
import '../services/cloud_api.dart';

/// The signed-in Qsounds user, as the server sent it.
class QUser {
  const QUser({
    required this.id,
    required this.name,
    required this.email,
    this.phone,
    this.avatarUrl,
    this.isAdmin = false,
    this.mustChangePassword = false,
  });

  final int id;
  final String name;
  final String email;
  final String? phone;
  final String? avatarUrl;
  final bool isAdmin;
  final bool mustChangePassword;

  String get firstName => name.trim().split(RegExp(r'\s+')).first;

  factory QUser.fromJson(Map<String, dynamic> j) => QUser(
        id: (j['id'] as num).toInt(),
        name: j['name'] as String? ?? '',
        email: j['email'] as String? ?? '',
        phone: j['phone_number'] as String?,
        avatarUrl: j['avatar_url'] as String?,
        isAdmin: j['is_admin'] == true,
        mustChangePassword: j['must_change_password'] == true,
      );
}

/// The Qsounds account on this device.
///
/// Offline first: the app works without an account and without the internet. Signing in adds
/// sync, stem separation and the online groove library. The last sign-in is kept on the device,
/// so the app stays signed in (with the same account) when the internet drops.
class Account extends GetxService {
  static Account get to => Get.find();

  final _box = GetStorage();
  static const _kToken = 'account_token';
  static const _kUser = 'account_user';
  static const _kServer = 'account_server'; // a different server, set in developer settings

  final Rxn<QUser> user = Rxn<QUser>();
  final RxBool offline = false.obs; // signed in, but the server cannot be reached right now

  bool get signedIn => user.value != null;

  String get server => _box.read<String>(_kServer) ?? AppConfig.serverUrl;

  CloudApi get api => CloudApi(server, token: _box.read<String>(_kToken));

  Future<Account> start() async {
    final cached = _box.read<String>(_kUser);
    if (cached != null && _box.read<String>(_kToken) != null) {
      try {
        user.value = QUser.fromJson(Map<String, dynamic>.from(jsonDecode(cached) as Map));
      } catch (_) {}
    }
    if (signedIn) refresh(); // in the background: newer details, or signed out on the server
    return this;
  }

  // ------------------------------------------------------------------ signing in and out

  Future<void> register(String name, String email, String password) async {
    final r = await CloudApi(server).post('/auth/register', {
      'name': name,
      'email': email,
      'password': password,
      'password_confirmation': password,
      ..._device(),
    });
    _saveSession(r.map);
  }

  Future<void> signIn(String email, String password) async {
    final r = await CloudApi(server).post('/auth/login', {'email': email, 'password': password, ..._device()});
    _saveSession(r.map);
  }

  // ------------------------------------------------------------------ Google and Apple

  /// Google: the Google account picker, then the server checks Google's signed token and signs
  /// in (or creates the account). Set the client ids when building (see README).
  Future<void> signInWithGoogle() async {
    final g = GoogleSignIn.instance;
    if (!_googleReady) {
      await g.initialize(
        clientId: AppConfig.googleClientId.isEmpty ? null : AppConfig.googleClientId,
        serverClientId: AppConfig.googleServerClientId.isEmpty ? null : AppConfig.googleServerClientId,
      );
      _googleReady = true;
    }
    final acc = await g.authenticate();
    final token = acc.authentication.idToken;
    if (token == null) throw const CloudError(0, 'google', 'Google did not return a sign-in token.');
    await _social('google', token, name: acc.displayName);
  }

  bool _googleReady = false;

  /// Apple: Sign in with Apple (iPhone, iPad, Mac). Apple gives the name only the first time.
  Future<void> signInWithApple() async {
    final c = await SignInWithApple.getAppleIDCredential(scopes: [AppleIDAuthorizationScopes.email, AppleIDAuthorizationScopes.fullName]);
    final token = c.identityToken;
    if (token == null) throw const CloudError(0, 'apple', 'Apple did not return a sign-in token.');
    final name = [c.givenName, c.familyName].whereType<String>().join(' ').trim();
    await _social('apple', token, name: name.isEmpty ? null : name);
  }

  /// Whether Sign in with Apple can be offered on this device.
  static bool get appleAvailable => !kIsWeb && (Platform.isIOS || Platform.isMacOS);

  Future<void> _social(String provider, String idToken, {String? name}) async {
    final r = await CloudApi(server).post('/auth/social', {'provider': provider, 'id_token': idToken, if (name != null) 'name': name, ..._device()});
    _saveSession(r.map);
  }

  /// E-mails a 6-digit code. The answer is the same whether or not the e-mail has an account.
  Future<String> forgotPassword(String email) async {
    final r = await CloudApi(server).post('/auth/forgot-password', {'email': email});
    return r.message ?? 'Check your e-mail for the code.';
  }

  /// Sets a new password with the e-mailed code, and signs in.
  Future<void> resetPassword(String email, String code, String password) async {
    final r = await CloudApi(server).post('/auth/reset-password', {
      'email': email,
      'code': code,
      'password': password,
      'password_confirmation': password,
      ..._device(),
    });
    _saveSession(r.map);
  }

  Future<void> changePassword(String current, String next) async {
    final r = await api.put('/auth/password', {'current_password': current, 'password': next, 'password_confirmation': next});
    _saveUser(r.map);
  }

  Future<void> updateProfile({String? name, String? phone}) async {
    final r = await api.patch('/auth/me', {if (name != null) 'name': name, if (phone != null) 'phone_number': phone});
    _saveUser(r.map);
  }

  Future<void> signOut({bool everywhere = false}) async {
    try {
      await api.post(everywhere ? '/auth/logout-all' : '/auth/logout');
    } catch (_) {}
    _clear();
  }

  /// Fetches the latest details; if the server signed this device out, signs out here too.
  Future<void> refresh() async {
    if (!signedIn) return;
    try {
      final r = await api.get('/auth/me');
      _saveUser(r.map);
      offline.value = false;
    } on CloudError catch (e) {
      if (e.signedOut || e.code == 'account_disabled') {
        _clear();
      } else if (e.offline) {
        offline.value = true; // keep working with the saved account
      }
    }
  }

  /// Developer settings: use another server (empty = the default for this build).
  Future<void> setServer(String url) async {
    if (url.trim().isEmpty) {
      await _box.remove(_kServer);
    } else {
      await _box.write(_kServer, url.trim());
    }
  }

  // ------------------------------------------------------------------ helpers

  void _saveSession(Map<String, dynamic> d) {
    _box.write(_kToken, d['token']);
    _saveUser(Map<String, dynamic>.from(d['user'] as Map));
    offline.value = false;
  }

  void _saveUser(Map<String, dynamic> u) {
    _box.write(_kUser, jsonEncode(u));
    user.value = QUser.fromJson(u);
  }

  void _clear() {
    _box.remove(_kToken);
    _box.remove(_kUser);
    user.value = null;
    offline.value = false;
  }

  Map<String, dynamic> _device() => {
        'device_name': _deviceName(),
        'platform': AppConfig.platform,
        'app_version': AppConfig.version,
      };

  static String _deviceName() {
    try {
      return '${AppConfig.appName} on ${Platform.localHostname}';
    } catch (_) {
      return AppConfig.appName;
    }
  }
}
