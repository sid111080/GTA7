import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../world/city_map.dart';
import '../world/facade.dart' show srgbToLinear;
import 'car_models.dart';

// ---------------------------------------------------------------------------
// Общие материалы и меши. Колёса, колпаки и тень одинаковы у всех машин,
// поэтому создаются по одному разу и переиспользуются. Кузов — отдельная
// загруженная 3D-модель (см. tool/gen_car_models.dart).
// ---------------------------------------------------------------------------

// ВАЖНО: шейдер flame_3d в конце применяет гамма-коррекцию pow(c, 1/2.2),
// поэтому albedo задаётся в ЛИНЕЙНОМ пространстве (sRGB^2.2) — иначе цвета
// выводятся washed-out серыми. Значения ниже = (sRGB-цель)^2.2.

final SpatialMaterial _wheelMaterial = SpatialMaterial(
  albedoColor: const Color(0xFF050505), // тёмная резина (#0D0D0D на экране)
  metallic: 0.0,
  roughness: 0.9,
);

final CylinderMesh _wheelMesh = CylinderMesh(
  radius: 0.35,
  height: 0.25,
  segments: 12,
  material: _wheelMaterial,
);

/// Хромированный колпак: плоский цилиндр на наружной грани колеса.
final SpatialMaterial _hubcapMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFFCBD0D6)),
  metallic: 0.6,
  roughness: 0.3,
);

final CylinderMesh _hubcapMesh = CylinderMesh(
  radius: 0.18,
  height: 0.06,
  segments: 12,
  material: _hubcapMaterial,
);

/// Базовая ориентация колеса: цилиндр (ось Y) повёрнут на 90° вокруг Z, чтобы
/// ось стала осью X — получилась «ось колеса». Transform3D копирует поворот
/// через setFrom, поэтому один общий кватернион безопасен для всех колёс.
final Quaternion _wheelOrient = Quaternion.axisAngle(Vector3(0, 0, 1), pi / 2);

/// Кинематическая машина: загруженный кузов-модель ([ModelComponent]) +
/// вращающиеся колёса с колпаками + тень.
///
/// Модель движения arcade-типа: знаковая [speed] (плюс — вперёд, минус —
/// реверс) и угол [heading]. Управление задают поля [throttle] и [steer],
/// которые выставляет контроллер (игрок или трафик) перед [step]. Коллизии —
/// по кругам в плоскости XZ против зданий и других машин.
class Car extends Component3D {
  /// Фабрика собирает кузов-модель, колёса, колпаки и тень.
  factory Car({
    required CarModelSpec model,
    required Model bodyModel,
    Vector3? position,
    double heading = 0,
  }) {
    // Колёса: общий меш, разные позиции. У моделей с [CarModelSpec.ownWheels]
    // колёса уже есть в самой модели — игровые не добавляются.
    final wheels = <MeshComponent>[
      if (!model.ownWheels)
        for (final Vector3 wp in model.wheelPositions)
          MeshComponent(
            mesh: _wheelMesh,
            position: wp,
            rotation: _wheelOrient,
          ),
    ];

    final visuals = <Component3D>[
      // Кузов: настоящая 3D-модель (лофтинг-меш со стёклами и хромом).
      ModelComponent(model: bodyModel),
      ...wheels,
      // Колпаки: хромированные диски на наружной грани каждого колеса.
      if (!model.ownWheels)
        for (final Vector3 wp in model.wheelPositions)
          MeshComponent(
            mesh: _hubcapMesh,
            position: Vector3(wp.x + (wp.x > 0 ? 0.13 : -0.13), wp.y, wp.z),
            rotation: _wheelOrient,
          ),
      // Тени-плиты под машинами убраны по просьбе игрока: смотрелось плохо.
    ];

    // Волга: ноды wheel_* в GLB кузова; ось запалена в translation ноды.
    // Вращаем transform ноды каждый кадр (тот же путь, что у анимаций).
    final modelWheelNodes = <(ModelNode, Vector3)>[];
    for (final n in bodyModel.nodes.values) {
      if ((n.name ?? '').startsWith('wheel')) {
        modelWheelNodes.add((n, n.transform.getTranslation()));
      }
    }

    return Car._(
      model: model,
      wheels: wheels,
      visuals: visuals,
      modelWheelNodes: modelWheelNodes,
      position: position,
      heading: heading,
    );
  }

  Car._({
    required this.model,
    required this.wheels,
    required List<Component3D> visuals,
    this.modelWheelNodes = const <(ModelNode, Vector3)>[],
    Vector3? position,
    this.heading = 0,
  })  : _visuals = visuals,
        super(position: position ?? Vector3.zero(), children: visuals);

  /// Визуальные части (кузов + колёса + колпаки): хранятся, чтобы
  /// [setHidden] мог убирать их из дерева и возвращать обратно.
  final List<Component3D> _visuals;

  bool _hidden = false;

  /// Скрыть/показать визуал машины (дистанционное отсечение 15 дек 2026
  /// для слабых GPU): части убираются из дерева и запоминаются, при
  /// показе возвращаются обратно. Тень отдельная — не участвует.
  void setHidden(bool hidden) {
    if (hidden == _hidden) {
      return;
    }
    _hidden = hidden;
    if (hidden) {
      for (final part in _visuals) {
        part.removeFromParent();
      }
    } else {
      for (final part in _visuals) {
        add(part);
      }
    }
  }

  /// Ноды wheel_* из GLB кузова + переводы осей (Волга, 14 дек 2026):
  /// каждый кадр transform = T(ось) × rotateY(угол поворота) × rotateX(spin).
  /// Угол поворота — только у ПЕРЕДНИХ колёс (перевод оси z > 0, морда в +Z).
  final List<(ModelNode, Vector3)> modelWheelNodes;

  /// Модель машины (форма кузова, цвета, название).
  final CarModelSpec model;

  /// Колёса для вращения по скорости.
  final List<MeshComponent> wheels;

  /// Ориентация (угол вокруг Y). 0 — «морда» смотрит в +Z.
  double heading;

  /// Текущая скорость, м/с. Знаковая: плюс — вперёд, минус — реверс.
  double speed = 0;

  /// Управление газом/тормозом/реверсом, [-1..1]. Выставляется контроллером
  /// (игрок или трафик) перед вызовом [step].
  double throttle = 0;

  /// Угол руля, [-1..1]. Выставляется контроллером перед [step].
  double steer = 0;

  /// Управляется ли машиной ИИ трафика. Когда игрок садится за руль, сбрасывается
  /// в false.
  bool aiControlled = false;

  /// Индекс маршрута и текущей точки маршрута — для трафика.
  int routeIndex = 0;
  int waypointIndex = 0;

  /// Накопленный угол прокрутки колёс (анимация вращения).
  double _wheelSpin = 0;

  /// Скорость отбрасывания после столкновения с другой машиной (м/с,
  /// гаснет трением в [_applyKnockback]).
  final Vector3 _knockback = Vector3.zero();

  // Параметры кинематики (подобраны под масштаб квартала ~110 м).
  static const double maxSpeed = 12; // м/с вперёд
  static const double maxReverse = 4; // м/с назад
  static const double accel = 9; // ускорение, м/с²
  static const double brakeDecel = 16; // замедление тормозом, м/с²
  static const double friction = 5; // затухание без газа, м/с²
  static const double turnRate = 2.4; // скорость поворота, рад/с
  static const double radius = 1.6; // радиус коллизии
  static const double _deadzone = 0.05;
  static const double _wheelRadius = 0.35;

  /// Базовый импульс отбрасывания при столкновении, м/с.
  static const double _knockbackImpulse = 2.5;

  /// Трение отбрасывания (скорость гасения, 1/с).
  static const double _knockbackFriction = 5.0;

  /// Доля скорости, остающаяся после столкновения с машиной.
  static const double _collisionSpeedLoss = 0.4;

  /// Сбросить управление и остановить машину (при высадке игрока).
  void stop() {
    throttle = 0;
    steer = 0;
    speed = 0;
  }

  /// Один шаг физики с текущими [throttle]/[steer]. [city] — источник зданий и
  /// границ, [others] — все машины для столкновений между собой.
  void step(double dt, CityMap city, List<Car> others) {
    _applyDriving(dt);
    _applyKnockback(dt, city);
    _applyMovement(dt, city, others);
    _updateVisuals(dt);
  }

  /// Отбрасывание после столкновения с другой машиной: скорость гаснет
  /// трением, машина сдвигается в сторону от удара (здания не учитываются —
  /// отбрасывание не должно втыкаться в стену).
  void _applyKnockback(double dt, CityMap city) {
    if (_knockback.length2 < 0.01) {
      return;
    }
    double nextX = position.x + _knockback.x * dt;
    double nextZ = position.z + _knockback.z * dt;
    nextX = nextX.clamp(city.minX + radius, city.maxX - radius);
    nextZ = nextZ.clamp(city.minZ + radius, city.maxZ - radius);
    if (!_collidesBuildings(nextX, nextZ, city)) {
      position.x = nextX;
      position.z = nextZ;
    }
    final double decay = max(0.0, 1.0 - _knockbackFriction * dt);
    _knockback.scale(decay);
  }

  void _applyDriving(double dt) {
    if (throttle > _deadzone) {
      speed += accel * throttle * dt;
    } else if (throttle < -_deadzone) {
      if (speed > 0.5) {
        // Торможение: «газ задом» гасит положительную скорость.
        speed += brakeDecel * throttle * dt;
        if (speed < 0) {
          speed = 0;
        }
      } else {
        // Реверс.
        speed += accel * throttle * dt;
      }
    } else {
      // Без газа трение плавно гасит скорость.
      if (speed > 0) {
        speed = max(0, speed - friction * dt);
      } else if (speed < 0) {
        speed = min(0, speed + friction * dt);
      }
    }
    speed = speed.clamp(-maxReverse, maxSpeed);

    // Поворот только в движении и тем сильнее, чем выше скорость. Знак минус:
    // при «право» (steer > 0) heading уменьшается, чтобы машина доворачивала
    // в свою правую сторону.
    if (speed.abs() > 0.3 && steer.abs() > _deadzone) {
      final double turnEffect = min(1.0, speed.abs() / 4.0);
      final double dir = speed >= 0 ? 1.0 : -1.0;
      heading -= steer * turnRate * dt * turnEffect * dir;
    }
  }

  void _applyMovement(double dt, CityMap city, List<Car> others) {
    final double forwardX = sin(heading);
    final double forwardZ = cos(heading);
    double nextX = position.x + forwardX * speed * dt;
    double nextZ = position.z + forwardZ * speed * dt;

    // Границы карты.
    nextX = nextX.clamp(city.minX + radius, city.maxX - radius);
    nextZ = nextZ.clamp(city.minZ + radius, city.maxZ - radius);

    // Здания — жёсткая остановка.
    if (_collidesBuildings(nextX, nextZ, city)) {
      speed = 0;
      return;
    }
    // Другая машина — отбрасывание в сторону от удара (движение в этом
    // кадре отменяется; на следующем кадре машину сдвинет отбрасывание).
    final Car? hit = _carAt(nextX, nextZ, others);
    if (hit != null) {
      _applyCarKnockback(hit);
      return;
    }
    position.x = nextX;
    position.z = nextZ;
  }

  /// Столкновение с машиной: импульс от себя от другой машины (симметрично —
  /// вторая машина отбросит себя своим шагом) и потеря части скорости.
  void _applyCarKnockback(Car other) {
    double dx = position.x - other.position.x;
    double dz = position.z - other.position.z;
    double len = sqrt(dx * dx + dz * dz);
    if (len < 0.5) {
      // Машины почти совпадают по позиции (наложение на старте) — направление
      // «от другой» вырождено в ноль; отбрасываем вдоль своей «морды»,
      // чтобы разорвать наложение.
      dx = sin(heading);
      dz = cos(heading);
      len = 1;
    } else {
      dx /= len;
      dz /= len;
    }
    // Импульс тем сильнее, чем быстрее мы ехали.
    final double push = _knockbackImpulse + speed.abs() * 0.4;
    _knockback.setValues(dx * push, 0, dz * push);
    speed *= _collisionSpeedLoss;
  }

  /// Пересекается ли круг машины радиуса [radius] с любым зданием карты.
  bool _collidesBuildings(double x, double z, CityMap city) {
    for (final CollisionBox box in city.collisionBoxes) {
      if (box.overlaps(x, z, radius)) {
        return true;
      }
    }
    return false;
  }

  /// Первая машина, пересекающаяся с кругом в ([x], [z]), или null.
  Car? _carAt(double x, double z, List<Car> others) {
    final double minDist = radius + Car.radius;
    final double minDistSq = minDist * minDist;
    for (final Car other in others) {
      if (other == this) {
        continue;
      }
      final double dx = other.position.x - x;
      final double dz = other.position.z - z;
      if (dx * dx + dz * dz < minDistSq) {
        return other;
      }
    }
    return null;
  }

  /// Максимальный ВИЗУАЛЬНЫЙ угол поворота передних колёс, рад (~26°).
  static const double _maxSteerVisual = 0.45;

  /// Сглаженный визуальный угол поворота колёс (догоняет за [steer]).
  double _steerVisual = 0;

  void _updateVisuals(double dt) {
    // Разворачиваем машину по heading.
    rotation.setAxisAngle(Vector3(0, 1, 0), heading);

    // Прокрутка колёс пропорциональна скорости. Один общий кватернион на машину.
    _wheelSpin += (speed / _wheelRadius) * dt;
    final Quaternion combined =
        Quaternion.axisAngle(Vector3(1, 0, 0), _wheelSpin) * _wheelOrient;
    for (final MeshComponent wheel in wheels) {
      wheel.rotation.setFrom(combined);
    }

    // Угол поворота колёс: знак согласован с физикой — steer > 0 («право»)
    // уменьшает heading, морда доворачивает в -X, значит и колёса смотрят
    // в -X: rotateY ОТРИЦАТЕЛЬНЫЙ при steer > 0. Сглаживание — чтобы
    // колёса не дёргались от джойстика.
    final double steerTarget = steer * _maxSteerVisual;
    _steerVisual += (steerTarget - _steerVisual) * min(1.0, dt * 12.0);

    // Колёса-модели (ноды wheel_*): transform = перевод оси × rotateY(угол)
    // × rotateX(прокрутка). Угол — только у передних колёс (з > 0).
    // processNode читает transform каждый кадр — как у скелетных анимаций.
    for (final (node, axle) in modelWheelNodes) {
      node.transform
        ..setIdentity()
        ..setTranslation(axle);
      if (axle.z > 0) {
        node.transform.rotateY(-_steerVisual);
      }
      node.transform.rotateX(_wheelSpin);
    }
  }
}