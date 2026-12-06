import 'package:moscow_gta/game/systems/day_night.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('DayNightCycle', () {
    test('полдень — максимум яркости, полночь — ночь', () {
      final DayNightCycle c = DayNightCycle(startTime: 0.5);
      expect(c.brightness, closeTo(1.0, 1e-9));

      c.time = 0.0;
      expect(c.brightness, 0.0);
    });

    test('рассвет и закат — нулевая высота солнца', () {
      final DayNightCycle c = DayNightCycle();
      c.time = 0.25;
      expect(c.sunElevation, closeTo(0.0, 1e-9));
      c.time = 0.75;
      expect(c.sunElevation, closeTo(0.0, 1e-9));
    });

    test('яркость не убывает от рассвета к полудню', () {
      final DayNightCycle c = DayNightCycle();
      double prev = -1;
      for (double t = 0.25; t <= 0.5 + 1e-9; t += 0.05) {
        c.time = t;
        expect(c.brightness, greaterThanOrEqualTo(prev - 1e-9));
        prev = c.brightness;
      }
    });

    test('солнце не уходит ниже y=6 (даже ночью)', () {
      final DayNightCycle c = DayNightCycle();
      for (double t = 0; t < 1.0; t += 0.05) {
        c.time = t;
        expect(c.sunPosition.$2, greaterThanOrEqualTo(6.0));
      }
    });

    test('время заворачивается после конца цикла', () {
      final DayNightCycle c = DayNightCycle(cycleSeconds: 10, startTime: 0.9);
      c.update(2); // 0.9 + 0.2 = 1.1 -> 0.1
      expect(c.time, closeTo(0.1, 1e-9));
    });

    test('старт по умолчанию — утро (светло)', () {
      final DayNightCycle c = DayNightCycle();
      expect(c.brightness, greaterThan(0.5));
    });
  });
}