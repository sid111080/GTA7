import 'package:flame_3d/parser.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moscow_gta/game/entities/car_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('ЗАЗ-966: новая детализированная модель парсится ObjParser-ом', () async {
    final model = await ModelParser.parse('models/${zaz966.objFile}');
    final mesh = model.nodes[0]!.mesh!;

    // 190 040 треугольников — вершин должно быть заметно больше 100 тысяч.
    expect(mesh.vertexCount, greaterThan(100000));
    // 7 материалов из zaz966_car.mtl — по поверхности на каждый.
    expect(mesh.surfaceCount, 7);
  });

  test('все модели детализированные — свои колёса, игровые не добавляются', () {
    for (final spec in carModels) {
      expect(spec.ownWheels, isTrue, reason: spec.name);
      expect(spec.wheelPositions, isEmpty, reason: spec.name);
    }
  });

  test('все модели трафика парсятся ObjParser-ом', () async {
    for (final spec in carModels) {
      final model = await ModelParser.parse('models/${spec.objFile}');
      final mesh = model.nodes[0]!.mesh!;
      expect(mesh.vertexCount, greaterThan(1000), reason: spec.name);
      expect(mesh.surfaceCount, greaterThan(0), reason: spec.name);
    }
  });
}