import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../world/city_map.dart';
import '../world/facade.dart' show srgbToLinear;
import 'car.dart';

// ---------------------------------------------------------------------------
// Пешеходы — NPC, гуляющие по тротуарам квартала.
//
// Фигура та же, что у игрока (голова, туловище, руки, ноги), но одежда
// разных цветов. Поведение:
//  * спокойный режим — обход по «кольцу» тротуара вокруг своего квартала
//    (прямоугольник радиуса ringR от центра квартала); кольцо проходит между
//    зданиями (те ≤ 8 м от центра) и краем квартала (10 м), поэтому пешеход
//    не застревает и не сходит с тротуара;
//  * режим паники — если движущаяся машина ближе [fleeRadius], пешеход
//    убегает от неё свободным движением с коллизиями, а после угрозы
//    возвращается на кольцо (проекция позиции на прямоугольник).
//
// Меши и материалы общие (палитра одежды на все пешеходов), цвета заданы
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

/// Ось X — вокруг неё качаются руки и ноги при ходьбе.
final Vector3 _xAxis = Vector3(1, 0, 0);

/// Простой контейнер-pivot для конечности (как у игрока): вращение pivot'а
/// вокруг X «замахивает» закреплённую внутри меш-конечность.
class _LimbPivot extends Component3D {
  _LimbPivot({super.position, super.children});
}

/// Пешеход-NPC: обход тротуара квартала + паника от машин.
///
/// Якорь ([position]) — на уровне ног. Анимация шага — покачивание конечностей
/// в противофазе (как у игрока).
class Pedestrian extends Component3D {
  /// Случайный пешеход: случайный квартал, случайная точка кольца, случайное
  /// направление обхода и цвет одежды.
  factory Pedestrian.random({
    required CityMap city,
    required List<Car> cars,
    required Random rng,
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
  }) : _ringR = _ringRadius(city),
       super(position: Vector3.zero()) {
    // Приватное именованное поле нельзя инициализировать формалом this._t —
    // присваиваем в теле конструктора.
    _t = t;

    // Собрать фигуру и встать на кольцо.
    final head = MeshComponent(mesh: _headMesh, position: Vector3(0, 1.45, 0));
    final torso = MeshComponent(
      mesh: outfit.torso,
      position: Vector3(0, 1.05, 0),
    );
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
    final shadow = MeshComponent(
      mesh: _shadowMesh,
      position: Vector3(0, 0.02, 0),
    );

    _leftArm = leftArm;
    _rightArm = rightArm;
    _leftLeg = leftLeg;
    _rightLeg = rightLeg;
    addAll(<Component3D>[head, torso, leftArm, rightArm, leftLeg, rightLeg, shadow]);

    // Встать на кольцо и повернуться по ходу обхода.
    final (double x, double z) = _ringPoint(_t);
    position.setValues(blockX + x, 0, blockZ + z);
    final (double tx, double tz) = _ringTangent(_t);
    rotation.setAxisAngle(Vector3(0, 1, 0), atan2(tx * dir, tz * dir));
  }

  final CityMap city;

  /// Все машины города — источник угрозы (паника от движущихся).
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

  bool _fleeing = false;

  // Анимация шага.
  double _walkPhase = 0;
  double _walkAmount = 0;

  late final Component3D _leftArm;
  late final Component3D _rightArm;
  late final Component3D _leftLeg;
  late final Component3D _rightLeg;

  /// Пешеходная скорость, м/с.
  static const double walkSpeed = 1.4;

  /// Скорость паники, м/с.
  static const double fleeSpeed = 3.4;

  /// Радиус обнаружения угрозы, м.
  static const double fleeRadius = 6.0;

  /// Машина медленнее этого считается неопасной, м/с.
  static const double threatSpeed = 2.0;

  /// Радиус коллизии в режиме паники (круг в плоскости XZ).
  static const double radius = 0.35;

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
    _applyWalkPose();
  }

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

  /// Поза ходьбы: руки и ноги покачиваются в противофазе вокруг оси X.
  void _applyWalkPose() {
    final double swing = sin(_walkPhase) * 0.55 * _walkAmount;
    _leftArm.rotation.setAxisAngle(_xAxis, swing);
    _rightArm.rotation.setAxisAngle(_xAxis, -swing);
    _leftLeg.rotation.setAxisAngle(_xAxis, -swing);
    _rightLeg.rotation.setAxisAngle(_xAxis, swing);
  }
}