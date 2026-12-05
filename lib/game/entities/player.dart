import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../systems/input_system.dart';
import '../world/city_map.dart';

// Материалы и меши игрока. Игрок в игре один, поэтому ресурсы создаются по
// одному разу и переиспользуются.

final SpatialMaterial _bodyMaterial = SpatialMaterial(
  albedoColor: const Color(0xFF3A6EA5), // синяя куртка
  metallic: 0.05,
  roughness: 0.9,
);

final SpatialMaterial _headMaterial = SpatialMaterial(
  albedoColor: const Color(0xFFE0AC69), // тон кожи
  metallic: 0.0,
  roughness: 0.9,
);

/// «Детская» тень: плоский тёмный диск под ногами (замена настоящим теням,
/// которых пока нет в движке).
final UnlitMaterial _shadowMaterial = UnlitMaterial(
  albedoColor: const Color(0xFF1E1E1E),
);

final CuboidMesh _bodyMesh = CuboidMesh(
  size: Vector3(0.5, 1.0, 0.35),
  material: _bodyMaterial,
);

final SphereMesh _headMesh = SphereMesh(
  radius: 0.22,
  segments: 12,
  material: _headMaterial,
);

final CylinderMesh _shadowMesh = CylinderMesh(
  radius: 0.42,
  height: 0.02,
  segments: 18,
  material: _shadowMaterial,
);

/// Игрок — пешеход, ходящий по плоскости XZ.
///
/// Состоит из тела-бокса, головы-сферы и диска-тени. Скорость пешеходная
/// (~1,6 м/с). Движение читает из [InputSystem] и ограничивается AABB-коллизиями
/// зданий и границами карты. Якорь ([position]) находится на уровне ног.
///
/// Когда игрок садится в машину, визуал скрывается ([setHidden]) и ходьба
/// отключается ([isDriving]) — за рулём управляет [Car], а камера следует за ней.
class Player extends Component3D {
  /// Фабрика создаёт визуальные части в локальных переменных и сохраняет их,
  /// чтобы потом можно было скрыть/показать игрока при посадке в машину.
  factory Player({
    required InputSystem input,
    required CityMap city,
    Vector3? startPosition,
  }) {
    final body = MeshComponent(mesh: _bodyMesh, position: Vector3(0, 0.5, 0));
    final head = MeshComponent(mesh: _headMesh, position: Vector3(0, 1.15, 0));
    final shadow = MeshComponent(
      mesh: _shadowMesh,
      position: Vector3(0, 0.02, 0),
    );
    return Player._(
      input: input,
      city: city,
      startPosition: startPosition,
      body: body,
      head: head,
      shadow: shadow,
    );
  }

  Player._({
    required this.input,
    required this.city,
    Vector3? startPosition,
    required MeshComponent body,
    required MeshComponent head,
    required MeshComponent shadow,
  }) : _body = body,
       _head = head,
       _shadow = shadow,
       super(
         position: startPosition ?? Vector3.zero(),
         children: [body, head, shadow],
       );

  /// Источник вектора движения (джойстик + клавиатура).
  final InputSystem input;

  /// Карта города — источник коллизий и границ.
  final CityMap city;

  final MeshComponent _body;
  final MeshComponent _head;
  final MeshComponent _shadow;

  /// Пешеходная скорость, м/с.
  static const double speed = 1.6;

  /// Радиус коллизии игрока (для упрощения считаем его кругом в плоскости XZ).
  static const double radius = 0.35;

  /// Скрыт ли визуал (игрок в машине).
  bool _hidden = false;

  /// Ведёт ли игрок машину: если да, ходьба отключена.
  bool isDriving = false;

  /// Скрыть/показать визуал игрока. Скрытие — через удаление мешей из дерева,
  /// показ — возврат обратно.
  void setHidden(bool hidden) {
    if (hidden == _hidden) {
      return;
    }
    _hidden = hidden;
    if (hidden) {
      _body.removeFromParent();
      _head.removeFromParent();
      _shadow.removeFromParent();
    } else {
      add(_body);
      add(_head);
      add(_shadow);
    }
  }

  @override
  void update(double dt) {
    super.update(dt);

    // За рулём игрок не ходит — управление у машины.
    if (isDriving) {
      return;
    }

    final double dx = input.moveX;
    final double dz = input.moveZ;
    if (dx == 0 && dz == 0) {
      return;
    }

    // Целевая скорость с ограничением сверху (по диагонали не быстрее).
    double vx = dx * speed;
    double vz = dz * speed;
    final double vLen = sqrt(vx * vx + vz * vz);
    if (vLen > speed) {
      final double k = speed / vLen;
      vx *= k;
      vz *= k;
    }

    // Разворачиваем модель в сторону движения (локальная «морда» — +Z).
    rotation.setAxisAngle(Vector3(0, 1, 0), atan2(dx, dz));

    _moveWithCollisions(vx, vz, dt);
  }

  /// Перемещение с раздельной проверкой осей: так игрок скользит вдоль стен,
  /// а не застревает при диагональном ударе.
  void _moveWithCollisions(double vx, double vz, double dt) {
    double nextX = position.x + vx * dt;
    double nextZ = position.z + vz * dt;

    // Не даём выйти за границы карты.
    nextX = nextX.clamp(city.minX + radius, city.maxX - radius);
    nextZ = nextZ.clamp(city.minZ + radius, city.maxZ - radius);

    if (!_collides(nextX, position.z)) {
      position.x = nextX;
    }
    if (!_collides(position.x, nextZ)) {
      position.z = nextZ;
    }
  }

  /// Пересекается ли круг игрока радиуса [radius] в ([x], [z]) с любым
  /// зданием карты.
  bool _collides(double x, double z) {
    for (final CollisionBox box in city.collisionBoxes) {
      if (box.overlaps(x, z, radius)) {
        return true;
      }
    }
    return false;
  }
}