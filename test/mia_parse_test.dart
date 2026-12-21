import 'package:flame_3d/parser.dart';
import 'package:flame_3d/model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('MIA.glb парсится flame_3d (путь игрока)', () async {
    final Model m = await ModelParser.parse('MIA/MIA.glb');
    expect(m.nodes, isNotEmpty);
    expect(m.animations.map((a) => a.name), contains('Running'));
    final skinned = m.nodes.values.where((n) => n.mesh != null).length;
    expect(skinned, greaterThan(0));
    // ignore: avoid_print — отладочный вывод в тесте
    print('[test] MIA nodes=${m.nodes.length} meshes=$skinned '
        'anims=${m.animations.map((a) => a.name).toList()}');
  });
}
