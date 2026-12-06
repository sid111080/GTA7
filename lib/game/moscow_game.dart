import 'dart:async';
import 'dart:math';

import 'package:flame/input.dart';
import 'package:flame_3d/camera.dart';
import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/parser.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color, KeyEventResult;
import 'package:flutter/services.dart';

import 'entities/car.dart';
import 'entities/car_models.dart';
import 'entities/player.dart';
import 'follow_camera.dart';
import 'systems/input_system.dart';
import 'systems/mission_system.dart';
import 'systems/traffic_system.dart';
import 'world/building.dart';
import 'world/city_map.dart';
import 'world/facade.dart';
import 'world/pickup.dart';
import 'world/street_props.dart';

// ---------------------------------------------------------------------------
// Общие материалы статичной геометрии города.
// ---------------------------------------------------------------------------

/// Асфальт дорог (тёмный, матовый).
final SpatialMaterial groundMaterial = SpatialMaterial(
  albedoColor: const Color(0xFF3C3C40),
  metallic: 0.0,
  roughness: 0.95,
);

/// Бетон тротуаров-площадок кварталов (светлее асфальта).
final SpatialMaterial sidewalkMaterial = SpatialMaterial(
  albedoColor: const Color(0xFF8F8D86),
  metallic: 0.0,
  roughness: 0.95,
);

/// Белая разметка: не освещается (unlit), чтобы всегда читалась как краска.
final UnlitMaterial markingMaterial = UnlitMaterial(
  albedoColor: const Color(0xFFF5F5F0),
);

/// Игра «Финансовый квартал» / GTA-прототип: квартал старой Москвы, игрок-
/// пешеход, машины, трафик и follow-камера сверху-под-углом.
///
/// Наследуется от [FlameGame3D]; игровой цикл даёт сам Flame (метод [update]),
/// поэтому отдельный Ticker не нужен. Состояние мира и генерация города
/// вынесены в чистые Dart-классы ([CityMap], [InputSystem]), а этот класс
/// собирает 3D-сцену, связывает ввод с игроком и управляет машинами.
class MoscowGame extends FlameGame3D<World3D, FollowCamera3D>
    with KeyboardEvents {
  /// Фабрика собирает зависимости в локальных переменных (город, ввод,
  /// игрок, миссия, камера) и только затем передаёт их приватному
  /// конструктору — это обходит проблему зависимостей между объектами.
  /// Машины создаются позже, в [onLoad], после загрузки их 3D-моделей.
  factory MoscowGame() {
    final city = CityMap.generate();
    final input = InputSystem();
    final player = Player(input: input, city: city);

    // Миссия: 3 посылки и точка доставки. Маркер доставки скрыт до сбора
    // всех посылок.
    final mission = MissionSystem(city: city);
    final packageMarkers = <PickupMarker>[
      for (final MapPoint p in mission.packages)
        PickupMarker(x: p.x, z: p.z, isDelivery: false),
    ];
    final deliveryMarker = PickupMarker(
      x: mission.delivery.x,
      z: mission.delivery.z,
      isDelivery: true,
    )..setActive(false);

    return MoscowGame._(
      city: city,
      input: input,
      player: player,
      mission: mission,
      packageMarkers: packageMarkers,
      deliveryMarker: deliveryMarker,
      world: World3D(),
      camera: FollowCamera3D(following: player.position),
    );
  }

  MoscowGame._({
    required this.city,
    required this.input,
    required this.player,
    required this.mission,
    required this.packageMarkers,
    required this.deliveryMarker,
    required World3D world,
    required FollowCamera3D camera,
  }) : super(world: world, camera: camera);

  /// Сгенерированный квартал (чистые данные: здания, пропы, коллизии).
  final CityMap city;

  /// Сводка ввода (джойстик + клавиатура).
  final InputSystem input;

  /// Игрок-пешеход.
  final Player player;

  /// Все машины города: паркованные + трафик. Создаются в [onLoad], после
  /// загрузки 3D-моделей кузовов.
  late final List<Car> cars;

  /// ИИ трафика (управляет машинами с aiControlled = true).
  late final TrafficSystem traffic;

  /// Система миссий: посылки, доставка, таймер, счёт, здоровье.
  final MissionSystem mission;

  /// Маркеры трёх посылок на карте.
  final List<PickupMarker> packageMarkers;

  /// Маркер точки доставки (появляется после сбора всех посылок).
  final PickupMarker deliveryMarker;

  /// Машина, за рулём которой сейчас игрок (null — игрок пешком).
  Car? playerCar;

  /// Ближайшая машина для подсветки/посадки (null — никто не рядом).
  Car? _nearCar;

  // --- Состояние для HUD (читается из MissionSystem) ----------------------

  /// Счёт игрока: +100 за посылку, бонус за скорость при доставке.
  int get score => mission.score;

  /// Оставшееся время в секундах (старт — 3 минуты).
  double get timeRemaining => mission.timeRemaining;

  /// Здоровье игрока 0..100; падает при наезде машины.
  double get health => mission.health;

  /// Сторона карты в метрах.
  double get mapSide => city.maxX - city.minX;

  /// Радиус, в котором машину можно подсветить и в неё сесть, м.
  static const double enterRadius = 6.0;

  /// Радиус подбора посылки за рулём, м (машина длиннее пешехода).
  static const double _driveCollectRadius = 3.2;

  /// Радиус зоны доставки за рулём, м.
  static const double _driveDeliverRadius = 3.8;

  /// Ведёт ли игрок машину сейчас (нужно HUD для кнопки).
  bool get isDriving => playerCar != null;

  /// Есть ли рядом машина, в которую можно сесть (нужно HUD для кнопки).
  bool get canEnterCar => playerCar == null && _nearCar != null;

  @override
  FutureOr<void> onLoad() async {
    await super.onLoad();
    // Текстуры фасадов рисуются canvas-ом и грузятся на GPU — это асинхронно,
    // поэтому генерируются до сборки мира.
    final textures = <Texture>[];
    for (final spec in city.buildings) {
      textures.add(await buildFacadeTexture(spec));
    }
    // 3D-модели кузовов машин: OBJ-файлы, сгенерированные скриптом
    // tool/gen_car_models.dart (assets/models/). Загружаются до создания машин.
    final bodyModels = <String, Model>{};
    for (final spec in carModels) {
      bodyModels[spec.name] = await ModelParser.parse('models/${spec.objFile}');
    }
    _createCars(bodyModels);
    _buildWorld(textures);
  }

  /// Создаёт паркованные машины и трафик из загруженных моделей кузовов.
  void _createCars(Map<String, Model> bodyModels) {
    Car carFor(CarModelSpec spec, {Vector3? position, double heading = 0}) =>
        Car(
          model: spec,
          bodyModel: bodyModels[spec.name]!,
          position: position,
          heading: heading,
        );

    // Паркованные машины на центровых улицах (x=0 / z=0) — их не касается
    // трафик, поэтому они не мешают движению. На них можно сесть. Четыре разные
    // советские модели: «Победа», ЗАЗ-966, «Волга», «Lada» — видно сразу от старта.
    final parked = <Car>[
      carFor(carModels[0], position: Vector3(8, 0, 2), heading: pi / 2),
      carFor(carModels[1], position: Vector3(-8, 0, -2), heading: -pi / 2),
      carFor(carModels[2], position: Vector3(2, 0, 8), heading: 0),
      carFor(carModels[3], position: Vector3(-2, 0, -8), heading: pi),
    ];

    // Трафик: 4 машины на двух кольцевых маршрутах (по две на кольцо, в разных
    // его точках, чтобы не сталкиваться на старте). Модели чередуем для
    // разнообразия.
    final trafficCars = <Car>[
      carFor(carModels[0]),
      carFor(carModels[2]),
      carFor(carModels[1]),
      carFor(carModels[3]),
    ];
    traffic = TrafficSystem(cars: trafficCars);
    traffic.placeCar(trafficCars[0], 0, 0);
    traffic.placeCar(trafficCars[1], 0, 2);
    traffic.placeCar(trafficCars[2], 1, 0);
    traffic.placeCar(trafficCars[3], 1, 2);

    cars = <Car>[...parked, ...trafficCars];
  }

  /// Собирает статичную геометрию города, игрока, машины и освещение в мире.
  void _buildWorld(List<Texture> facadeTextures) {
    final components = <Component3D>[];
    final side = mapSide;

    // Земля-асфальт: плита с небольшим запасом, чтобы край карты не был виден.
    components.add(
      MeshComponent(
        mesh: CuboidMesh(
          size: Vector3(side + 40, 0.5, side + 40),
          material: groundMaterial,
        ),
        position: Vector3(0, -0.25, 0),
      ),
    );

    // Тротуары: приподнятые площадки под каждым кварталом (один общий меш).
    final platformMesh = CuboidMesh(
      size: Vector3(city.blockSize, CityMap.sidewalkHeight, city.blockSize),
      material: sidewalkMaterial,
    );
    for (final double bx in city.blockCenters) {
      for (final double bz in city.blockCenters) {
        components.add(
          MeshComponent(
            mesh: platformMesh,
            position: Vector3(bx, CityMap.sidewalkHeight / 2, bz),
          ),
        );
      }
    }

    // Разметка: тонкие белые боксы по центрам улиц (один общий меш).
    // Вертикальные улицы идут вдоль Z, горизонтальные — те же боксы, повёрнутые
    // на 90° вокруг Y.
    final markingMesh = CuboidMesh(
      size: Vector3(0.18, 0.02, side),
      material: markingMaterial,
    );
    final horizontalRotation = Quaternion.axisAngle(Vector3(0, 1, 0), pi / 2);
    for (final double c in city.roadCenters) {
      components.add(
        MeshComponent(mesh: markingMesh, position: Vector3(c, 0.02, 0)),
      );
      components.add(
        MeshComponent(
          mesh: markingMesh,
          position: Vector3(0, 0.02, c),
          rotation: horizontalRotation,
        ),
      );
    }

    // Здания и уличные объекты.
    for (var i = 0; i < city.buildings.length; i++) {
      components.add(Building(city.buildings[i], facade: facadeTextures[i]));
    }
    for (final prop in city.props) {
      components.add(
        switch (prop.kind) {
          PropKind.tree => Tree(prop.x, prop.z),
          PropKind.lamp => Lamp(prop.x, prop.z),
        },
      );
    }

    // Маркеры миссии: посылки видны сразу, доставка — после сбора всех.
    components.addAll(packageMarkers);
    components.add(deliveryMarker);

    // Игрок и все машины.
    components.add(player);
    components.addAll(cars);

    // Освещение: мягкий дневной ambient + точечное «солнце» сверху.
    // Направленного света в движке пока нет, поэтому солнце — point-источник;
    // базовую видимость гарантирует ambient.
    components.add(LightComponent.ambient(intensity: 1.2));
    components.add(
      LightComponent.point(position: Vector3(25, 55, 25), intensity: 900),
    );

    world.addAll(components);
  }

  /// Игровой цикл: трафик шагает своими машинами, игра — остальными; камера
  /// следует за игроком или машиной и зумится по скорости.
  @override
  void update(double dt) {
    super.update(dt);

    // Миссия: таймер, подбор посылок, доставка, урон от наезда.
    _updateMission(dt);

    // Трафик обновляет (и шагает) машины с aiControlled = true.
    traffic.update(dt, cars, city);

    // Остальные машины (паркованные + машина игрока) шагает игра.
    final Car? driven = playerCar;
    for (final Car car in cars) {
      if (car.aiControlled) {
        continue; // уже шагована трафиком
      }
      if (car == driven) {
        // За рулём: газ/тормоз — по Z джойстика (вверх/W = вперёд), руль — по X.
        car.throttle = -input.moveZ;
        car.steer = input.moveX;
      } else {
        car.throttle = 0;
        car.steer = 0;
      }
      car.step(dt, city, cars);
    }

    // Камера: за рулём — догоняющая (встаёт позади машины по её курсу, поэтому
    // «вперёд/вверх» всегда уходит вдаль от камеры, а не в неё), пешком —
    // фиксированная сверху-под-углом.
    if (driven != null) {
      camera.following = driven.position;
      camera.zoomSpeed = driven.speed;
      camera.chaseHeading = driven.heading;
    } else {
      camera.following = player.position;
      camera.zoomSpeed = 0;
      camera.chaseHeading = null;
      _updateNearCar();
    }

    // flame_3d 0.3.2 не сбрасывает кэш AABB у дочерних мешей при перемещении
    // родителя (dirty-флаг распространяется только вверх по дереву). Из-за этого
    // frustum-culling отсекает движущиеся машины и игрока по устаревшим боксам —
    // они исчезают, когда уезжают от стартовой точки. Помечаем их bounding box'ы
    // «грязными» каждый кадр, чтобы culling использовал актуальные координаты.
    _markAabbDirtyTree(player);
    for (final car in cars) {
      _markAabbDirtyTree(car);
    }
  }

  /// Шаг миссии: обратный отсчёт, подбор посылок и доставка, урон от машин.
  ///
  /// Подбор/доставка работают и пешком, и за рулём. За рулём проверка идёт
  /// от позиции машины (позиция игрока при посадке замирает и устаревает),
  /// а радиус расширен — машине нужно заезжать на тротуар к маркеру.
  /// Урон получает только пешеход: машина, наехавшая на него, отнимает
  /// здоровье (с периодом неуязвимости внутри [MissionSystem]).
  void _updateMission(double dt) {
    mission.update(dt);

    // Точка проверки: машина, если игрок за рулём, иначе игрок.
    final Car? driven = playerCar;
    final double px = driven?.position.x ?? player.position.x;
    final double pz = driven?.position.z ?? player.position.z;

    switch (mission.phase) {
      case MissionPhase.collect:
        mission.tryCollect(
          px,
          pz,
          radius: driven != null ? _driveCollectRadius : MissionSystem.collectRadius,
        );
        // Собираемые посылки скрываются сразу.
        for (var i = 0; i < packageMarkers.length; i++) {
          packageMarkers[i].setActive(!mission.collected[i]);
        }
      case MissionPhase.deliver:
        deliveryMarker.setActive(true);
        mission.tryDeliver(
          px,
          pz,
          radius: driven != null ? _driveDeliverRadius : MissionSystem.deliverRadius,
        );
      case MissionPhase.won:
      case MissionPhase.lost:
        // Миссия завершена — таймер и правила больше не тикают.
        break;
    }

    // Урон от наезда: только когда игрок пешком.
    if (!player.isDriving) {
      for (final Car car in cars) {
        mission.handleCarContact(
          car.position.x,
          car.position.z,
          car.speed,
          player.position.x,
          player.position.z,
        );
      }
    }
  }

  /// Рестарт миссии после победы/поражения: свежие таймер, счёт и здоровье,
  /// все маркеры посылок видны, игрок возвращается в центр карты.
  void restartMission() {
    mission.reset();
    for (final PickupMarker marker in packageMarkers) {
      marker.setActive(true);
    }
    deliveryMarker.setActive(false);

    // Игрок выходит из машины (если был) и встаёт в центр карты.
    playerCar?.stop();
    playerCar = null;
    player.isDriving = false;
    player.setHidden(false);
    player.position.setValues(0, 0, 0);
    camera.following = player.position;
    camera.zoomSpeed = 0;
    camera.chaseHeading = null;
  }

  /// Рекурсивно помечает «грязными» AABB компонента и всех его потомков.
  void _markAabbDirtyTree(Component3D component) {
    component.markAabbDirty();
    for (final child in component.children.whereType<Component3D>()) {
      _markAabbDirtyTree(child);
    }
  }

  /// Ищет ближайшую в радиусе [enterRadius] машину — она показывается в кнопке
  /// посадки и входит в неё по клавише E.
  void _updateNearCar() {
    Car? nearest;
    double bestDistSq = enterRadius * enterRadius;
    for (final Car car in cars) {
      final double dx = car.position.x - player.position.x;
      final double dz = car.position.z - player.position.z;
      final double dSq = dx * dx + dz * dz;
      if (dSq < bestDistSq) {
        bestDistSq = dSq;
        nearest = car;
      }
    }
    _nearCar = nearest;
  }

  /// Посадка в ближайшую машину / высадку из текущей. Вызывается по клавише E
  /// и экранной кнопкой HUD.
  void toggleEnterExit() {
    final Car? driven = playerCar;
    if (driven != null) {
      // Выход: ставим игрока сбоку от машины, машина останавливается.
      driven.stop();
      driven.aiControlled = false;
      final double sideX = cos(driven.heading) * 2.5;
      final double sideZ = -sin(driven.heading) * 2.5;
      player.position.setValues(
        (driven.position.x + sideX).clamp(city.minX + 1, city.maxX - 1),
        0,
        (driven.position.z + sideZ).clamp(city.minZ + 1, city.maxZ - 1),
      );
      player.isDriving = false;
      player.setHidden(false);
      playerCar = null;
      camera.following = player.position;
      camera.zoomSpeed = 0;
      return;
    }

    // Посадка в ближайшую машину.
    final Car? car = _nearCar;
    if (car == null) {
      return;
    }
    playerCar = car;
    car.aiControlled = false; // если это была трафик-машина — берём под контроль
    _nearCar = null;
    player.isDriving = true;
    player.setHidden(true);
    camera.following = car.position;
  }

  /// Обработка клавиатуры: WASD/стрелки — движение, E — сесть/выйти.
  @override
  KeyEventResult onKeyEvent(
    KeyEvent event,
    Set<LogicalKeyboardKey> keysPressed,
  ) {
    // E — посадка/высадка. KeyRepeatEvent — отдельный класс, поэтому здесь
    // срабатывает только на первичном нажатии, а не при удержании.
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyE) {
      toggleEnterExit();
      return KeyEventResult.handled;
    }

    double x = 0;
    double z = 0;
    if (keysPressed.contains(LogicalKeyboardKey.keyW) ||
        keysPressed.contains(LogicalKeyboardKey.arrowUp)) {
      z -= 1; // «вглубь экрана» — отрицательный Z
    }
    if (keysPressed.contains(LogicalKeyboardKey.keyS) ||
        keysPressed.contains(LogicalKeyboardKey.arrowDown)) {
      z += 1;
    }
    if (keysPressed.contains(LogicalKeyboardKey.keyA) ||
        keysPressed.contains(LogicalKeyboardKey.arrowLeft)) {
      x -= 1;
    }
    if (keysPressed.contains(LogicalKeyboardKey.keyD) ||
        keysPressed.contains(LogicalKeyboardKey.arrowRight)) {
      x += 1;
    }
    input.setKeyboard(x, z);
    return KeyEventResult.handled;
  }
}