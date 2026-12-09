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

  test('у ЗАЗ-966 свои колёса — игровые не добавляются', () {
    expect(zaz966.ownWheels, isTrue);
    expect(zaz966.wheelPositions, isEmpty);
    // У остальных машин колёса игровые.
    for (final spec in carModels.where((s) => s != zaz966)) {
      expect(spec.ownWheels, isFalse);
      expect(spec.wheelPositions, hasLength(4));
    }
  });
}