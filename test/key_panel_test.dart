import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:justaboard/screens/key_panel.dart';
import 'package:justaboard/services/input_mapper.dart';

void main() {
  final calls = <MethodCall>[];

  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final name in ['com.justaboard/hid', 'com.justaboard/events']) {
      messenger.setMockMethodCallHandler(MethodChannel(name), (call) async {
        calls.add(call);
        return null;
      });
    }
  });

  testWidgets('tiles are held while touched; empty panel space lets touches through', (tester) async {
    tester.view.physicalSize = const Size(2000, 1200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final reports = <List<int>>[];
    var background = 0;
    Widget app(bool open) => MaterialApp(
          home: Scaffold(
            body: Stack(children: [
              Positioned.fill(
                child: Listener(behavior: HitTestBehavior.opaque, onPointerDown: (_) => background++),
              ),
              KeyPanel(keyboard: KeyboardMapper(reports.add), open: open),
            ]),
          ),
        );
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('復原')).dx, greaterThanOrEqualTo(2000));

    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    expect(find.text('一般'), findsOneWidget);

    final gesture = await tester.startGesture(tester.getCenter(find.text('復原')));
    expect(reports.last, [0x01, 0, 0x1D, 0, 0, 0, 0, 0]);
    await gesture.up();
    expect(reports.last, [0, 0, 0, 0, 0, 0, 0, 0]);
    expect(background, 0);

    // Below the last row of tiles, inside the panel.
    await tester.tapAt(const Offset(1990, 1150));
    expect(background, 1);

    final exempt = calls.lastWhere((c) => c.method == 'setTouchExempt');
    // Chips plus six tiles, four numbers each.
    expect((exempt.arguments as Map)['rects'], hasLength(4 * 7));

    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect((calls.lastWhere((c) => c.method == 'setTouchExempt').arguments as Map)['rects'], isEmpty);
  });
}
