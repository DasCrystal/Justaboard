import 'package:flutter_test/flutter_test.dart';
import 'package:justaboard/services/layout.dart';

void main() {
  test('default profiles fit their grid', () {
    for (final p in defaultProfiles()) {
      for (final t in p.tiles) {
        expect(p.fits(t), isTrue, reason: '${p.name} ${t.label}');
      }
    }
  });

  test('tiles may not overlap or leave the grid', () {
    final p = Profile('p', columns: 4)..add(w: 2, h: 2);
    expect(p.fits(Tile(x: 1, y: 1)), isFalse);
    expect(p.fits(Tile(x: 2, y: 0, w: 2, h: 3)), isTrue);
    expect(p.fits(Tile(x: 3, y: 0, w: 2)), isFalse);
    expect(p.fits(Tile(x: 0, y: 2, w: 4)), isFalse); // wider than 3 units
    expect(p.freeSpot(2, 1), (2, 0));
  });

  test('configs survive a JSON round trip, dropping overlapping tiles', () {
    final c = PanelConfig(touchpad: false, performance: true);
    c.profiles[0].tiles.add(c.profiles[0].tiles.first.copy());
    final copy = PanelConfig.decode(c.encode())!;
    expect(copy.touchpad, isFalse);
    expect(copy.performance, isTrue);
    expect(copy.profiles[0].tiles.length, c.profiles[0].tiles.length - 1);
    expect(copy.profiles[1].toJson(), c.profiles[1].toJson());
    expect(PanelConfig.decode('not json'), isNull);
  });
}
