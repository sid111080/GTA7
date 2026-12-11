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
import 'world/skinned_character.dart';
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
    // Район в 4 раза больше прежнего: 8×8 кварталов (сторона 214 м вместо 110 м).
    final city = CityMap.generate(gridBlocks: 8);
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

  /// Счётчик сбитых пешеходов (HUD). Сбитый пешеход остаётся лежать навсегда.
  int pedestriansHit = 0;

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
      // Textured-модели (полиция) грузятся с текстурами из .mtl —
      // ObjParser flame_3d map_Kd не грузит.
      if (spec.glb) {
        // GLB с зашитыми PNG-текстурами (ВАЗ-2101): парсер кладёт sRGB-байты
        // как есть, а шейдер считает альбедо линейным — конвертируем.
        final m = await ModelParser.parse('models/${spec.objFile}');
        linearizeModelTextures(m);
        bodyModels[spec.name] = m;
      } else {
        bodyModels[spec.name] = spec.textured
            ? await loadTexturedCarModel('models/${spec.objFile}')
            : await ModelParser.parse('models/${spec.objFile}');
      }
    }
    _createCars(bodyModels);
    // Модели персонажей: Eva — главному герою; Man — пешеходам.
    // Загружаются до сборки мира (пешеходы получают меш Man в конструкторе).
    // EVA — скинованный EVA_RUN.glb (настоящий скелетный клип «Running» +
    // текстуры зашиты внутрь); разбитый OBJ + JSON-клип — запасной вариант,
    // если GLB не распарсился.
    final evaSkin = await loadSkinnedCharacter(
      'Eva Navarro 3D Animated Model/EVA_RUN.glb',
    );
    if (evaSkin != null) {
      player.setSkinnedModel(evaSkin);
    } else {
      final evaParts = await loadCharacterParts('eva');
      // Клип бега из GLB EVA (tool/extract_eva_run.py): углы и подскок для
      // жёстких pivot'ов туловища/рук/ног вместо процедурного покачивания.
      final evaRunClip = await EvaRunClip.load();
      player.setModel(evaParts, runClip: evaRunClip);
    }
    // Пешеходы — скинованный man2.glb: скелет и клип «Running» играет сам
    // flame_3d (tool-путь: assets добавлены в pubspec). OBJ + JSON-клип —
    // запасной вариант, если GLB не распарсился.
    final manSkin = await loadSkinnedCharacter('man2/man2.glb');
    final manParts = manSkin == null
        ? await loadCharacterParts('man2')
        : null;
    final manDance = manParts == null
        ? null
        : await EvaRunClip.loadFrom('assets/data/man2_running.json');
    // Второй скинованный пешеход — девушка (girl.glb, тот же конвейер
    // Animate3D: AuxScene, mesh +90° по Y, рост 250 единиц). Если GLB
    // не распарсился, пешеходы просто остаются на man2.
    final girlSkin = await loadSkinnedCharacter('girl/girl.glb');
    _buildWorld(textures, manParts, manDance, manSkin, girlSkin);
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

    // Парковка на стартовой позиции (центровые улицы x=0 / z=0): прежние
    // четыре машины плюс Mercedes-Benz 540K (бывший «Кабрио»), Dodge Polara,
    // Nissan Skyline ER34 и чёрный Mustang — по требованию игрока они
    // стоят у старта, а не ездят в трафике. Голубой ВАЗ-2101 убран из игры
    // по требованию игрока; старая зелёная расцветка ВАЗ стоит здесь же
    // (parked) и одновременно ездит в трафике — как ZIL, carFor создаёт
    // отдельный экземпляр на каждый вызов.
    final parked = <Car>[
      // Dodge Polara police: перенесена подальше от старта по требованию
      // игрока — на дальний угол внешнего кольца (104, -104) у самой
      // границы района/леса: её можно случайно найти, исследуя карту, и
      // покататься. (История: место (8,-6) упиралось в здание; затем она
      // стояла на проспекте (2,-10) — его занял Chevrolet.)
      carFor(carModels[2], position: Vector3(104, 0, -104), heading: 0),
      // Старый Chevrolet (патинированный седан) — на прежнем месте полиции
      // у спавна (2, -10), мордью вдоль проспекта. Точка проверена по
      // collisionBoxes: CLEAR; кузов 4.8 м — даже короче прежней Police
      // (5.2 м), так что в эту же точку встаёт свободно.
      carFor(carModels[8], position: Vector3(2, 0, -10), heading: 0),
      // УАЗ — в стартовой зоне на прежнем месте (2, -16).
      carFor(carModels[3], position: Vector3(2, 0, -16), heading: 0),
      // ZIL аварийной службы: около стартовой точки (по требованию игрока),
      // кроме трафика он стоит здесь же.
      carFor(carModels[0], position: Vector3(-2, 0, -16), heading: pi),
      // Минивэн Alphard и голубой ВАЗ-2101 убраны из игры по требованию
      // игрока. Москвич и Mustang — прежние места.
      carFor(carModels[5], position: Vector3(2, 0, 10), heading: 0), // Москвич
      carFor(carModels[6], position: Vector3(-2, 0, 18), heading: pi), // Mustang
      // ВАЗ-2101 (старая зелёная расцветка) — у старта на свободной стороне
      // центрального проспекта (x=2 — на дороге x∈[-3,3]), мордью к спавну
      // (heading 0 = +Z). Точка проверена по collisionBoxes: до полиции
      // (2,-10) ~2.4 м, от спавна (0,0) ~3.6 м. Ещё один экземпляр той же
      // модели ездит в трафике (среднее кольцо).
      carFor(carModels[7], position: Vector3(2, 0, -3), heading: 0),
      // Новый полицейский интерцептор (156K полигонов, мигалка, надписи
      // POLICE) — по требованию игрока перенесён подальше: на дальний
      // диагональный перекрёсток (-104, 104) у самой границы города
      // (~147 м от спавна) — случайная находка при исследовании карты.
      // Сетка улиц: roadCenters = [-104,-78,-52,-26,0,26,52,78,104],
      // т.е. точка — пересечение двух улиц, heading 0 — вдоль улицы x=-104.
      carFor(carModels[9], position: Vector3(-104, 0, 104), heading: 0),
      // Школьный автобус (11.7 м) — по требованию игрока убран от спавна
      // в город: дальний диагональный перекрёсток (-104, -104) — случайная
      // находка при исследовании (Polara (104,-104), интерцептор
      // (-104,104), автобус замыкает треугольник). Длинный корпус вдоль
      // улицы x=-104 (heading 0): z∈[-109.9,-98.2]. Ещё один экземпляр
      // ездит в трафике (внешнее кольцо) — как ZIL и зелёная ВАЗ.
      carFor(carModels[10], position: Vector3(-104, 0, -104), heading: 0),
      // AMC AMX 1968 (тёмно-зелёный fastback с патиной, 4.16 м) — по
      // требованию игрока убран от спавна в город: четвёртый дальний угол
      // внешнего кольца (104, 104) — замыкает квадрат находок (Polara
      // (104,-104), интерцептор (-104,104), автобус (-104,-104)).
      carFor(carModels[11], position: Vector3(104, 0, 104), heading: 0),
      // УАЗ-452 «Буханка» police (белый фургон с маячком, 4.47 м) — по
      // требованию игрока у самой стартовой точки: левая сторона центрального
      // проспекта (x=-1.5 — на дороге x∈[-3,3], кузов x∈[-2.65,-0.35]),
      // мордью к спавну (heading 0 = +Z), на противоположной стороне от
      // зелёной ВАЗ (2,-3). Улица x=0 не входит в маршруты трафика.
      carFor(carModels[12], position: Vector3(-1.5, 0, -4), heading: 0),
      // Стилизованный полицейский пикап (5.0 м, POLICE, красные колпаки) —
      // по требованию игрока рядышком с «буханкой»: левая сторона проспекта
      // севернее спавна (x=-1.5 — на дороге x∈[-3,3], кузов x∈[-2.55,-0.45]),
      // мордью к спавну (heading pi = −Z): пара патрульных машин смотрит на
      // спавн с двух сторон. До Москвича (2,10) кузов z∈[1.5,6.5] — 1.5 м.
      carFor(carModels[13], position: Vector3(-1.5, 0, 4), heading: pi),
    ];

    // Трафик: 5 машин (индексы 0,1,7,4,10: ZIL аварийной службы, бензовоз,
    // Жигули старой зелёной расцветки, пожарная, школьный автобус —
    // Alphard и голубой ВАЗ убраны) на кольцевых маршрутах, в разных
    // точках, чтобы не сталкиваться на старте. Автобус — на внешнем
    // кольце (±78), старт (-78,-78): длинный 11.7-метровый корпус не
    // мешает у спавна.
    final trafficCars = <Car>[
      carFor(carModels[0]),
      carFor(carModels[1]),
      carFor(carModels[7]),
      carFor(carModels[4]),
      carFor(carModels[10]),
    ];
    traffic = TrafficSystem(cars: trafficCars);
    traffic.placeCar(trafficCars[0], 0, 0);
    traffic.placeCar(trafficCars[1], 0, 4);
    traffic.placeCar(trafficCars[2], 1, 2);
    traffic.placeCar(trafficCars[3], 1, 6);
    traffic.placeCar(trafficCars[4], 2, 0);

    cars = <Car>[...parked, ...trafficCars];
  }

  /// Собирает статичную геометрию города, игрока, машины и освещение в мире.
  /// [manSkin] — скинованный man2.glb для пешеходов; [girlSkin] — второй
  /// скинованный пешеход (girl.glb), чередуется с man2 случайно;
  /// [manParts]/[manDance] —
  /// запасной OBJ-путь (null skin — пешеходы из примитивов/частей).
  void _buildWorld(
    List<Texture> facadeTextures,
    List<CharacterPart>? manParts,
    EvaRunClip? manDance,
    Model? manSkin,
    Model? girlSkin,
  ) {
    final components = <Component3D>[];
    final side = mapSide;

    // Земля-асфальт: плита с большим запасом — за краем района начинается
    // лес, и «чёрной бездны» за границей карты больше нет.
    components.add(
      MeshComponent(
        mesh: CuboidMesh(
          size: Vector3(side + 120, 0.5, side + 120),
          material: groundMaterial,
        ),
        position: Vector3(0, -0.25, 0),
      ),
    );

    // Лес по границе района: плотное кольцо деревьев вокруг застройки —
    // вместо пустой чёрной бездны за краем карты.
    final forestRng = Random(1234);
    for (double r = side / 2 + 5; r <= side / 2 + 30; r += 5.5) {
      final int perSide = (r * 2 / 4.6).floor();
      for (var i = 0; i < perSide; i++) {
        if (forestRng.nextDouble() < 0.22) continue; // редкие просеки
        final double u =
            -r + (2 * r) * (i + forestRng.nextDouble() * 0.8) / perSide;
        final double jx = (forestRng.nextDouble() - 0.5) * 3;
        final double jz = (forestRng.nextDouble() - 0.5) * 3;
        components.add(Tree(u + jx, -r + jz));
        components.add(Tree(u + jx, r + jz));
        components.add(Tree(-r + jz, u + jx));
        components.add(Tree(r + jz, u + jx));
      }
    }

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

    // Пешеходы-NPC: обходят кольца тротуаров кварталов, разбегаются от машин,
    // бегут «Running» (клип из man2.glb). У каждого своя
    // фаза танца, чтобы не синхронизироваться. Район в 4 раза больше —
    // пешеходов тоже больше (48 вместо 16).
    final pedRng = Random(42);
    pedestrians = <Pedestrian>[
      for (var i = 0; i < 48; i++)
        Pedestrian.random(
          city: city,
          cars: cars,
          rng: pedRng,
          parts: manParts,
          clip: manDance,
          // Второй тип пешехода — девушка (girl.glb); чередование
          // случайное (50/50), при провале загрузки остаётся man2.
          skinned: girlSkin != null && pedRng.nextBool() ? girlSkin : manSkin,
        ),
    ];
    for (final ped in pedestrians) {
      ped.onHit = () => pedestriansHit++;
    }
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