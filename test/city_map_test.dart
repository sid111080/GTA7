import 'package:moscow_gta/game/world/city_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CityMap', () {
    test('генерирует корректные границы и сетку', () {
      final city = CityMap.generate(seed: 7);

      // Сетка 4×4: сторона = 4*20 + 5*6 = 110 метров, центр в нуле.
      expect(city.minX, -55);
      expect(city.maxX, 55);
      expect(city.minZ, -55);
      expect(city.maxZ, 55);

      // 5 улиц и 4 квартала на каждую ось.
      expect(city.roadCenters, hasLength(5));
      expect(city.blockCenters, hasLength(4));
    });

    test('детерминирован при одном зерне', () {
      final a = CityMap.generate(seed: 42);
      final b = CityMap.generate(seed: 42);

      expect(a.houseSpecs.length, b.houseSpecs.length);
      expect(a.props.length, b.props.length);
      for (var i = 0; i < a.houseSpecs.length; i++) {
        expect(a.houseSpecs[i].x, b.houseSpecs[i].x);
        expect(a.houseSpecs[i].kind, b.houseSpecs[i].kind);
        expect(a.houseSpecs[i].yaw, b.houseSpecs[i].yaw);
      }
    });

    test('дома и пропы остаются в границах карты', () {
      final city = CityMap.generate(seed: 1);

      for (final h in city.houseSpecs) {
        expect(h.x, greaterThanOrEqualTo(city.minX));
        expect(h.x, lessThanOrEqualTo(city.maxX));
        expect(h.z, greaterThanOrEqualTo(city.minZ));
        expect(h.z, lessThanOrEqualTo(city.maxZ));
        expect(h.kind, inInclusiveRange(0, 2));
      }
      for (final p in city.props) {
        expect(p.x, greaterThanOrEqualTo(city.minX));
        expect(p.x, lessThanOrEqualTo(city.maxX));
      }
    });

    test('по одному коллизионному боксу на дом', () {
      final city = CityMap.generate(seed: 3);
      // С 19 дек 2026 коллизии — только футпринты домов house1..3.
      expect(
        city.collisionBoxes,
        hasLength(city.houseSpecs.length),
      );
    });
  });

  group('CollisionBox', () {
    test('overlaps detects circle-box intersection', () {
      const box = CollisionBox(0, 10, 0, 10);

      // Центр внутри.
      expect(box.overlaps(5, 5, 0.35), isTrue);
      // Круг упирается в границу.
      expect(box.overlaps(-0.2, 5, 0.35), isTrue);
      // Круг целиком снаружи.
      expect(box.overlaps(20, 5, 0.35), isFalse);
      // По диагонали далеко.
      expect(box.overlaps(-5, -5, 0.35), isFalse);
    });
  });
}