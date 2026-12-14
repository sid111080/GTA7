import 'dart:math';

import 'package:flame_3d/game.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moscow_gta/game/entities/player.dart';
import 'package:moscow_gta/game/systems/input_system.dart';
import 'package:moscow_gta/game/world/city_map.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Спавн игры (moscow_game.dart): точка тротуара (16, ·, -16). (0,0) больше
  // не годится: в центре карты стоит Сталинская высотка и её футпринт
  // towerCollision (25×45 m) держит игрока внутри.
  final Vector3 spawn = Vector3(16, 0, -16);

  Player makePlayer() => Player(
    input: InputSystem(),
    city: CityMap.generate(seed: 1),
    startPosition: spawn,
  );

  test('ввод пересчитывается относительно камеры: W уводит вдаль от камеры', () {
    final player = makePlayer();
    // Камера смотрит в +X (курсовой угол pi/2): «вверх» джойстика/W должен
    // вести игрока в +X, а не в -Z.
    player.cameraHeading = pi / 2;
    player.input.setKeyboard(0, -1); // W — «вглубь экрана» = отрицательный Z.

    player.update(0.016);

    expect(player.position.x, greaterThan(spawn.x));
    expect(player.position.z, closeTo(spawn.z, 1e-9));
    expect(player.facing, closeTo(pi / 2, 1e-9));
  });

  test('D при развёрнутой камере — в экранно-право', () {
    final player = makePlayer();
    player.cameraHeading = pi / 2;
    player.input.setKeyboard(1, 0); // D — вправо.

    player.update(0.016);

    // Экранно-право при h = pi/2 — это +Z (право = (-cos h, sin h) = (0, 1)).
    expect(player.position.z, greaterThan(spawn.z));
    expect(player.position.x, closeTo(spawn.x, 1e-9));
  });

  test('без камеры (cameraHeading = null) ввод не пересчитывается', () {
    final player = makePlayer();
    player.input.setKeyboard(0, -1); // W.

    player.update(0.016);

    // Старое поведение: W — в -Z мира.
    expect(player.position.z, lessThan(spawn.z));
    expect(player.position.x, closeTo(spawn.x, 1e-9));
  });
}