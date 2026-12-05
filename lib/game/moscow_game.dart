import 'dart:async';
import 'dart:math';

import 'package:flame/input.dart';
import 'package:flame_3d/camera.dart';
import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color, KeyEventResult;
import 'package:flutter/services.dart';

import 'entities/car.dart';
import 'entities/car_models.dart';
import 'entities/player.dart';
import 'follow_camera.dart';
import 'systems/input_system.dart';
import 'systems/traffic_system.dart';
import 'world/building.dart';
import 'world/city_map.dart';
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
  /// Фабрика собирает все зависимости в локальных переменных (город, ввод,
  /// игрок, машины, трафик, камера) и только затем передаёт их приватному
  /// конструктору — это обходит проблему зависимостей между объектами.
  factory MoscowGame() {
    final city = CityMap.generate();
    final input = InputSystem();
    final player = Player(input: input, city: city);

    // Паркованные машины на центровых улицах (x=0 / z=0) — их не касается
    // трафик, поэтому они не мешают движению. На них можно сесть. Четыре разные
    // советские модели: «Победа», ЗАЗ-966, «Волга», «Lada» — видно сразу от старта.
    final cars = <Car>[
      Car(model: carModels[0], position: Vector3(8, 0, 2), heading: pi / 2),
      Car(model: carModels[1], position: Vector3(-8, 0, -2), heading: -pi / 2),
      Car(model: carModels[2], position: Vector3(2, 0, 8), heading: 0),
      Car(model: carModels[3], position: Vector3(-2, 0, -8), heading: pi),
    ];

    // Трафик: 4 машины на двух кольцевых маршрутах (по две на кольцо, в разных
    // его точках, чтобы не сталкиваться на старте). Модели чередуем для
    // разнообразия.
    final trafficCars = <Car>[
      Car(model: carModels[0]),
      Car(model: carModels[2]),
      Car(model: carModels[1]),
      Car(model: carModels[3]),
    ];
    final traffic = TrafficSystem(cars: trafficCars);
    traffic.placeCar(trafficCars[0], 0, 0);
    traffic.placeCar(trafficCars[1], 0, 2);
    traffic.placeCar(trafficCars[2], 1, 0);
    traffic.placeCar(trafficCars[3], 1, 2);
    cars.addAll(trafficCars);

    return MoscowGame._(
      city: city,
      input: input,
      player: player,
      cars: cars,
      traffic: traffic,
      world: World3D(),
      camera: FollowCamera3D(following: player.position),
    );
  }

  MoscowGame._({
    required this.city,
    required this.input,
    required this.player,
    required this.cars,
    required this.traffic,
    required World3D world,
    required FollowCamera3D camera,
  }) : super(world: world, camera: camera);

  /// Сгенерированный квартал (чистые данные: здания, пропы, коллизии).
  final CityMap city;

  /// Сводка ввода (джойстик + клавиатура).
  final InputSystem input;

  /// Игрок-пешеход.
  final Player player;

  /// Все машины города: паркованные + трафик.
  final List<Car> cars;

  /// ИИ трафика (управляет машинами с aiControlled = true).
  final TrafficSystem traffic;

  /// Машина, за рулём которой сейчас игрок (null — игрок пешком).
  Car? playerCar;

  /// Ближайшая машина для подсветки/посадки (null — никто не рядом).
  Car? _nearCar;

  // --- Состояние для HUD (пока статично; миссии и таймер — Шаг 3) ---------

  /// Счёт игрока. Заглушка: начисление появится в Шаге 3 (миссии).
  int score = 0;

  /// Оставшееся время в секундах. Заглушка: 3 минуты, тикает с Шага 3.
  double timeRemaining = 180;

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
    _buildWorld();
  }

  /// Собирает статичную геометрию города, игрока, машины и освещение в мире.
  void _buildWorld() {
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
    for (final spec in city.buildings) {
      components.add(Building(spec));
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

    // Камера и подсветка ближайшей машины.
    if (driven != null) {
      camera.following = driven.position;
      camera.zoomSpeed = driven.speed;
    } else {
      camera.following = player.position;
      camera.zoomSpeed = 0;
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

  /// Рекурсивно помечает «грязными» AABB компонента и всех его потомков.
  void _markAabbDirtyTree(Component3D component) {
    component.markAabbDirty();
    for (final child in component.children.whereType<Component3D>()) {
      _markAabbDirtyTree(child);
    }
  }

  /// Ищет ближайшую в радиусе [enterRadius] машину и подсвечивает её.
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
    if (nearest != _nearCar) {
      _nearCar?.setHighlighted(false);
      _nearCar = nearest;
      _nearCar?.setHighlighted(true);
    }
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
    car.setHighlighted(false);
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