import 'dart:math';

import '../world/city_map.dart';

/// Фаза миссии.
enum MissionPhase {
  /// Сбор трёх посылок.
  collect,

  /// Все посылки собраны — нужно отвезти их в точку доставки.
  deliver,

  /// Миссия выполнена: посылки доставлены.
  won,

  /// Миссия провалена: вышло время или кончилось здоровье.
  lost,
}

/// Точка на карте (позиция посылки или точки доставки).
class MapPoint {
  const MapPoint(this.x, this.z);

  final double x;
  final double z;
}

/// Система миссий: 3 посылки на тротуарах кварталов, точка доставки, таймер,
/// счёт и здоровье игрока.
///
/// Чистый Dart — без зависимостей от Flutter и рендера: правила миссии
/// тестируются отдельно от 3D-сцены. Визуал (маркеры-посылки) и HUD только
/// читают состояние отсюда и сообщают о действиях игрока.
class MissionSystem {
  // Поля публичные (инициализирующие формалы): приватные именованные
  // параметры Dart не допускает, а линт требует this-формалы.
  MissionSystem({required this.city, this.seed = 11}) {
    _generate();
  }

  /// Карта города — источник кварталов для расстановки точек миссии.
  final CityMap city;

  /// зерно генерации точек (перезапускается в [reset]).
  final int seed;

  /// Длительность миссии, секунд (3 минуты).
  static const double missionDuration = 180;

  /// Очки за одну собранную посылку.
  static const int packageScore = 100;

  /// Урон при наезде машины на пешехода.
  static const int damagePerHit = 25;

  /// Радиус подбора посылки, м.
  static const double collectRadius = 2.0;

  /// Радиус зоны доставки, м.
  static const double deliverRadius = 2.5;

  /// Скорость машины, с которой наезд считается опасным, м/с.
  static const double _hitSpeedThreshold = 2.0;

  /// Радиус наезда машины на игрока, м.
  static const double _hitRadius = 2.0;

  /// Минимальная дистанция между точками миссии, м.
  static const double _minPointDistance = 15;

  /// Таблица рекордов в памяти (лучшие 5 результатов, по убыванию).
  static final List<int> highScores = <int>[];

  /// Позиции трёх посылок.
  late List<MapPoint> packages;

  /// Точка доставки (появляется после сбора всех посылок).
  late MapPoint delivery;

  /// Какие посылки уже собраны.
  late List<bool> collected;

  /// Текущая фаза миссии.
  late MissionPhase phase;

  /// Оставшееся время, секунд.
  late double timeRemaining;

  /// Текущий счёт.
  late int score;

  /// Здоровье игрока, 0..100.
  late double health;

  /// Оставшееся «время неуязвимости» после наезда, секунд.
  double _invulnTime = 0;

  /// Есть ли сейчас неуязвимость (после наезда машина не «топит» игрока
  /// мгновенно).
  bool get invulnerable => _invulnTime > 0;

  /// Сколько посылок уже собрано.
  int get collectedCount => collected.where((c) => c).length;

  /// Генерирует (или перегенерирует) состояние миссии по зерну.
  void _generate() {
    final Random rng = Random(seed);
    // 3 посылки + точка доставки: все точки далеко друг от друга.
    final List<MapPoint> points = _pickDistinctPoints(rng, count: 4);
    packages = points.sublist(0, 3);
    delivery = points[3];
    collected = List<bool>.filled(packages.length, false);
    phase = MissionPhase.collect;
    timeRemaining = missionDuration;
    score = 0;
    health = 100;
    _invulnTime = 0;
  }

  /// подбирает [count] точек на тротуарах случайных кварталов, попарно не
  /// ближе [_minPointDistance] метров.
  List<MapPoint> _pickDistinctPoints(Random rng, {required int count}) {
    final List<MapPoint> points = <MapPoint>[];
    final double edge = city.blockSize / 2 - 1.2; // тротуар у края квартала
    final double minDistSq = _minPointDistance * _minPointDistance;
    var guard = 0;
    while (points.length < count && guard < 400) {
      guard++;
      final double bx = city.blockCenters[rng.nextInt(city.blockCenters.length)];
      final double bz = city.blockCenters[rng.nextInt(city.blockCenters.length)];
      // Случайная сторона квартала; вдоль стороны — небольшой разброс.
      final double along = (rng.nextDouble() - 0.5) * (city.blockSize - 6);
      final double x;
      final double z;
      switch (rng.nextInt(4)) {
        case 0:
          x = bx + along;
          z = bz - edge;
        case 1:
          x = bx + along;
          z = bz + edge;
        case 2:
          x = bx - edge;
          z = bz + along;
        default:
          x = bx + edge;
          z = bz + along;
      }
      if (points.any((MapPoint p) => _distSq(p.x, p.z, x, z) < minDistSq)) {
        continue;
      }
      points.add(MapPoint(x, z));
    }
    return points;
  }

  /// Кадр миссии: обратный отсчёт времени и таймер неуязвимости.
  void update(double dt) {
    if (phase == MissionPhase.won || phase == MissionPhase.lost) {
      return;
    }
    if (_invulnTime > 0) {
      _invulnTime = max(0, _invulnTime - dt);
    }
    timeRemaining -= dt;
    if (timeRemaining <= 0) {
      timeRemaining = 0;
      _end(MissionPhase.lost);
    }
  }

  /// Попытка подобрать посылку в точке ([x], [z]). Счёт начисляется сразу;
  /// когда собраны все — миссия переходит в фазу доставки. [radius] можно
  /// расширить для машины (подбор с капота).
  void tryCollect(double x, double z, {double radius = collectRadius}) {
    if (phase != MissionPhase.collect) {
      return;
    }
    final double rSq = radius * radius;
    for (int i = 0; i < packages.length; i++) {
      if (collected[i]) {
        continue;
      }
      if (_distSq(x, z, packages[i].x, packages[i].z) <= rSq) {
        collected[i] = true;
        score += packageScore;
      }
    }
    if (collectedCount == packages.length) {
      phase = MissionPhase.deliver;
    }
  }

  /// Попытка доставить посылки в точке ([x], [z]). За скорость начисляется
  /// бонус: чем быстрее доставлено, тем больше очков. [radius] можно
  /// расширить для машины.
  void tryDeliver(double x, double z, {double radius = deliverRadius}) {
    if (phase != MissionPhase.deliver) {
      return;
    }
    final double rSq = radius * radius;
    if (_distSq(x, z, delivery.x, delivery.z) <= rSq) {
      score += (timeRemaining * 5).round();
      _end(MissionPhase.won);
    }
  }

  /// Контакт с машиной: если машина движется и рядом с игроком — урон.
  /// Вызывается каждый кадр для каждой машины, пока игрок пешком.
  void handleCarContact(
    double carX,
    double carZ,
    double carSpeed,
    double playerX,
    double playerZ,
  ) {
    if (carSpeed.abs() <= _hitSpeedThreshold) {
      return;
    }
    if (_distSq(carX, carZ, playerX, playerZ) > _hitRadius * _hitRadius) {
      return;
    }
    damage(damagePerHit.toDouble());
  }

  /// Наносит урон. Период неуязвимости после попадания не позволяет одному
  /// касанию машины «выпить» всё здоровье.
  void damage(double amount) {
    if (phase == MissionPhase.won || phase == MissionPhase.lost) {
      return;
    }
    if (_invulnTime > 0) {
      return;
    }
    health = max(0, health - amount);
    _invulnTime = 1.0;
    if (health <= 0) {
      _end(MissionPhase.lost);
    }
  }

  /// Завершает миссию ([won] или [lost]) и записывает счёт в рекорды.
  void _end(MissionPhase result) {
    phase = result;
    highScores.add(score);
    highScores.sort((int a, int b) => b.compareTo(a));
    if (highScores.length > 5) {
      highScores.removeRange(5, highScores.length);
    }
  }

  /// Полный перезапуск (рестарт после победы/поражения): те же посылки по
  /// тому же зерну, свежий таймер, счёт и здоровье.
  void reset() => _generate();

  static double _distSq(double ax, double az, double bx, double bz) {
    final double dx = ax - bx;
    final double dz = az - bz;
    return dx * dx + dz * dz;
  }
}