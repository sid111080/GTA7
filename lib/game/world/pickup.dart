import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import 'city_map.dart';
import 'facade.dart' show srgbToLinear;

// ---------------------------------------------------------------------------
// Материалы и меши маркеров миссии.
//
// Маркеры не освещаются сценой (UnlitMaterial), поэтому всегда ярко светятся
// и читаются как «игровой UI» в 3D-мире: жёлтый — посылка, зелёный — точка
// доставки. Меши общие для всех маркеров своего типа. Цвета — в линейном
// пространстве (srgbToLinear), см. facade.dart.
// ---------------------------------------------------------------------------

final UnlitMaterial _packageMaterial = UnlitMaterial(
  albedoColor: srgbToLinear(const Color(0xFFFFC93C)), // жёлтый
);

final UnlitMaterial _deliveryMaterial = UnlitMaterial(
  albedoColor: srgbToLinear(const Color(0xFF4CD964)), // зелёный
);

final CuboidMesh _packageBoxMesh = CuboidMesh(
  size: Vector3(0.55, 0.55, 0.55),
  material: _packageMaterial,
);

final CuboidMesh _deliveryBoxMesh = CuboidMesh(
  size: Vector3(0.8, 0.8, 0.8),
  material: _deliveryMaterial,
);

final CylinderMesh _packageRingMesh = CylinderMesh(
  radius: 1.2,
  height: 0.02,
  segments: 24,
  material: _packageMaterial,
);

final CylinderMesh _deliveryRingMesh = CylinderMesh(
  radius: 1.5,
  height: 0.02,
  segments: 24,
  material: _deliveryMaterial,
);

/// Маркер миссии: пульсирующий вращающийся бокс над кольцом на земле
/// (кольцо показывает радиус подбора).
///
/// Статичен по позиции, но анимирует масштаб и поворот — изменение [scale]/
/// [rotation] автоматически помечает AABB «грязным» (слушатель трансформации),
/// поэтому frustum-culling не отсекает маркер по устаревшему боксу.
///
/// Точка доставки по умолчанию неактивна: появляется, когда собраны все
/// посылки ([setActive]).
class PickupMarker extends Component3D {
  factory PickupMarker({
    required double x,
    required double z,
    required bool isDelivery,
  }) {
    final MeshComponent ring = MeshComponent(
      mesh: isDelivery ? _deliveryRingMesh : _packageRingMesh,
      position: Vector3(0, 0.02, 0),
    );
    final MeshComponent box = MeshComponent(
      mesh: isDelivery ? _deliveryBoxMesh : _packageBoxMesh,
      position: Vector3(0, 0.9, 0),
    );
    return PickupMarker._(
      x: x,
      z: z,
      isDelivery: isDelivery,
      ring: ring,
      box: box,
    );
  }

  PickupMarker._({
    required double x,
    required double z,
    required this.isDelivery,
    required MeshComponent ring,
    required MeshComponent box,
  }) : _ring = ring,
       _box = box,
       super(
         position: Vector3(x, CityMap.sidewalkHeight, z),
         children: <Component3D>[ring, box],
       );

  /// Это точка доставки (зелёный, крупнее), а не посылка.
  final bool isDelivery;

  final MeshComponent _ring;
  final MeshComponent _box;

  /// Накопленная фаза анимации, секунд.
  double _phase = 0;

  /// Виден ли маркер (сборные посылки и «будущая» доставка скрываются).
  bool _active = true;

  /// Показать/скрыть маркер (удаление частей из дерева — как у игрока).
  void setActive(bool active) {
    if (active == _active) {
      return;
    }
    _active = active;
    for (final MeshComponent part in <MeshComponent>[_ring, _box]) {
      if (active) {
        add(part);
      } else {
        part.removeFromParent();
      }
    }
  }

  /// Виден ли маркер сейчас.
  bool get isActive => _active;

  @override
  void update(double dt) {
    super.update(dt);
    if (!_active) {
      return;
    }
    _phase += dt;
    // Пульсация: масштаб 1 ± 0.25 с частотой ~0.6 Гц.
    final double s = 1 + 0.25 * sin(_phase * 4);
    _box.scale.setValues(s, s, s);
    // Медленное вращение вокруг вертикальной оси.
    _box.rotation.setAxisAngle(Vector3(0, 1, 0), _phase * 1.5);
  }
}