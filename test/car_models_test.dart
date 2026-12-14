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

  test('Mustang — каталожная модель (GLB) со своими колёсами', () {
    // Раньше — процедурная модель с игровыми колёсами-цилиндрами, потом
    // Normalized OBJ (tool/process_mustang.py); с 14 дек — GLB-копия
    // каталожной модели (tool/build_mustang_glb.py), свои колёса в
    // геометрии, текстуры в MTL.
    expect(mustang.ownWheels, isTrue);
    expect(mustang.objFile, 'traffic/mustang.glb');
    expect(mustang.wheelPositions, isEmpty);
  });
}
