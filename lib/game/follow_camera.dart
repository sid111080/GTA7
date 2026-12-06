import 'dart:math';

import 'package:flame_3d/camera.dart';
import 'package:flame_3d/game.dart';

/// Follow-камера сверху-под-углом в духе GTA 1/2, но в объёмном мире.
///
/// Держится на смещении над целью и плавно догоняет её через lerp-сглаживание
/// ([smoothing]). Базовый наклон около 60° ниже горизонта (высота ~14 м, позади
/// ~8 м при fovY 60° — видно примерно 20×20 метров). Когда игрок за рулём,
/// камера следует за машиной и [zoomSpeed]-зум отъезжает и поднимается
/// пропорционально скорости.
class FollowCamera3D extends CameraComponent3D {
  FollowCamera3D({required this.following}) {
    fovY = 60;
    projection = CameraProjection.perspective;
    // Стартовая позиция — сразу за целью, чтобы камера не «подлетала» из начала
    // координат.
    position.setValues(
      following.x,
      following.y + baseHeight,
      following.z + baseBack,
    );
    target.setFrom(following);
  }

  /// Точка, за которой следует камера. Цель можно перенаправлять: на пешеходе —
  /// на [Player.position], за рулём — на позицию машины.
  Vector3 following;

  // Базовое смещение камеры (без зума): выше по Y и позади по +Z.
  static const double baseHeight = 14;
  static const double baseBack = 8;

  /// Скорость сглаживания движения камеры (чем больше, тем резче догоняет).
  double smoothing = 6.0;

  /// Скорость следуемого объекта (м/с) для зума. Игра выставляет скорость
  /// машины, когда игрок за рулём, и 0 — когда игрок пешком.
  double zoomSpeed = 0;

  /// Угол «морды» машины (радианы) для догоняющего режима. Когда задан (игрок за
  /// рулём), камера встаёт позади машины по её курсу, поэтому «вперёд/вверх»
  /// всегда уводит вдаль от камеры. Когда null (игрок пешком) — фиксированное
  /// смещение позади по +Z.
  double? chaseHeading;

  /// Скорость, при которой зум максимален (для нормировки).
  static const double zoomMaxSpeed = 12;

  /// Насколько камера отъезжает/поднимается на максимальной скорости (доля).
  static const double zoomAmount = 0.6;

  @override
  void update(double dt) {
    super.update(dt);

    // Коэффициент зума: 1 на месте, до 1 + zoomAmount на максимальной скорости.
    final double zoom =
        1 + (zoomSpeed.abs() / zoomMaxSpeed).clamp(0.0, 1.0) * zoomAmount;
    final double height = baseHeight * zoom;
    final double back = baseBack * zoom;

    // Смещение камеры: в догоняющем режиме — позади машины по её курсу (иначе
    // «вперёд» уходило бы в камеру и управление казалось инвертированным),
    // в пешем — фиксированное (позади по +Z).
    final double? heading = chaseHeading;
    final double offX;
    final double offZ;
    if (heading != null) {
      offX = -sin(heading) * back;
      offZ = -cos(heading) * back;
    } else {
      offX = 0;
      offZ = back;
    }

    // Коэффициент lerp за кадр, ограниченный чтобы не «перелетать» цель.
    final double t = (smoothing * dt).clamp(0.0, 1.0);

    // Плавное приближение к желаемой позиции без аллокаций на кадр.
    position.x += (following.x + offX - position.x) * t;
    position.y += (following.y + height - position.y) * t;
    position.z += (following.z + offZ - position.z) * t;

    // Смотрим на цель, приподняв её на метр, чтобы объект был в центре кадра.
    target.setFrom(following);
    target.y += 1.0;
  }
}