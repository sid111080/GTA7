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
import 'entities/eva_run_clip.dart';
import 'entities/pedestrian.dart';
import 'entities/player.dart';
import 'follow_camera.dart';
import 'systems/day_night.dart';
import 'systems/input_system.dart';
import 'systems/mission_system.dart';
import 'systems/sound_system.dart';
import 'systems/traffic_system.dart';
import 'world/building.dart';
import 'world/character_model.dart';
import 'world/city_map.dart';
import 'world/facade.dart';
import 'world/pickup.dart';
import 'world/street_props.dart';

// ---------------------------------------------------------------------------
// Общие материалы статичной геометрии города.
//
// Цвета заданы в линейном пространстве (srgbToLinear) — шейдер flame_3d
// применяет гамма-коррекцию pow(c, 1/2.2) в конце, иначе цвета washed-out.
// ---------------------------------------------------------------------------

/// Асфальт дорог (тёмный, матовый).
final SpatialMaterial groundMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF3C3C40)),
  metallic: 0.0,
  roughness: 0.95,
);

/// Бетон тротуаров-площадок кварталов (светлее асфальта).
final SpatialMaterial sidewalkMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF8F8D86)),
  metallic: 0.0,
  roughness: 0.95,
);

/// Белая разметка: не освещается (unlit), чтобы всегда читалась как краска.
final UnlitMaterial markingMaterial = UnlitMaterial(
  albedoColor: srgbToLinear(const Color(0xFFF5F5F0)),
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

    // Камера от третьего лица получает карту города, чтобы отъезжать от
    // зданий, когда персонаж у стены.
    final camera = FollowCamera3D(following: player.position)..city = city;

    return MoscowGame._(
      city: city,
      input: input,
      player: player,
      mission: mission,
      packageMarkers: packageMarkers,
      deliveryMarker: deliveryMarker,
      world: World3D(),
      camera: camera,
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

  /// Пешеходы-NPC, обходящие тротуары кварталов и разбегающиеся от машин.
  late final List<Pedestrian> pedestrians;

  /// Мир собран: машины и пешеходы созданы, сцена в мире. HUD-виджеты,
  /// опрашивающие состояние таймером (мини-карта), используют этот флаг,
  /// чтобы не дергать late-поля до конца [onLoad].
  bool worldReady = false;

  /// Цикл дня и ночи (солнце по дуге, освещение меняется по яркости).
  final DayNightCycle dayNight = DayNightCycle();

  /// Звук: двигатель и клаксон (ассеты — tool/gen_sounds.dart).
  final SoundSystem sound = SoundSystem();

  /// Двигатель сейчас звучит (игрок за рулём) — для корректного выключения.
  bool _engineWasOn = false;

  // --- Настройки (переключаются в HUD) ------------------------------------

  /// Включён ли цикл дня/ночи (выключен — всегда день).
  bool dayNightEnabled = true;

  /// Включена ли мини-карта.
  bool minimapEnabled = true;

  // --- Производительность: счётчик FPS ------------------------------------

  int _fpsFrames = 0;
  double _fpsElapsed = 0;

  /// Кадров в секунду (обновляется раз в секунду) — для проверки цели 60 FPS.
  int fps = 0;

  // Источники света сцены — чистые данные [Light] в списке света мира, а не
  // LightComponent-ы: структурные изменения дерева компонентов во время
  // update() ломали обновление игровых сущностей (проверено экспериментом).
  // List[Light] мира мутируется через world.addLight/removeLight — это
  // штатный API; позицию солнца ([Light.position] мутабельна) двигаем
  // каждый кадр, а неизменяемые [LightSource] (color/intensity) заменяем
  // новыми объектами при смене квантованного шага яркости.
  Light? _ambientLight;
  Light? _sunLight;
  int _lightStep = -1;

  // --- Ночное освещение: окна, фонари, фары --------------------------------
  // Шейдер flame_3d держит максимум 8 точечных источников (плюс ambient).
  // Днём: солнце (1 слот). Ночью: солнце убирается из списка, добавляются
  // 6 ближайших фонарей + 2 фары машины игрока = 8 слотов.

  /// Число точечных источников у фонарей ночью (остальные слоты — фары).
  static const int _lampLightCount = 6;

  /// Интенсивность фонаря: тёмный асфальт (линейный альбедо ~0.05) требует
  /// заметного вклада — 150 при затухании 1/d² даёт видимое пятно ~3-4 м.
  static const double _lampLightIntensity = 150;

  /// Интенсивность фар (освещение дороги перед машиной).
  static const double _headlightIntensity = 220;

  /// Цвета ночных источников (sRGB-цели → линейное пространство).
  static final Color _lampLightColor = srgbToLinear(const Color(0xFFFFD9A0));
  static final Color _headlightColor = srgbToLinear(const Color(0xFFFFF4DC));

  /// Позиции плафонов фонарей (голова на 3.1 м над тротуаром).
  late final List<Vector3> _lampPositions;

  /// Активные источники света фонарей (мутация списка мира, не дерева).
  final List<Light> _lampLights = <Light>[];

  /// Активные источники света фар машины игрока.
  final List<Light> _headlightLights = <Light>[];

  /// Ночной режим с гистерезисом: включается при b < 0.35, выключается
  /// при b > 0.45 (источники не «щёлкают» на границе сумерек).
  bool _nightMode = false;

  /// Подпись набора точечных источников (день — квантованная яркость,
  /// ночь — 100000 + ночной шаг × 10 + флаг «в машине»): пересборка при
  /// смене подписи или после посадки/высадки.
  int _pointStep = -99999;

  /// «Нужно пересобрать ночные источники» (посадка/высадка из машины).
  bool _lightsDirty = true;

  /// Дневные и ночные текстуры фасадов (индекс совпадает с city.buildings).
  late final List<Texture> _dayTextures;
  late final List<Texture> _nightTextures;

  /// Ссылки на здания — для подмены текстуры фасада на ночь.
  late final List<Building> _cityBuildings;

  /// Окна горят (гистерезис: зажигаются при b < 0.25, гаснут при b > 0.45).
  bool _windowsLit = false;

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
    // поэтому генерируются до сборки мира. Для каждого здания — дневная и
    // ночная (с горящими окнами) версии.
    final textures = <Texture>[];
    final nightTextures = <Texture>[];
    for (final spec in city.buildings) {
      textures.add(await buildFacadeTexture(spec));
      nightTextures.add(await buildFacadeTexture(spec, night: true));
    }
    _dayTextures = textures;
    _nightTextures = nightTextures;
    // 3D-модели кузовов машин: OBJ-файлы в assets/models/ (детализированные
    // модели, часть подготовлена скриптом tool/process_traffic_models.py).
    // Загружаются до создания машин.
    final bodyModels = <String, Model>{};
    for (final spec in carModels) {
      bodyModels[spec.name] = await ModelParser.parse('models/${spec.objFile}');
    }
    _createCars(bodyModels);
    // Модели персонажей: Eva — главному герою (разбита на части: туловище,
    // руки, ноги — для анимации ходьбы), Man — пешеходам (целиком).
    // Загружаются до сборки мира (пешеходы получают меш Man в конструкторе).
    final evaParts = await loadCharacterParts('eva');
    // Клип бега из GLB EVA (tool/extract_eva_run.py): углы и подскок для
    // жёстких pivot'ов туловища/рук/ног вместо процедурного покачивания.
    final evaRunClip = await EvaRunClip.load();
    player.setModel(evaParts, runClip: evaRunClip);
    final manModel = await loadCharacterModel('man');
    _buildWorld(textures, manModel);
    // Звук грузится последним и не роняет игру при отсутствии аудио.
    await sound.load();
    worldReady = true;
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
    // трафик, поэтому они не мешают движению. На них можно сесть. По машине
    // на каждую из четырёх сторон: ЗАЗ-966, спецмашина, бензовоз и «Жигули»
    // рядом со стартом, а Police, ВАЗ-2101, кабриолет и Mustang чуть дальше
    // по осям — все новые модели видны сразу.
    final parked = <Car>[
      carFor(carModels[0], position: Vector3(8, 0, 2), heading: pi / 2),
      carFor(carModels[1], position: Vector3(-8, 0, -2), heading: -pi / 2),
      carFor(carModels[2], position: Vector3(2, 0, 8), heading: 0),
      carFor(carModels[3], position: Vector3(-2, 0, -8), heading: pi),
      carFor(carModels[4], position: Vector3(8, 0, -6), heading: pi / 2),
      carFor(carModels[5], position: Vector3(-8, 0, 6), heading: -pi / 2),
      carFor(carModels[8], position: Vector3(6, 0, 8), heading: 0),
      carFor(carModels[10], position: Vector3(-6, 0, -8), heading: pi),
    ];

    // Трафик: 11 машин на четырёх кольцевых маршрутах (по 2–3 на кольцо, в
    // разных его точках, чтобы не сталкиваться на старте). Модели чередуем
    // для разнообразия — все 11 доступных кузовов встречаются в трафике.
    final trafficCars = <Car>[
      for (var i = 0; i < carModels.length; i++)
        carFor(carModels[i % carModels.length]),
    ];
    traffic = TrafficSystem(cars: trafficCars);
    traffic.placeCar(trafficCars[0], 0, 0);
    traffic.placeCar(trafficCars[1], 0, 4);
    traffic.placeCar(trafficCars[2], 1, 2);
    traffic.placeCar(trafficCars[3], 1, 6);
    traffic.placeCar(trafficCars[4], 2, 0);
    traffic.placeCar(trafficCars[5], 2, 4);
    traffic.placeCar(trafficCars[6], 3, 2);
    // Ring 3 wp4 = (26,52): wp6 кольца 3 совпадает с wp6 кольца 1 (-52,52) —
    // ставить там вторую машину нельзя (наложение на старте → затор).
    traffic.placeCar(trafficCars[7], 3, 4);
    // Третья машина на кольцах 0–2 — в середине противоположной стороны,
    // подальше от стартовых точек (кольца имеют по 8 waypoint'ов);
    // на кольцо 3 третья машина не ставится (см. комментарий выше).
    traffic.placeCar(trafficCars[8], 0, 4);
    traffic.placeCar(trafficCars[9], 1, 4);
    traffic.placeCar(trafficCars[10], 2, 4);

    cars = <Car>[...parked, ...trafficCars];
  }

  /// Собирает статичную геометрию города, игрока, машины и освещение в мире.
  /// [manModel] — общая модель Man для пешеходов (null — примитивы).
  void _buildWorld(List<Texture> facadeTextures, Mesh? manModel) {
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

    // Здания и уличные объекты. Ссылки на здания нужны для подмены текстуры
    // фасада на ночь (окна загораются).
    _cityBuildings = <Building>[];
    for (var i = 0; i < city.buildings.length; i++) {
      final Building building = Building(city.buildings[i], facade: facadeTextures[i]);
      _cityBuildings.add(building);
      components.add(building);
    }
    for (final prop in city.props) {
      components.add(
        switch (prop.kind) {
          PropKind.tree => Tree(prop.x, prop.z),
          PropKind.lamp => Lamp(prop.x, prop.z),
        },
      );
    }

    // Позиции плафонов фонарей — цели для ночных точечных источников.
    _lampPositions = <Vector3>[
      for (final PropSpec prop in city.props)
        if (prop.kind == PropKind.lamp)
          Vector3(prop.x, CityMap.sidewalkHeight + 3.1, prop.z),
    ];

    // Маркеры миссии: посылки видны сразу, доставка — после сбора всех.
    components.addAll(packageMarkers);
    components.add(deliveryMarker);

    // Игрок и все машины.
    components.add(player);
    components.addAll(cars);

    // Пешеходы-NPC: обходят кольца тротуаров кварталов, разбегаются от машин.
    // Все используют общую модель Man (один меш на 16 пешеходов).
    final pedRng = Random(42);
    pedestrians = <Pedestrian>[
      for (var i = 0; i < 16; i++)
        Pedestrian.random(city: city, cars: cars, rng: pedRng, model: manModel),
    ];
    components.addAll(pedestrians);

    world.addAll(components);

    // Освещение: мягкий дневной ambient + точечное «солнце» сверху.
    // Направленного света в движке пока нет, поэтому солнце — point-источник;
    // базовую видимость гарантирует ambient. Источники — чистые данные [Light]
    // в списке света мира (без компонентов): цикл дня/ночи заменяет их,
    // не трогая дерево компонентов.
    _ambientLight = Light(
      position: Vector3.zero(),
      source: AmbientLight(
        color: const Color(0xFFFFFFFF),
        intensity: 3.4,
      ),
    );
    _sunLight = Light(
      position: Vector3(25, 55, 25),
      source: PointLight(
        // Цвета источников света тоже в линейном пространстве (белый
        // не конвертируется: 1^2.2 = 1).
        color: srgbToLinear(const Color(0xFFFFF4E0)),
        intensity: 8000,
      ),
    );
    // addLight/removeLight помечены @internal во flame_3d, но публичного
    // способа управлять светом без компонентов нет, а компоненты ломают
    // обновление сущностей (см. комментарий к полям _ambientLight/_sunLight).
    // ignore: invalid_use_of_internal_member
    world.addLight(_ambientLight!);
    // ignore: invalid_use_of_internal_member
    world.addLight(_sunLight!);
  }

  /// Игровой цикл: трафик шагает своими машинами, игра — остальными; камера
  /// следует за игроком или машиной и зумится по скорости.
  @override
  void update(double dt) {
    super.update(dt);

    // Счётчик FPS: кадр раз в секунду.
    _fpsFrames++;
    _fpsElapsed += dt;
    if (_fpsElapsed >= 1.0) {
      fps = _fpsFrames;
      _fpsFrames = 0;
      _fpsElapsed -= 1.0;
    }

    // Миссия: таймер, подбор посылок, доставка, урон от наезда.
    _updateMission(dt);

    // День/ночь: солнце по дуге, освещение, окна, фонари и фары.
    if (dayNightEnabled) {
      dayNight.update(dt);
    }
    _updateLighting();

    // Звук двигателя: только за рулём; при выходе — тишина.
    final Car? drivenCar = playerCar;
    if (drivenCar != null) {
      _engineWasOn = true;
      sound.updateEngine(drivenCar.speed, Car.maxSpeed);
    } else if (_engineWasOn) {
      _engineWasOn = false;
      sound.engineOff();
    }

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

    // Камера от третьего лица: и за рулём, и пешком встаёт позади по курсу
    // (машины / игрока), поэтому «вперёд/вверх» всегда уходит вдаль от
    // камеры, а не в неё. Пешком управление пересчитывается относительно
    // камеры в [Player.update].
    if (driven != null) {
      camera.following = driven.position;
      camera.zoomSpeed = driven.speed;
      camera.chaseHeading = driven.heading;
    } else {
      camera.following = player.position;
      camera.zoomSpeed = 0;
      // Камера от третьего лица: встаёт позади спины по направлению игрока.
      // Ввод пересчитывается относительно фактического (сглаженного) курса
      // камеры — иначе во время раскачивания управление было бы относительно
      // направления, которое ещё не попало в кадр.
      camera.chaseHeading = player.facing;
      player.cameraHeading = camera.currentHeading ?? player.facing;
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
    for (final ped in pedestrians) {
      _markAabbDirtyTree(ped);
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

  /// Освещение кадра: ambient, набор точечных источников (строгий бюджет
  /// 8 слотов шейдера) и текстуры фасадов (горящие окна).
  ///
  /// Бюджет слотов жёсткий: ДЕНЬ — только солнце (1); НОЧЬ — солнце убрано
  /// из списка, работают 6 фонарей + 2 фары (ровно 8). Раньше в сумерках
  /// солнце и ночные источники сосуществовали (до 9-10 lights) — запись за
  /// пределы массива шейдера роняла рендер в чёрный экран.
  void _updateLighting() {
    // Выключенный цикл — всегда светлый день.
    final double b = dayNightEnabled ? dayNight.brightness : 1.0;
    final (double sx, double sy, double sz) = dayNightEnabled
        ? dayNight.sunPosition
        : (25.0, 55.0, 25.0);
    // Ночной коэффициент: 0 днём, 1 ночью (плавные сумерки).
    final double night = ((0.4 - b) / 0.4).clamp(0.0, 1.0);

    // Гистерезис ночного режима: источники не «щёлкают» на границе сумерек.
    if (!_nightMode && b < 0.35) {
      _nightMode = true;
      _lightsDirty = true;
    } else if (_nightMode && b > 0.45) {
      _nightMode = false;
      _lightsDirty = true;
    }

    // Ambient — квантованный шаг (color/intensity источника неизменяемы,
    // 20 шагов на цикл — переходы незаметны).
    final int ambStep = (b * 20).round();
    if (ambStep != _lightStep) {
      _lightStep = ambStep;
      _rebuildAmbient(b);
    }

    // Точечные источники — один набор; подпись определяет, когда его
    // пересобрать: день — квантованная яркость (интенсивность солнца),
    // ночь — ночной шаг + нахождение в машине. Плюс явный флаг после
    // посадки/высадки.
    final int pointStep = _nightMode
        ? 100000 + (night * 8).round() * 10 + (playerCar != null ? 1 : 0)
        : (b * 20).round();
    if (pointStep != _pointStep || _lightsDirty) {
      _pointStep = pointStep;
      _lightsDirty = false;
      _rebuildPointLights(b, night, sx, sy, sz);
    }

    // Позиции источников мутабельны — двигаем каждый кадр.
    if (_nightMode) {
      _updateNightLightPositions();
    } else {
      _sunLight?.position.setValues(sx, sy, sz);
    }

    _updateFacadeTextures(b);
  }

  /// Пересобирает ambient под текущую яркость [b].
  void _rebuildAmbient(double b) {
    if (_ambientLight != null) {
      // ignore: invalid_use_of_internal_member
      world.removeLight(_ambientLight!);
    }
    _ambientLight = Light(
      position: Vector3.zero(),
      source: AmbientLight(
        intensity: 0.4 + 3.0 * b,
        color: Color.lerp(
          srgbToLinear(const Color(0xFF3A4668)), // ночной тёмно-синий
          const Color(0xFFFFFFFF), // дневной белый
          b,
        )!,
      ),
    );
    // ignore: invalid_use_of_internal_member
    world.addLight(_ambientLight!);
  }

  /// Пересобирает весь набор точечных источников: днём — солнце, ночью —
  /// [_lampLightCount] ближайших фонарей + 2 фары (если игрок за рулём).
  /// Старые источники удаляются из списка света мира.
  void _rebuildPointLights(
    double b,
    double night,
    double sx,
    double sy,
    double sz,
  ) {
    _removeAllPointLights();

    if (!_nightMode) {
      // День: солнце (смысла нет, когда оно уже не светит).
      if (b > 0.02) {
        _sunLight = Light(
          position: Vector3(sx, sy, sz),
          source: PointLight(
            intensity: 8000 * b,
            color: Color.lerp(
              srgbToLinear(const Color(0xFF8FA8D8)), // холодная «луна»
              srgbToLinear(const Color(0xFFFFF4E0)), // тёплое дневное солнце
              b,
            )!,
          ),
        );
        // ignore: invalid_use_of_internal_member
        world.addLight(_sunLight!);
      }
      return;
    }

    // Ночь: фонари — ближайшие к игроку (или к машине за рулём).
    final Vector3 focus = camera.following;
    final List<Vector3> lamps = nearestLamps(
      _lampPositions,
      focus,
      _lampLightCount,
    );
    for (final Vector3 pos in lamps) {
      final Light light = Light(
        position: pos.clone(),
        source: PointLight(
          color: _lampLightColor,
          intensity: _lampLightIntensity * night,
        ),
      );
      _lampLights.add(light);
      // ignore: invalid_use_of_internal_member
      world.addLight(light);
    }
    // Фары — по одной на каждую сторону, если игрок за рулём.
    if (playerCar != null) {
      for (var i = 0; i < 2; i++) {
        final Light light = Light(
          position: Vector3.zero(),
          source: PointLight(
            color: _headlightColor,
            intensity: _headlightIntensity * night,
          ),
        );
        _headlightLights.add(light);
        // ignore: invalid_use_of_internal_member
        world.addLight(light);
      }
    }
  }

  /// Убирает все точечные источники (солнце, фонари, фары) из мира.
  void _removeAllPointLights() {
    if (_sunLight != null) {
      // ignore: invalid_use_of_internal_member
      world.removeLight(_sunLight!);
      _sunLight = null;
    }
    for (final Light light in _lampLights) {
      // ignore: invalid_use_of_internal_member
      world.removeLight(light);
    }
    _lampLights.clear();
    for (final Light light in _headlightLights) {
      // ignore: invalid_use_of_internal_member
      world.removeLight(light);
    }
    _headlightLights.clear();
  }

  /// Позиции ночных источников каждый кадр: фонари — ближайшие к игроку
  /// (или к машине за рулём), фары — спереди по курсу машины.
  void _updateNightLightPositions() {
    if (_lampLights.isNotEmpty) {
      final Vector3 focus = camera.following;
      final List<Vector3> lamps = nearestLamps(
        _lampPositions,
        focus,
        _lampLightCount,
      );
      for (var i = 0; i < _lampLights.length; i++) {
        final Vector3 pos = i < lamps.length ? lamps[i] : lamps.last;
        _lampLights[i].position.setValues(pos.x, pos.y, pos.z);
      }
    }

    final Car? car = playerCar;
    if (car != null) {
      // Курс машины: forward = (sin h, 0, cos h), right = (cos h, 0, -sin h).
      final double fx = sin(car.heading);
      final double fz = cos(car.heading);
      for (var i = 0; i < _headlightLights.length; i++) {
        final double side = i == 0 ? -0.55 : 0.55;
        _headlightLights[i].position.setValues(
          car.position.x + fx * 2.3 + fz * side,
          0.55,
          car.position.z + fz * 2.3 - fx * side,
        );
      }
    }
  }

  /// Ближайшие к [focus] [count] фонарей (выбор слотов света; Y не важен).
  static List<Vector3> nearestLamps(
    List<Vector3> lamps,
    Vector3 focus,
    int count,
  ) {
    if (lamps.length <= count) {
      return List<Vector3>.of(lamps);
    }
    final List<Vector3> sorted = List<Vector3>.of(lamps)
      ..sort((Vector3 a, Vector3 b) {
        final double da =
            (a.x - focus.x) * (a.x - focus.x) + (a.z - focus.z) * (a.z - focus.z);
        final double db =
            (b.x - focus.x) * (b.x - focus.x) + (b.z - focus.z) * (b.z - focus.z);
        return da.compareTo(db);
      });
    return sorted.sublist(0, count);
  }

  /// Текстуры фасадов: ночью часть окон горит (гистерезис, чтобы не мигать
  /// на границе сумерек). Подмена albedoTexture — мутация материала, а не
  /// дерева компонентов: безопасно во время update().
  void _updateFacadeTextures(double b) {
    if (_nightTextures.isEmpty) {
      return;
    }
    if (!_windowsLit && b < 0.25) {
      _windowsLit = true;
      _applyFacadeTextures(night: true);
    } else if (_windowsLit && b > 0.45) {
      _windowsLit = false;
      _applyFacadeTextures(night: false);
    }
  }

  void _applyFacadeTextures({required bool night}) {
    for (var i = 0; i < _cityBuildings.length; i++) {
      _cityBuildings[i].bodyMaterial.albedoTexture =
          night ? _nightTextures[i] : _dayTextures[i];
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

  /// Гудок клаксона: клавиша H и экранная кнопка HUD.
  void honk() {
    sound.honk();
  }

  /// Освобождение ресурсов игры: плееры звука.
  @override
  void onDispose() {
    sound.dispose();
    super.onDispose();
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
      _lightsDirty = true; // фары исчезают — пересобрать ночные источники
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
    _lightsDirty = true; // фары появляются — пересобрать ночные источники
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

    // H — гудок клаксона.
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.keyH) {
      honk();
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