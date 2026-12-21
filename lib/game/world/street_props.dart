import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import 'city_map.dart';
import 'facade.dart' show srgbToLinear;

// ---------------------------------------------------------------------------
// Общие материалы и меши уличных объектов.
//
// Все деревья одинаковы, все фонари одинаковы, поэтому меши и материалы
// создаются по одному разу и переиспользуются всеми экземплярами (требование
// производительности из плана: минимум отдельных сущностей и мешей).
// Цвета — в линейном пространстве (srgbToLinear), см. facade.dart.
// ---------------------------------------------------------------------------

final SpatialMaterial treeTrunkMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF6B4A2F)),
  metallic: 0.0,
  roughness: 0.95,
);

final SpatialMaterial treeCanopyMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF4E7A3A)),
  metallic: 0.0,
  roughness: 0.95,
);

final SpatialMaterial lampPoleMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF3A3A3A)),
  metallic: 0.4,
  roughness: 0.6,
);

/// Материал «плафона» фонаря: не освещается сценой (unlit), поэтому всегда
/// выглядит светящимся — днём и ночью.
final UnlitMaterial lampHeadMaterial = UnlitMaterial(
  albedoColor: srgbToLinear(const Color(0xFFFFE2A8)),
);

final CylinderMesh _trunkMesh = CylinderMesh(
  radius: 0.15,
  height: 1.4,
  segments: 10,
  material: treeTrunkMaterial,
);

final SphereMesh _canopyMesh = SphereMesh(
  radius: 0.9,
  segments: 12,
  material: treeCanopyMaterial,
);

final CylinderMesh _poleMesh = CylinderMesh(
  radius: 0.06,
  height: 3.0,
  segments: 8,
  material: lampPoleMaterial,
);

final CuboidMesh _lampHeadMesh = CuboidMesh(
  size: Vector3(0.34, 0.2, 0.34),
  material: lampHeadMaterial,
);

/// Дерево: ствол-цилиндр и крона-сфера.
///
/// Группа ([Component3D]) с двумя дочерними мешами; позиционируется на
/// тротуаре квартала.
class Tree extends Component3D {
  Tree(double x, double z)
    : super(
        position: Vector3(x, CityMap.sidewalkHeight, z),
        children: [
          MeshComponent(mesh: _trunkMesh, position: Vector3(0, 0.7, 0)),
          MeshComponent(mesh: _canopyMesh, position: Vector3(0, 1.55, 0)),
        ],
      );
}

/// Инопланетное растение вдоль дорог (с 20 дек 2026 — вместо пальм;
/// assets/alien_plant/alien_plant.glb, tool/build_alien_plant_glb.py из
/// assets/Alien_Fantasy_Plant/): ОДНА общая модель (32 406 граней, два
/// материала), экземпляры — только позиция/поворот/масштаб. Высота
/// нативной модели 12.5 м (как пальма), низ на y=0 — экземпляры садятся
/// на тротуар при любом масштабе; игровой диапазон 0.375..0.6 даёт
/// визуальную высоту 4.7..7.5 м (тот же, что у пальм 19 дек).
/// Бывший класс Palm — переименован, пальмы убраны из бандла 20 дек.
class StreetPlant extends Component3D {
  StreetPlant({
    required Model model,
    required double x,
    required double z,
    required double size,
    required double yaw,
  }) : super(
         position: Vector3(x, CityMap.sidewalkHeight, z),
         children: [ModelComponent(model: model)],
       ) {
    scale.setValues(size, size, size);
    rotation.setAxisAngle(Vector3(0, 1, 0), yaw);
  }
}

/// Фонарь: столб-цилиндр plus козырёк-плафон наверху.
///
/// На поздних шагах к плафону добавится точечный источник света (ночь).
class Lamp extends Component3D {
  Lamp(double x, double z)
    : super(
        position: Vector3(x, CityMap.sidewalkHeight, z),
        children: [
          MeshComponent(mesh: _poleMesh, position: Vector3(0, 1.5, 0)),
          MeshComponent(mesh: _lampHeadMesh, position: Vector3(0, 3.1, 0)),
        ],
      );
}