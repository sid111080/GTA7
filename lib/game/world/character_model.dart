import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flame/flame.dart';
import 'package:flame_3d/parser.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

// ---------------------------------------------------------------------------
// Загрузка персонажей (Eva — игрок, Man — пешеходы) из assets/characters/.
//
// ObjParser flame_3d игнорирует map_Kd: каждому материалу достаётся белый
// albedo без текстуры. Поэтому текстуры назначаем сами. Порядок Surface в
// mesh совпадает с порядкомusemtl в OBJ (по одному Surface на группу
// материалов — SurfaceTool.apply вызывается на каждую группу), а имя файла
// текстуры для материала лежит в map_Kd его секции MTL.
//
// Ориентация UV (флип v) уже зашита в OBJ скриптом process_character_models.py:
// модели используют v=0 = низ текстуры, а flame_3d сэмплирует v=0 как первую
// строку изображения. Здесь изображение НЕ переворачивается — только перевод
// sRGB -> linear (шейдер считает альбедо линейным и в конце применяет
// pow(c, 1/2.2); JPEG-текстуры — sRGB).
// ---------------------------------------------------------------------------

/// LUT sRGB (байт 0..255) -> линейное значение (байт 0..255).
final Uint8List _srgbToLinearLut = Uint8List(256);

bool _lutReady = false;

void _initLut() {
  if (_lutReady) {
    return;
  }
  for (var i = 0; i < 256; i++) {
    final s = i / 255;
    final lin = s <= 0.04045 ? s / 12.92 : pow((s + 0.055) / 1.055, 2.4);
    _srgbToLinearLut[i] = (lin * 255 + 0.5).round().clamp(0, 255);
  }
  _lutReady = true;
}

/// Загружает модель персонажа [name] (`eva` или `man`) из assets/characters/
/// с текстурами, назначенными поверхмешам.
///
/// Возвращает [Mesh] с подставными [ImageTexture] (sRGB -> linear). Если
/// число Surface не совпало с числом материалов — возвращает меш с материалами
/// парсера (запасной вариант, без падения игры).
Future<Mesh> loadCharacterModel(String name) async {
  _initLut();

  // MTL: имя материала -> файл текстуры (map_Kd).
  final mtlText = await Flame.assets.readFile('characters/$name.mtl');
  final matTex = <String, String>{};
  String? curMat;
  for (final line in mtlText.split('\n')) {
    if (line.startsWith('newmtl ')) {
      curMat = line.substring('newmtl '.length).trim();
    } else if (line.startsWith('map_Kd ') && curMat != null) {
      matTex[curMat] = line.substring('map_Kd '.length).trim();
    }
  }

  // OBJ: порядок первых вхождений usemtl (= порядок Surface в mesh).
  final objText = await Flame.assets.readFile('characters/$name.obj');
  final matOrder = <String>[];
  for (final line in objText.split('\n')) {
    if (line.startsWith('usemtl ')) {
      final m = line.substring('usemtl '.length).trim();
      if (!matOrder.contains(m)) {
        matOrder.add(m);
      }
    }
  }

  final mesh = await ModelParser.obj.parseMesh('characters/$name.obj');
  final surfaces = mesh.surfaces.toList();
  if (surfaces.length != matOrder.length) {
    // Нестыковка — оставляем материалы парсера (Kd-цвета), игру не роняем.
    return mesh;
  }

  for (var i = 0; i < surfaces.length; i++) {
    final tex = matTex[matOrder[i]];
    if (tex == null) {
      continue; // материал без текстуры — остаётся Kd-цвет парсера.
    }
    final material = surfaces[i].material;
    if (material is SpatialMaterial) {
      material.albedoTexture = await _loadTexture('characters/$tex');
      material.albedoColor = const Color(0xFFFFFFFF); // цвет даёт текстура.
      material.metallic = 0.0;
      material.roughness = 0.85;
    }
  }
  return mesh;
}

/// Загружает JPEG-текстуру, переводит пиксели sRGB -> linear и отдаёт
/// [ImageTexture]. Изображение НЕ переворачивается (ориентацию зашивает UV).
Future<Texture> _loadTexture(String path) async {
  final data = await Flame.assets.readBinaryFile(path);
  final codec = await ui.instantiateImageCodec(data);
  final frame = await codec.getNextFrame();
  final image = frame.image;
  final byteData = (await image.toByteData())!;
  final width = image.width;
  final height = image.height;
  final src = byteData.buffer.asUint8List(
    byteData.offsetInBytes,
    byteData.lengthInBytes,
  );
  final out = Uint8List(width * height * 4);
  for (var i = 0; i < out.length; i++) {
    out[i] = _srgbToLinearLut[src[i]];
  }
  image.dispose();
  return ImageTexture(
    ByteData.sublistView(out),
    width: width,
    height: height,
  );
}