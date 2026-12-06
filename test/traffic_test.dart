import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/resources.dart';
import 'package:moscow_gta/game/entities/car.dart';
import 'package:moscow_gta/game/entities/car_models.dart';
import 'package:moscow_gta/game/systems/traffic_system.dart';
import 'package:moscow_gta/game/world/city_map.dart';
import 'package:flutter_test/flutter_test.dart';

// Headless-прогон трафика: создаём 8 машин (с заглушкой кузова — рендер не
// нужен), расставляем по кольцам как в игре и прокручиваем ИИ. Ловит
// регрессии «машины стоят на старте» (наложение точек старта, заторы).
void main() {
  Car dummyCar(int modelIndex) => Car(
    model: carModels[modelIndex % carModels.length],
    bodyModel: Model.simple(
      mesh: CuboidMesh(size: Vector3(1, 1, 1), material: SpatialMaterial()),
    ),
  );

  group('TrafficSystem (headless)', () {
    test('все машины трафика уезжают со старта за 30 секунд', () {
      final CityMap city = CityMap.generate();
      final List<Car> cars = <Car>[
        for (var i = 0; i < 8; i++) dummyCar(i),
      ];
      final TrafficSystem traffic = TrafficSystem(cars: cars);
      // Расстановка как в MoscowGame._createCars.
      traffic.placeCar(cars[0], 0, 0);
      traffic.placeCar(cars[1], 0, 4);
      traffic.placeCar(cars[2], 1, 2);
      traffic.placeCar(cars[3], 1, 6);
      traffic.placeCar(cars[4], 2, 0);
      traffic.placeCar(cars[5], 2, 4);
      traffic.placeCar(cars[6], 3, 2);
      traffic.placeCar(cars[7], 3, 4);

      final List<Vector3> starts = <Vector3>[
        for (final Car car in cars) car.position.clone(),
      ];

      // 30 секунд по 1/60 с.
      for (var i = 0; i < 1800; i++) {
        traffic.update(1 / 60, cars, city);
      }

      // Каждая машина уехала со старта (ловит регрессию «стоят на старте»:
      // наложение точек старта, вырожденное отбрасывание, затор).
      for (var i = 0; i < cars.length; i++) {
        final double dx = cars[i].position.x - starts[i].x;
        final double dz = cars[i].position.z - starts[i].z;
        expect(
          sqrt(dx * dx + dz * dz),
          greaterThan(5),
          reason: 'машина $i не тронулась со старта',
        );
      }
    });

    test('машины не выезжают за границы карты и не втыкаются в здания', () {
      final CityMap city = CityMap.generate();
      final List<Car> cars = <Car>[
        for (var i = 0; i < 8; i++) dummyCar(i),
      ];
      final TrafficSystem traffic = TrafficSystem(cars: cars);
      traffic.placeCar(cars[0], 0, 0);
      traffic.placeCar(cars[1], 0, 4);
      traffic.placeCar(cars[2], 1, 2);
      traffic.placeCar(cars[3], 1, 6);
      traffic.placeCar(cars[4], 2, 0);
      traffic.placeCar(cars[5], 2, 4);
      traffic.placeCar(cars[6], 3, 2);
      traffic.placeCar(cars[7], 3, 4);

      for (var i = 0; i < 1800; i++) {
        traffic.update(1 / 60, cars, city);
        for (final Car car in cars) {
          expect(car.position.x, inInclusiveRange(city.minX, city.maxX));
          expect(car.position.z, inInclusiveRange(city.minZ, city.maxZ));
          // В зданиях машин быть не должно (радиус 1.6).
          for (final box in city.collisionBoxes) {
            final double cx = car.position.x.clamp(box.minX, box.maxX);
            final double cz = car.position.z.clamp(box.minZ, box.maxZ);
            final double dx = car.position.x - cx;
            final double dz = car.position.z - cz;
            expect(
              dx * dx + dz * dz,
              greaterThanOrEqualTo((Car.radius * 0.9) * (Car.radius * 0.9)),
              reason: 'машина внутри здания',
            );
          }
        }
      }
    });
  });
}