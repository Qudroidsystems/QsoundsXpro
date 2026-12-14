import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:qsounds_xpro/screens/pro/pro_shell.dart';
import 'package:qsounds_xpro/ui/dock.dart';

void main() {
  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
  });

  testWidgets('the dock shows and hides panels, bar groups and itself', (t) async {
    await t.runAsync(() => GetStorage.init('dock_test'));
    t.view.physicalSize = const Size(1600, 900);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    ProShell.resetLayout();

    await t.pumpWidget(const GetMaterialApp(home: Scaffold(body: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [DockStrip(), Spacer()]))));
    await t.pumpAndSettle();

    // One button per panel (inspector and step editor depend on width and view) and per bar group.
    expect(find.byIcon(Icons.equalizer), findsOneWidget);
    expect(find.byIcon(Icons.tv_outlined), findsOneWidget);

    expect(ProShell.shown('pro.mixer'), isTrue);
    await t.tap(find.byIcon(Icons.equalizer));
    await t.pumpAndSettle();
    expect(ProShell.shown('pro.mixer'), isFalse);

    await t.tap(find.byIcon(Icons.tv_outlined));
    await t.pumpAndSettle();
    expect(ProShell.shown('bar.lcd'), isFalse);

    // Fold the dock away, then bring it back from its handle.
    await t.tap(find.byIcon(Icons.keyboard_double_arrow_left_rounded));
    await t.pumpAndSettle();
    expect(ProShell.dockShown, isFalse);
    expect(t.getSize(find.byType(DockStrip)).width, 14);
    await t.tap(find.byIcon(Icons.chevron_right_rounded));
    await t.pumpAndSettle();
    expect(ProShell.dockShown, isTrue);

    // Reset layout puts everything back.
    await t.tap(find.byIcon(Icons.restart_alt_rounded));
    await t.pumpAndSettle();
    expect(ProShell.shown('pro.mixer'), isTrue);
    expect(ProShell.shown('bar.lcd'), isTrue);
    expect(Panels.has('pro.mixer'), isFalse);
  });
}
