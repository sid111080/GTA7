import 'package:moscow_gta/game/systems/mission_system.dart';
import 'package:moscow_gta/game/world/city_map.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late CityMap city;

  setUp(() {
    city = CityMap.generate(seed: 7);
    MissionSystem.highScores.clear();
  });

  group('MissionSystem', () {
    test('генерирует 3 посылки и точку доставки в границах карты', () {
      final MissionSystem m = MissionSystem(city: city);

      expect(m.packages, hasLength(3));
      for (final MapPoint p in m.packages) {
        expect(p.x, inInclusiveRange(city.minX, city.maxX));
        expect(p.z, inInclusiveRange(city.minZ, city.maxZ));
      }
      expect(m.delivery.x, inInclusiveRange(city.minX, city.maxX));
      expect(m.delivery.z, inInclusiveRange(city.minZ, city.maxZ));

      // Начальное состояние.
      expect(m.phase, MissionPhase.collect);
      expect(m.timeRemaining, MissionSystem.missionDuration);
      expect(m.health, 100);
      expect(m.score, 0);
      expect(m.collectedCount, 0);
    });

    test('все точки миссии далеко друг от друга', () {
      final MissionSystem m = MissionSystem(city: city);
      final List<MapPoint> all = <MapPoint>[...m.packages, m.delivery];

      for (int i = 0; i < all.length; i++) {
        for (int j = i + 1; j < all.length; j++) {
          final double dx = all[i].x - all[j].x;
          final double dz = all[i].z - all[j].z;
          expect(dx * dx + dz * dz, greaterThanOrEqualTo(14 * 14));
        }
      }
    });

    test('генерация устойчива к разным зернам', () {
      for (int seed = 0; seed < 50; seed++) {
        final MissionSystem m = MissionSystem(city: city, seed: seed);
        expect(m.packages, hasLength(3));
        // Если бы точек не нашлось, points[3] бросил бы исключение раньше.
        expect(m.delivery.x, isA<double>());
      }
    });

    test('сбор всех посылок переводит в фазу доставки', () {
      final MissionSystem m = MissionSystem(city: city);

      for (final MapPoint p in m.packages) {
        m.tryCollect(p.x, p.z);
      }

      expect(m.collectedCount, 3);
      expect(m.phase, MissionPhase.deliver);
      expect(m.score, 3 * MissionSystem.packageScore);
    });

    test('доставка приносит победу со счётом и бонусом за скорость', () {
      final MissionSystem m = MissionSystem(city: city);

      for (final MapPoint p in m.packages) {
        m.tryCollect(p.x, p.z);
      }
      m.update(60); // тратим минуту — остаётся 120 секунд
      m.tryDeliver(m.delivery.x, m.delivery.z);

      expect(m.phase, MissionPhase.won);
      expect(m.score, 300 + 120 * 5);
      expect(MissionSystem.highScores, contains(m.score));
    });

    test('расширенный радиус подбирает посылку издалека', () {
      final MissionSystem m = MissionSystem(city: city);
      final MapPoint p = m.packages.first;

      // В 4 метрах обычным радиусом не достаём, а радиусом 5 — да.
      m.tryCollect(p.x + 4, p.z);
      expect(m.collectedCount, 0);
      m.tryCollect(p.x + 4, p.z, radius: 5);
      expect(m.collectedCount, 1);
    });

    test('доставка до сбора всех посылок не засчитывается', () {
      final MissionSystem m = MissionSystem(city: city);

      m.tryCollect(m.packages.first.x, m.packages.first.z);
      m.tryDeliver(m.delivery.x, m.delivery.z);

      expect(m.phase, MissionPhase.collect);
      expect(m.score, MissionSystem.packageScore);
    });

    test('таймер ведёт обратный отсчёт и завершает поражением', () {
      final MissionSystem m = MissionSystem(city: city);

      m.update(100);
      expect(m.timeRemaining, closeTo(80, 1e-9));

      m.update(80);
      expect(m.phase, MissionPhase.lost);
      expect(m.timeRemaining, 0);
    });

    test('урон и период неуязвимости', () {
      final MissionSystem m = MissionSystem(city: city);

      m.damage(25);
      expect(m.health, 75);
      expect(m.invulnerable, isTrue);

      // Во время неуязвимости урон не проходит.
      m.damage(25);
      expect(m.health, 75);

      // Неуязвимость кончилась — следующий удар проходит.
      m.update(1.1);
      m.damage(25);
      expect(m.health, 50);
    });

    test('нулевое здоровье — поражение', () {
      final MissionSystem m = MissionSystem(city: city);

      for (int i = 0; i < 4; i++) {
        m.damage(25);
        m.update(1.1); // ждём окончания неуязвимости
      }

      expect(m.health, 0);
      expect(m.phase, MissionPhase.lost);
    });

    test('наезд машины вредит только движущейся и близкой', () {
      final MissionSystem m = MissionSystem(city: city);

      // Медленная машина — не вредит.
      m.handleCarContact(0, 0, 1.0, 0, 0);
      expect(m.health, 100);

      // Быстрая и рядом — вредит.
      m.handleCarContact(1, 0, 5.0, 0, 0);
      expect(m.health, 75);

      m.update(1.1);

      // Быстрая, но далеко — не вредит.
      m.handleCarContact(50, 50, 5.0, 0, 0);
      expect(m.health, 75);
    });

    test('reset возвращает исходное состояние', () {
      final MissionSystem m = MissionSystem(city: city);

      m.tryCollect(m.packages.first.x, m.packages.first.z);
      m.update(50);
      m.damage(25);
      m.reset();

      expect(m.phase, MissionPhase.collect);
      expect(m.collectedCount, 0);
      expect(m.score, 0);
      expect(m.health, 100);
      expect(m.timeRemaining, MissionSystem.missionDuration);
      expect(m.invulnerable, isFalse);
    });
  });
}