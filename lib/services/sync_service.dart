import 'dart:async';
import 'dart:convert';

import 'package:get/get.dart';

import '../controllers/account.dart';
import '../data/grooves.dart';
import '../data/local_db.dart';
import 'cloud_api.dart';
import 'crash_log.dart';

/// Keeps the device and the server in step, in the background.
///
/// Offline first: everything is saved on the device first ([LocalDb]); this sends changes up and
/// brings changes from other devices down whenever the user is signed in and online. The newer edit
/// wins. Nothing here ever blocks the UI or stops the app from working offline.
class SyncService extends GetxService {
  static SyncService get to => Get.find();

  /// Grooves from the online library (cached on the device for offline use).
  final RxList<Groove> grooves = <Groove>[].obs;
  final RxBool syncing = false.obs;
  final Rxn<DateTime> lastSync = Rxn<DateTime>();

  Timer? _soon;
  Timer? _every;

  bool get signedIn => Account.to.signedIn;

  Future<SyncService> start() async {
    await _loadCachedGrooves();
    ever(Account.to.user, (_) {
      if (signedIn) syncSoon();
    });
    _every = Timer.periodic(const Duration(minutes: 5), (_) => syncNow());
    if (signedIn) syncSoon();
    return this;
  }

  /// Sync a few seconds from now (several edits in a row make one sync).
  void syncSoon() {
    _soon?.cancel();
    _soon = Timer(const Duration(seconds: 3), syncNow);
  }

  Future<void> syncNow() async {
    if (!signedIn || syncing.value) return;
    syncing.value = true;
    try {
      await _syncPatterns();
      await refreshGrooves();
      lastSync.value = DateTime.now();
    } on CloudError catch (e) {
      if (!e.offline) CrashLog.note('Sync: ${e.code} ${e.message}');
    } catch (e, s) {
      CrashLog.error(e, s, where: 'sync');
    } finally {
      syncing.value = false;
    }
  }

  Future<void> _syncPatterns() async {
    final db = LocalDb.instance;
    final startedAt = DateTime.now();
    final changes = await db.unsyncedPatterns();
    final since = await db.syncValue('patterns_since');
    final r = await Account.to.api.post('/sync/patterns', {'since': since, 'changes': changes});
    final d = r.map;
    for (final c in (d['changes'] as List? ?? const [])) {
      await db.applyServerPattern(Map<String, dynamic>.from(c as Map));
    }
    await db.markPatternsSynced([for (final c in changes) c['id'] as String], upTo: startedAt);
    final serverTime = d['server_time'] as String?;
    if (serverTime != null) await db.setSyncValue('patterns_since', serverTime);
  }

  /// Fetches new and updated grooves from the online library.
  Future<void> refreshGrooves() async {
    if (!signedIn) return;
    try {
      final r = await Account.to.api.get('/grooves', query: {'per_page': '200'});
      final list = [for (final j in r.list) Groove.fromJson(Map<String, dynamic>.from(j as Map))];
      grooves.assignAll(list);
      await LocalDb.instance.setSyncValue('grooves_cache', jsonEncode(r.list));
    } on CloudError catch (e) {
      if (!e.offline) CrashLog.note('Grooves: ${e.code} ${e.message}');
    }
  }

  Future<void> _loadCachedGrooves() async {
    try {
      final raw = await LocalDb.instance.syncValue('grooves_cache');
      if (raw == null) return;
      grooves.assignAll([for (final j in jsonDecode(raw) as List) Groove.fromJson(Map<String, dynamic>.from(j as Map))]);
    } catch (_) {}
  }

  @override
  void onClose() {
    _soon?.cancel();
    _every?.cancel();
    super.onClose();
  }
}
