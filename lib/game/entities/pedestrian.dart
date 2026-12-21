import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../world/city_map.dart';
import '../world/character_model.dart';
import '../world/facade.dart' show srgbToLinear;
import '../world/skinned_character.dart';
import 'car.dart';
import 'eva_run_clip.dart';

// ---------------------------------------------------------------------------
// Пешеходы-NPC: обход тротуаров кварталов, паника от машин и сбивание.
//
// Поведение — машина состояний:
//  * walk — обход «кольца» тротуара вокруг своего квартала (прямоугольник
//    радиуса ringR от центра квартала); при движущейся машине ближе
//    [fleeRadius] — паника (бегство свободным движением с коллизиями);
//  * hit — сбита машиной: отбрасывание импульсом от машины с трением +
//    падение (тело вокруг своей оси X, тень остаётся плоской);
//  * lying — лежит на земле навсегда (сбитый пешеход больше не встаёт).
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

final SphereMesh _headMesh = SphereMesh(
  radius: 0.15,
  segments: 12,
  material: _skinMaterial,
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
final Vector3 _zAxis = Vector3(0, 0, 1);

// Руки прижаты к телу (по просьбе игрока: «похожи на зомби» — руки торчат
// в стороны). _armAdduct — постоянный доворот плеча вокруг Z (кисть к центру
// тела), _armSwingK — множитель размаха клипа.
const double _armAdduct = 0.14; // рад
const double _armSwingK = 0.6;

/// Простой контейнер-pivot для группы конечностей (как у игрока).
class _LimbPivot extends Component3D {
  _LimbPivot({super.position, super.rotation, super.children});
}

/// Состояние пешехода (машина состояний сбивания).
/// Сбитый пешеход больше НЕ встаёт: hit → lying и остаётся лежать навсегда.
enum _PedState { walk, hit, lying }

/// Пешеход-NPC: обход тротуара квартала, паника от машин, отлёт и падение
/// при наезде.
///
/// Якорь ([position]) — на уровне ног. Анимация шага — покачивание конечностей
/// в противофазе (как у игрока).
class Pedestrian extends Component3D {
  /// Дистанционное отсечение (LOD, 20 дек 2026): true — пешеход убран из
  /// дерева игры и не шагает; MoscowGame возвращает его обратно по
  /// приближении (см. цикл отсечения в update игры).
  bool culled = false;

  /// Случайный пешеход: случайный квартал, случайная точка кольца, случайное
  /// направление обхода и цвет одежды. [model] — загруженная модель Man
  /// (общая для всех пешеходов); если null, пешеход собирается из примитивов.
  factory Pedestrian.random({
    required CityMap city,
    required List<Car> cars,
    required Random rng,
    Mesh? model,
    List<CharacterPart>? parts,
    EvaRunClip? clip,
    Model? skinned,
  }) {
    // Четыре центральных квартала (|bx|,|bz| < 20) — площадь со Сталинской
    // высоткой: пешеходы там не спавнятся (иначе стояли бы внутри башни).
    final spawnBlocks =
        city.blockCenters.where((b) => b.abs() > 20).toList();
    final double bx = spawnBlocks[rng.nextInt(spawnBlocks.length)];
    final double bz = spawnBlocks[rng.nextInt(spawnBlocks.length)];
    return Pedestrian._(
      city: city,
      cars: cars,
      blockX: bx,
      blockZ: bz,
      t: rng.nextDouble() * 8 * _ringRadius(city),
      dir: rng.nextBool() ? 1 : -1,
      outfit: _outfits[rng.nextInt(_outfits.length)],
      model: model,
      parts: parts,
      clip: clip,
      phase: rng.nextDouble() * 6.283,
      skinned: skinned,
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
    List<CharacterPart>? parts,
    EvaRunClip? clip,
    double phase = 0,
    Model? skinned,
  }) : _ringR = _ringRadius(city),
       super(position: Vector3.zero()) {
    // Приватное именованное поле нельзя инициализировать формалом this._t —
    // присваиваем в теле конструктора.
    _t = t;

    if (skinned != null) {
      // Скинованный man2.glb: анимацию «Running» (скелет 70 суставов) играет
      // сам flame_3d — руки бегают естественно прижатыми к телу, текстура
      // светлого костюма зашита в GLB. Единицы GLB — сантиметры (рост 250),
      // масштаб 0.007 -> 1.75 м. У каждого пешехода своя фаза клипа.
      final character = SkinnedModel(
        model: skinned,
        animationName: 'Running',
        phase: phase,
        scale: Vector3.all(0.007),
      );
      _skinnedModel = character;
      // Контейнер доворачивает модель на -90° вокруг Y: в GLB узел mesh
      // повёрнут на +90° вокруг Y, а персонаж в покое смотрит вдоль -Z его
      // локальных осей — вместе даёт «лицом назад» при +90°. Проверено в
      // игре: при -90° пешеход бежит лицом по ходу движения.
      final flip = _LimbPivot(
        rotation: Quaternion.axisAngle(Vector3(0, 1, 0), -pi / 2),
      );
      flip.add(character);
      _bodyPivot = _LimbPivot(children: <Component3D>[flip]);
      _isSkinned = true;
    } else if (parts != null) {
      // Разбитая модель Man: туловище + 4 конечности на pivot'ах, клип
      // «Hip Hop Dancing» из assets/Man/man_animation.glb (_applyDance).
      // Контейнер разворачивает модель на 180° вокруг Y (как у игрока: в
      // своём пространстве модель смотрит в -Z), поэтому знаки углов клипа
      // (извлечены со знаком для root-контейнера 180°) совпадают.
      _danceClip = clip;
      _dancePhase = phase;
      final flip = _LimbPivot(
        rotation: Quaternion.axisAngle(Vector3(0, 1, 0), pi),
      );
      for (final part in parts) {
        final body = MeshComponent(
          mesh: part.mesh,
          position: Vector3(-part.pivot.x, -part.pivot.y, -part.pivot.z),
        );
        final pivot = _LimbPivot(position: part.pivot, children: [body]);
        switch (part.name) {
          case 'arm_l':
            _limbPivots['arm_l'] = pivot;
          case 'arm_r':
            _limbPivots['arm_r'] = pivot;
          case 'leg_l':
            _limbPivots['leg_l'] = pivot;
          case 'leg_r':
            _limbPivots['leg_r'] = pivot;
          default:
            _limbPivots['torso'] = pivot;
        }
        flip.add(pivot);
      }
      _flipRoot = flip;
      // Падение (hit/lying) крутит _bodyPivot вокруг X — переворот 180°
      // лежит ниже, поэтому падение не задевает ориентацию модели.
      _bodyPivot = _LimbPivot(children: <Component3D>[flip]);
    } else if (model != null) {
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

    add(_bodyPivot);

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

  /// Пешеход отрисовывается скинованным GLB (анимацию играет flame_3d) —
  /// тогда процедурные позы и pivot-клипы выключены.
  bool _isSkinned = false;

  /// Скинованный персонаж (man2.glb или girl.glb): при сбивании часы клипа
  /// замораживаются ([SkinnedModel.rate] = 0), иначе скелет продолжал бы
  /// бежать «на месте» лёжа на земле.
  SkinnedModel? _skinnedModel;

  // --- Танцевальная анимация (parts-модель Man) ---------------------------

  /// Pivot'ы конечностей разбитой модели Man по именам частей
  /// (arm_l, arm_r, leg_l, leg_r, torso). Пуст — танец выключен.
  final Map<String, _LimbPivot> _limbPivots = {};

  /// Корень частей с переворотом 180°; [position].y — подскок клипа.
  _LimbPivot? _flipRoot;

  /// Клип «Hip Hop Dancing» (assets/data/man_dancing.json) или null.
  EvaRunClip? _danceClip;

  /// Индивидуальная фаза танца (сек), чтобы люди на улице не танцевали
  /// синхронно.
  double _dancePhase = 0;

  /// Накопленное время танца (сек).
  double _danceTime = 0;

  // --- Состояние сбивания --------------------------------------------------

  _PedState _state = _PedState.walk;

  /// Таймер текущего состояния (hit), секунд.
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

    if (culled) {
      return; // дистанционно отсечён: ИИ и анимация не шагают (LOD)
    }

    switch (_state) {
      case _PedState.walk:
        _updateWalk(dt);
        _checkCarHit();
        _applyWalkPose();
        _applyDance(dt);
      case _PedState.hit:
        _updateHit(dt);
      case _PedState.lying:
        // Сбитый пешеход остаётся лежать навсегда (по требованию игрока).
        break;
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
    // Заморозка клипа «Running»: сбитый пешеход замирает в позе падения,
    // а не бежит ногами, лёжа на земле (SkinnedModel — отдельный компонент
    // и продолжал бы обновляться сам, пока жив).
    final skinnedModel = _skinnedModel;
    if (skinnedModel != null) {
      skinnedModel.rate = 0;
    }
    _state = _PedState.hit;
    _stateTimer = _hitDuration;
    _fallAngle = 0;
    _walkAmount = 0;
    _fleeing = false;
    onHit?.call();
  }

  /// Колбэк «пешеход сбита» — игровой увеличивает счётчик сбитых.
  void Function()? onHit;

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
    if (_isSkinned) {
      return; // позу задаёт скиннинг GLB (анимация «Running»)
    }
    if (_limbPivots.isNotEmpty) {
      return; // позу задаёт танцевальный клип (_applyDance)
    }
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

  /// Танец «Hip Hop Dancing» (клип из assets/Man/man_animation.glb) на
  /// pivot'ах разбитой модели: замахи конечностей, наклон корпуса и
  /// вертикальный подскок. Углы извлечены со знаком для контейнера, повёрнутого
  /// на 180° (тот же, что у клипа EVA), фаза у каждого пешехода своя.
  void _applyDance(double dt) {
    final clip = _danceClip;
    if (_isSkinned || clip == null || _limbPivots.isEmpty) {
      return;
    }
    _danceTime += dt;
    final t = _danceTime + _dancePhase;
    void swing(String bone, String part) {
      final p = _limbPivots[part];
      if (p == null) {
        return;
      }
      if (part == 'arm_l' || part == 'arm_r') {
        // Рука: прижим к телу (вращение вокруг Z) + укороченный размах
        // клипа (вращение вокруг X в povёрнутой системе — компонуем
        // кватернионы: доворот плеча, затем замаx).
        final adduct = part == 'arm_l' ? _armAdduct : -_armAdduct;
        final q =
            Quaternion.axisAngle(_zAxis, adduct) *
            Quaternion.axisAngle(_xAxis, clip.angle(bone, t) * _armSwingK);
        p.rotation.setValues(q.x, q.y, q.z, q.w);
      } else {
        p.rotation.setAxisAngle(_xAxis, clip.angle(bone, t));
      }
    }

    swing('arm_l', 'arm_l');
    swing('arm_r', 'arm_r');
    swing('leg_l', 'leg_l');
    swing('leg_r', 'leg_r');
    // Корпус клипа накручивается на полный оборот за цикл (проекция
    // spine_01x — breakdance-вращение): кувырок вокруг щиколоток выглядел
    // бы сломанно — корпус держим ровным, танец читают конечности + подскок.
    _flipRoot?.position.setValues(0, clip.bounceAt(t), 0);
  }
}