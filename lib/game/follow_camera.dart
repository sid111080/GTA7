import 'dart:math';

import 'package:flame_3d/camera.dart';
import 'package:flame_3d/game.dart';

import 'world/city_map.dart';

/// Камера от третьего лица в духе GTA 3+: держится позади персонажа на
/// уровне глаз и следует за его направлением.
///
/// Плавно догоняет цель через lerp-сглаживание ([smoothing]). Базовое
/// смещение: ~3.2 м вверх и ~5.2 м позади (при fovY 60° персонаж в центре
/// кадра, впереди видна дорога). Когда игрок за рулём, камера следует за
/// машиной, а зум от [zoomSpeed] отъезжает и поднимается пропорционально
/// скорости. Если желаемая позиция оказывается внутри здания, камера
/// подтягивается к цели ([city] — источник коллизий).
class FollowCamera3D extends CameraComponent3D {
  FollowCamera3D({required this.following}) {
    fovY = 60;
    projection = CameraProjection.perspective;
    // Стартовая позиция — сразу позади цели (направление +Z), чтобы камера
    // не «подлетала» из начала координат.
    position.setValues(
      following.x,
      following.y + baseHeight,
      following.z - baseBack,
    );
    target.setFrom(following);
  }

  /// Точка, за которой следует камера. Цель можно перенаправлять: на пешеходе —
  /// на [Player.position], за рулём — на позицию машины.
  Vector3 following;

  /// Карта города — источник коллизий для отъезда камеры от зданий.
  /// Может быть не задана (например, в тестах).
  CityMap? city;

  // Базовое смещение камеры (без зума): вверх по Y и позади по направлению,
  // противоположному курсу цели.
  static const double baseHeight = 3.2;
  static const double baseBack = 5.2;

  /// На сколько поднять точку взгляда над якорем цели (уровень груди
  /// пешехода / середина машины) — объект оказывается в центре кадра.
  static const double lookAhead = 1.2;

  /// Скорость сглаживания движения камеры (чем больше, тем резче догоняет).
  double smoothing = 5.0;

  /// Скорость сглаживания курса камеры: экспоненциальное приближение, поэтому
  /// доворот плавно разгоняется и плавно тормозит (без рывка в конце).
  /// Чем меньше, тем «кинематографичнее» и плавнее поворот.
  double headingSmooth = 3.5;

  /// Скорость следуемого объекта (м/с) для зума. Игра выставляет скорость
  /// машины, когда игрок за рулём, и 0 — когда игрок пешком.
  double zoomSpeed = 0;

  /// Целевой угол «морды» следуемого объекта (радианы). Камера встаёт позади
  /// объекта по его курсу, поэтому «вперёд/вверх» всегда уводит вдаль от
  /// камеры. Игра выставляет его и пешком (направление игрока), и за рулём
  /// (курс машины). Когда null — камера стоит позади по −Z (цель смотрит
  /// в +Z).
  double? chaseHeading;

  /// Текущий сглаженный курс камеры (радианы) — фактически используемый для
  /// размещения. Игра пересчитывает ввод игрока относительно него: управление
  /// привязано к тому, куда камера реально смотрит, а не куда она спешит.
  double? currentHeading;

  /// Максимальная скорость раскачивания камеры вокруг цели (рад/с) — потолок
  /// для очень больших разворотов. Обычные повороты идут медленнее, по
  /// экспоненциальному сглаживанию [headingSmooth].
  static const double maxTurnRate = 4.0;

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

    // Сглаживание курса по кратчайшей дуге: при мгновенном развороте цели
    // камера доворачивается постепенно, а не перепрыгивает на противоположную
    // сторону (иначе пролетала бы сквозь здания и персонажа).
    final double? targetHeading = chaseHeading;
    double? heading;
    if (targetHeading != null) {
      final double cur = currentHeading ?? targetHeading;
      double diff = targetHeading - cur;
      while (diff > pi) {
        diff -= 2 * pi;
      }
      while (diff < -pi) {
        diff += 2 * pi;
      }
      // Экспоненциальное сглаживание с потолком скорости: плавный разгон и
      // торможение, а на очень больших разворотах — ограниченная скорость.
      final double ease = (headingSmooth * dt).clamp(0.0, 1.0);
      final double maxStep = maxTurnRate * dt;
      currentHeading = cur + (diff * ease).clamp(-maxStep, maxStep);
      heading = currentHeading;
    } else {
      currentHeading = null;
    }

    // Смещение: позади объекта по его курсу (если курс не задан — позади по
    // −Z, цель смотрит в +Z).
    final double offX;
    final double offZ;
    if (heading != null) {
      offX = -sin(heading) * back;
      offZ = -cos(heading) * back;
    } else {
      offX = 0;
      offZ = -back;
    }

    // Отъезд от зданий: если желаемая точка внутри здания, подтягиваем её к
    // цели, пока не окажемся на открытом месте.
    double scale = 1.0;
    final CityMap? city = this.city;
    if (city != null) {
      while (
          scale > 0.15 &&
          _insideBuilding(
            following.x + offX * scale,
            following.z + offZ * scale,
            city,
          )) {
        scale -= 0.15;
      }
    }
    final double wantX = following.x + offX * scale;
    final double wantZ = following.z + offZ * scale;

    // Коэффициент lerp за кадр, ограниченный чтобы не «перелетать» цель.
    final double t = (smoothing * dt).clamp(0.0, 1.0);

    // Плавное приближение к желаемой позиции без аллокаций на кадр.
    position.x += (wantX - position.x) * t;
    position.y += (following.y + height - position.y) * t;
    position.z += (wantZ - position.z) * t;

    // Смотрим на цель, приподняв её до уровня груди, чтобы объект был в
    // центре кадра.
    target.setFrom(following);
    target.y += lookAhead;
  }

  /// Находится ли точка ([x], [z]) внутри любого здания (с небольшим запасом).
  bool _insideBuilding(double x, double z, CityMap city) {
    for (final CollisionBox box in city.collisionBoxes) {
      if (box.overlaps(x, z, 0.3)) {
        return true;
      }
    }
    return false;
  }
}