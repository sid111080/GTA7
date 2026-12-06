import 'dart:math' show max, pi;

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import 'city_map.dart';
import 'facade.dart';

// ---------------------------------------------------------------------------
// Материалы деталей зданий (крыши, карнизы, парапеты).
//
// Создаются один раз и переиспользуются всеми зданиями своего типа. Цвета
// задаются в линейном пространстве (srgbToLinear) — см. facade.dart.
// ---------------------------------------------------------------------------

/// Коричнево-зелёная кровля сталинок (типичное metal/шифер).
final SpatialMaterial stalinkaRoofMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF55685A)),
  metallic: 0.15,
  roughness: 0.8,
);

/// Белёный карниз сталинки.
final SpatialMaterial corniceMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFFF0EAD8)),
  metallic: 0.0,
  roughness: 0.9,
);

/// Серая плоская кровля хрущёвки с парапетом.
final SpatialMaterial parapetMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF8A8A85)),
  metallic: 0.0,
  roughness: 0.9,
);

/// Здание как 3D-компонент: бокс с текстурой фасада плюс элементы кровли.
///
/// Состав группы:
/// * корпус — [CuboidMesh] с текстурой окон/цоколя/карниза ([buildFacadeTexture]);
/// * сталинка — карнизная полоса и четырёхскатная крыша-пирамида
///   ([ConeMesh] с 4 сегмента, повёрнутая на 45°);
/// * хрущёвка — плоская кровля-парапет чуть шире корпуса.
///
/// Низ здания приподнят на высоту тротуара ([CityMap.sidewalkHeight]).
class Building extends Component3D {
  factory Building(BuildingSpec spec, {required Texture facade}) {
    final bodyMaterial = SpatialMaterial(
      albedoColor: const Color(0xFFFFFFFF),
      albedoTexture: facade,
      metallic: 0.05,
      roughness: 0.9,
    );
    return Building._(
      spec: spec,
      bodyMaterial: bodyMaterial,
      parts: _buildParts(spec, bodyMaterial),
    );
  }

  Building._({
    required BuildingSpec spec,
    required this.bodyMaterial,
    required List<Component3D> parts,
  }) : _spec = spec,
       super(
         position: Vector3(spec.x, CityMap.sidewalkHeight, spec.z),
         children: parts,
       );

  final BuildingSpec _spec;

  /// Материал корпуса здания: цикл дня/ночи подменяет в нём текстуру фасада
  /// на ночной вариант с горящими окнами (albedoTexture мутабелен; мутация
  /// материала, а не дерева компонентов — безопасно).
  final SpatialMaterial bodyMaterial;

  /// Исходная спецификация здания (габариты, цвет, стиль).
  BuildingSpec get spec => _spec;

  static List<Component3D> _buildParts(
    BuildingSpec spec,
    SpatialMaterial bodyMaterial,
  ) {
    final double w = spec.width;
    final double h = spec.height;
    final double d = spec.depth;

    // Корпус: белый albedo, чтобы текстура фасада читалась без подмешивания
    // цвета стены (цвет стен уже запечён в текстуру).
    final MeshComponent body = MeshComponent(
      mesh: CuboidMesh(size: Vector3(w, h, d), material: bodyMaterial),
      position: Vector3(0, h / 2, 0),
    );

    return switch (spec.style) {
      BuildingStyle.stalinka => <Component3D>[
        body,
        // Карниз: чуть более широкая полоса под самой крышей.
        MeshComponent(
          mesh: CuboidMesh(
            size: Vector3(w + 0.5, 0.45, d + 0.5),
            material: corniceMaterial,
          ),
          position: Vector3(0, h - 0.22, 0),
        ),
        // Крыша-пирамида: конус с 4 сегментами — ромбическое основание,
        // повёрнутое на 45°, становится квадратом со стороной r*sqrt(2).
        MeshComponent(
          mesh: ConeMesh(
            radius: (max(w, d) + 0.8) * 0.72,
            height: 2.6,
            segments: 4,
            material: stalinkaRoofMaterial,
          ),
          position: Vector3(0, h, 0),
          rotation: Quaternion.axisAngle(Vector3(0, 1, 0), pi / 4),
        ),
      ],
      BuildingStyle.khrushchyovka => <Component3D>[
        body,
        // Плоская кровля с парапетом: плита чуть шире корпуса.
        MeshComponent(
          mesh: CuboidMesh(
            size: Vector3(w + 0.3, 0.35, d + 0.3),
            material: parapetMaterial,
          ),
          position: Vector3(0, h + 0.17, 0),
        ),
      ],
    };
  }
}