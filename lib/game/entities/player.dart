import 'dart:math';

import 'package:flame_3d/components.dart';
import 'package:flame_3d/game.dart';
import 'package:flame_3d/model.dart';
import 'package:flame_3d/resources.dart';
import 'package:flutter/material.dart' show Color;

import '../systems/input_system.dart';
import 'car.dart';
import '../world/character_model.dart';
import '../world/city_map.dart';
import '../world/facade.dart' show srgbToLinear;
import '../world/skinned_character.dart';
import 'eva_run_clip.dart';

// ---------------------------------------------------------------------------
// Материалы и меши игрока — стилизованная человеческая фигура: голова,
// туловище, руки и ноги. Игрок в игре один, поэтому ресурсы создаются по одному
// разу и переиспользуются. Цвета — в линейном пространстве (srgbToLinear).
// ---------------------------------------------------------------------------

final SpatialMaterial _skinMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFFE0AC69)), // тон кожи
  metallic: 0.0,
  roughness: 0.9,
);

final SpatialMaterial _shirtMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFFC0392B)), // красная рубашка
  metallic: 0.0,
  roughness: 0.9,
);

final SpatialMaterial _pantsMaterial = SpatialMaterial(
  albedoColor: srgbToLinear(const Color(0xFF34495E)), // тёмно-синие брюки
  metallic: 0.0,
  roughness: 0.9,
);

final SphereMesh _headMesh = SphereMesh(
  radius: 0.15,
  segments: 12,
  material: _skinMaterial,
);

final CuboidMesh _torsoMesh = CuboidMesh(
  size: Vector3(0.4, 0.55, 0.22),
  material: _shirtMaterial,
);

final CuboidMesh _armMesh = CuboidMesh(
  size: Vector3(0.11, 0.5, 0.11),
  material: _shirtMaterial,
);

final CuboidMesh _legMesh = CuboidMesh(
  size: Vector3(0.14, 0.8, 0.14),
  material: _pantsMaterial,
);

/// Ось X — вокруг неё качаются руки и ноги при ходьбе.
final Vector3 _xAxis = Vector3(1, 0, 0);

/// Ось Y — вокруг неё модель разворачивается на 180° (см. [Player.setModel]).
final Vector3 _yAxis = Vector3(0, 1, 0);
final Vector3 _zAxis = Vector3(0, 0, 1);

// Поза EVA (по просьбе игрока): руки и ноги ближе к телу, размах/шаг короче.
const double _armSwingK = 0.55; // размах рук ×0.55
const double _legSwingK = 0.50; // шаг ног ×0.5 (на 50% короче)
const double _armAdduct = 0.18; // прижим рук к телу, рад (усилен по просьбе)
const double _legAdduct = 0.09; // ноги ближе друг к другу, рад (усилен)

/// Простой контейнер-pivot для конечности. Вращение pivot'а вокруг X
/// «замахивает» закреплённую внутри меш-конечность вокруг плеча/бедра.
/// Используется и как контейнер всей загруженной модели (с rotation).
class _LimbPivot extends Component3D {
  _LimbPivot({super.position, super.rotation, super.children});
}

/// Игрок — пешеход в виде человеческой фигуры (голова, туловище, руки, ноги).
///
/// Скорость пешеходная (~1,6 м/с). Движение читает из [InputSystem] и
/// ограничивается AABB-коллизиями зданий и границами карты. Якорь ([position])
/// находится на уровне ног. При ходьбе покачивает руки и ноги (animация шага).
///
/// Когда игрок садится в машину, визуал скрывается ([setHidden]) и ходьба
/// отключается ([isDriving]) — за рулём управляет [Car], а камера следует за ней.
class Player extends Component3D {
  /// Фабрика собирает визуальные части (и pivot'ы конечностей) в локальных
  /// переменных и сохраняет их, чтобы скрыть/показать игрока при посадке в
  /// машину и анимировать шаг.
  factory Player({
    required InputSystem input,
    required CityMap city,
    Vector3? startPosition,
  }) {
    final head = MeshComponent(mesh: _headMesh, position: Vector3(0, 1.45, 0));
    final torso = MeshComponent(
      mesh: _torsoMesh,
      position: Vector3(0, 1.05, 0),
    );

    // Руки: pivot у плеча, меш руки опущен вниз на 0.25.
    final leftArm = _LimbPivot(
      position: Vector3(-0.26, 1.25, 0),
      children: [
        MeshComponent(mesh: _armMesh, position: Vector3(0, -0.25, 0)),
      ],
    );
    final rightArm = _LimbPivot(
      position: Vector3(0.26, 1.25, 0),
      children: [
        MeshComponent(mesh: _armMesh, position: Vector3(0, -0.25, 0)),
      ],
    );
    // Ноги: pivot у бедра, меш ноги опущен вниз на 0.4 (до земли).
    final leftLeg = _LimbPivot(
      position: Vector3(-0.1, 0.8, 0),
      children: [
        MeshComponent(mesh: _legMesh, position: Vector3(0, -0.4, 0)),
      ],
    );
    final rightLeg = _LimbPivot(
      position: Vector3(0.1, 0.8, 0),
      children: [
        MeshComponent(mesh: _legMesh, position: Vector3(0, -0.4, 0)),
      ],
    );

    // Тень-диск под EVA убрана по просьбе игрока.
    final visuals = <Component3D>[
      head,
      torso,
      leftArm,
      rightArm,
      leftLeg,
      rightLeg,
    ];

    return Player._(
      input: input,
      city: city,
      startPosition: startPosition,
      visuals: visuals,
      leftArm: leftArm,
      rightArm: rightArm,
      leftLeg: leftLeg,
      rightLeg: rightLeg,
    );
  }

  Player._({
    required this.input,
    required this.city,
    Vector3? startPosition,
    required List<Component3D> visuals,
    required this.leftArm,
    required this.rightArm,
    required this.leftLeg,
    required this.rightLeg,
  }) : _visuals = visuals,
       super(position: startPosition ?? Vector3.zero(), children: visuals);

  /// Источник вектора движения (джойстик + клавиатура).
  final InputSystem input;

  /// Карта города — источник коллизий и границ.
  final CityMap city;

  /// Все визуальные части (для скрытия/показа при посадке в машину).
  final List<Component3D> _visuals;

  /// Тень под ногами — остаётся и с загруженной моделью.

  /// Контейнер загруженной модели (Eva), заменивший примитивную фигуру. null
  /// до [setModel] (вызывается из onLoad игры; в тестах Player остаётся с
  /// примитивами — headless-сборка без GPU не ломается).
  Component3D? _modelRoot;

  /// Pivot'ы конечностей загруженной модели — качаются при ходьбе
  /// ([_applyWalkPose]).
  Component3D? _modelArmL;
  Component3D? _modelArmR;
  Component3D? _modelLegL;
  Component3D? _modelLegR;
  Component3D? _modelTorso;

  /// Клип бега EVA из GLB (tool/extract_eva_run.py); null — процедурная
  /// походка как раньше.
  EvaRunClip? _runClip;
  double _runTime = 0;

  /// Скинованный корень EVA (EVA_RUN.glb): SkinnedModel в контейнере-повороте.
  /// Не null, если игрок отрисован GLB-моделью (setSkinnedModel); тогда
  /// _modelRoot/конечности не используются.
  Component3D? _skinnedRoot;

  /// Сама скинованная модель (для управления скоростью клипа) и текущий
  /// множитель скорости: в покое анимация плавно застывает (rate → 0),
  /// при ходьбе раскручивается до 1.
  SkinnedModel? _skinnedChar;
  double _skinnedRate = 0;

  final Component3D leftArm;
  final Component3D rightArm;
  final Component3D leftLeg;
  final Component3D rightLeg;

  /// Пешеходная скорость, м/с.
  static const double speed = 1.6;

  /// Радиус коллизии игрока (для упрощения считаем его кругом в плоскости XZ).
  static const double radius = 0.35;

  /// Направление, куда смотрит модель (угол вокруг Y, радианы): «морда» =
  /// (sin facing, cos facing). Камера от третьего лица встаёт позади по нему.
  // 14 дек 2026: лицом на -Z — к дороге, где на старте стоят Волга и
  // ВАЗ-2101, чтобы камера от третьего лица сразу показывала их.
  double facing = pi;

  /// Угол камеры для пересчёта ввода: «вверх» (W / джойстик вверх) должен
  /// уводить вдаль от камеры. Выставляется игрой каждый кадр; когда null —
  /// ввод не пересчитывается (камера зафиксирована, например в тестах).
  double? cameraHeading;

  /// Скрыт ли визуал (игрок в машине).
  bool _hidden = false;

  /// Ведёт ли игрок машину: если да, ходьба отключена.
  bool isDriving = false;

  // Состояние анимации шага.
  double _walkPhase = 0; // фаза покачивания
  double _walkAmount = 0; // амплитуда 0..1 (нарастает при ходьбе)

  /// Заменяет примитивную фигуру разбитой моделью EVA ([CharacterPart] из
  /// loadCharacterParts): туловище, руки и ноги — отдельные меши в pivot'ах,
  /// поэтому при ходьбе качаются именно конечности. Вызывается из onLoad
  /// игры. Тень остаётся.
  void setModel(List<CharacterPart> parts, {EvaRunClip? runClip}) {
    if (_modelRoot != null) {
      return;
    }
    _runClip = runClip;
    for (final part in _visuals) {
      part.removeFromParent();
    }
    // В своём пространстве модель смотрит в −Z (признак лиц EVA: глаза и нос
    // на z≈−0.1; см. process_character_models.py). Контейнер разворачивает
    // её на 180°, чтобы «морда» совпала с локальным +Z (направлением
    // движения) — камера позади показывает спину, а не лицо.
    final root = _LimbPivot(rotation: Quaternion.axisAngle(_yAxis, pi));
    _modelRoot = root;
    for (final part in parts) {
      final body = MeshComponent(
        mesh: part.mesh,
        position: Vector3(
          -part.pivot.x,
          -part.pivot.y,
          -part.pivot.z,
        ),
      );
      Component3D pivot;
      switch (part.name) {
        case 'arm_l':
          pivot = _LimbPivot(position: part.pivot, children: [body]);
          _modelArmL = pivot;
        case 'arm_r':
          pivot = _LimbPivot(position: part.pivot, children: [body]);
          _modelArmR = pivot;
        case 'leg_l':
          pivot = _LimbPivot(position: part.pivot, children: [body]);
          _modelLegL = pivot;
        case 'leg_r':
          pivot = _LimbPivot(position: part.pivot, children: [body]);
          _modelLegR = pivot;
        default:
          // Туловище тоже на pivot'е: clip крутит его вокруг основания
          // (лёгкий наклон корпуса при беге).
          pivot = _LimbPivot(position: part.pivot, children: [body]);
          _modelTorso = pivot;
      }
      root.add(pivot);
    }
    _visuals
      ..clear()
      ..add(root);
    add(root);
    _walkAmount = 0;
    _walkPhase = 0;
  }

  /// Заменяет примитивную фигуру скинованной EVA из EVA_RUN.glb: скелет и
  /// клип «Running» (бег с прижатыми руками) играет сам flame_3d, текстуры
  /// зашиты в GLB. Единицы GLB — сантиметры (рост 250), scale 0.007 → 1.75 м.
  /// Контейнер доворачивает модель на -90° вокруг Y — как у пешеходов
  /// (узел mesh в GLB повёрнут на +90°, персонаж смотрит вдоль -Z своих
  /// осей; без поворота EVA бежалась бы спиной вперёд). Вызывается из
  /// onLoad игры; при успехе setModel не вызывается.
  void setSkinnedModel(
    Model model, {
    String animationName = 'Running',
    double scale = 0.007,
  }) {
    if (_modelRoot != null || _skinnedRoot != null) {
      return;
    }
    final character = SkinnedModel(
      model: model,
      animationName: animationName,
      scale: Vector3.all(scale),
    );
    final flip = _LimbPivot(
      rotation: Quaternion.axisAngle(_yAxis, -pi / 2),
    );
    flip.add(character);
    _skinnedRoot = flip;
    _skinnedChar = character;
    for (final part in _visuals) {
      part.removeFromParent();
    }
    _visuals
      ..clear()
      ..add(flip);
    add(flip);
  }

  /// Скрыть/показать визуал игрока. Скрытие — через удаление частей из дерева,
  /// показ — возврат обратно и сброс позы в нейтральную.
  void setHidden(bool hidden) {
    if (hidden == _hidden) {
      return;
    }
    _hidden = hidden;
    if (hidden) {
      for (final part in _visuals) {
        part.removeFromParent();
      }
    } else {
      for (final part in _visuals) {
        add(part);
      }
      _walkAmount = 0;
      _walkPhase = 0;
      _applyWalkPose();
    }
  }

  @override
  void update(double dt) {
    super.update(dt);

    // За рулём игрок не ходит — управление у машины.
    if (isDriving) {
      return;
    }

    double dx = input.moveX;
    double dz = input.moveZ;

    // Камера позади спины: пересчитываем ввод в мировые координаты, чтобы
    // «вверх» (W / джойстик вверх) всегда уводило вдаль от камеры.
    // Экранно-право = (-cos h, sin h), вдаль от камеры = (sin h, cos h).
    final double? h = cameraHeading;
    if (h != null) {
      final double c = cos(h);
      final double s = sin(h);
      final double wx = -c * dx - s * dz;
      final double wz = s * dx - c * dz;
      dx = wx;
      dz = wz;
    }

    final bool moving = dx != 0 || dz != 0;

    // Скинованная EVA: в покое клип «Running» плавно застывает (иначе
    // она бегла бы «на месте» на спавне), при движении раскручивается
    // до нормальной скорости.
    final SkinnedModel? sc = _skinnedChar;
    if (sc != null) {
      _skinnedRate +=
          ((moving ? 1.0 : 0.0) - _skinnedRate) * min(1.0, dt * 8);
      sc.rate = _skinnedRate;
    }

    // Анимация шага: амплитуда нарастает при движении и спадает в покое.
    // Клип бега (если задан) идёт своим временем, не завися от фазы
    // процедурного покачивания.
    if (moving) {
      _walkAmount = min(1.0, _walkAmount + dt * 5);
      // Каденс вдвое выше, чем длина шага: при той же скорости шаг
      // короче вдвое (раньше ноги размашисто «перешагивали» пол-метра).
      _walkPhase += dt * 18;
      // Каденс GLB-клипа привязан к скорости: EVA идёт 1.6 м/с (шаг), а не
      // бежит — клип «Running» на x2 дёргался беговым аллюром на медленных
      // ногах. x1.1 — спокойный русистый аллюр под walking-скорость.
      _runTime += dt * 1.1;
    } else {
      _walkAmount = max(0.0, _walkAmount - dt * 5);
    }
    _applyWalkPose();

    if (!moving) {
      return;
    }

    // Целевая скорость с ограничением сверху (по диагонали не быстрее).
    double vx = dx * speed;
    double vz = dz * speed;
    final double vLen = sqrt(vx * vx + vz * vz);
    if (vLen > speed) {
      final double k = speed / vLen;
      vx *= k;
      vz *= k;
    }

    // Разворачиваем модель в сторону движения (локальная «морда» — +Z).
    // Facing запоминается: камера от третьего лица встаёт позади по нему.
    facing = atan2(dx, dz);
    rotation.setAxisAngle(Vector3(0, 1, 0), facing);

    _moveWithCollisions(vx, vz, dt);
  }

  /// Поза ходьбы: руки и ноги покачиваются в противофазе вокруг оси X — и у
  /// примитивной фигуры, и у разбитой модели (pivot'ы конечностей). У модели
  /// есть ещё лёгкий вертикальный подскок всего тела (контейнер модели; тень
  /// на земле не участвует).
  void _applyWalkPose() {
    final double swing = sin(_walkPhase) * 0.55 * _walkAmount;

    // Поза pivot'а: прижим к телу вокруг Z + замаг вокруг X.
    void pose(Component3D pivot, double adduct, double swingAngle) {
      final Quaternion q =
          Quaternion.axisAngle(_zAxis, adduct) *
          Quaternion.axisAngle(_xAxis, swingAngle);
      pivot.rotation.setValues(q.x, q.y, q.z, q.w);
    }
    final root = _modelRoot;
    final EvaRunClip? clip = _runClip;
    if (root != null && clip != null && _walkAmount > 0) {
      // Поза из GLB-клипа «Running»: углы уже в пространстве pivot'ов
      // игры (знак для root 180° учтён при извлечении); амплитуда
      // [_walkAmount] плавно включает и выключает клип.
      final double t = _runTime;
      final double w = _walkAmount;
      // Композиция: прижим к телу (ось Z) + замахи из клипа (ось X).
      pose(_modelLegL!, _legAdduct, clip.angle('leg_l', t) * w * _legSwingK);
      pose(_modelLegR!, -_legAdduct, clip.angle('leg_r', t) * w * _legSwingK);
      pose(_modelArmL!, _armAdduct, clip.angle('arm_l', t) * w * _armSwingK);
      pose(_modelArmR!, -_armAdduct, clip.angle('arm_r', t) * w * _armSwingK);
      _modelTorso!.rotation.setAxisAngle(_xAxis, clip.angle('torso', t) * w);
      root.position.y = clip.bounceAt(t) * w;
      return;
    }
    if (root != null) {
      // Покой/процедурная поза: те же коэффициенты — руки прижаты, шаг короче.
      root.position.y = sin(_walkPhase).abs() * 0.02 * _walkAmount;
      pose(_modelArmL!, _armAdduct, swing * _armSwingK);
      pose(_modelArmR!, -_armAdduct, -swing * _armSwingK);
      pose(_modelLegL!, _legAdduct, -swing * _legSwingK);
      pose(_modelLegR!, -_legAdduct, swing * _legSwingK);
      return;
    }
    leftArm.rotation.setAxisAngle(_xAxis, swing);
    rightArm.rotation.setAxisAngle(_xAxis, -swing);
    leftLeg.rotation.setAxisAngle(_xAxis, -swing);
    rightLeg.rotation.setAxisAngle(_xAxis, swing);
  }

  /// Перемещение с раздельной проверкой осей: так игрок скользит вдоль стен,
  /// а не застревает при диагональном ударе.
  /// Машины для коллизии кузовом (игра назначает после создания машин).
  List<Car> carColliders = const <Car>[];

  void _moveWithCollisions(double vx, double vz, double dt) {
    double nextX = position.x + vx * dt;
    double nextZ = position.z + vz * dt;

    // Не даём выйти за границы карты.
    nextX = nextX.clamp(city.minX + radius, city.maxX - radius);
    nextZ = nextZ.clamp(city.minZ + radius, city.maxZ - radius);

    // Если игрок СЕЙЧАС внутри OBB машины (например, сразу после выхода —
    // его ставят внутрь кузова), не блокируем ход, иначе застрянет в машине.
    bool stuckInCar = false;
    for (final Car c in carColliders) {
      if (_carOverlaps(c, position.x, position.z)) {
        stuckInCar = true;
        break;
      }
    }
    if (stuckInCar || !_collides(nextX, position.z)) {
      position.x = nextX;
    }
    if (stuckInCar || !_collides(position.x, nextZ)) {
      position.z = nextZ;
    }
  }

  /// Пересекается ли круг игрока радиуса [radius] в ([x], [z]) с любым
  /// зданием карты.
  bool _collides(double x, double z) {
    for (final CollisionBox box in city.collisionBoxes) {
      if (box.overlaps(x, z, radius)) {
        return true;
      }
    }
    // Машины: MIA не проходит сквозь кузова (14 дек 2026).
    for (final Car car in carColliders) {
      if (_carOverlaps(car, x, z)) {
        return true;
      }
    }
    return false;
  }

  /// Попадает ли точка (x, z) в OBB машины, расширенный на радиус игрока.
  /// Конвенция heading как у Car: поворот вокруг Y, морда в +Z.
  bool _carOverlaps(Car car, double x, double z) {
    final halfW = car.model.shadowSize.x / 2 + radius;
    final halfL = car.model.shadowSize.z / 2 + radius;
    final dx = x - car.position.x;
    final dz = z - car.position.z;
    final cosH = cos(car.heading);
    final sinH = sin(car.heading);
    // Смещение в локальной системе машины (обратный поворот на -heading).
    final lx = dx * cosH - dz * sinH;
    final lz = dx * sinH + dz * cosH;
    return lx.abs() <= halfW && lz.abs() <= halfL;
  }
}