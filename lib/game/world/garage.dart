import 'dart:math' as math;

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import 'facade.dart' show srgbToLinear;

/// Гараж-склад на квартале (13, 13) (assets/garage/warehouse.glb, скрипт
/// tool/build_warehouse_glb.py). Оболочка модели собирается со ВРЕЗАННЫМИ
/// проёмами ворот (ТРИ створки локальных x [-4.56,-1.64], [-1.52,1.56] и
/// [1.68,4.56]); сами створки — наши плиты ([_Door]) на верхних петлях,
/// анимируются в [update].
///
/// Взаимодействие (moscow_game.toggleEnterExit): клавиша E в радиусе
/// [doorRadius] от створки — открыть/закрыть ([tryDoorToggle]); машины
/// внутри гаража сажаются обычной E-посадкой по близости.
///
/// Локальные оси: фасад с проёмами смотрит в +z (после поворота на π
/// — в мирские -z, к улице и спавну героя); низ модели на y=0.
class Garage extends Component3D {
  factory Garage({required Model shell, Vector3? position}) {
    // Петли — в ВЕРХНЕЙ кромке каждого из ТРЁХ проёмов (локальный y 2.16,
    // фасад z 3.86): створка поднимается вверх-наружу как гаражный
    // козырёк-ролетта. Проёмы (local x*4): [-4.56,-1.64], [-1.52,1.56],
    // [1.68,4.56] — центры створок -3.1 / 0.02 / 3.12.
    return Garage._(
      shell,
      [
        _Door(hingeLocal: Vector3(-3.1, 2.16, 3.86), width: 2.9),
        _Door(hingeLocal: Vector3(0.02, 2.16, 3.86), width: 3.08),
        _Door(hingeLocal: Vector3(3.12, 2.16, 3.86), width: 2.9),
      ],
      position ?? Vector3.zero(),
    );
  }

  // Створки — ПРЯМЫЕ дети Garage (как ModelComponent оболочки): во вложенной
  // иерархии (петля→плита) fork flame_3d culled-ит их по ЛОКАЛЬНОЙ position
  // (Object3D.renderTree → isVisible), поэтому две степени вложенности не
  // рисуются; поворот створки считаем вручную в update и применяем к самой
  // плите (position + rotation вокруг петли).
  Garage._(Model shell, this._doors, Vector3 position)
    : super(
        position: position,
        children: <Component3D>[
          ModelComponent(model: shell),
          for (final d in _doors) d.slab,
        ],
      ) {
    // Фасад с проёмами (локальный +z) разворачиваем к улице/спавну (-z).
    rotation = NotifyingQuaternion.axisAngle(Vector3(0, 1, 0), math.pi);
  }

  final List<_Door> _doors;

  /// Радиус срабатывания двери от героя (м).
  static const double doorRadius = 2.6;

  /// Скорость раскрытия створок, рад/с.
  static const double _speed = 5.0;

  /// Открытые створки откидываются вверх-наружу на этот угол.
  static const double _openAngle = -1.75;

  @override
  void update(double dt) {
    for (final d in _doors) {
      final target = d.open ? _openAngle : 0.0;
      final delta = target - d.angle;
      if (delta.abs() < 1e-4) {
        continue;
      }
      final step = _speed * dt;
      d.angle += delta.abs() < step ? delta : step * delta.sign;
      d.apply();
    }
  }

  /// E у створки: переключить открытие/закрытие. Возвращает true, если
  /// нажата в радиусе двери (вызов не должен падать в посадку в машину).
  bool tryDoorToggle(Vector3 playerPos) {
    for (final d in _doors) {
      final c = d.worldCenter(this);
      final dx = playerPos.x - c.x;
      final dz = playerPos.z - c.z;
      if (dx * dx + dz * dz <= doorRadius * doorRadius) {
        d.open = !d.open;
        return true;
      }
    }
    return false;
  }
}

/// Распашная створка: плита-дочка Garage с петлёй в верхней кромке проёма;
/// поворот вокруг петли применяется к самой плите в [apply].
class _Door {
  _Door({required Vector3 hingeLocal, required this.width})
    : hingeLocal = hingeLocal {
    // Плита свисает с петли вниз (в закрытом состоянии закрывает проём;
    // высота проёма ~2.16 м — петля в его верхней кромке).
    slab = MeshComponent(
      mesh: CuboidMesh(
        size: Vector3(width, 2.1, 0.12),
        material: doorMaterial,
      ),
      position: hingeLocal + Vector3(0, -1.05, 0),
    );
  }

  final Vector3 hingeLocal;
  final double width;
  late final MeshComponent slab;

  /// Текущий и целевой угол поворота петли.
  double angle = 0;
  bool open = false;

  /// Поворот плиты вокруг петли на текущий [angle] (вдоль X в локальных
  // координатах гаража): центр плиты = петля + RotX(angle)·(0,-1.05,0).
  void apply() {
    slab.rotation
      ..setValues(0, 0, 0, 1)
      ..setAxisAngle(Vector3(1, 0, 0), angle);
    final c = math.cos(angle);
    final s = math.sin(angle);
    slab.position = hingeLocal + Vector3(0, -1.05 * c, -1.05 * s);
  }

  /// Центр створки в МИРОВых координатах (для радиуса E).
  Vector3 worldCenter(Component3D garage) {
    // garage повёрнут на π вокруг Y: (x, z) -> (-x, -z).
    return Vector3(
      garage.position.x - hingeLocal.x,
      0,
      garage.position.z - hingeLocal.z - 0.5,
    );
  }
}

/// Створки — в цвет самого гаража: тёмный серо-коричневый металл, как
/// гофрированные стены и роллетный затвор склада (выборка из texture.jpg:
/// средний тон атласа ~RGB(75,70,65), затвор ~RGB(75,74,69)).
final SpatialMaterial doorMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF4B4641)),
  metallic: 0.2,
  roughness: 0.6,
);

