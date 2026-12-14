import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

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
    // Спавн героя — на тротуаре юго-восточного угла центральной площади,
    // в 3.5 м от коллизий Сталинской высотки (towerCollision ±12.5/±22.5):
    // башня видна сразу, трафик по кольцевым улицам спавн не задевает.
    // y = тротуар (sidewalkHeight 0.15), чтобы стоять на площадке квартала.
    final player = Player(
      input: input,
      city: city,
      startPosition: Vector3(16, CityMap.sidewalkHeight, -16),
    );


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
    // Модели персонажей: MIA — главному герою; EVA, girl, man2 — массовке.
    // Загружаются до сборки мира (пешеходы получают меш в конструкторе).
    // MIA — скинованный MIA.glb (конвейер Animate3D: скелет 70 суставов +
    // клип «Running» + 13 PNG-атласов зашиты внутрь); EVA_RUN.glb — запасной
    // герой и с 12 дек 2026 пешеход массовки; разбитый OBJ + JSON-клип —
    // крайний вариант, если GLB не распарсился.
    final miaSkin = await loadSkinnedCharacter('MIA/MIA.glb');
    final evaSkin = await loadSkinnedCharacter(
      'Eva Navarro 3D Animated Model/EVA_RUN.glb',
    );
    if (miaSkin != null) {
      player.setSkinnedModel(miaSkin);
    } else if (evaSkin != null) {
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
    // Сталинская высотка в центре карты (tool/build_stalin_glb.py — OBJ →
    // GLB, масштаб 0.27, footprint ~24×44 m, высота ~56 m, 5 примитивов).
    // Коллизии башни — CityMap.towerCollision (в city.collisionBoxes).
    final stalinModel = await ModelParser.parse('stalin/stalin.glb');
    linearizeModelTextures(stalinModel);
    _buildWorld(textures, manParts, manDance, manSkin, girlSkin, evaSkin,
        stalinModel);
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

    // Расстановка 13 дек 2026 (требование игрока):
    //  * Кольцом вокруг Сталинской высотки в центре карты — 11 машин:
    //    юг/север улиц ±26 по 4, запад — 2, восток — 1. Мордами наружу от
    //    башни; кузовы прижаты к краю проезжей части (±2 от центра улицы
    //    ±26), коллизии башни — CityMap.towerCollision (±12.5 / ±22.5).
    //  * В СЛУЧАЙНЫЕ точки города («найди и погоняй») — 10 машин: Kenworth,
    //    AMC AMX, Dodge Polara police, Buick, полицейский пикап, школьный
    //    автобус, бензовоз, Chevrolet, ZIL аварийной, ZIL пожарный.
    //    Случайное место: улица из сетки ±26/±52/±78, вдоль неё прижат к
    //    краю проезжей части (±2 от центра улицы), вдоль — середина между
    //    двумя перекрёстками (|координата|>=20). Между точками >= 14 м.
    //  * Трафик: только Жигули [7] на внутреннем кольце ±26 — остальные
    //    машины из трафика убраны в тайники по требованию игрока.
    final rnd = Random();
    const centers = <double>[-78, -52, -26, 26, 52, 78];
    double midBetween() {
      while (true) {
        final m = (centers[rnd.nextInt(6)] + centers[rnd.nextInt(6)]) / 2;
        if (m.abs() >= 20) return m;
      }
    }

    final randomSpots = <Vector3>[];
    ({Vector3 pos, double heading}) randomCitySpot() {
      while (true) {
        final street = centers[rnd.nextInt(6)];
        final alongZ = rnd.nextBool(); // true: вдоль улицы x=const
        final edge = street + (rnd.nextBool() ? 2.0 : -2.0);
        final along = midBetween();
        final pos =
            alongZ ? Vector3(edge, 0, along) : Vector3(along, 0, edge);
        if (randomSpots.any((p) => (p - pos).length < 14)) continue;
        randomSpots.add(pos);
        final heading = alongZ
            ? (rnd.nextBool() ? 0.0 : pi)
            : (rnd.nextBool() ? pi / 2 : -pi / 2);
        return (pos: pos, heading: heading);
      }
    }

    // 14 дек 2026 (требование игрока): Мустанг, обе полиции и Buick —
    // убрать в ДАЛЬНИЕ точки города (>=70 м от спавна героя 16,-16),
    // чтобы не попадались под руку у высотки.
    ({Vector3 pos, double heading}) distantSpot() {
      while (true) {
        final s = randomCitySpot();
        if ((s.pos - Vector3(16, 0, -16)).length >= 70) return s;
      }
    }

    // 14 дек 2026 (требование игрока): на старте ровно две машины (Волга +
    // ВАЗ-2101), поэтому ВСЕ тайники — дальние (>=70 м от спавна), включая
    // ZIL [0]: ничего лишнего у героя не появляется.
    final kenworthSpot = distantSpot();
    final amxSpot = distantSpot();
    final polaraSpot = distantSpot();
    final interceptorSpot = distantSpot();
    final buickSpot = distantSpot();
    final pickupSpot = distantSpot();
    final busSpot = distantSpot();
    final benzovozSpot = distantSpot();
    final chevroletSpot = distantSpot();
    final zilSpot = distantSpot();
    final fireSpot = distantSpot();

    // 14 дек 2026 (требование игрока): около героя — Волга [19] и ВАЗ-2101
    // [7] на улице z=-26. Прочие фиксированные машины — в дальних тайниках (>=70 м
    // от спавна 16,-16): Москвич [5], УАЗ-469 [20], Мустанг [6], Polara [2],
    // VAZ-2013 [15], Нива [17], Buick [18], Буханка [12]. ВНИМАНИЕ: порядок
    // carModels НЕ совпадает с порядком определения спецификаций в файле!
    final scatterSpots = <int, ({Vector3 pos, double heading})>{
      for (final i in const <int>[5, 20, 6, 2, 15, 17, 18, 12])
        i: distantSpot(),
    };

    final parked = <Car>[
      // 14 дек 2026 (требование игрока): Волга [19] и ВАЗ-2101 [7] — рядом
      // на южной (свободной от трафика) полосе улицы z=-26 (трафик кольца
      // идёт по z=-24.8), в ~11-12 м от спавна героя (16,-16). Heading
      // pi/2 = морда на +X.
      carFor(carModels[19], position: Vector3(11, 0, -27.2), heading: pi / 2),
      carFor(carModels[7], position: Vector3(16.5, 0, -27.2), heading: pi / 2),
      // Все прочие фиксированные машины — в дальних тайниках (scatterSpots).
      for (final e in scatterSpots.entries)
        carFor(carModels[e.key],
            position: e.value.pos, heading: e.value.heading),
      // Тайники в случайных точках города — найти и погонять.
      carFor(carModels[14],
          position: kenworthSpot.pos, heading: kenworthSpot.heading),
      carFor(carModels[11],
          position: amxSpot.pos, heading: amxSpot.heading),
      // 14 дек 2026: Мустанг и обе полиции — убрать в город (тайники).
      carFor(carModels[3],
          position: polaraSpot.pos, heading: polaraSpot.heading),
      carFor(carModels[9],
          position: interceptorSpot.pos, heading: interceptorSpot.heading),
      carFor(carModels[16],
          position: buickSpot.pos, heading: buickSpot.heading),
      carFor(carModels[13],
          position: pickupSpot.pos, heading: pickupSpot.heading),
      carFor(carModels[10],
          position: busSpot.pos, heading: busSpot.heading),
      carFor(carModels[1],
          position: benzovozSpot.pos, heading: benzovozSpot.heading),
      carFor(carModels[8],
          position: chevroletSpot.pos, heading: chevroletSpot.heading),
      carFor(carModels[0],
          position: zilSpot.pos, heading: zilSpot.heading),
      carFor(carModels[4], position: fireSpot.pos, heading: fireSpot.heading),
    ];

    // 14 дек 2026 (требование игрока): трафик убран — Жигули [7] трафика
    // были вторым экземпляром припаркованной 2101 на той же улице. На
    // старте остаётся ровно Волга [19] + ВАЗ-2101 [7]; TrafficSystem с
    // пустым списком безвреден (update просто обходит пусто).
    traffic = TrafficSystem(cars: const <Car>[]);

    cars = <Car>[...parked];

    // Мир полностью собран — можно прятать заставку загрузки.
    worldLoaded.complete();
  }

  /// Завершается, когда мир и все машины полностью загружены (позже, чем
  /// bool [worldReady] для HUD); main.dart убирает заставку (BMM_best.jpeg)
  /// по этому сигналу.
  final Completer<void> worldLoaded = Completer<void>();

  /// Собирает статичную геометрию города, игрока, машины и освещение в мире.
  /// [manSkin] — скинованный man2.glb для пешеходов; [girlSkin] — второй
  /// скинованный пешеход (girl.glb); [evaSkin] — EVA (EVA_RUN.glb) с 12 дек
  /// 2026 в массовке — третий тип пешеходов; [manParts]/[manDance] —
  /// запасной OBJ-путь (null skin — пешеходы из примитивов/частей).
  void _buildWorld(
    List<Texture> facadeTextures,
    List<CharacterPart>? manParts,
    EvaRunClip? manDance,
    Model? manSkin,
    Model? girlSkin,
    Model? evaSkin,
    Model stalinModel,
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

    // Сталинская высотка: статичная модель в центре площади. ModelComponent
    // сам является Component3D (Object3D абстрактен, Component3D — тоже),
    // у зданий нет кузовных спецификаций CarModelSpec — просто меш в мире.
    components.add(ModelComponent(model: stalinModel));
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
      for (final roll in List.generate(48, (_) => pedRng.nextDouble()))
        Pedestrian.random(
          city: city,
          cars: cars,
          rng: pedRng,
          parts: manParts,
          clip: manDance,
          // Три типа пешеходов: EVA (в массовке с 12 дек 2026), девушка
          // (girl.glb), man2 — выбор случайный ~1/3 каждый; при провале
          // загрузки остаются остальные типы / man2.
          skinned: roll < 0.34 && evaSkin != null
              ? evaSkin
              : roll < 0.67 && girlSkin != null
                  ? girlSkin
                  : manSkin,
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

    // MIA не проходит сквозь машины: отдаём игроку список машин.
    player.carColliders = cars;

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
  /// и экранной кнопкой HUD. [source] — только для отладочных логов.
  void toggleEnterExit({String source = '?'}) {
    debugPrint('enterExit: source=$source driving=$isDriving '
        'near=${_nearCar?.model.name ?? '-'} '
        'ppos=${player.position.x.toStringAsFixed(1)},'
        '${player.position.z.toStringAsFixed(1)}');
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
      toggleEnterExit(source: 'keyE');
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