import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../world/city_map.dart';
import 'car_models.dart';

// ---------------------------------------------------------------------------
// Общие материалы и меши. Колёса и тень одинаковы у всех машин, поэтому
// создаются по одному разу и переиспользуются. Детали кузова индивидуальны
// (разные размеры/цвета у моделей), но материалы кэшируются по цвету.
// ---------------------------------------------------------------------------

final SpatialMaterial _wheelMaterial = SpatialMaterial(
  albedoColor: const Color(0xFF1A1A1A),
  metallic: 0.0,
  roughness: 0.9,
);

final UnlitMaterial _carShadowMaterial = UnlitMaterial(
  albedoColor: const Color(0xFF1E1E1E),
);

/// Эмиссивный материал подсветки: подменяется у деталей кузова, когда игрок
/// подошёл вплотную. UnlitMaterial не зависит от освещения и ярко светится.
final UnlitMaterial highlightMaterial = UnlitMaterial(
  albedoColor: const Color(0xFFFFD54A), // золотистое свечение
);

final CylinderMesh _wheelMesh = CylinderMesh(
  radius: 0.35,
  height: 0.25,
  segments: 12,
  material: _wheelMaterial,
);

/// Базовая ориентация колеса: цилиндр (ось Y) повёрнут на 90° вокруг Z, чтобы
/// ось стала осью X — получилась «ось колеса». Transform3D копирует поворот
/// через setFrom, поэтому один общий кватернион безопасен для всех колёс.
final Quaternion _wheelOrient = Quaternion.axisAngle(Vector3(0, 0, 1), pi / 2);

/// Кэш материалов кузова по цвету: одинаковые цвета у разных машин переиспользуют
/// один материал. Подсветка меняет материал у поверхности меша, а не у объекта
/// материала, поэтому общий кэш не мешает независимой подсветке.
final Map<Color, SpatialMaterial> _materialByColor =
    <Color, SpatialMaterial>{};

SpatialMaterial _materialFor(Color color) => _materialByColor.putIfAbsent(
  color,
  () => SpatialMaterial(albedoColor: color, metallic: 0.3, roughness: 0.5),
);

/// Деталь кузова: её меш и исходный материал (чтобы вернуть после подсветки).
class CarBodyPart {
  CarBodyPart(this.mesh, this.material);

  final CuboidMesh mesh;
  final Material material;
}

/// Кинематическая машина, собранная по описанию [CarModelSpec]: бокс-детали
/// кузова, четыре колеса и тень.
///
/// Модель движения arcade-типа: знаковая [speed] (плюс — вперёд, минус —
/// реверс) и угол [heading]. Управление задают поля [throttle] и [steer],
/// которые выставляет контроллер (игрок или трафик) перед [step]. Коллизии —
/// по кругам в плоскости XZ против зданий и других машин.
class Car extends Component3D {
  /// Фабрика собирает меши деталей кузова, колёса и тень из модели и сохраняет
  /// ссылки: колёса — для вращения, детали кузова — для подсветки.
  factory Car({
    required CarModelSpec model,
    Vector3? position,
    double heading = 0,
  }) {
    final bodyParts = <CarBodyPart>[];
    final visuals = <MeshComponent>[];

    // Детали кузова: у каждой свой меш с материалом её цвета.
    for (final part in model.bodyParts) {
      final material = _materialFor(part.color);
      final mesh = CuboidMesh(size: part.size, material: material);
      bodyParts.add(CarBodyPart(mesh, material));
      visuals.add(MeshComponent(mesh: mesh, position: part.position));
    }

    // Колёса: общий меш, разные позиции.
    final wheels = <MeshComponent>[];
    for (final wp in model.wheelPositions) {
      wheels.add(
        MeshComponent(mesh: _wheelMesh, position: wp, rotation: _wheelOrient),
      );
    }
    visuals.addAll(wheels);

    // Тень-плита под машиной.
    visuals.add(
      MeshComponent(
        mesh: CuboidMesh(size: model.shadowSize, material: _carShadowMaterial),
        position: Vector3(0, 0.02, 0),
      ),
    );

    return Car._(
      model: model,
      bodyParts: bodyParts,
      wheels: wheels,
      visuals: visuals,
      position: position,
      heading: heading,
    );
  }

  Car._({
    required this.model,
    required this.bodyParts,
    required this.wheels,
    required List<MeshComponent> visuals,
    Vector3? position,
    this.heading = 0,
  }) : super(position: position ?? Vector3.zero(), children: visuals);

  /// Модель машины (форма кузова, цвета, название).
  final CarModelSpec model;

  /// Детали кузова — для независимой подсветки.
  final List<CarBodyPart> bodyParts;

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

  bool _highlighted = false;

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

  /// Включить/выключить эмиссивную подсветку всех деталей кузова.
  void setHighlighted(bool highlighted) {
    if (highlighted == _highlighted) {
      return;
    }
    _highlighted = highlighted;
    // У каждого меша кузова одна поверхность; меняем её материал на лету —
    // drawSurface читает material каждый кадр, поэтому подмена вступает в силу
    // сразу. Возврат — к исходному материалу детали.
    for (final part in bodyParts) {
      part.mesh.surfaces.first.material = highlighted
          ? highlightMaterial
          : part.material;
    }
  }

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
    _applyMovement(dt, city, others);
    _updateVisuals(dt);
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
    // при «право» (steer > 0) heading должен уменьшаться, чтобы машина
    // доворачивала в свою правую сторону (иначе руль инвертирован).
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

    if (!_collides(nextX, nextZ, city, others)) {
      position.x = nextX;
      position.z = nextZ;
    } else {
      // Удар о препятствие — гасим скорость (машина останавливается).
      speed = 0;
    }
  }

  bool _collides(double x, double z, CityMap city, List<Car> others) {
    // Здания.
    for (final CollisionBox box in city.collisionBoxes) {
      if (box.overlaps(x, z, radius)) {
        return true;
      }
    }
    // Другие машины (круг–круг).
    final double minDist = radius + Car.radius;
    final double minDistSq = minDist * minDist;
    for (final Car other in others) {
      if (other == this) {
        continue;
      }
      final double dx = other.position.x - x;
      final double dz = other.position.z - z;
      if (dx * dx + dz * dz < minDistSq) {
        return true;
      }
    }
    return false;
  }

  void _updateVisuals(double dt) {
    // Разворачиваем машину по heading.
    rotation.setAxisAngle(Vector3(0, 1, 0), heading);

    // Прокрутка колёс пропорциональна скорости. Считаем один общий кватернион
    // на машину (все колёса крутятся одинаково) и применяем ко всем четырём.
    _wheelSpin += (speed / _wheelRadius) * dt;
    final Quaternion combined =
        Quaternion.axisAngle(Vector3(1, 0, 0), _wheelSpin) * _wheelOrient;
    for (final MeshComponent wheel in wheels) {
      wheel.rotation.setFrom(combined);
    }
  }
}