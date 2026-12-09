import 'package:flame/flame.dart';
import 'package:flame_3d/parser.dart';
import 'package:flutter_test/flutter_test.dart';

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