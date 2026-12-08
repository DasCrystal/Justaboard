import 'package:flutter_test/flutter_test.dart';
import 'package:justaboard/services/input_mapper.dart';
import 'package:justaboard/services/keys.dart';

void main() {
  late List<List<int>> reports;
  late KeyboardMapper keyboard;

  setUp(() {
    reports = [];
    keyboard = KeyboardMapper(reports.add);
  });

  test('a key is held until released', () {
    keyboard.press(1, 0x01, 0x1D); // Ctrl+Z
    keyboard.release(1);
    expect(reports, [
      [0x01, 0, 0x1D, 0, 0, 0, 0, 0],
      [0, 0, 0, 0, 0, 0, 0, 0],
    ]);
  });

  test('held keys combine, and releasing one keeps the other', () {
    keyboard.press(1, 0, 0x2C); // Space
    keyboard.press(2, 0x02, 0x08); // Shift+E
    expect(reports.last, [0x02, 0, 0x2C, 0x08, 0, 0, 0, 0]);
    keyboard.release(1);
    expect(reports.last, [0x02, 0, 0x08, 0, 0, 0, 0, 0]);
  });

  test('reset releases everything once', () {
    keyboard.press(1, 0x04, 0);
    reports.clear();
    keyboard.reset();
    keyboard.reset();
    expect(reports, [
      [0, 0, 0, 0, 0, 0, 0, 0],
    ]);
  });

  test('combo names', () {
    expect(comboName(0x03, 0x1D), 'Ctrl+Shift+Z');
    expect(comboName(0, 0x2F), '[');
  });
}
