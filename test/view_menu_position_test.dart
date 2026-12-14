import "package:flutter/material.dart";
import "package:flutter/services.dart";
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_storage/get_storage.dart';
import 'package:qsounds_xpro/ui/dock.dart';

Widget scaled(double s, Widget child) => LayoutBuilder(builder: (context, c) {
      final size = c.biggest / s;
      return ClipRect(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: size.width, maxWidth: size.width, minHeight: size.height, maxHeight: size.height,
          child: Transform.scale(scale: s, alignment: Alignment.topLeft, child: SizedBox(width: size.width, height: size.height, child: child)),
        ),
      );
    });

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => '/private/tmp/claude-501/s/670826310501/scratchpad');
  });

  for (final s in [1.0, 0.8]) {
    testWidgets('View menu sits under its button at scale $s', (t) async {
      await t.runAsync(() => GetStorage.init());
      t.view.physicalSize = const Size(1800, 1000);
      t.view.devicePixelRatio = 1;
      await t.pumpWidget(GetMaterialApp(
        builder: (c, child) => scaled(s, child!),
        home: Scaffold(body: Column(children: [
          Row(children: const [Spacer(), QsPanelMenu(items: [PanelItem('a', 'Alpha', Icons.abc)], label: 'View'), SizedBox(width: 60)]),
        ])),
      ));
      await t.tap(find.text('View'));
      await t.pumpAndSettle();
      final btn = t.getRect(find.byType(QsPanelMenu));
      final menu = t.getRect(find.byWidgetPredicate((w) => w is Container && w.constraints?.maxWidth == 260));
      // The list drops down from the button: right edges line up, 6 px below it.
      expect(menu.right, moreOrLessEquals(btn.right, epsilon: 0.5));
      expect(menu.top, moreOrLessEquals(btn.bottom + 6 * s, epsilon: 0.5));
      expect(menu.width, moreOrLessEquals(260 * s, epsilon: 0.5));
    });
  }
}
