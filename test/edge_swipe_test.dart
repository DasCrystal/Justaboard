import 'package:flutter_test/flutter_test.dart';
import 'package:justaboard/services/edge_swipe.dart';
import 'package:justaboard/services/input_mapper.dart';

void main() {
  late List<List<int>> reports;
  late int swipes;
  late EdgeSwipe edge;

  setUp(() {
    reports = [];
    swipes = 0;
    edge = EdgeSwipe(
      touchpad: TouchpadMapper(reports.add),
      inZone: (p) => p.dx >= 900, // screen 1000 wide, zone 100
      onSwipe: () => swipes++,
      slop: 10,
      minDistance: 60,
    );
  });

  Duration ms(int v) => Duration(milliseconds: v);

  test('a vertical swipe inside the zone toggles and never moves the cursor', () {
    edge.down(1, const Offset(950, 100), ms(0));
    for (var y = 110; y <= 300; y += 10) {
      edge.move(1, Offset(950, y.toDouble()), ms(y));
    }
    edge.up(1, const Offset(950, 300), ms(300));
    expect(swipes, 1);
    expect(reports, isEmpty);
  });

  test('a swipe ending outside the zone does nothing', () {
    edge.down(1, const Offset(950, 100), ms(0));
    edge.move(1, const Offset(948, 200), ms(50));
    edge.up(1, const Offset(850, 300), ms(100));
    expect(swipes, 0);
    expect(reports, isEmpty);
  });

  test('a tap in the zone still clicks', () {
    edge.down(1, const Offset(950, 100), ms(0));
    edge.up(1, const Offset(951, 101), ms(80));
    expect(swipes, 0);
    expect(reports.map((r) => r[0]), [1, 0]); // left button down, up
  });

  test('a horizontal drag from the zone moves the cursor', () {
    edge.down(1, const Offset(950, 100), ms(0));
    edge.move(1, const Offset(930, 102), ms(16));
    edge.move(1, const Offset(900, 104), ms(32));
    edge.up(1, const Offset(900, 104), ms(48));
    expect(swipes, 0);
    expect(reports, isNotEmpty);
    expect(reports.every((r) => r[0] == 0), isTrue);
  });

  test('touches outside the zone go straight to the touchpad', () {
    edge.down(1, const Offset(500, 100), ms(0));
    edge.move(1, const Offset(500, 300), ms(16));
    edge.up(1, const Offset(500, 300), ms(32));
    expect(swipes, 0);
    expect(reports, isNotEmpty);
  });
}
