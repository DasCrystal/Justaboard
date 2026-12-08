import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:justaboard/services/layout.dart';
import 'package:justaboard/widgets/tile_face.dart';
import 'package:justaboard_desktop/icons/icon_search.dart';
import 'package:justaboard_desktop/main.dart';
import 'package:justaboard_desktop/services/app_state.dart';
import 'package:justaboard_desktop/services/engine.dart';
import 'package:justaboard_desktop/services/shell.dart';
import 'package:justaboard_desktop/ui/home_page.dart';
import 'package:justaboard_desktop/ui/layout_editor.dart';

/// Screenshots for review (test/goldens), taken only with JUSTABOARD_SCREENSHOTS=1 since they
/// depend on the fonts installed: `JUSTABOARD_SCREENSHOTS=1 flutter test --update-goldens`.
final _screenshots = Platform.environment['JUSTABOARD_SCREENSHOTS'] == '1';

Future<void> _screenshot(Finder finder, String name) async {
  if (_screenshots) await expectLater(finder, matchesGoldenFile('goldens/$name.png'));
}

/// Real fonts where available: Roboto and Material icons from Flutter, a CJK fallback from the
/// system.
Future<void> _loadFonts() async {
  Future<void> load(String family, List<String> candidates) async {
    for (final path in candidates) {
      if (File(path).existsSync()) {
        await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())))).load();
        return;
      }
    }
  }

  final exe = Platform.resolvedExecutable; // .../flutter/bin/cache/artifacts/engine/<os>/flutter_tester
  final fonts = '${exe.substring(0, exe.indexOf('/bin/cache/'))}/bin/cache/artifacts/material_fonts';
  await load('Roboto', ['$fonts/Roboto-Regular.ttf']);
  await load('MaterialIcons', ['$fonts/MaterialIcons-Regular.otf']);
  await load('CJK', ['/usr/share/fonts/google-droid-sans-fonts/DroidSansFallbackFull.ttf']);
}

Finder _tile(String label) => find.descendant(of: find.byType(TileFace), matching: find.text(label));

void main() {
  late AppState state;
  final words = IconIndex.parse(File('assets/icon_words_zh.txt').readAsStringSync());
  // Built in each test body: a future from outside the test's fake clock never resolves there.
  Future<IconIndex> icons() => Future.value(IconIndex(words));

  setUpAll(_loadFonts);
  setUp(() {
    state = AppState(Engine());
  });

  /// Drags like a mouse does, in small steps.
  Future<void> slowDrag(WidgetTester tester, Offset from, Offset by) async {
    final g = await tester.startGesture(from);
    for (var i = 1; i <= 20; i++) {
      await g.moveBy(by / 20);
      await tester.pump();
    }
    await g.up();
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1100, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: () {
        final t = DesktopApp.theme(Brightness.light);
        return t.copyWith(textTheme: t.textTheme.apply(fontFamily: 'Roboto', fontFamilyFallback: ['CJK']));
      }(),
      home: page,
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('home', (tester) async {
    await show(tester, HomePage(state: state, shell: Shell(onQuit: () async {}), icons: icons()));
    expect(find.text('觸控板'), findsOneWidget);
    expect(find.text('Krita'), findsOneWidget);
    await _screenshot(find.byType(HomePage), 'home');
  });

  testWidgets('editor: tiles move and resize without overlapping', (tester) async {
    await show(tester, LayoutEditor(state: state, index: 1, icons: icons()));
    Profile profile() => state.config.profiles[1];
    expect(find.text('筆刷'), findsOneWidget);

    // Select 縮小筆刷 (1×1 at column 0, row 2): handles appear.
    await tester.tap(_tile('縮小筆刷'));
    await tester.pumpAndSettle();
    await _screenshot(find.byType(LayoutEditor), 'editor');

    // Dropping it onto 筆刷 (row 1) is refused.
    await tester.drag(_tile('縮小筆刷'), const Offset(0, -96));
    await tester.pumpAndSettle();
    // Moving it to an empty row works.
    await tester.drag(_tile('縮小筆刷'), const Offset(0, 96 * 3));
    await tester.pumpAndSettle();

    // Widen it to 3 units with the right handle.
    final tile = tester.getRect(find.ancestor(of: _tile('縮小筆刷'), matching: find.byType(TileFace)).first);
    await slowDrag(tester, tile.centerRight, const Offset(96 * 2, 0));

    await tester.tap(find.text('儲存並返回'));
    await tester.pumpAndSettle();
    final t = profile().tiles.firstWhere((t) => t.label == '縮小筆刷');
    expect((t.x, t.y, t.w, t.h), (0, 5, 3, 1));
    for (final o in profile().tiles) {
      expect(profile().fits(o), isTrue);
    }
  });

  testWidgets('icon picker searches in Chinese', (tester) async {
    await show(tester, LayoutEditor(state: state, index: 0, icons: icons()));
    await tester.tap(_tile('復原'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('選擇'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '購物車');
    await tester.pumpAndSettle();
    await _screenshot(find.byType(Dialog), 'icon_picker');
    await tester.tap(find.byIcon(const IconData(0xe05a, fontFamily: 'MaterialIcons')).first); // add_shopping_cart
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await tester.tap(find.text('儲存並返回'));
    await tester.pumpAndSettle();
    expect(state.config.profiles[0].tiles.first.icon, 0xe05a);
  });

  test('defaults round-trip', () {
    final c = PanelConfig.decode(state.config.encode())!;
    expect(c.profiles.length, 3);
  });
}
