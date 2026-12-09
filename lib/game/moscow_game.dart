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
import 'systems/input_system.dart';
import 'systems/sound_system.dart';
import 'systems/traffic_system.dart';
import 'world/building.dart';
import 'world/character_model.dart';
import 'world/city_map.dart';
import 'world/facade.dart';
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


    // Камера от третьего лица получает карту города, чтобы отъезжать от
    // зданий, когда персонаж у стены.
    final camera = FollowCamera3D(following: player.position)..city = city;

    return MoscowGame._(
      city: city,
      input: input,
      player: player,
      world: World3D(),
      camera: camera,
    );
  }

  MoscowGame._({
    required this.city,
    required this.input,
    required this.player,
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


  /// Звук: двигатель и клаксон (ассеты — tool/gen_sounds.dart).
  final SoundSystem sound = SoundSystem();

  /// Двигатель сейчас звучит (игрок за рулём) — для корректного выключения.
  bool _engineWasOn = false;

  // --- Настройки (переключаются в HUD) ------------------------------------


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



  /// Машина, за рулём которой сейчас игрок (null — игрок пешком).
  Car? playerCar;

  /// Ближайшая машина для подсветки/посадки (null — никто не рядом).
  Car? _nearCar;


  /// Сторона карты в метрах.
  double get mapSide => city.maxX - city.minX;

  /// Радиус, в котором машину можно подсветить и в неё сесть, м.
  static const double enterRadius = 6.0;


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