import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:qsounds_xpro/audio/music_player.dart';
import 'package:qsounds_xpro/audio/music_tags.dart';
import 'package:qsounds_xpro/data/music_track.dart';
import 'package:qsounds_xpro/screens/music/music_screen.dart';
import 'package:qsounds_xpro/services/music_library.dart';

MusicTrack _t(String title, String artist, String album, int no) => MusicTrack(path: '/music/$artist/$album/$no $title.mp3', title: title, artist: artist, album: album, trackNo: no, durationMs: 180000 + no * 7000, year: 2019);

void main() {
  late Directory tmp;

  setUpAll(() async {
    tmp = Directory.systemTemp.createTempSync('qs_music_test_');
    final m = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    m.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => tmp.path);
    // Real fonts, so the goldens can be looked at.
    Future<void> load(String family, List<String> files) async {
      final l = FontLoader(family);
      for (final f in files) {
        l.addFont(File(f).readAsBytes().then((b) => ByteData.view(b.buffer)));
      }
      await l.load();
    }

    await load('Poppins', ['assets/fonts/Poppins-Regular.ttf', 'assets/fonts/Poppins-Medium.ttf', 'assets/fonts/Poppins-SemiBold.ttf', 'assets/fonts/Poppins-Bold.ttf']);
    // The icon font ships with Flutter: look for it above the test runner.
    var dir = File(Platform.resolvedExecutable).parent;
    var icons = File('');
    for (var i = 0; i < 8; i++) {
      icons = File('${dir.path}/material_fonts/MaterialIcons-Regular.otf');
      if (icons.existsSync()) break;
      icons = File('${dir.path}/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
      if (icons.existsSync()) break;
      dir = dir.parent;
    }
    if (icons.existsSync()) await load('MaterialIcons', [icons.path]);
  });

  Future<(MusicLibrary, MusicPlayer)> setUp(WidgetTester t) async {
    await t.runAsync(() => GetStorage.init());
    Get.reset();
    final lib = (await t.runAsync(() => MusicLibrary().start()))!;
    Get.put<MusicLibrary>(lib, permanent: true);
    final mp = (await t.runAsync(() => MusicPlayer().start()))!;
    Get.put<MusicPlayer>(mp, permanent: true);
    lib.tracks.assignAll([
      _t('Morning Light', 'Ada Lane', 'Open Roads', 1),
      _t('Paper Boats', 'Ada Lane', 'Open Roads', 2),
      _t('Northbound', 'Ada Lane', 'Open Roads', 3),
      _t('Ghost Notes', 'The Pocket', 'Backbeat', 1),
      _t('Half-time Shuffle', 'The Pocket', 'Backbeat', 2),
      _t('Linear Fill', 'The Pocket', 'Backbeat', 3),
      _t('Slow Burn', 'Mira Cole', 'Embers', 1),
    ]);
    lib.favorites.add(lib.tracks[3].path);
    lib.createPlaylist('Practice set', [lib.tracks[3].path, lib.tracks[4].path]);
    lib.version.value++;
    return (lib, mp);
  }

  test('reads tags and length from an ID3v2.3 MP3 header', () {
    // A tiny file: an ID3v2.3 tag with a title, artist and track, then one silent MP3 frame
    // with an Info header saying 100 frames.
    List<int> frame(String id, String text) {
      final body = [0, ...text.codeUnits];
      return [...id.codeUnits, 0, 0, 0, body.length, 0, 0, ...body];
    }

    final frames = [...frame('TIT2', 'Hello'), ...frame('TPE1', 'Band'), ...frame('TRCK', '4/9'), ...frame('TYER', '2020')];
    final size = frames.length;
    final tag = [0x49, 0x44, 0x33, 3, 0, 0, (size >> 21) & 0x7f, (size >> 14) & 0x7f, (size >> 7) & 0x7f, size & 0x7f, ...frames];
    final mp3 = List<int>.filled(417, 0);
    mp3.setAll(0, [0xff, 0xfb, 0x90, 0x00]); // MPEG-1 layer III, 128 kbps, 44.1 kHz, stereo
    mp3.setAll(4 + 32, 'Info'.codeUnits);
    mp3.setAll(4 + 32 + 4, [0, 0, 0, 1, 0, 0, 0, 100]); // frames flag, 100 frames
    final f = File('${Directory.systemTemp.createTempSync('qs_tag_').path}/x.mp3')..writeAsBytesSync([...tag, ...mp3]);
    final info = MusicTags.read(f.path);
    expect(info.title, 'Hello');
    expect(info.artist, 'Band');
    expect(info.trackNo, 4);
    expect(info.year, 2020);
    expect(info.durationMs, (100 * 1152 * 1000 / 44100).round());
    expect(MusicLibrary.titleOf('/a/03 - My_Song.flac'), 'My Song');
  });

  testWidgets('queue: play next, shuffle keeps the song playing first, reorder and remove', (t) async {
    final (lib, mp) = await setUp(t);
    final list = lib.tracks.toList();
    mp.queue.assignAll(list);
    mp.index.value = 2;
    mp.playNext([list[6]]);
    expect(mp.queue[3].path, list[6].path);
    mp.toggleShuffle();
    expect(mp.shuffle.value, isTrue);
    expect(mp.index.value, 0);
    expect(mp.current!.path, list[2].path);
    expect(mp.queue.length, 8);
    mp.toggleShuffle();
    expect(mp.queue.map((x) => x.path).toList(), [list[0], list[1], list[2], list[6], list[3], list[4], list[5], list[6]].map((x) => x.path).toList());
    expect(mp.current!.path, list[2].path);
    mp.move(0, 5);
    expect(mp.current!.path, list[2].path);
    await mp.removeAt(mp.index.value + 1);
    expect(mp.queue.length, 7);
    mp.clearUpcoming();
    expect(mp.queue.single.path, list[2].path);
    mp.cycleRepeat();
    expect(mp.repeat.value, MusicRepeat.all);
    await t.pump(const Duration(seconds: 3)); // let the queue save
  });

  testWidgets('library: albums, artists and playlists', (t) async {
    final (lib, _) = await setUp(t);
    expect(lib.albums().map((a) => a.name), ['Backbeat', 'Embers', 'Open Roads']);
    expect(lib.artists().keys, ['Ada Lane', 'Mira Cole', 'The Pocket']);
    final p = lib.playlists.single;
    expect(lib.addToPlaylist(p, [lib.tracks[3].path, lib.tracks[0].path]), 1);
    lib.movePlaylistItem(p, 2, 0);
    expect(p.paths.first, lib.tracks[0].path);
    await t.runAsync(() => lib.remove([lib.tracks[0].path]));
    expect(p.paths.length, 2);
    expect(lib.tracks.length, 6);
  });

  testWidgets('music screen lays out on a computer and a phone', (t) async {
    final (lib, mp) = await setUp(t);
    mp.queue.assignAll(lib.tracks.take(4));
    mp.index.value = 1;
    mp.length.value = const Duration(minutes: 3, seconds: 14);
    mp.position.value = const Duration(minutes: 1, seconds: 2);
    mp.peaks.assignAll([for (var i = 0; i < 300; i++) 0.25 + 0.7 * ((i * 37) % 100) / 100]);
    mp.loopA.value = const Duration(minutes: 1);
    mp.loopB.value = const Duration(minutes: 1, seconds: 30);
    for (final (size, name) in const [(Size(1500, 900), 'music_desktop'), (Size(420, 860), 'music_phone')]) {
      t.view.physicalSize = size;
      t.view.devicePixelRatio = 1;
      await t.pumpWidget(GetMaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Poppins'),
        home: const Scaffold(body: MusicScreen()),
      ));
      await t.pump(const Duration(milliseconds: 400));
      expect(t.takeException(), isNull);
      expect(find.text('Songs'), findsWidgets);
      expect(find.text('Paper Boats'), findsWidgets);
      await expectLater(find.byType(MusicScreen), matchesGoldenFile('goldens/$name.png'));
    }
    // Albums view on the computer layout.
    t.view.physicalSize = const Size(1500, 900);
    await t.pump();
    await t.tap(find.text('Albums').first);
    await t.pumpAndSettle();
    expect(find.text('Open Roads'), findsOneWidget);
    await expectLater(find.byType(MusicScreen), matchesGoldenFile('goldens/music_albums.png'));
    t.view.reset();
  });
}
