import 'package:flame_3d/parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moscow_gta/game/entities/car_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('все кузовы парсятся ObjParser-ом', () async {
    for (final spec in carModels) {
      final model = await ModelParser.parse('models/${spec.objFile}');
      final mesh = model.nodes[0]!.mesh!;
      expect(mesh.vertexCount, greaterThan(1000), reason: spec.name);
      expect(mesh.surfaceCount, greaterThan(0), reason: spec.name);
    }
  });

  test('детализированные модели со своими колёсами — игровые не добавляются', () {
    for (final spec in carModels) {
      if (spec.ownWheels) {
        expect(spec.wheelPositions, isEmpty, reason: spec.name);
      }
    }
  });

  test('список машин — ровно четыре имени (20 дек: Mustang, автобус и Kenworth убраны)', () {
    expect(
      carModels.map((m) => m.name).toList(),
      <String>[
        'ГАЗ-24 Волга',
        'ВАЗ-2101 «Жигули» (зелёная)',
        'VAZ-2107',
        'УАЗ-452 «Буханка» (полиция)',
      ],
    );
  });

  test('экран выбора после заставки — ровно 4 машины (20 дек 2026)', () {
    expect(
      selectableCars.map((m) => m.name).toList(),
      <String>[
        'ГАЗ-24 Волга',
        'ВАЗ-2101 «Жигули» (зелёная)',
        'VAZ-2107',
        'УАЗ-452 «Буханка» (полиция)',
      ],
    );
    // все выбираемые машины — на карте (иначе spawnInCar не найдёт)
    for (final spec in selectableCars) {
      expect(carModels.contains(spec), isTrue, reason: spec.name);
    }
  });
}
