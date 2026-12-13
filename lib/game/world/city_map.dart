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

  /// Все здания города.
  final List<BuildingSpec> buildings;

  /// Деревья и фонари.
  final List<PropSpec> props;

  /// Прямой список коллизий по зданиям (футпринты).
  final List<CollisionBox> collisionBoxes;

  /// Sidewalk height — тротуары приподняты над дорогой на эту величину (метры).
  static const double sidewalkHeight = 0.15;

  /// Высота одного этажа здания (метры).
  static const double floorHeight = 3.0;

  /// Сталинская высотка в центре карты: коллизии-футпринт (~25×45 m с
  /// зазором — модель tool/build_stalin_glb.py, масштаб 0.27, габарит
  /// 24.2×44.2 m). Четыре центральных квартала под башней не застраиваются
  /// (см. generate) — площадь; башня ставится в moscow_game._buildWorld.
  static final List<CollisionBox> towerCollision = <CollisionBox>[
    CollisionBox(-12.5, 12.5, -22.5, 22.5),
  ];

  /// Генерирует детерминированный город по зерну [seed].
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
    final props = <PropSpec>[];
    final collisions = <CollisionBox>[];

    const double edgeInset = 1.5; // отступ объектов от края квартала

    for (final double bx in blockCenters) {
      for (final double bz in blockCenters) {
        // Четыре центральных квартала (|bx|,|bz| < 20) — центральная
        // площадь со Сталинской высоткой (towerCollision): ни зданий, ни
        // деревьев/фонарей, чтобы башня (футпринт ~24×44 m) не конфликтовала
        // с застройкой кварталов.
        if (bx.abs() < 20 && bz.abs() < 20) continue;
        // Здание ставится с вероятностью 0.85; иначе квартал — двор.
        if (rng.nextDouble() < 0.85) {
          // Смешанная застройка: сталинки встречаются реже, чем хрущёвки —
          // так выглядит типичный московский квартал послевоенной застройки.
          final BuildingStyle style = rng.nextDouble() < 0.4
              ? BuildingStyle.stalinka
              : BuildingStyle.khrushchyovka;
          final int floors = switch (style) {
            BuildingStyle.stalinka => 5 + rng.nextInt(4), // 5..8 этажей
            BuildingStyle.khrushchyovka => 4 + rng.nextInt(3), // 4..6, чаще 5
          };
          final double height = floors * floorHeight;
          // Габариты так, чтобы здание гарантированно осталось в квартале.
          final double width = 7 + rng.nextDouble() * 6; // 7..13
          final double depth = 7 + rng.nextDouble() * 6;
          final double x = bx + (rng.nextDouble() - 0.5) * 3;
          final double z = bz + (rng.nextDouble() - 0.5) * 3;
          // Палитра своя у каждого стиля: 5 цветов сталинок, 5 у хрущёвок.
          final int colorIndex = rng.nextInt(5);

          buildings.add(
            BuildingSpec(
              x: x,
              z: z,
              width: width,
              depth: depth,
              height: height,
              floors: floors,
              colorIndex: colorIndex,
              style: style,
            ),
          );
          collisions.add(
            CollisionBox(
              x - width / 2,
              x + width / 2,
              z - depth / 2,
              z + depth / 2,
            ),
          );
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

    // Коллизии высотки: машины и пешеходы не въезжают в башню на площади.
    collisions.addAll(towerCollision);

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
      props: props,
      collisionBoxes: collisions,
    );
  }
}