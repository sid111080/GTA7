import 'dart:math';

/// Тип декоратического объекта на карте (дерево или фонарь).
enum PropKind { tree, lamp }

/// Плоская AABB-область в координатах XZ, используемая для коллизий.
///
/// Чистые данные: класс не зависит от Flutter и рендера, поэтому его можно
/// тестировать изолированно.
class CollisionBox {
  const CollisionBox(this.minX, this.maxX, this.minZ, this.maxZ);

  final double minX;
  final double maxX;
  final double minZ;
  final double maxZ;

  /// Пересекается ли круг радиуса [radius] с центром в ([x], [z]) с этой
  /// областью. Используется игроком для проверки столкновений со зданиями.
  bool overlaps(double x, double z, double radius) {
    return x + radius > minX &&
        x - radius < maxX &&
        z + radius > minZ &&
        z - radius < maxZ;
  }
}

/// Архитектурный стиль здания — два типа застройки, которые доминируют в
/// старой Москве:
///
/// * [stalinka] — сталинский дом (1938–1955): 5–8 этажей, светлая штукатурка,
///   высокий первый этаж с арочными окнами, выраженный карниз и скатная
///   (шпилеобразная) крыша.
/// * [khrushchyovka] — панельный дом серии 1957–1970: преимущественно 5
///   этажей, плоские панели серых/голубых/жёлтых тонов, ровная сетка окон с
///   лоджиями, плоская кровля с парапетом, минимум декора.
enum BuildingStyle { stalinka, khrushchyovka }

/// Спецификация здания: положение центра, габариты, цвет и стиль.
///
/// Тоже чистые данные — генерируются [CityMap] и только затем превращаются
/// в 3D-компоненты.
class BuildingSpec {
  const BuildingSpec({
    required this.x,
    required this.z,
    required this.width,
    required this.depth,
    required this.height,
    required this.floors,
    required this.colorIndex,
    required this.style,
  });

  /// Координаты центра здания по осям X и Z (пол здания лежит на тротуаре).
  final double x;
  final double z;

  /// Габариты здания в метрах.
  final double width;
  final double depth;
  final double height;

  /// Этажность (4–8, зависит от стиля) и индекс цвета в палитре своего стиля.
  final int floors;
  final int colorIndex;

  /// Архитектурный стиль: определяет палитру, текстуру фасада и форму крыши.
  final BuildingStyle style;
}

/// Спецификация декораттивного объекта (дерево/фонарь) на карте.
class PropSpec {
  const PropSpec(this.x, this.z, this.kind);

  final double x;
  final double z;
  final PropKind kind;
}

/// Спецификация дома: позиция, модель (0 = house1, GLB из
/// tool/build_palm_house_glb.py; house2/house3 убраны из игры
/// 19 дек 2026), курс (кратно 90°) и полуразмеры футпринта для
/// коллизий (с учётом курса).
class HouseSpec {
  const HouseSpec({
    required this.x,
    required this.z,
    required this.kind,
    required this.yaw,
    required this.halfW,
    required this.halfD,
  });

  final double x;
  final double z;
  final int kind;
  final double yaw;
  final double halfW;
  final double halfD;
}

/// Сгенерированный квартал старой Москвы: сетка улиц 4×4, здания, деревья,
/// фонари и данные для коллизий.
///
/// Весь город описывается здесь как чистые данные (без Flutter/рендера), чтобы
/// генерацию и коллизии можно было тестировать без запуска 3D-сцены.
class CityMap {
  const CityMap({
    required this.minX,
    required this.maxX,
    required this.minZ,
    required this.maxZ,
    required this.blockSize,
    required this.roadWidth,
    required this.roadCenters,
    required this.blockCenters,
    required this.buildings,
    required this.houseSpecs,
    required this.props,
    required this.collisionBoxes,
  });

  /// Границы карты по осям X и Z (метры). Карта центрирована в начале координат.
  final double minX;
  final double maxX;
  final double minZ;
  final double maxZ;

  /// Размер квартала и ширина улицы.
  final double blockSize;
  final double roadWidth;

  /// Центры полос улиц вдоль каждой оси (совпадают для X и Z благодаря
  /// симметричной сетке).
  final List<double> roadCenters;

  /// Центры кварталов вдоль каждой оси.
  final List<double> blockCenters;

  /// Все здания города. С 19 дек 2026 процедурная застройка убрана —
  /// список пуст; дома едут в [houseSpecs] (модель house1).
  final List<BuildingSpec> buildings;

  /// Дома-модели на кварталах (случайный порядок, курс кратно 90°).
  final List<HouseSpec> houseSpecs;

  /// Полуразмеры футпринта дома house1 (м, из габаритов GLB). kind
  /// всегда 0 — house2/house3 убраны из игры 19 дек 2026.
  static const List<double> houseHalfDims = <double>[6.0, 5.55];

  /// Деревья и фонари.
  final List<PropSpec> props;

  /// Прямой список коллизий по зданиям (футпринты).
  final List<CollisionBox> collisionBoxes;

  /// Sidewalk height — тротуары приподняты над дорогой на эту величину (метры).
  static const double sidewalkHeight = 0.15;

  /// Высота одного этажа здания (метры).
  static const double floorHeight = 3.0;

  /// Генерирует детерминированный город по зерну [seed].
  ///
  ///
  /// Сетка: `gridBlocks` кварталов на сторону, между ними и по периметру —
  /// улицы шириной [roadWidth]. Здания ставятся почти в каждом квартале,
  /// часть кварталов остаётся пустой (дворы-колодцы).
  factory CityMap.generate({
    int seed = 7,
    int gridBlocks = 4,
    double blockSize = 20.0,
    double roadWidth = 6.0,
  }) {
    // Общая сторона карты: кварталы + улицы (gridBlocks + 1) штук.
    final double side = gridBlocks * blockSize + (gridBlocks + 1) * roadWidth;
    final double half = side / 2;

    // Строим чередующуюся последовательность «улица, квартал, улица, ...».
    final roadCenters = <double>[];
    final blockCenters = <double>[];
    var cursor = -half;
    for (var i = 0; i <= gridBlocks; i++) {
      roadCenters.add(cursor + roadWidth / 2);
      cursor += roadWidth;
      if (i < gridBlocks) {
        blockCenters.add(cursor + blockSize / 2);
        cursor += blockSize;
      }
    }

    final rng = Random(seed);
    final buildings = <BuildingSpec>[];
    final houseSpecs = <HouseSpec>[];
    final props = <PropSpec>[];
    final collisions = <CollisionBox>[];

    const double edgeInset = 1.5; // отступ объектов от края квартала

    for (final double bx in blockCenters) {
      for (final double bz in blockCenters) {
        // Четыре центральных квартала (|bx|,|bz| < 20) — центральная
        // площадь: ни зданий, ни деревьев/фонарей.
        if (bx.abs() < 20 && bz.abs() < 20) continue;
        // Дом-модель на квартале (house1, GLB tool/build_palm_house_glb.py):
        // с вероятностью 0.75, случайная позиция внутри квартала, курс
        // кратно 90°; коллизия — AABB футпринта с учётом курса.
        // 19 дек 2026: kind всегда 0 — house2/house3 убраны.
        if (rng.nextDouble() < 0.75) {
          const int kind = 0;
          final double hx = bx + (rng.nextDouble() - 0.5) * 6;
          final double hz = bz + (rng.nextDouble() - 0.5) * 6;
          final int yaw = rng.nextInt(4);
          final List<double> hw = houseHalfDims;
          final double w = yaw % 2 == 0 ? hw[0] : hw[1];
          final double d = yaw % 2 == 0 ? hw[1] : hw[0];
          houseSpecs.add(
            HouseSpec(
              x: hx,
              z: hz,
              kind: kind,
              yaw: yaw * pi / 2,
              halfW: w,
              halfD: d,
            ),
          );
          collisions.add(CollisionBox(hx - w, hx + w, hz - d, hz + d));
        }

        // Дерево у случайной стороны квартала (на тротуаре).
        if (rng.nextDouble() < 0.7) {
          final double edge = blockSize / 2 - edgeInset;
          final double along = (rng.nextDouble() - 0.5) * (blockSize - 5);
          final double tx;
          final double tz;
          switch (rng.nextInt(4)) {
            case 0:
              tx = bx + along;
              tz = bz - edge;
            case 1:
              tx = bx + along;
              tz = bz + edge;
            case 2:
              tx = bx - edge;
              tz = bz + along;
            default:
              tx = bx + edge;
              tz = bz + along;
          }
          props.add(PropSpec(tx, tz, PropKind.tree));
        }

        // Фонарь у случайного угла квартала.
        if (rng.nextDouble() < 0.7) {
          final double edge = blockSize / 2 - edgeInset * 0.5;
          final double cx = bx + (rng.nextBool() ? edge : -edge);
          final double cz = bz + (rng.nextBool() ? edge : -edge);
          props.add(PropSpec(cx, cz, PropKind.lamp));
        }
      }
    }

    return CityMap(
      minX: -half,
      maxX: half,
      minZ: -half,
      maxZ: half,
      blockSize: blockSize,
      roadWidth: roadWidth,
      roadCenters: roadCenters,
      blockCenters: blockCenters,
      buildings: buildings,
      houseSpecs: houseSpecs,
      props: props,
      collisionBoxes: collisions,
    );
  }
}