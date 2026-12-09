import 'dart:math';

import 'package:flame_3d/game.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:moscow_gta/game/follow_camera.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('камера раскачивается по дуге, а не перепрыгивает на противоположную сторону', () {
    final cam = FollowCamera3D(following: Vector3.zero());
    cam.chaseHeading = 0;
    cam.update(0.016);
    expect(cam.currentHeading, closeTo(0, 1e-9));

    // Мгновенный разворот на 180°: курс камеры не должен прыгнуть.
    cam.chaseHeading = pi;
    cam.update(0.016);
    expect(cam.currentHeading!, lessThan(0.2));

    // Плавный доворот (экспоненциальное сглаживание + потолок скорости)
    // завершается примерно за 1.5 с.
    for (var i = 0; i < 90; i++) {
      cam.update(0.016);
    }
    expect(cam.currentHeading!, closeTo(pi, 0.1));
  });

  test('во время раскачивания камера не пролетает сквозь цель', () {
    final cam = FollowCamera3D(following: Vector3.zero());
    cam.chaseHeading = 0;
    for (var i = 0; i < 60; i++) {
      cam.update(0.016);
    }

    // Разворот на 180°: позиция камеры идёт дугой и не приближается
    // к персонажу ближе пары метров.
    cam.chaseHeading = pi;
    for (var i = 0; i < 60; i++) {
      cam.update(0.016);
      final dist = sqrt(cam.position.x * cam.position.x + cam.position.z * cam.position.z);
      expect(dist, greaterThan(1.5));
    }
  });

  test('без курса камера стоит позади по -Z', () {
    final cam = FollowCamera3D(following: Vector3.zero());
    for (var i = 0; i < 60; i++) {
      cam.update(0.016);
    }
    expect(cam.position.x, closeTo(0, 0.01));
    expect(cam.position.z, closeTo(-FollowCamera3D.baseBack, 0.01));
    expect(cam.currentHeading, isNull);
  });
}