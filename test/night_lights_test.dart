import 'package:flame_3d/game.dart';
import 'package:moscow_gta/game/moscow_game.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MoscowGame.nearestLamps', () {
    test('возвращает ближайшие точки к фокусу', () {
      final List<Vector3> lamps = <Vector3>[
        Vector3(8, 3, 0),
        Vector3(10, 3, 10),
        Vector3(1, 3, 1), // рядом с фокусом (d²=2)
        Vector3(5, 3, 5),
        Vector3(-2, 3, 0), // второй по близости (d²=4)
      ];

      final List<Vector3> result = MoscowGame.nearestLamps(
        lamps,
        Vector3(0, 0, 0),
        2,
      );

      expect(result, hasLength(2));
      // Ближайшие к (0,0,0): (1,3,1) и (-2,3,0) — порядок по расстоянию.
      expect(result[0].x, 1);
      expect(result[0].z, 1);
      expect(result[1].x, -2);
    });

    test('если фонарей меньше лимита — возвращает все', () {
      final List<Vector3> lamps = <Vector3>[
        Vector3(1, 3, 1),
        Vector3(2, 3, 2),
      ];

      final List<Vector3> result = MoscowGame.nearestLamps(
        lamps,
        Vector3.zero(),
        6,
      );

      expect(result, hasLength(2));
    });

    test('исходный список не мутируется', () {
      final List<Vector3> lamps = <Vector3>[
        Vector3(5, 3, 5),
        Vector3(1, 3, 1),
      ];

      MoscowGame.nearestLamps(lamps, Vector3.zero(), 1);

      expect(lamps[0].x, 5); // порядок не изменился
    });

    test('пустой список — пустой результат', () {
      expect(MoscowGame.nearestLamps(<Vector3>[], Vector3.zero(), 6), isEmpty);
    });
  });
}