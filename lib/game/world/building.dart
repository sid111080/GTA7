import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import 'city_map.dart';

/// Палитра цветов зданий «старого квартала Москвы».
///
/// Материалы создаются один раз и переиспользуются всеми зданиями одного
/// цвета (GPU-pipeline ленивый, состояние разделяется). Матовые параметры
/// (низкий metallic, высокий roughness) дают чистый low-poly вид при
/// рассеянном дневном свете.
const List<Color> _buildingColors = <Color>[
  Color(0xFFE8DCC0), // бежевый камень
  Color(0xFFF2E8D5), // кремовая штукатурка
  Color(0xFFC97B5A), // кирпич / терракота
  Color(0xFFEED9A0), // бледно-жёлтый
  Color(0xFFB5654A), // мягкий красный кирпич
  Color(0xFF9AA5B0), // серо-голубая панель
];

/// Лениво создаваемые материалы зданий по индексам цвета.
final List<SpatialMaterial> buildingMaterials = List<SpatialMaterial>.generate(
  CityMap.buildingPaletteSize,
  (int i) => SpatialMaterial(
    albedoColor: _buildingColors[i % _buildingColors.length],
    metallic: 0.1,
    roughness: 0.85,
  ),
);

/// Здание как 3D-компонент: бокс нужных габаритов, стоящий на тротуаре.
///
/// Геометрия — [CuboidMesh] с материалом из общей палитры. Низ здания
/// приподнят на высоту тротуара ([CityMap.sidewalkHeight]).
class Building extends MeshComponent {
  Building(BuildingSpec spec)
    : _spec = spec,
      super(
        mesh: CuboidMesh(
          size: Vector3(spec.width, spec.height, spec.depth),
          material: buildingMaterials[spec.colorIndex],
        ),
        position: Vector3(
          spec.x,
          CityMap.sidewalkHeight + spec.height / 2,
          spec.z,
        ),
      );

  final BuildingSpec _spec;

  /// Исходная спецификация здания (габариты, цвет) — пригодится для окон
  /// и подсветки на поздних шагах.
  BuildingSpec get spec => _spec;
}