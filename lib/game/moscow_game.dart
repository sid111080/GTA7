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
import 'world/character_model.dart';
import 'world/city_map.dart';
import 'world/facade.dart';
import 'world/sky.dart';
import 'world/skinned_character.dart';
import 'world/street_props.dart';

// ---------------------------------------------------------------------------
// Общие материалы статичной геометрии города.
//
// Цвета заданы в линейном пространстве (srgbToLinear) — шейдер flame_3d
// применяет гамма-коррекцию pow(c, 1/2.2) в конце, иначе цвета washed-out.
// ---------------------------------------------------------------------------

/// Асфальт дорог (тёмный, матовый; мультяшная палитра — чуть теплее и светлее).
final SpatialMaterial groundMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF55504E)),
  metallic: 0.0,
  roughness: 0.95,
);

/// Бетон тротуаров-площадок кварталов (светлее асфальта; тёплый кремовый).
final SpatialMaterial sidewalkMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFFB9AF97)),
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
    // Дома убраны из игры (требование игрока 19 дек 2026): квартал
    // остаётся открытой площадью с рощей инопланетных растений.
    final city = CityMap.generate(gridBlocks: 8);
    final input = InputSystem();
    // Спавн героя — на тротуаре квартала (13, 13): открытая площадь без
    // домов (с 19 дек 2026), вокруг — роща инопланетных растений.
    // y = тротуар (sidewalkHeight 0.15), чтобы стоять на площадке квартала.
    final player = Player(
      input: input,
      city: city,
      startPosition: Vector3(16, CityMap.sidewalkHeight, 5.5),
    );
    // Разворачиваем героя к гаражу (+z): камера встаёт за спиной и
    // ворота склада видны сразу при старте.
    player.facing = 0;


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

  /// Загруженные 3D-модели кузовов по имени машины (заполняются в
  /// [onLoad]). Общие: игрой их используют [Car], а экран выбора машины —
  /// 3D-превью ([CarPreviewGame]); у flame_3d-моделей нет dispose-пути,
  /// разделять их между сценами безопасно.
  final Map<String, Model> carBodyModels = <String, Model>{};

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
    // 3D-модели кузовов машин: OBJ-файлы в assets/models/ (детализированные
    // модели, часть подготовлена скриптом tool/process_traffic_models.py).
    // Загружаются до создания машин.
    for (final spec in carModels) {
      // Textured-модели (полиция) грузятся с текстурами из .mtl —
      // ObjParser flame_3d map_Kd не грузит.
      if (spec.glb) {
        // GLB с зашитыми PNG-текстурами (ВАЗ-2101): парсер кладёт sRGB-байты
        // как есть, а шейдер считает альбедо линейным — конвертируем.
        final m = await ModelParser.parse('models/${spec.objFile}');
        linearizeModelTextures(m);
        carBodyModels[spec.name] = m;
      } else {
        carBodyModels[spec.name] = spec.textured
            ? await loadTexturedCarModel('models/${spec.objFile}')
            : await ModelParser.parse('models/${spec.objFile}');
      }
    }
    _createCars(carBodyModels);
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
    // Инопланетное растение вместо пальм (требование игрока 20 дек 2026;
    // источник assets/Alien_Fantasy_Plant/model.obj): GLB собран
    // tool/build_alien_plant_glb.py — высота 12.5 м (нативная пальма),
    // низ на y=0, поэтому игровой диапазон масштабов 0.375..0.6 (подобран
    // под пальмы 19 дек) сохраняет ту же визуальную высоту 4.7..7.5 м;
    // атласы 2048² стилизованы мультяшно (tool/stylize_cartoon.py).
    // Дома — только house1 (house2/house3 убраны 19 дек 2026).
    final plantModel = await ModelParser.parse('alien_plant/alien_plant.glb');
    linearizeModelTextures(plantModel);
    final houseModels = <Model>[];
    for (final h in const ['house1']) {
      final m = await ModelParser.parse('$h/$h.glb');
      linearizeModelTextures(m);
      houseModels.add(m);
    }
    // Газоны (20 дек 2026): плита травы под каждый квартал + 3D-кочки из
    // assets/lawn/model.obj (tool/build_lawn_glb.py, процедурные
    // мультяшные текстуры зашиты внутрь).
    final lawnSlab = await ModelParser.parse('lawn/lawn_slab.glb');
    linearizeModelTextures(lawnSlab);
    final lawnTuft = await ModelParser.parse('lawn/lawn_tuft.glb');
    linearizeModelTextures(lawnTuft);
    _buildWorld(manParts, manDance, manSkin, girlSkin, evaSkin,
        plantModel, houseModels, lawnSlab, lawnTuft);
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

    // Расстановка 20 дек 2026 (требование игрока): в игре ЧЕТЫРЕ модели —
    // ГАЗ-24 «Волга», ВАЗ-2101 зелёная, ВАЗ-2107, УАЗ-452 police;
    // Ford Mustang, школьный автобус и Kenworth 900 убраны из игры
    // (файлы на диске, колёса им разделаны — вернутся по требованию).
    // Четыре машины стоят на газону квартала (13, 13) мордами к улице -z;
    // верх газона y=0.17 (тротуар 0.15 + плита травы 0.02). Стартовая
    // машина выбирается на экране выбора после заставки (selectableCars
    // + spawnInCar); карта ЦЕНТРОВАНА в нуле (границы ±107, улицы
    // -104..104, спавн (16, 5.5) у центральной площади).
    final parked = <Car>[
      // Волга — на газону квартала (не на проезжей части улицы z=0).
      carFor(volga24, position: Vector3(10, 0.17, 6.4), heading: pi / 2),
      carFor(vazGreen, position: Vector3(9.9, 0.17, 13.6), heading: pi),
      carFor(vaz2107, position: Vector3(13, 0.17, 13.6), heading: pi),
      carFor(uaz452Police, position: Vector3(16.1, 0.17, 13.6), heading: pi),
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
  /// Статичные объекты под дистанционным отсечением (20 дек 2026):
  /// растения, дома, тротуарные площадки, газоны, кочки, фонари. Дальше
  /// радиуса от точки фокуса камеры убираются из дерева и возвращаются по
  /// приближении — «прорисовка по мере приближения» (у flame 1.38
  /// Component нет флага visible, поэтому тот же приём, что у
  /// Car.setHidden).
  final List<_Cullable> _cullables = <_Cullable>[];

  void _buildWorld(
    List<CharacterPart>? manParts,
    EvaRunClip? manDance,
    Model? manSkin,
    Model? girlSkin,
    Model? evaSkin,
    Model plantModel,
    List<Model> houseModels,
    Model lawnSlab,
    Model lawnTuft,
  ) {
    final components = <Component3D>[];
    final side = mapSide;

    // Статика с дистанционным отсечением: добавляется в мир и запоминается
    // с координатами для цикла отсечения в [update].
    void addCullable(Component3D comp, double x, double z) {
      components.add(comp);
      _cullables.add(_Cullable(comp, x, z));
    }

    // Небо: однотонный голубой купол вместо чёрного фона clear-color
    // (облака убраны по требованию игрока 19 дек 2026).
    components.add(SkyDome());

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

    // Инопланетные растения вдоль дорог (с 20 дек 2026 вместо пальм):
    // по обе стороны от каждой осевой улицы с шагом ~18 м и джиттером;
    // перекрёстки (зоны рядом с другими центрами дорог) пропускаем,
    // чтобы не перекрывать углы.
    final palmRng = Random(31);
    bool nearCross(double v) => city.roadCenters.any((r) => (v - r).abs() < 6);
    for (final c in city.roadCenters) {
      for (final double off in const [-4.3, 4.3]) {
        for (double t = city.minX + 10; t <= city.maxX - 10; t += 18) {
          final double p = t + (palmRng.nextDouble() - 0.5) * 5;
          if (nearCross(p)) {
            continue;
          }
          // Диапазон 0.375..0.6 унаследован от пальм (19 дек: «в 2 раза
          // меньше»); модель растения нормализована на ту же высоту 12.5 м,
          // так что визуальная высота осталась прежней (4.7..7.5 м).
          final double s = 0.375 + palmRng.nextDouble() * 0.225;
          final double yaw = palmRng.nextDouble() * 2 * pi;
          addCullable(
              StreetPlant(
                  model: plantModel, x: c + off, z: p, size: s, yaw: yaw),
              c + off,
              p);
          addCullable(
              StreetPlant(
                  model: plantModel, x: p, z: c + off, size: s, yaw: yaw),
              p,
              c + off);
        }
      }
    }

    // Дома в кварталах: модели house1..3 (случайный порядок из CityMap);
    // низ модели на y=0, ставим на тротуар (0.15).
    for (final spec in city.houseSpecs) {
      addCullable(
        ModelComponent(
          model: houseModels[spec.kind],
          position: Vector3(spec.x, CityMap.sidewalkHeight, spec.z),
          rotation: NotifyingQuaternion.axisAngle(Vector3(0, 1, 0), spec.yaw),
        ),
        spec.x,
        spec.z,
      );
    }

    // Тротуары: приподнятые площадки под каждым кварталом (один общий меш).
    final platformMesh = CuboidMesh(
      size: Vector3(city.blockSize, CityMap.sidewalkHeight, city.blockSize),
      material: sidewalkMaterial,
    );
    for (final double bx in city.blockCenters) {
      for (final double bz in city.blockCenters) {
        addCullable(
          MeshComponent(
            mesh: platformMesh,
            position: Vector3(bx, CityMap.sidewalkHeight / 2, bz),
          ),
          bx,
          bz,
        );
      }
    }

    // Газоны (20 дек 2026, требование игрока): плита травы под каждым
    // кварталом (20 м минус бордюр 1.2 м с каждой стороны — бордюр остаётся
    // бетонным под фонари); низ модели на y=0 → ставится на тротуар, верх
    // газона y=0.17.
    for (final double bx in city.blockCenters) {
      for (final double bz in city.blockCenters) {
        addCullable(
          ModelComponent(
            model: lawnSlab,
            position: Vector3(bx, CityMap.sidewalkHeight, bz),
          ),
          bx,
          bz,
        );
      }
    }
    // 3D-кочки из assets/lawn/model.obj поверх газона: по 2 на квартал,
    // случайные позиция/масштаб/поворот; не на квартале парковки (13, 13 —
    // там стоят машины) и не внутри домов (collisionBoxes + 1.2 м).
    final tuftRng = Random(47);
    for (final double bx in city.blockCenters) {
      for (final double bz in city.blockCenters) {
        if ((bx - 13).abs() < 0.01 && (bz - 13).abs() < 0.01) {
          continue;
        }
        for (var k = 0; k < 2; k++) {
          var bad = true;
          var tx = bx;
          var tz = bz;
          for (var attempt = 0; attempt < 8 && bad; attempt++) {
            tx = bx + (tuftRng.nextDouble() - 0.5) * 14;
            tz = bz + (tuftRng.nextDouble() - 0.5) * 14;
            bad = false;
            for (final cb in city.collisionBoxes) {
              if (tx > cb.minX - 1.2 && tx < cb.maxX + 1.2 &&
                  tz > cb.minZ - 1.2 && tz < cb.maxZ + 1.2) {
                bad = true;
                break;
              }
            }
          }
          if (bad) {
            continue;
          }
          final double s = 0.12 + tuftRng.nextDouble() * 0.05;
          final double yaw = tuftRng.nextDouble() * 2 * pi;
          addCullable(
            ModelComponent(
              model: lawnTuft,
              position: Vector3(tx, CityMap.sidewalkHeight + 0.02, tz),
              rotation:
                  NotifyingQuaternion.axisAngle(Vector3(0, 1, 0), yaw),
              scale: Vector3.all(s),
            ),
            tx,
            tz,
          );
        }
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

    // Фонари: деревья заменены пальмами вдоль дорог, prop-деревья
    // больше не сажаем.
    for (final prop in city.props) {
      if (prop.kind == PropKind.lamp) {
        addCullable(Lamp(prop.x, prop.z), prop.x, prop.z);
      }
    }



    // Игрок и все машины.
    components.add(player);
    components.addAll(cars);

    // Пешеходы-NPC: обходят кольца тротуаров кварталов, разбегаются от машин,
    // бегут «Running» (клип из man2.glb). У каждого своя
    // фаза танца, чтобы не синхронизироваться. Район в 4 раза больше —
    // пешеходов тоже больше. На десктопе 48; на Android — 24: старые
    // телефоны Android 8 не тянут 48 скинованных моделей без просадок
    // FPS (оптимизация 20 дек 2026).
    final pedCount =
        defaultTargetPlatform == TargetPlatform.android ? 24 : 48;
    final pedRng = Random(42);
    pedestrians = <Pedestrian>[
      for (final roll in List.generate(pedCount, (_) => pedRng.nextDouble()))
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
    // Дистанционное отсечение (15 дек 2026, слабые GPU; 20 дек — точка
    // отсчёта исправлена на camera.following): машины дальше cullRadius м
    // не рисуются — экономия draw calls и fill на слабых смартфонах; при
    // подходе машина появляется снова. camera.following — живой якорь
    // камеры (пешком = игрок, за рулём = машина); player.position при езде
    // устаревает (это место посадки), поэтому старый отсчёт врал.
    final Vector3 focus = camera.following;
    const cullRadius = 60.0;
    final double cullRadiusSq = cullRadius * cullRadius;
    for (final Car c in cars) {
      if (c == driven) {
        c.setHidden(false);
        continue;
      }
      final dx = c.position.x - focus.x;
      final dz = c.position.z - focus.z;
      c.setHidden(dx * dx + dz * dz > cullRadiusSq);
    }

    // Пешеходы — «прорисовка по мере приближения» (LOD, 20 дек 2026):
    // дальше cullPeds м от точки фокуса пешеход убирается из дерева — не
    // шагает (ИИ и анимация стоят) и не рисуется; по приближении
    // возвращается. Гистерезис (скрыть дальше 65 м, показать ближе 55 м) —
    // чтобы у границы не дёргать компонент каждый кадр.
    const cullPedsHideSq = 65.0 * 65.0;
    const cullPedsShowSq = 55.0 * 55.0;
    for (final Pedestrian p in pedestrians) {
      final dx = p.position.x - focus.x;
      final dz = p.position.z - focus.z;
      final double d2 = dx * dx + dz * dz;
      final bool hide = p.culled ? d2 > cullPedsShowSq : d2 > cullPedsHideSq;
      if (hide == p.culled) {
        continue;
      }
      p.culled = hide;
      if (hide) {
        p.removeFromParent();
      } else {
        world.add(p);
      }
    }

    // Статика — то же дистанционное отсечение (20 дек 2026): растения,
    // дома, тротуарные площадки, газоны, кочки и фонари дальше 80 м не
    // рисуются (у flame 1.38 Component нет флага visible — компоненты
    // убираются из дерева и возвращаются обратно, как у Car.setHidden).
    // Разметка и земля не режутся: это длинные полосы на всю карту,
    // расстояние до их центра врёт.
    const cullStaticsHideSq = 80.0 * 80.0;
    const cullStaticsShowSq = 68.0 * 68.0;
    for (final _Cullable c in _cullables) {
      final dx = c.x - focus.x;
      final dz = c.z - focus.z;
      final double d2 = dx * dx + dz * dz;
      final bool hide =
          c.hidden ? d2 > cullStaticsShowSq : d2 > cullStaticsHideSq;
      if (hide == c.hidden) {
        continue;
      }
      c.hidden = hide;
      if (hide) {
        c.component.removeFromParent();
      } else {
        world.add(c.component);
      }
    }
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
      sound.musicStop(); // мелодия такси — только пока игрок в машине
      return;
    }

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
    sound.musicStart(); // мелодия такси на средней громкости до высадки
  }

  /// Старт с машиной, выбранной на экране выбора после заставки
  /// (требование игрока 20 дек 2026): телепортируем игрока к машине и
  /// сразу сажаем — та же ветка кода, что и у клавиши E (музыка, камера,
  /// скрытие игрока). [carName] — точное имя CarModelSpec.name.
  void spawnInCar(String carName) {
    Car? car;
    for (final Car c in cars) {
      if (c.model.name == carName) {
        car = c;
        break;
      }
    }
    if (car == null || playerCar != null) {
      return;
    }
    final double sideX = cos(car.heading) * 2.5;
    final double sideZ = -sin(car.heading) * 2.5;
    player.position.setValues(
      (car.position.x + sideX).clamp(city.minX + 1, city.maxX - 1),
      0,
      (car.position.z + sideZ).clamp(city.minZ + 1, city.maxZ - 1),
    );
    _nearCar = car;
    toggleEnterExit(source: 'select:$carName');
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

/// Статичный компонент мира под дистанционным отсечением (20 дек 2026):
/// координаты (x, z) запоминаются при создании, [hidden] — текущее
/// состояние «убран из дерева» (нужно для гистерезиса у границы радиуса).
class _Cullable {
  _Cullable(this.component, this.x, this.z);

  final Component3D component;
  final double x;
  final double z;
  bool hidden = false;
}