import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flame/flame.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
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

/// Загружает OBJ-модель машины С текстурами из одноимённого .mtl (map_Kd).
///
/// ObjParser flame_3d текстуры не грузит (только newmtl/Kd), поэтому
/// albedoTexture назначаются вручную поверх Surface'ов — в порядке первых
/// вхождений usemtl (та же семантика, что у [loadCharacterModel]).
/// [objFile] — полный путь в assets, например
/// `models/Dodge polarao 1969 police car/police_textured.obj`; текстуры
/// ищутся в каталоге рядом с OBJ.
Future<Model> loadTexturedCarModel(String objFile) async {
  final slash = objFile.lastIndexOf('/');
  final dir = objFile.substring(0, slash + 1);
  final base = objFile.substring(slash + 1);
  final objName = base.substring(0, base.length - 4); // без '.obj'

  final mtlText = await Flame.assets.readFile('$dir$objName.mtl');
  final matTex = <String, String>{};
  String? curMat;
  for (final line in mtlText.split('\n')) {
    if (line.startsWith('newmtl ')) {
      curMat = line.substring('newmtl '.length).trim();
    } else if (line.startsWith('map_Kd ') && curMat != null) {
      matTex[curMat] = line.substring('map_Kd '.length).trim();
    }
  }

  final objText = await Flame.assets.readFile(objFile);
  final matOrder = <String>[];
  for (final line in objText.split('\n')) {
    if (line.startsWith('usemtl ')) {
      final m = line.substring('usemtl '.length).trim();
      if (!matOrder.contains(m)) {
        matOrder.add(m);
      }
    }
  }

  final mesh = await ModelParser.obj.parseMesh(objFile);
  final surfaces = mesh.surfaces.toList();
  if (surfaces.length != matOrder.length) {
    // Нестыковка — оставляем материалы парсера (Kd-цвета), игру не роняем.
    return Model.simple(mesh: mesh);
  }
  for (var i = 0; i < surfaces.length; i++) {
    final tex = matTex[matOrder[i]];
    if (tex == null) {
      continue; // материал без map_Kd — Kd-цвет (например, белый кузов).
    }
    final material = surfaces[i].material;
    if (material is SpatialMaterial) {
      material.albedoTexture = await _loadTexture('$dir$tex');
      material.albedoColor = const Color(0xFFFFFFFF);
      material.metallic = 0.0;
      material.roughness = 0.55; // кузовной лак — чуть глянцевее.
    }
  }
  return Model.simple(mesh: mesh);
}

/// Загружает JPEG/PNG-текстуру и отдаёт [ImageTexture].
///
/// [srgbToLinear]: при `true` пиксели переводятся sRGB -> linear (путь
/// пешеходов Man — проверен игроком, выглядит ярко). При `false` байты
/// уходят как есть — так рендерится EVA: её текстуры заметно светлее,
/// а перевод в linear делает их тусклыми (игрок жаловался на тёмную EVA
/// при ярком мужчине-пешеходе).
Future<Texture> _loadTexture(String path, {bool srgbToLinear = true}) async {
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
  if (srgbToLinear) {
    for (var i = 0; i < out.length; i++) {
      out[i] = _srgbToLinearLut[src[i]];
    }
  } else {
    out.setRange(0, out.length, src);
  }
  image.dispose();
  return ImageTexture(
    ByteData.sublistView(out),
    width: width,
    height: height,
  );
}

// ---------------------------------------------------------------------------
// Разбиение модели персонажа на части (туловище, руки, ноги) — для анимации
// конечностей. Рига у моделей нет, но геометрия уже разбита на независимые
// «островки»: вершины разных материалов не разделяются (проверено для
// eva.obj — 0 общих вершин). Поэтому части режутся по связным компонентам
// граней внутри материала — без разрезов посередине геометрии.
// ---------------------------------------------------------------------------

/// Часть разбитой модели персонажа.
class CharacterPart {
  CharacterPart({
    required this.name,
    required this.mesh,
    required this.pivot,
  });

  /// Имя части: `body`, `arm_l`, `arm_r`, `leg_l`, `leg_r`.
  final String name;

  /// Геометрия части: по одному [Surface] на материал.
  final Mesh mesh;

  /// Точка вращения в пространстве модели (у `body` — начало координат).
  final Vector3 pivot;
}

/// Порядок частей в результате (тело первое; у моделей без конечностей
/// возвращается только `body`).
const List<String> _partOrder = ['body', 'arm_l', 'arm_r', 'leg_l', 'leg_r'];

/// Pivot'ы конечностей в пространстве модели (рост 1.75 м): плечо — у
/// верха рукава, бедро — у верха ног. У EVA: y≈1.40 / y≈0.98; у man
/// (солдат): плечо x≈±0.21 (верх рукава начинается с x=0.20), бедро
/// y≈0.93 (верх ноги), x≈±0.11.
Vector3 _pivotFor(String name, {String model = 'eva'}) {
  if (model == 'man' || model == 'man2') {
    switch (name) {
      case 'arm_l':
        return Vector3(-0.18, 1.40, 0);
      case 'arm_r':
        return Vector3(0.18, 1.40, 0);
      case 'leg_l':
        return Vector3(-0.11, 0.93, 0);
      case 'leg_r':
        return Vector3(0.11, 0.93, 0);
      default:
        return Vector3.zero();
    }
  }
  switch (name) {
    case 'arm_l':
      return Vector3(-0.17, 1.40, 0);
    case 'arm_r':
      return Vector3(0.17, 1.40, 0);
    case 'leg_l':
      return Vector3(-0.09, 0.98, 0);
    case 'leg_r':
      return Vector3(0.09, 0.98, 0);
    default:
      return Vector3.zero();
  }
}

/// Классифицирует связный компонент по материалу и центроиду.
///
/// Правила привязаны к фиксированному assets/characters/eva.obj (подготовлен
/// tool/process_character_models.py): mat_7 (Tex_0652) — рукава, mat_10
/// (Tex_0651) — брюки. Компоненты далеко от средней линии тела становятся
/// конечностями; остальное (нагрудная и поясная части тех же материалов)
/// остаётся туловищем. У моделей без этих материалов (man) всё уходит в body.
String _classifyComponent(
  String mat,
  double cx,
  double cy, {
  String model = 'eva',
}) {
  if (model == 'man' || model == 'man2') {
    // У man один материал: руки — компоненты далеко от средней линии выше
    // пояса (плечо x∈[0.20,0.56], предплечье x∈[0.50,0.68]); ноги режутся
    // погранями ниже пояса (см. _parseCharacter), всё остальное — тело.
    if (cx.abs() > 0.15 && cy > 0.95) {
      return cx < 0 ? 'arm_l' : 'arm_r';
    }
    return 'body';
  }
  if (mat.startsWith('mat_7-') && cx.abs() > 0.05) {
    return cx < 0 ? 'arm_l' : 'arm_r';
  }
  if (mat.startsWith('mat_10-') && cy < 1.05 && cx.abs() > 0.05) {
    return cx < 0 ? 'leg_l' : 'leg_r';
  }
  return 'body';
}

/// Система непересекающихся множеств (сжатие пути) — для связных компонент.
class _UnionFind {
  _UnionFind(int length) : _parent = List.generate(length, (i) => i);

  final List<int> _parent;

  int find(int x) {
    var root = x;
    while (_parent[root] != root) {
      _parent[root] = _parent[_parent[root]];
      root = _parent[root];
    }
    return root;
  }

  void union(int a, int b) {
    final ra = find(a);
    final rb = find(b);
    if (ra != rb) {
      _parent[ra] = rb;
    }
  }
}

/// Треугольник грани: индексы вершин и UV как в файле.
typedef _Tri = ({int v0, int t0, int v1, int t1, int v2, int t2});

/// Результат разбора: части, материалы по именам и карта material -> файл
/// текстуры (map_Kd).
class _ParsedCharacter {
  _ParsedCharacter(this.parts, this.materials, this.matTex);

  final List<CharacterPart> parts;
  final Map<String, SpatialMaterial> materials;
  final Map<String, String> matTex;
}

/// Разбирает `characters/$name.obj` и режет его на части ([_partOrder]).
///
/// Текстуры НЕ загружаются — их назначает [loadCharacterParts]. Порядок UV:
/// угол k получает UV файла в порядке [0, 2, 1] — та же перестановка, что
/// делает ObjParser flame_3d, поэтому картинка совпадает с
/// [loadCharacterModel] (файл уже скомпенсирован process_character_models.py).
Future<List<CharacterPart>> parseCharacterParts(String name) async =>
    (await _parseCharacter(name)).parts;

/// Загружает модель [name], разбитую на части, с текстурами на материалах.
Future<List<CharacterPart>> loadCharacterParts(String name) async {
  final parsed = await _parseCharacter(name);
  // ignore: avoid_print
  print('[dbg] $name parts=${parsed.parts.map((p) => p.name).toList()} '
      'mats=${parsed.materials.keys.toList()} tex=${parsed.matTex}');
  for (final entry in parsed.materials.entries) {
    final tex = parsed.matTex[entry.key];
    if (tex == null) {
      // ignore: avoid_print
      print('[dbg] $name ${entry.key} NO TEX');
      continue; // материал без текстуры — остаётся Kd-цвет.
    }
    // ignore: avoid_print
    print('[dbg] $name ${entry.key} -> $tex');
    final tex0 = await _loadTexture('characters/$tex');
    // ignore: avoid_print
    print('[dbg] $name tex $tex loaded ${tex0.width}x${tex0.height}');
    entry.value
      ..albedoTexture = tex0
      ..albedoColor = const Color(0xFFFFFFFF) // цвет даёт текстура.
      ..metallic = 0.0
      ..roughness = 0.85;
  }
  return parsed.parts;
}

Future<_ParsedCharacter> _parseCharacter(String name) async {
  final objText = await Flame.assets.readFile('characters/$name.obj');
  final mtlText = await Flame.assets.readFile('characters/$name.mtl');

  // MTL: материал -> файл текстуры (map_Kd) и Kd-цвет (запасной вариант).
  final matTex = <String, String>{};
  final matKd = <String, Color>{};
  String? mtlMat;
  for (final line in mtlText.split('\n')) {
    if (line.startsWith('newmtl ')) {
      mtlMat = line.substring('newmtl '.length).trim();
    } else if (line.startsWith('map_Kd ') && mtlMat != null) {
      matTex[mtlMat] = line.substring('map_Kd '.length).trim();
    } else if (line.startsWith('Kd ') && mtlMat != null) {
      final q = line.split(' ');
      matKd[mtlMat] = Color.from(
        alpha: 1.0,
        red: double.parse(q[1]),
        green: double.parse(q[2]),
        blue: double.parse(q[3]),
      );
    }
  }

  // OBJ: вершины, UV и треугольники, сгруппированные по материалам (порядок
  // первых вхождений usemtl — как Surface'ы у ObjParser flame_3d).
  final positions = <Vector3>[];
  final uvs = <Vector2>[];
  final matOrder = <String>[];
  final facesByMat = <String, List<_Tri>>{};
  String? curMat;
  for (final line in objText.split('\n')) {
    if (line.startsWith('v ')) {
      final q = line.split(' ');
      positions.add(
        Vector3(double.parse(q[1]), double.parse(q[2]), double.parse(q[3])),
      );
    } else if (line.startsWith('vt ')) {
      final q = line.split(' ');
      uvs.add(Vector2(double.parse(q[1]), double.parse(q[2])));
    } else if (line.startsWith('usemtl ')) {
      curMat = line.substring('usemtl '.length).trim();
      if (!matOrder.contains(curMat)) {
        matOrder.add(curMat);
        facesByMat[curMat] = [];
      }
    } else if (line.startsWith('f ') && curMat != null) {
      final q = line.split(' ')..removeAt(0);
      if (q.length != 3) {
        continue; // ObjParser flame_3d тоже берёт только треугольники.
      }
      final corners = <({int v, int t})>[];
      for (final token in q) {
        final p = token.split('/');
        corners.add((
          v: int.parse(p[0]) - 1,
          t: p.length > 1 && p[1].isNotEmpty ? int.parse(p[1]) - 1 : -1,
        ));
      }
      facesByMat[curMat]!.add((
        v0: corners[0].v,
        t0: corners[0].t,
        v1: corners[1].v,
        t1: corners[1].t,
        v2: corners[2].v,
        t2: corners[2].t,
      ));
    }
  }

  // Связные компоненты граней внутри каждого материала -> части.
  final partFaces = <String, Map<String, List<_Tri>>>{};
  for (final mat in matOrder) {
    final faces = facesByMat[mat]!;
    final uf = _UnionFind(positions.length);
    for (final tri in faces) {
      uf.union(tri.v0, tri.v1);
      uf.union(tri.v1, tri.v2);
    }
    final compVerts = <int, Set<int>>{};
    for (final tri in faces) {
      for (final v in [tri.v0, tri.v1, tri.v2]) {
        compVerts.putIfAbsent(uf.find(v), () => <int>{}).add(v);
      }
    }
    final partOfComp = <int, String>{};
    compVerts.forEach((root, vs) {
      var cx = 0.0;
      var cy = 0.0;
      for (final v in vs) {
        cx += positions[v].x;
        cy += positions[v].y;
      }
      partOfComp[root] = _classifyComponent(
        mat,
        cx / vs.length,
        cy / vs.length,
        model: name,
      );
    });
    for (final tri in faces) {
      var part = partOfComp[uf.find(tri.v0)]!;
      if (name == 'man' || name == 'man2') {
        // Ноги man — ОДИН связный компонент (сшиты через таз): грани ниже
        // пояса режутся по знаку X центроида. Вершины шва дублируются в
        // мешах частей (дедупликация по (v,t) внутри части), поэтому каждая
        // нога двигается независимо; средняя полоска остаётся телом (таз).
        final cx =
            (positions[tri.v0].x +
                positions[tri.v1].x +
                positions[tri.v2].x) /
            3;
        final cy =
            (positions[tri.v0].y +
                positions[tri.v1].y +
                positions[tri.v2].y) /
            3;
        part = cy < 0.94
            ? (cx.abs() > 0.02 ? (cx < 0 ? 'leg_l' : 'leg_r') : 'body')
            : part;
      }
      (partFaces.putIfAbsent(part, () => {})[mat] ??= []).add(tri);
    }
  }

  // Меши частей: по Surface на материал. Вершины дедуплицируются по паре
  // (v, t) — та же семантика равенства Vertex у парсера flame_3d (нормали
  // в OBJ отсутствуют, цвет белый, скина нет).
  final materials = <String, SpatialMaterial>{};
  final parts = <CharacterPart>[];
  for (final partName in _partOrder) {
    final byMat = partFaces[partName];
    if (byMat == null || byMat.isEmpty) {
      continue; // у модели нет такой части (например, у man — только body).
    }
    final mesh = Mesh();
    byMat.forEach((mat, faces) {
      final material = materials.putIfAbsent(
        mat,
        () => SpatialMaterial(
          albedoColor: matKd[mat] ?? const Color(0xFFFFFFFF),
        ),
      );
      final keyToIndex = <(int, int), int>{};
      final vertices = <Vertex>[];
      final indices = <int>[];
      for (final tri in faces) {
        // Угол k получает UV файла в порядке [0, 2, 1] — как ObjParser.
        final corners = <({int v, int t})>[
          (v: tri.v0, t: tri.t0),
          (v: tri.v1, t: tri.t2),
          (v: tri.v2, t: tri.t1),
        ];
        for (final c in corners) {
          final key = (c.v, c.t);
          var idx = keyToIndex[key];
          if (idx == null) {
            idx = vertices.length;
            keyToIndex[key] = idx;
            vertices.add(
              Vertex(
                position: positions[c.v],
                texCoord: c.t >= 0 ? uvs[c.t] : Vector2.zero(),
              ),
            );
          }
          indices.add(idx);
        }
      }
      mesh.addSurface(
        Surface(vertices: vertices, indices: indices, material: material),
      );
    });
    parts.add(
      CharacterPart(
        name: partName,
        mesh: mesh,
        pivot: _pivotFor(partName, model: name),
      ),
    );
  }
  return _ParsedCharacter(parts, materials, matTex);
}