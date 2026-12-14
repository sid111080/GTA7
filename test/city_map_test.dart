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

      expect(a.buildings.length, b.buildings.length);
      expect(a.props.length, b.props.length);
      for (var i = 0; i < a.buildings.length; i++) {
        expect(a.buildings[i].x, b.buildings[i].x);
        expect(a.buildings[i].height, b.buildings[i].height);
        expect(a.buildings[i].colorIndex, b.buildings[i].colorIndex);
      }
    });

    test('здания и пропы остаются в границах карты', () {
      final city = CityMap.generate(seed: 1);

      for (final b in city.buildings) {
        expect(b.x, greaterThanOrEqualTo(city.minX));
        expect(b.x, lessThanOrEqualTo(city.maxX));
        expect(b.z, greaterThanOrEqualTo(city.minZ));
        expect(b.z, lessThanOrEqualTo(city.maxZ));
        // Этажность: сталинки 5–8, хрущёвки 4–6; высота = этажи * 3.
        expect(b.floors, inInclusiveRange(4, 8));
        expect(b.height, b.floors * CityMap.floorHeight);
        // Стиль согласован с этажностью.
        switch (b.style) {
          case BuildingStyle.stalinka:
            expect(b.floors, inInclusiveRange(5, 8));
          case BuildingStyle.khrushchyovka:
            expect(b.floors, inInclusiveRange(4, 6));
        }
      }
      for (final p in city.props) {
        expect(p.x, greaterThanOrEqualTo(city.minX));
        expect(p.x, lessThanOrEqualTo(city.maxX));
      }
    });

    test('по одному коллизионному боксу на здание плюс футпринт башни', () {
      final city = CityMap.generate(seed: 3);
      // С 13 дек в центре карты Сталинская высотка: её футпринт
      // towerCollision добавляется к боксам зданий в generate().
      expect(
        city.collisionBoxes,
        hasLength(city.buildings.length + CityMap.towerCollision.length),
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