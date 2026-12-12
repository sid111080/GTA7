import 'dart:math';
import 'dart:typed_data';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/core.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/graphics.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/parser.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

// ---------------------------------------------------------------------------
// Скинованный персонаж из GLB.
//
// flame_3d 0.3.2 умеет GLB со скиннингом и анимациями целиком (как в её
// примере skeleton.glb): ModelParser.parse -> Model с nodes/animations,
// рендер через context.jointsInfo + processNodes(AnimationState).
//
// Готовый ModelComponent брать нельзя: его AnimationState приватный и без
// фазового смещения — все 48 пешеходов двигались бы синхронно. SkinnedModel
// повторяет ModelComponent.draw, но часы клипа публичные: каждый пешеход
// стартует анимацию со своей фазы.
// ---------------------------------------------------------------------------

/// Загружает скинованный персонаж из GLB [path]; у материалов снимается
/// glTF-множитель baseColorFactor (иначе серый коэффициент 0.445 затемняет
/// светлый костюм текстуры). При ошибке парсинга возвращает null (игра
/// переключается на запасной OBJ-путь).
Future<Model?> loadSkinnedCharacter(String path) async {
  try {
    final model = await ModelParser.parse(path);
    for (final node in model.nodes.values) {
      final mesh = node.mesh;
      if (mesh == null) {
        continue;
      }
      // Экспортный сдвиг mesh-узла (RigModels: T=[0,125,0] во всех трёх
      // моделях EVA/man2/girl): клип GLB уже ставит персонажа на землю в
      // пространстве сцены (ступни y≈0, бёдра ≈0.79 м — проверено разбором
      // скелета), а flame_3d умножает combinedTransform mesh-узла поверх
      // скиннинга — сдвиг давал двойной подъём ~0.875 м, и герой с
      // пешеходами парили над асфальтом. Обнуляем: рендер встает на землю.
      node.transform.setTranslation(Vector3.zero());
      for (final surface in mesh.surfaces) {
        final material = surface.material;
        if (material is SpatialMaterial) {
          material.albedoColor = const Color(0xFFFFFFFF); // цвет даёт текстура.
          material.metallic = 0.0;
          material.roughness = 0.85;
          // GLB-парсер кладёт байты текстуры как есть (sRGB), а шейдер
          // считает альбедо линейным (pow(c, 1/2.2) на выходе) — без
          // перевода sRGB -> linear персонаж пересвечен (костюм белый,
          // красный жилет оранжевый). Конвертируем пиксели, как это
          // делает _loadTexture в character_model.dart для OBJ-моделей.
          final tex = material.albedoTexture;
          if (tex is ImageTexture) {
            material.albedoTexture = _srgbToLinear(tex);
          }
        }
      }
    }
    return model;
  } catch (e) {
    // ignore: avoid_print
    print('[dbg] skinned load failed ($path): $e');
    return null;
  }
}

/// Переводит albedo-текстуры всех моделей [model] из sRGB в линейное
/// пространство (in-place). Нужен для GLB-кузовов (ВАЗ-2101): GLB-парсер
/// кладёт байты текстуры как есть (sRGB), а шейдер flame_3d считает альбедо
/// линейным (pow(c, 1/2.2) на выходе) — без перевода модель пересвечена.
void linearizeModelTextures(Model model) {
  for (final node in model.nodes.values) {
    final mesh = node.mesh;
    if (mesh == null) {
      continue;
    }
    for (final surface in mesh.surfaces) {
      final material = surface.material;
      if (material is SpatialMaterial &&
          material.albedoTexture is ImageTexture) {
        material.albedoTexture = _srgbToLinear(material.albedoTexture as ImageTexture);
        // albedoColor (baseColorFactor из GLB) НЕ сбрасываем: у стёкол
        // VAZ-2013 в нём зашита затемняющая тонировка (builder умножает
        // атлас на GLASS_FACTOR через отдельный примитив). У всех прочих
        // моделей factor белый [1,1,1,1] — поведение не меняется.
        material.metallic = 0.0;
        material.roughness = 0.85;
      }
    }
  }
}

/// LUT sRGB (байт 0..255) -> линейное значение (байт 0..255).
final Uint8List _srgbLut = Uint8List(256);
bool _srgbLutReady = false;

void _initSrgbLut() {
  if (_srgbLutReady) {
    return;
  }
  for (var i = 0; i < 256; i++) {
    final s = i / 255;
    final lin = s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4);
    _srgbLut[i] = (lin * 255 + 0.5).round().clamp(0, 255);
  }
  _srgbLutReady = true;
}

/// Копия [tex] с пикселями, переведёнными sRGB -> linear (RGBA).
ImageTexture _srgbToLinear(ImageTexture tex) {
  _initSrgbLut();
  final src = tex.sourceData;
  final out = Uint8List(tex.width * tex.height * 4);
  for (var i = 0; i < out.length; i += 4) {
    out[i] = _srgbLut[src.getUint8(i)];
    out[i + 1] = _srgbLut[src.getUint8(i + 1)];
    out[i + 2] = _srgbLut[src.getUint8(i + 2)];
    out[i + 3] = src.getUint8(i + 3);
  }
  return ImageTexture(
    ByteData.sublistView(out),
    width: tex.width,
    height: tex.height,
  );
}

/// Скинованный персонаж со своей фазой анимации ([phase], сек) — реплика
/// ModelComponent с публичными часами AnimationState.
class SkinnedModel extends Object3D {
  SkinnedModel({
    required this.model,
    this.animationName = 'Running',
    this.phase = 0,
    super.position,
    super.rotation,
    super.scale,
    super.children,
  }) {
    ModelAnimation? animation;
    for (final candidate in model.animations) {
      if (candidate.name == animationName) {
        animation = candidate;
        break;
      }
    }
    animation ??= model.animations.isNotEmpty ? model.animations.first : null;
    if (animation != null) {
      _animation.startAnimation(animation);
      _animation.clock = phase % animation.lastTime;
    }
  }

  final Model model;

  /// Имя анимации из GLB (man2.glb: «Running», цикл ~0.83 с).
  final String animationName;

  /// Индивидуальная фаза клипа (сек) — пешеходы не бегают синхронно.
  final double phase;

  /// Множитель скорости анимации: 1 — нормальный ход клипа, 0 — заморозка.
  /// Игрок в покое: EVA замирает на месте, а не бежит «на месте».
  double rate = 1;

  final AnimationState _animation = AnimationState();

  @override
  void update(double dt) {
    super.update(dt);
    _animation.update(dt * rate);
  }

  @override
  Aabb3? computeLocalAabb() => model.aabb;

  @override
  void draw(covariant RenderContext3D context) {
    final nodes = model.processNodes(_animation);
    for (final node in nodes.values) {
      final mesh = node.node.mesh;
      if (mesh != null) {
        context
          ..jointsInfo.jointTransformsPerSurface = node.jointTransforms
          ..model.setFrom(
            worldTransformMatrix.multiplied(node.combinedTransform),
          )
          ..drawMesh(mesh);
      }
    }
  }
}
