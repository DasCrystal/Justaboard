import 'package:flutter_test/flutter_test.dart';
import 'package:justaboard/services/input_mapper.dart';

Duration ms(int v) => Duration(milliseconds: v);

int i16(List<int> r, int at) => ((r[at] | (r[at + 1] << 8)) << 48) >> 48;
int i8(int v) => (v << 56) >> 56;

void main() {
  late List<List<int>> reports;
  late TouchpadMapper pad;

  setUp(() {
    reports = [];
    pad = TouchpadMapper(reports.add);
  });

  List<int> buttons() => reports.map((r) => r[0]).toList();

  test('one-finger tap is a left click', () {
    pad.down(1, const Offset(100, 100), ms(0));
    pad.up(1, const Offset(101, 100), ms(80));
    expect(buttons(), [MouseButton.left, 0]);
  });

  test('two-finger tap is a right click, three is middle', () {
    pad.down(1, const Offset(100, 100), ms(0));
    pad.down(2, const Offset(150, 100), ms(10));
    pad.up(1, const Offset(100, 100), ms(60));
    pad.up(2, const Offset(150, 100), ms(70));
    expect(buttons(), [MouseButton.right, 0]);

    reports.clear();
    for (var p = 1; p <= 3; p++) {
      pad.down(p, Offset(100.0 * p, 100), ms(1000));
    }
    for (var p = 1; p <= 3; p++) {
      pad.up(p, Offset(100.0 * p, 100), ms(1050));
    }
    expect(buttons(), [MouseButton.middle, 0]);
  });

  test('one-finger drag moves the pointer without clicking', () {
    pad.down(1, const Offset(100, 100), ms(0));
    pad.move(1, const Offset(130, 90), ms(16));
    pad.up(1, const Offset(130, 90), ms(40));
    expect(reports, isNotEmpty);
    expect(buttons().every((b) => b == 0), isTrue);
    expect(i16(reports.first, 1), greaterThan(0));
    expect(i16(reports.first, 3), lessThan(0));
  });

  test('two-finger drag scrolls with natural direction', () {
    pad.down(1, const Offset(100, 100), ms(0));
    pad.down(2, const Offset(150, 100), ms(0));
    pad.move(2, const Offset(150, 160), ms(16));
    pad.move(1, const Offset(100, 160), ms(16));
    pad.up(1, const Offset(100, 160), ms(40));
    pad.up(2, const Offset(150, 160), ms(40));
    final wheel = reports.map((r) => i8(r[5])).fold(0, (a, b) => a + b);
    expect(wheel, 3);
    expect(buttons().every((b) => b == 0), isTrue);
  });

  test('tap then drag holds the left button', () {
    pad.down(1, const Offset(100, 100), ms(0));
    pad.up(1, const Offset(100, 100), ms(60));
    pad.down(1, const Offset(102, 100), ms(150));
    pad.move(1, const Offset(160, 100), ms(170));
    pad.up(1, const Offset(160, 100), ms(400));
    expect(buttons().first, MouseButton.left);
    expect(buttons()[1], 0);
    // Held during the drag, released at the end.
    expect(reports.where((r) => i16(r, 1) != 0).every((r) => r[0] == MouseButton.left), isTrue);
    expect(buttons().last, 0);
  });

  test('reset releases a held button', () {
    pad.down(1, const Offset(100, 100), ms(0));
    pad.up(1, const Offset(100, 100), ms(60));
    pad.down(1, const Offset(100, 100), ms(150));
    reports.clear();
    pad.reset();
    expect(buttons(), [0]);
  });
}
