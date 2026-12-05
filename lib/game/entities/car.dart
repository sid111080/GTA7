import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../world/city_map.dart';

// ---------------------------------------------------------------------------
// Общие материалы и меши деталей машины. Кабина, колёса и тень одинаковы у
// всех машин, поэтому создаются по одному разу и переиспользуются. Индивидуальны
// только меш и материал кузова — они свои у каждой машины, чтобы её можно было
// подсветить независимо от остальных.
// ---------------------------------------------------------------------------

final SpatialMaterial _cabinMaterial = SpatialMaterial(
  albedoColor: const Color(0xFF2A2A32), // тёмное «стекло» кабины
  metallic: 0.6,
  roughness: 0.3,
);

final SpatialMaterial _wheelMaterial = SpatialMaterial(
  albedoColor: const Color(0xFF1A1A1A),
  metallic: 0.0,
  roughness: 0.9,
);

final UnlitMaterial _carShadowMaterial = UnlitMaterial(
  albedoColor: const Color(0xFF1E1E1E),
);

/// Эмиссивный материал подсветки: подменяется у кузова, когда игрок подошёл
/// вплотную. UnlitMaterial не зависит от освещения и всегда ярко светится.
final UnlitMaterial highlightMaterial = UnlitMaterial(
  albedoColor: const Color(0xFFFFD54A), // золотистое свечение
);

// Геометрия общих деталей.
final CuboidMesh _cabinMesh = CuboidMesh(
  size: Vector3(1.6, 0.5, 1.8),
  material: _cabinMaterial,
);

final CylinderMesh _wheelMesh = CylinderMesh(
  radius: 0.35,
  height: 0.25,
  segments: 12,
  material: _wheelMaterial,
);

final CuboidMesh _carShadowMesh = CuboidMesh(
  size: Vector3(2.0, 0.02, 4.2),
  material: _carShadowMaterial,
);

/// Палитра цветов кузовов.
const List<Color> _carColors = <Color>[
  Color(0xFFC0392B), // красный
  Color(0xFF2980B9), // синий
  Color(0xFF27AE60), // зелёный
  Color(0xFFF39C12), // оранжевый
  Color(0xFFECF0F1), // белый
  Color(0xFF8E44AD), // фиолетовый
];

/// Базовая ориентация колеса: цилиндр (ось Y) повёрнут на 90° вокруг Z, чтобы
/// ось стала осью X — получилась «ось колеса». Transform3D копирует поворот
/// через setFrom, поэтому один общий кватернион безопасен для всех колёс.
final Quaternion _wheelOrient = Quaternion.axisAngle(Vector3(0, 0, 1), pi / 2);

/// Кинематическая машина: корпус-бокс, кабина, четыре колеса-цилиндра и тень.
///
/// Модель движения arcade-типа: знаковая [speed] (плюс — вперёд, минус —
/// реверс) и угол [heading]. Управление задают поля [throttle] и [steer],
/// которые выставляет контроллер (игрок или трафик) перед [step]. Коллизии —
/// по кругам в плоскости XZ против зданий и других машин.
class Car extends Component3D {
  /// Фабрика создаёт индивидуальные меш/материал кузова и список колёс в
  /// локальных переменных и только затем передаёт их приватному конструктору —
  /// так колёса можно сохранить для вращения, а материал — для подсветки.
  factory Car({
    required int colorIndex,
    Vector3? position,
    double heading = 0,
  }) {
    final bodyMaterial = SpatialMaterial(
      albedoColor: _carColors[colorIndex % _carColors.length],
      metallic: 0.3,
      roughness: 0.5,
    );
    final bodyMesh = CuboidMesh(
      size: Vector3(1.8, 0.55, 4.0),
      material: bodyMaterial,
    );
    // Четыре колеса: передняя ось — +Z, задняя — -Z; лево-право по X.
    final wheels = <MeshComponent>[
      MeshComponent(
        mesh: _wheelMesh,
        position: Vector3(0.95, 0.35, 1.3),
        rotation: _wheelOrient,
      ),
      MeshComponent(
        mesh: _wheelMesh,
        position: Vector3(-0.95, 0.35, 1.3),
        rotation: _wheelOrient,
      ),
      MeshComponent(
        mesh: _wheelMesh,
        position: Vector3(-0.95, 0.35, -1.3),
        rotation: _wheelOrient,
      ),
      MeshComponent(
        mesh: _wheelMesh,
        position: Vector3(0.95, 0.35, -1.3),
        rotation: _wheelOrient,
      ),
    ];
    return Car._(
      colorIndex: colorIndex,
      bodyMesh: bodyMesh,
      wheels: wheels,
      position: position,
      heading: heading,
    );
  }

  Car._({
    required this.colorIndex,
    required CuboidMesh bodyMesh,
    required List<MeshComponent> wheels,
    Vector3? position,
    this.heading = 0,
  }) : _bodyMesh = bodyMesh,
       _wheels = wheels,
       super(
         position: position ?? Vector3.zero(),
         children: [
           // Корпус.
           MeshComponent(mesh: bodyMesh, position: Vector3(0, 0.6, 0)),
           // Кабина чуть назад от центра.
           MeshComponent(mesh: _cabinMesh, position: Vector3(0, 1.1, -0.3)),
           // Колёса.
           ...wheels,
           // Тень-плита под машиной.
           MeshComponent(mesh: _carShadowMesh, position: Vector3(0, 0.02, 0)),
         ],
       ) {
    // Захватываем исходный материал кузова до возможных подмен при подсветке.
    _bodyMaterial = _bodyMesh.surfaces.first.material;
  }

  /// Индекс цвета кузова в палитре.
  final int colorIndex;

  /// Исходный материал кузова — запоминаем, чтобы вернуть после подсветки.
  late final Material _bodyMaterial;

  /// Индивидуальный меш кузова.
  final CuboidMesh _bodyMesh;

  /// Колёса для вращения по скорости.
  final List<MeshComponent> _wheels;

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

  /// Включить/выключить эмиссивную подсветку кузова.
  void setHighlighted(bool highlighted) {
    if (highlighted == _highlighted) {
      return;
    }
    _highlighted = highlighted;
    // У CuboidMesh одна поверхность; меняем её материал на лету — drawSurface
    /// читает material каждый кадр, поэтому подмена вступает в силу сразу.
    _bodyMesh.surfaces.first.material = highlighted
        ? highlightMaterial
        : _bodyMaterial;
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
    for (final MeshComponent wheel in _wheels) {
      wheel.rotation.setFrom(combined);
    }
  }
}