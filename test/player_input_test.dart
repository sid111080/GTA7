import 'dart:math';

import 'package:flame_3d/game.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moscow_gta/game/entities/player.dart';
import 'package:moscow_gta/game/systems/input_system.dart';
import 'package:moscow_gta/game/world/city_map.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Player makePlayer() => Player(
    input: InputSystem(),
    city: CityMap.generate(seed: 1),
    startPosition: Vector3.zero(),
  );

  test('ввод пересчитывается относительно камеры: W уводит вдаль от камеры', () {
    final player = makePlayer();
    // Камера смотрит в +X (курсовой угол pi/2): «вверх» джойстика/W должен
    // вести игрока в +X, а не в -Z.
    player.cameraHeading = pi / 2;
    player.input.setKeyboard(0, -1); // W — «вглубь экрана» = отрицательный Z.

    player.update(0.016);

    expect(player.position.x, greaterThan(0));
    expect(player.position.z, closeTo(0, 1e-9));
    expect(player.facing, closeTo(pi / 2, 1e-9));
  });

  test('D при развёрнутой камере — в экранно-право', () {
    final player = makePlayer();
    player.cameraHeading = pi / 2;
    player.input.setKeyboard(1, 0); // D — вправо.

    player.update(0.016);

    // Экранно-право при h = pi/2 — это +Z (право = (-cos h, sin h) = (0, 1)).
    expect(player.position.z, greaterThan(0));
    expect(player.position.x, closeTo(0, 1e-9));
  });

  test('без камеры (cameraHeading = null) ввод не пересчитывается', () {
    final player = makePlayer();
    player.input.setKeyboard(0, -1); // W.

    player.update(0.016);

    // Старое поведение: W — в -Z мира.
    expect(player.position.z, lessThan(0));
    expect(player.position.x, closeTo(0, 1e-9));
  });
}