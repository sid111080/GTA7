import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../world/city_map.dart';
import '../world/facade.dart' show srgbToLinear;
import 'car.dart';

// ---------------------------------------------------------------------------
// Пешеходы-NPC: обход тротуаров кварталов, паника от машин и сбивание.
//
// Поведение — машина состояний:
//  * walk — обход «кольца» тротуара вокруг своего квартала (прямоугольник
//    радиуса ringR от центра квартала); при движущейся машине ближе
//    [fleeRadius] — паника (бегство свободным движением с коллизиями);
//  * hit — сбита машиной: отбрасывание импульсом от машины с трением +
//    падение (тело вокруг своей оси X, тень остаётся плоской);
//  * lying — лежит на земле [_lyingDuration] секунд;
//  * getUp — поднимается (угол падения обратно в 0) и возвращается к walk.
//
// Тело (голова, туловище, руки, ноги) собрано в pivot [_bodyPivot] — он
// вращается при падении; тень — отдельный ребёнок компонента, поэтому
// остаётся плоской. Разворот по курсу — у самого компонента (ось Y).
//
// Меши и материалы общие (палитра одежды на всех пешеходов), цвета заданы
// в линейном пространстве (srgbToLinear) — как у машин и фасадов.
// ---------------------------------------------------------------------------

final SpatialMaterial _skinMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFFE0AC69)), // тон кожи
  metallic: 0.0,
  roughness: 0.9,
);

/// «Детская» тень: плоский тёмный диск под ногами.
final UnlitMaterial _shadowMaterial = UnlitMaterial(
  albedoColor: const Color(0xFF020202), // линейный (как у машин)
);

final SphereMesh _headMesh = SphereMesh(
  radius: 0.15,
  segments: 12,
  material: _skinMaterial,
);

final CylinderMesh _shadowMesh = CylinderMesh(
  radius: 0.35,
  height: 0.02,
  segments: 18,
  material: _shadowMaterial,
);

/// Комплект одежды: рубашка + брюки + меши под эти материалы.
class _Outfit {
  _Outfit(Color shirt, Color pants)
    : torso = CuboidMesh(
        size: Vector3(0.4, 0.55, 0.22),
        material: SpatialMaterial(
          albedoColor: srgbToLinear(shirt),
          metallic: 0.0,
          roughness: 0.9,
        ),
      ),
      arm = CuboidMesh(
        size: Vector3(0.11, 0.5, 0.11),
        material: SpatialMaterial(
          albedoColor: srgbToLinear(shirt),
          metallic: 0.0,
          roughness: 0.9,
        ),
      ),
      leg = CuboidMesh(
        size: Vector3(0.14, 0.8, 0.14),
        material: SpatialMaterial(
          albedoColor: srgbToLinear(pants),
          metallic: 0.0,
          roughness: 0.9,
        ),
      );

  final CuboidMesh torso;
  final CuboidMesh arm;
  final CuboidMesh leg;
}

/// Палитра одежды пешеходов (sRGB-цели; конвертируются в _Outfit).
final List<_Outfit> _outfits = <_Outfit>[
  _Outfit(const Color(0xFFC0392B), const Color(0xFF34495E)), // красная рубашка
  _Outfit(const Color(0xFF2980B9), const Color(0xFF4A4A52)), // синяя
  _Outfit(const Color(0xFF27AE60), const Color(0xFF34495E)), // зелёная
  _Outfit(const Color(0xFF8E5B3A), const Color(0xFF4A4A52)), // коричневая
  _Outfit(const Color(0xFFF1C40F), const Color(0xFF34495E)), // жёлтая
  _Outfit(const Color(0xFF16A085), const Color(0xFF4A4A52)), // бирюзовая
];

/// Ось X — вокруг неё качаются руки и ноги при ходьбе и падает тело.
final Vector3 _xAxis = Vector3(1, 0, 0);

/// Простой контейнер-pivot для группы конечностей (как у игрока).
class _LimbPivot extends Component3D {
  _LimbPivot({super.position, super.children});
}

/// Состояние пешехода (машина состояний сбивания).
enum _PedState { walk, hit, lying, getUp }

/// Пешеход-NPC: обход тротуара квартала, паника от машин, отлёт и падение
/// при наезде.
///
/// Якорь ([position]) — на уровне ног. Анимация шага — покачивание конечностей
/// в противофазе (как у игрока).
class Pedestrian extends Component3D {
  /// Случайный пешеход: случайный квартал, случайная точка кольца, случайное
  /// направление обхода и цвет одежды. [model] — загруженная модель Man
  /// (общая для всех пешеходов); если null, пешеход собирается из примитивов.
  factory Pedestrian.random({
    required CityMap city,
    required List<Car> cars,
    required Random rng,
    Mesh? model,
  }) {
    final double bx = city.blockCenters[rng.nextInt(city.blockCenters.length)];
    final double bz = city.blockCenters[rng.nextInt(city.blockCenters.length)];
    return Pedestrian._(
      city: city,
      cars: cars,
      blockX: bx,
      blockZ: bz,
      t: rng.nextDouble() * 8 * _ringRadius(city),
      dir: rng.nextBool() ? 1 : -1,
      outfit: _outfits[rng.nextInt(_outfits.length)],
      model: model,
    );
  }

  Pedestrian._({
    required this.city,
    required this.cars,
    required this.blockX,
    required this.blockZ,
    required double t,
    required this.dir,
    required _Outfit outfit,
    Mesh? model,
  }) : _ringR = _ringRadius(city),
       super(position: Vector3.zero()) {
    // Приватное именованное поле нельзя инициализировать формалом this._t —
    // присваиваем в теле конструктора.
    _t = t;

    if (model != null) {
      // Единая модель Man: всё тело — один меш в pivot-е (падает целиком).
      // Рига нет, поэтому шаг — подскок тела (_applyWalkPose), а не качание
      // конечностей; pivot'ы рук/ног не создаются.
      _meshBody = MeshComponent(mesh: model);
      _bodyPivot = _LimbPivot(children: <Component3D>[_meshBody!]);
    } else {
      // Тело — в pivot-е (падает целиком); тень — отдельный ребёнок (плоская).
      final head = MeshComponent(
        mesh: _headMesh,
        position: Vector3(0, 1.45, 0),
      );
      final torso = MeshComponent(
        mesh: outfit.torso,
        position: Vector3(0, 1.05, 0),
      );

      // Руки: pivot у плеча, меш руки опущен вниз на 0.25.
      final leftArm = _LimbPivot(
        position: Vector3(-0.26, 1.25, 0),
        children: <Component3D>[
          MeshComponent(mesh: outfit.arm, position: Vector3(0, -0.25, 0)),
        ],
      );
      final rightArm = _LimbPivot(
        position: Vector3(0.26, 1.25, 0),
        children: <Component3D>[
          MeshComponent(mesh: outfit.arm, position: Vector3(0, -0.25, 0)),
        ],
      );
      // Ноги: pivot у бедра, меш ноги опущен вниз на 0.4 (до земли).
      final leftLeg = _LimbPivot(
        position: Vector3(-0.1, 0.8, 0),
        children: <Component3D>[
          MeshComponent(mesh: outfit.leg, position: Vector3(0, -0.4, 0)),
        ],
      );
      final rightLeg = _LimbPivot(
        position: Vector3(0.1, 0.8, 0),
        children: <Component3D>[
          MeshComponent(mesh: outfit.leg, position: Vector3(0, -0.4, 0)),
        ],
      );

      _leftArm = leftArm;
      _rightArm = rightArm;
      _leftLeg = leftLeg;
      _rightLeg = rightLeg;
      _bodyPivot = _LimbPivot(
        children: <Component3D>[
          head,
          torso,
          leftArm,
          rightArm,
          leftLeg,
          rightLeg,
        ],
      );
    }

    final shadow = MeshComponent(
      mesh: _shadowMesh,
      position: Vector3(0, 0.02, 0),
    );
    addAll(<Component3D>[_bodyPivot, shadow]);

    // Встать на кольцо и повернуться по ходу обхода.
    final (double x, double z) = _ringPoint(_t);
    position.setValues(blockX + x, 0, blockZ + z);
    final (double tx, double tz) = _ringTangent(_t);
    rotation.setAxisAngle(Vector3(0, 1, 0), atan2(tx * dir, tz * dir));
  }

  final CityMap city;

  /// Все машины города — источник угрозы (паника) и источник наезда.
  final List<Car> cars;

  /// Центр квартала, вокруг которого идёт обход.
  final double blockX;
  final double blockZ;

  /// Радиус кольца тротуара (метры).
  final double _ringR;

  /// Периодическая координата на кольце (метры от начала пути).
  late double _t;

  /// Направление обхода: +1 или -1.
  final int dir;

  // Тело и конечности.
  late final Component3D _bodyPivot;
  late final Component3D _leftArm;
  late final Component3D _rightArm;
  late final Component3D _leftLeg;
  late final Component3D _rightLeg;

  /// Загруженная модель Man внутри [_bodyPivot]. Если null — тело собрано из
  /// примитивов (pivot'ы конечностей выше). У модели нет рига, поэтому шаг —
  /// подскок тела, а не качание конечностей.
  Component3D? _meshBody;

  // --- Состояние сбивания --------------------------------------------------

  _PedState _state = _PedState.walk;

  /// Таймер текущего состояния (hit/lying/getUp), секунд.
  double _stateTimer = 0;

  /// Угол падения тела вокруг оси X: 0 — стоит, π/2 — лежит.
  double _fallAngle = 0;

  /// Скорость отбрасывания после наезда (м/с, гаснет трением).
  double _knockX = 0;
  double _knockZ = 0;

  // Анимация шага.
  double _walkPhase = 0;
  double _walkAmount = 0;

  /// Пешеходная скорость, м/с.
  static const double walkSpeed = 1.4;

  /// Скорость паники, м/с.
  static const double fleeSpeed = 3.4;

  /// Радиус обнаружения угрозы, м.
  static const double fleeRadius = 6.0;

  /// Машина медленнее этого не пугает и не сбивает, м/с.
  static const double threatSpeed = 2.0;

  /// Радиус коллизии пешехода (круг в плоскости XZ).
  static const double radius = 0.35;

  /// Скорость машины, с которой она сбивает пешехода, м/с.
  static const double _hitSpeedThreshold = 2.5;

  /// Радиус наезда (центр машины — центр пешехода), м.
  static const double _hitRadius = 1.8;

  /// Импульс отбрасывания при наезде, м/с.
  static const double _knockImpulse = 7.0;

  /// Трение отбрасывания (скорость гасения, 1/с).
  static const double _knockFriction = 3.0;

  /// Длительность фазы отлёта/падения, секунд.
  static const double _hitDuration = 0.5;

  /// Длительность лежания, секунд.
  static const double _lyingDuration = 2.5;

  /// Скорость падения, рад/с (падение за ~0.4 с).
  static const double _fallRate = pi / 2 / 0.4;

  /// Подъём якоря при падении (тело ложится на землю, а не проваливается).
  static const double _fallLift = 0.15;

  /// Радиус кольца тротуара для карты [city]: между зданиями (те ≤ 8 м от
  /// центра квартала) и краем квартала (10 м).
  static double _ringRadius(CityMap city) => city.blockSize / 2 - 1.0;

  /// Точка на кольце (относительно центра квартала) по периодической
  /// координате [t]: прямоугольник 8·ringR с вершинами (±r, ±r).
  (double, double) _ringPoint(double t) {
    final double r = _ringR;
    final double p = 8 * r;
    t = t % p;
    if (t < 0) {
      t += p;
    }
    if (t < 2 * r) {
      return (r, -r + t); // восточная сторона
    } else if (t < 4 * r) {
      return (r - (t - 2 * r), r); // северная
    } else if (t < 6 * r) {
      return (-r, r - (t - 4 * r)); // западная
    }
    return (-r + (t - 6 * r), -r); // южная
  }

  /// Касательная кольца (направление роста [t]) в точке [t].
  (double, double) _ringTangent(double t) {
    final double p = 8 * _ringR;
    t = t % p;
    if (t < 0) {
      t += p;
    }
    if (t < 2 * _ringR) {
      return (0, 1);
    } else if (t < 4 * _ringR) {
      return (-1, 0);
    } else if (t < 6 * _ringR) {
      return (0, -1);
    }
    return (1, 0);
  }

  /// Проекция позиции на кольцо (возвращает [t]) — для возвращения из паники.
  double _projectToRing() {
    final double r = _ringR;
    final double x = position.x - blockX;
    final double z = position.z - blockZ;
    // Расстояния до четырёх сторон; выбираем ближайшую.
    final double dEast = (x - r).abs();
    final double dNorth = (z - r).abs();
    final double dWest = (x + r).abs();
    final double dSouth = (z + r).abs();
    double best = dEast;
    double t = z + r;
    if (dNorth < best) {
      best = dNorth;
      t = 2 * r + (r - x);
    }
    if (dWest < best) {
      best = dWest;
      t = 4 * r + (r - z);
    }
    if (dSouth < best) {
      best = dSouth;
      t = 6 * r + (x + r);
    }
    final double p = 8 * r;
    t = t % p;
    return t < 0 ? t + p : t;
  }

  /// Ближайшая движущаяся машина в радиусе паники (или null).
  Car? _findThreat() {
    double bestSq = fleeRadius * fleeRadius;
    Car? threat;
    for (final Car car in cars) {
      if (car.speed.abs() <= threatSpeed) {
        continue;
      }
      final double dx = position.x - car.position.x;
      final double dz = position.z - car.position.z;
      final double dSq = dx * dx + dz * dz;
      if (dSq < bestSq) {
        bestSq = dSq;
        threat = car;
      }
    }
    return threat;
  }

  @override
  void update(double dt) {
    super.update(dt);

    switch (_state) {
      case _PedState.walk:
        _updateWalk(dt);
        _checkCarHit();
        _applyWalkPose();
      case _PedState.hit:
        _updateHit(dt);
      case _PedState.lying:
        _stateTimer -= dt;
        if (_stateTimer <= 0) {
          _state = _PedState.getUp;
          _stateTimer = _hitDuration;
        }
      case _PedState.getUp:
        _stateTimer -= dt;
        _fallAngle = max(0, _fallAngle - dt * _fallRate);
        _applyFall();
        if (_fallAngle <= 0) {
          _state = _PedState.walk;
          position.y = 0;
        }
    }
  }

  /// Спокойный режим: обход кольца или паника от машины.
  void _updateWalk(double dt) {
    final Car? threat = _findThreat();
    if (threat != null) {
      _fleeStep(dt, threat);
    } else {
      if (_fleeing) {
        // Угроза прошла — возвращаемся на кольцо.
        _t = _projectToRing();
        _fleeing = false;
      }
      _ringStep(dt);
    }
  }

  bool _fleeing = false;

  /// Спокойный обход кольца.
  void _ringStep(double dt) {
    _t += dir * walkSpeed * dt;
    final (double x, double z) = _ringPoint(_t);
    position.setValues(blockX + x, 0, blockZ + z);
    final (double tx, double tz) = _ringTangent(_t);
    rotation.setAxisAngle(Vector3(0, 1, 0), atan2(tx * dir, tz * dir));
    _walkAmount = min(1.0, _walkAmount + dt * 5);
    _walkPhase += dt * walkSpeed * 4.5;
  }

  /// Паника: убегать от машины свободным движением с коллизиями.
  void _fleeStep(double dt, Car threat) {
    _fleeing = true;
    final double dx = position.x - threat.position.x;
    final double dz = position.z - threat.position.z;
    final double len = max(0.001, sqrt(dx * dx + dz * dz));
    final double vx = dx / len * fleeSpeed;
    final double vz = dz / len * fleeSpeed;
    rotation.setAxisAngle(Vector3(0, 1, 0), atan2(dx, dz));
    _moveWithCollisions(vx, vz, dt);
    _walkAmount = min(1.0, _walkAmount + dt * 6);
    _walkPhase += dt * fleeSpeed * 4.5;
  }

  /// Проверка наезда: быстрая машина рядом — пешеход сбивается.
  void _checkCarHit() {
    for (final Car car in cars) {
      if (car.speed.abs() < _hitSpeedThreshold) {
        continue;
      }
      final double dx = position.x - car.position.x;
      final double dz = position.z - car.position.z;
      if (dx * dx + dz * dz > _hitRadius * _hitRadius) {
        continue;
      }
      _startHit(dx, dz);
      return;
    }
  }

  /// Начало сбивания: импульс от машины, разворот «лицом» от неё, падение.
  void _startHit(double dx, double dz) {
    final double len = max(0.001, sqrt(dx * dx + dz * dz));
    final double nx = dx / len;
    final double nz = dz / len;
    _knockX = nx * _knockImpulse;
    _knockZ = nz * _knockImpulse;
    // Разворачиваемся «лицом» от машины — падать будем в сторону от неё.
    rotation.setAxisAngle(Vector3(0, 1, 0), atan2(nx, nz));
    _state = _PedState.hit;
    _stateTimer = _hitDuration;
    _fallAngle = 0;
    _walkAmount = 0;
    _fleeing = false;
  }

  /// Фаза отлёта: движение импульсом с трением + падение тела.
  void _updateHit(double dt) {
    _stateTimer -= dt;
    _moveWithCollisions(_knockX, _knockZ, dt);
    final double decay = max(0.0, 1.0 - _knockFriction * dt);
    _knockX *= decay;
    _knockZ *= decay;
    _fallAngle = min(pi / 2, _fallAngle + dt * _fallRate);
    _applyFall();
    if (_stateTimer <= 0) {
      _state = _PedState.lying;
      _stateTimer = _lyingDuration;
    }
  }

  /// Поза падения: тело вращается вокруг оси X, якорь приподнимается,
  /// чтобы тело легло на землю, а не провалилось в неё.
  void _applyFall() {
    _bodyPivot.rotation.setAxisAngle(_xAxis, _fallAngle);
    position.y = _fallLift * (_fallAngle / (pi / 2));
  }

  /// Перемещение с раздельной проверкой осей (скольжение вдоль стен) —
  /// как у игрока.
  void _moveWithCollisions(double vx, double vz, double dt) {
    double nextX = position.x + vx * dt;
    double nextZ = position.z + vz * dt;

    nextX = nextX.clamp(city.minX + radius, city.maxX - radius);
    nextZ = nextZ.clamp(city.minZ + radius, city.maxZ - radius);

    if (!_collides(nextX, position.z)) {
      position.x = nextX;
    }
    if (!_collides(position.x, nextZ)) {
      position.z = nextZ;
    }
  }

  /// Пересекается ли круг пешехода с любым зданием карты.
  bool _collides(double x, double z) {
    for (final CollisionBox box in city.collisionBoxes) {
      if (box.overlaps(x, z, radius)) {
        return true;
      }
    }
    return false;
  }

  /// Поза ходьбы: у примитивной фигуры руки и ноги покачиваются в противофазе
  /// вокруг оси X; у загруженной модели Man (без рига) — лёгкий подскок тела.
  void _applyWalkPose() {
    final body = _meshBody;
    if (body != null) {
      body.position.y = sin(_walkPhase).abs() * 0.03 * _walkAmount;
      return;
    }
    final double swing = sin(_walkPhase) * 0.55 * _walkAmount;
    _leftArm.rotation.setAxisAngle(_xAxis, swing);
    _rightArm.rotation.setAxisAngle(_xAxis, -swing);
    _leftLeg.rotation.setAxisAngle(_xAxis, -swing);
    _rightLeg.rotation.setAxisAngle(_xAxis, swing);
  }
}