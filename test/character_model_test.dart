import 'package:flame/flame.dart';
import 'package:flame_3d/parser.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moscow_gta/game/world/character_model.dart';

/// Число различных `usemtl` в OBJ — по одному на материал. Загрузчик
/// (loadCharacterModel) назначает текстуры Surface'ам по индексу, поэтому
/// это число обязано совпадать с [Mesh.surfaceCount] (иначе текстуры не
/// встанут).
Future<int> materialCount(String name) async {
  final text = await Flame.assets.readFile('characters/$name.obj');
  final mats = <String>{};
  for (final line in text.split('\n')) {
    if (line.startsWith('usemtl ')) {
      mats.add(line.substring('usemtl '.length).trim());
    }
  }
  return mats.length;
}

/// Границы геометрии части (по всем её Surface).
({double minX, double maxX, double minY, double maxY}) boundsOf(
  CharacterPart part,
) {
  var minX = double.infinity;
  var maxX = double.negativeInfinity;
  var minY = double.infinity;
  var maxY = double.negativeInfinity;
  for (final surface in part.mesh.surfaces) {
    final pos = surface.positions;
    for (var i = 0; i < pos.length; i += 3) {
      if (pos[i] < minX) {
        minX = pos[i];
      }
      if (pos[i] > maxX) {
        maxX = pos[i];
      }
      if (pos[i + 1] < minY) {
        minY = pos[i + 1];
      }
      if (pos[i + 1] > maxY) {
        maxY = pos[i + 1];
      }
    }
  }
  return (minX: minX, maxX: maxX, minY: minY, maxY: maxY);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('модель EVA парсится: по Surface на каждый материал', () async {
    final model = await ModelParser.parse('characters/eva.obj');
    final mesh = model.nodes[0]!.mesh!;
    // 16712 вершин после обработки скриптом process_character_models.py.
    expect(mesh.vertexCount, greaterThan(16000));
    final mats = await materialCount('eva');
    expect(mats, 12);
    // Ключевой инвариант загрузчика: Surface == материалы (иначе текстуры
    // не назначатся по индексу).
    expect(mesh.surfaceCount, mats);
  });

  test('модель MAN парсится: один материал — одна Surface', () async {
    final model = await ModelParser.parse('characters/man.obj');
    final mesh = model.nodes[0]!.mesh!;
    // 3402 вершины.
    expect(mesh.vertexCount, greaterThan(3000));
    final mats = await materialCount('man');
    expect(mats, 1);
    expect(mesh.surfaceCount, mats);
  });

  test('EVA режется на части: тело, руки, ноги — без потерь геометрии', () async {
    final parts = await parseCharacterParts('eva');
    expect(
      parts.map((p) => p.name).toList(),
      ['body', 'arm_l', 'arm_r', 'leg_l', 'leg_r'],
    );

    // Треугольников ровно столько же, сколько в целом меше — разбиение
    // ничего не потеряло и ничего не продублировало.
    final whole = await ModelParser.obj.parseMesh('characters/eva.obj');
    int triCount(Mesh mesh) =>
        mesh.surfaces.fold<int>(0, (s, e) => s + e.indexCount);
    expect(
      parts.fold<int>(0, (s, p) => s + triCount(p.mesh)),
      triCount(whole),
    );

    // Набор позиций вершин совпадает с целым мешем — разбиение не перепутало
    // индексы (дедупликация у нас по (v, t), поэтому сравниваем множества).
    Set<String> posSet(Iterable<Mesh> meshes) {
      final out = <String>{};
      for (final mesh in meshes) {
        for (final surface in mesh.surfaces) {
          final pos = surface.positions;
          for (var i = 0; i < pos.length; i += 3) {
            out.add(
              '${pos[i].toStringAsFixed(5)},'
              '${pos[i + 1].toStringAsFixed(5)},'
              '${pos[i + 2].toStringAsFixed(5)}',
            );
          }
        }
      }
      return out;
    }

    expect(posSet(parts.map((p) => p.mesh)), posSet([whole]));

    // Руки — строго на своих сторонах (модель смотрит в −Z, x не инвертирован).
    final armL = parts.firstWhere((p) => p.name == 'arm_l');
    final armR = parts.firstWhere((p) => p.name == 'arm_r');
    expect(boundsOf(armL).maxX, lessThan(0));
    expect(boundsOf(armR).minX, greaterThan(0));

    // Ноги — целиком ниже линии бёдер (y < 1.05), туловище содержит голову.
    for (final name in ['leg_l', 'leg_r']) {
      expect(boundsOf(parts.firstWhere((p) => p.name == name)).maxY,
          lessThan(1.05), reason: name);
    }
    expect(boundsOf(parts.first).maxY, greaterThan(1.5));

    // Pivot'ы: плечи на уровне верха рукава, бёдра — у верха штанин.
    expect(armL.pivot.y, closeTo(1.40, 0.01));
    expect(armL.pivot.x, lessThan(0));
    expect(armR.pivot.x, greaterThan(0));
    for (final name in ['leg_l', 'leg_r']) {
      expect(parts.firstWhere((p) => p.name == name).pivot.y,
          closeTo(0.98, 0.01), reason: name);
    }
  });

  test('MAN разбит на части для танцевального клипа', () async {
    // Раньше man шёл одним мешем body; теперь (клип «Hip Hop Dancing» из
    // assets/Man/man_animation.glb) модель режется на pivot'ы конечностей.
    final parts = await parseCharacterParts('man');
    final names = parts.map((p) => p.name).toSet();
    expect(
      names,
      containsAll(<String>['body', 'arm_l', 'arm_r', 'leg_l', 'leg_r']),
    );
    // Пивоты ног man — у верха ноги (y≈0.93), руки — у плеча (y≈1.40).
    for (final name in <String>['leg_l', 'leg_r']) {
      expect(parts.firstWhere((p) => p.name == name).pivot.y,
          closeTo(0.93, 0.01), reason: name);
    }
    for (final name in <String>['arm_l', 'arm_r']) {
      expect(parts.firstWhere((p) => p.name == name).pivot.y,
          closeTo(1.40, 0.01), reason: name);
    }
  });

  test('UV MAN в диапазоне [0, 1] — обработка не вывела их за пределы', () async {
    // Скрипт обработки флипит ориентацию (v = 1 − v) и заворачивает UV в
    // [0, 1). Все VT-координаты MAN должны остаться в диапазоне — иначе
    // clamp-to-edge выборки дадут артефакты.
    final text = await Flame.assets.readFile('characters/man.obj');
    var count = 0;
    for (final line in text.split('\n')) {
      if (!line.startsWith('vt ')) {
        continue;
      }
      final parts = line.split(' ');
      final u = double.parse(parts[1]);
      final v = double.parse(parts[2]);
      expect(u, inInclusiveRange(0.0, 1.0), reason: 'u=$u');
      expect(v, inInclusiveRange(0.0, 1.0), reason: 'v=$v');
      count++;
    }
    expect(count, greaterThan(100));
  });
}