import 'dart:math';

/// Цикл дня и ночи: время суток 0..1 (0 — полночь, 0.25 — рассвет,
/// 0.5 — полдень, 0.75 — закат).
///
/// Чистый Dart — яркость и положение солнца тестируются без рендера.
/// [MoscowGame] использует цикл, чтобы двигать «солнце»-источник по дуге
/// и плавно менять освещение сцены.
class DayNightCycle {
  DayNightCycle({this.cycleSeconds = 240, double startTime = 0.35})
    : time = startTime;

  /// Длина полного цикла суток, секунд.
  final double cycleSeconds;

  /// Время суток 0..1 (текущее состояние, тикает в [update]).
  double time;

  /// Шаг цикла: переводит время в 0..1.
  void update(double dt) {
    time = (time + dt / cycleSeconds) % 1.0;
  }

  /// Высота солнца: -1 (полночь, под горизонтом) .. 1 (полдень, зенит).
  double get sunElevation => sin((time - 0.25) * 2 * pi);

  /// Яркость сцены 0..1: 0 — ночь, 1 — день. Мягкая кривая (степень 0.6),
  /// чтобы сумерки длились чуть дольше геометрического горизонта.
  double get brightness {
    final double e = sunElevation;
    return e <= 0 ? 0.0 : pow(e, 0.6).toDouble();
  }

  /// Положение «солнца» для точечного источника: дуга с востока (+X) на
  /// запад (-X); ночью прижимается к горизонту (y ≥ 6).
  (double, double, double) get sunPosition {
    final double a = (time - 0.25) * 2 * pi;
    return (cos(a) * 60, max(6, sunElevation * 55), 25);
  }
}