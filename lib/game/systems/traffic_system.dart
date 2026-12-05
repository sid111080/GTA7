import 'dart:math';

import 'package:flame_3d/game.dart';

import '../entities/car.dart';
import '../world/city_map.dart';

/// ИИ трафика: машины едут по кольцевым маршрутам вдоль улиц и останавливаются
/// перед другой машиной впереди (простой raycast «смотри на [lookAhead] метров
/// вперёд по полосе»).
///
/// Трафик управляет только машинами с [Car.aiControlled] = true. Когда игрок
/// садится за руль, флаг сбрасывается и машина переходит под управление игрока.
class TrafficSystem {
  TrafficSystem({required this.cars});

  /// Машины, управляемые трафиком.
  final List<Car> cars;

  /// Радиус «дошёл до точки маршрута», м.
  static const double _arriveRadius = 3.0;

  /// Дальность «радиационного» луча вперёд, м.
  static const double lookAhead = 12.0;

  /// Ширина полосы для проверки «впереди в нашей полосе», м.
  static const double _laneWidth = 2.2;

  /// Смещение в правую полосу от центра улицы, м.
  static const double _laneOffset = 1.2;

  /// Целевая скорость трафика, м/с (ниже максимальной скорости машины).
  static const double _targetSpeed = 8.0;

  /// Кольцевые маршруты: списки точек (x, z) вдоль центров улиц. Сетка улиц
  /// симметрична, поэтому кольца строятся по центрам дорог из [CityMap].
  static final List<List<Vector2>> routes = <List<Vector2>>[
    // Кольцо вокруг центральных кварталов (улицы x=±26, z=±26).
    <Vector2>[
      Vector2(-26, -26),
      Vector2(26, -26),
      Vector2(26, 26),
      Vector2(-26, 26),
    ],
    // Внешнее кольцо (краевые улицы x=±52, z=±52).
    <Vector2>[
      Vector2(-52, -52),
      Vector2(52, -52),
      Vector2(52, 52),
      Vector2(-52, 52),
    ],
  ];

  /// Ставит машину на маршрут [routeIndex], начиная с точки [waypointIndex],
  /// разворачивая её по направлению к следующей точке.
  void placeCar(Car car, int routeIndex, int waypointIndex) {
    car.aiControlled = true;
    car.routeIndex = routeIndex;
    car.waypointIndex = waypointIndex;
    final List<Vector2> route = routes[routeIndex];
    final Vector2 wp = route[waypointIndex];
    car.position.setValues(wp.x, 0, wp.y);
    final Vector2 next = route[(waypointIndex + 1) % route.length];
    car.heading = atan2(next.x - wp.x, next.y - wp.y);
    car.speed = 0;
    car.throttle = 0;
    car.steer = 0;
  }

  /// Кадр ИИ: обновляет все машины трафика. [allCars] — весь список машин для
  /// коллизий и raycast, [city] — здания и границы.
  void update(double dt, List<Car> allCars, CityMap city) {
    for (final Car car in cars) {
      if (!car.aiControlled) {
        continue;
      }
      _drive(car, dt, allCars, city);
    }
  }

  void _drive(Car car, double dt, List<Car> allCars, CityMap city) {
    final List<Vector2> route = routes[car.routeIndex % routes.length];
    final Vector2 target = route[car.waypointIndex % route.length];

    final double dx = target.x - car.position.x;
    final double dz = target.y - car.position.z;
    final double distSq = dx * dx + dz * dz;

    // Дошли до точки — переходим к следующей и пропускаем этот кадр.
    if (distSq < _arriveRadius * _arriveRadius) {
      car.waypointIndex = (car.waypointIndex + 1) % route.length;
      return;
    }

    // Направление на цель (нормированное) и правая полоса.
    final double invDist = 1.0 / sqrt(distSq);
    final double dirX = dx * invDist;
    final double dirZ = dz * invDist;
    // «Право» в плоскости XZ = forward × up = (-dirZ, dirX).
    final double aimX = target.x - dirZ * _laneOffset;
    final double aimZ = target.y + dirX * _laneOffset;

    // Руль к смещённой цели.
    final double desired = atan2(aimX - car.position.x, aimZ - car.position.z);
    final double angleDiff = _normalizeAngle(desired - car.heading);
    car.steer = (angleDiff * 1.6).clamp(-1.0, 1.0);

    // Газ: держим целевую скорость, притормаживаем перед крутым поворотом.
    double throttle = 1.0;
    if (angleDiff.abs() > 0.6) {
      throttle = 0.25;
    }
    if (car.speed > _targetSpeed) {
      throttle = min(throttle, 0.0);
    }

    // Raycast: стоп (или тормоз) перед машиной впереди в нашей полосе.
    if (_blockedAhead(car, allCars)) {
      throttle = car.speed > 0.5 ? -1.0 : 0.0;
    }

    car.throttle = throttle;
    car.step(dt, city, allCars);
  }

  /// Есть ли в пределах [lookAhead] другая машина в нашей полосе движения.
  bool _blockedAhead(Car car, List<Car> allCars) {
    final double fx = sin(car.heading);
    final double fz = cos(car.heading);
    for (final Car other in allCars) {
      if (other == car) {
        continue;
      }
      final double dx = other.position.x - car.position.x;
      final double dz = other.position.z - car.position.z;
      // Проекция на направление «морды»: больше 0 — машина впереди.
      final double proj = dx * fx + dz * fz;
      if (proj <= 0 || proj >= lookAhead) {
        continue;
      }
      // Боковое смещение (|векторное произведение| в 2D).
      final double lateral = (dx * fz - dz * fx).abs();
      if (lateral < _laneWidth) {
        return true;
      }
    }
    return false;
  }

  /// Приводит угол к диапазону [-pi, pi].
  double _normalizeAngle(double a) {
    while (a > pi) {
      a -= 2 * pi;
    }
    while (a < -pi) {
      a += 2 * pi;
    }
    return a;
  }
}