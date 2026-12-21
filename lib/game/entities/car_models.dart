import 'package:flame_3d/game.dart';

// ---------------------------------------------------------------------------
// Описания моделей машин для low-poly города.
//
// Геометрия кузовов загружается ObjParser-ом flame_3d (`ModelParser.parse`)
// из `assets/models/`. Детализированные модели скачаны и подготовлены
// скриптом `tool/process_traffic_models.py` (масштаб в метрах, морда в +Z,
// низ на уровне земли, цвета из текстур — парсер flame_3d текстуры не грузит).
//
// 20 дек 2026 (требование игрока): в игре остались ЧЕТЫРЕ модели — ГАЗ-24
// «Волга», ВАЗ-2101 «зелёная», ВАЗ-2107 и УАЗ-452 «Буханка» (полиция).
// Остальные убраны из игры по требованию игрока: их GLB/OBJ остались на
// диске в assets/models/traffic/ (и в git-истории), но в бандл не входят.
//
// Все модели содержат собственные колёса в геометрии кузова
// ([CarModelSpec.ownWheels]), поэтому игровые колёса-цилиндры и колпаки к
// ним не добавляются.
// ---------------------------------------------------------------------------

/// Описание модели машины.
class CarModelSpec {
  const CarModelSpec({
    required this.name,
    required this.objFile,
    required this.wheelPositions,
    required this.shadowSize,
    this.ownWheels = false,
    this.textured = false,
    this.glb = false,
  });

  final String name;

  /// Файл кузова (в `assets/models/`; материалы — одноимённый `.mtl`).
  final String objFile;

  /// Позиции центров колёс относительно якоря машины (уровень земли).
  final List<Vector3> wheelPositions;

  /// Габариты плиты тени под машиной.
  final Vector3 shadowSize;

  /// Кузов-модель уже содержит собственные колёса — игровые цилиндры
  /// и колпаки не добавляются (колёса такой модели не вращаются).
  final bool ownWheels;

  /// Модель загружается с текстурами из .mtl (map_Kd): ObjParser flame_3d
  /// текстуры не грузит, поэтому кузов идёт через [loadTexturedCarModel]
  /// (albedoTexture поверх Surface'ов в порядке usemtl).
  final bool textured;

  /// Файл — GLB с зашитыми текстурами (tool/build_vaz2101_glb.py): грузится
  /// ModelParser-ом, после чего albedo-текстуры переводятся sRGB -> linear
  /// (как у скинованных персонажей, иначе кузов пересвечен).
  final bool glb;
}

/// ГАЗ-24 «Волга» — золотисто-коричневый седан (прямоугольная решётка,
/// круглые фары, хром). Источник `assets/models/GAZ_24_Volga/GAZ_24_Volga.obj`
/// (10 824 треугольника, 2 непрозрачных атласа 2048²/256² → JPEG). Модель
/// была отцентрована в нуле (длина ~196.7 юнитов вдоль Z) — GLB собран
/// tool/build_gaz24_glb.py: длина нормализована реальной 4.79 м, морда была
/// уже в +Z, низ опущен на y=0. UV в [0,1] — тайлинга нет.
final CarModelSpec volga24 = CarModelSpec(
  name: 'ГАЗ-24 Волга',
  objFile: 'traffic/volga24.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 4.9),
  ownWheels: true,
);

/// ВАЗ-2101 «Жигули» старой зелёной расцветки («vazold», текстурный атлас
/// 4566d910... + штатные стёкла 3dfcf7c5...) — единственный ВАЗ в игре
/// (голубой вариант убран по требованию игрока; его GLB пересобирается
/// командой tool/build_vaz2101_glb.py blue, если снова понадобится).
/// Седан 4.0×1.6×1.33 м. Текстурный GLB собран скриптом
/// tool/build_vaz2101_glb.py (вариант green): атласы кузова и стёкол зашиты
/// внутрь (JPEG), рендерит flame_3d сам (тот же пайплайн, что у girl.glb).
/// Запечённый в цвета граней OBJ-вариант (tool/bake_vaz2101.py) давал
/// лоскутный кузов — centroid UV большой грани попадает в соседний остров
/// атласа — поэтому отказались от него. Морда в +Z (тот же знак, что у
/// физики: forward = (sin h, cos h)) — прежний vaz.obj имел перевёрнутую
/// морду, поэтому машина ехала «назад». Собственные колёса в геометрии.
final CarModelSpec vazGreen = CarModelSpec(
  name: 'ВАЗ-2101 «Жигули» (зелёная)',
  objFile: 'traffic/vaz2101_green.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.7, 0.02, 4.0),
  ownWheels: true,
);

/// VAZ-2107 — классический красный седан (прямоугольные фары, хром-решётка
/// и бамперы, тёмное стекло). Источник `assets/models/VAZ-2107/VAZ-2107.obj`
/// (19 905 треугольников, 6 именованных атласов 2048² — все непрозрачные →
/// JPEG; стекло уже затемнено в самом Windows.png, тонировка не нужна).
/// Модель была в сантиметрах (длина 416 юнитов) — GLB собран
/// tool/build_vaz2107_glb.py: длина нормализована реальной 4.05 м, морда
/// была уже в +Z, низ опущен на y=0. UV в [0,1] — тайлинга нет.
final CarModelSpec vaz2107 = CarModelSpec(
  name: 'VAZ-2107',
  objFile: 'traffic/vaz2107.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.8, 0.02, 4.2),
  ownWheels: true,
);

/// УАЗ-452 «Буханка» police — белый фургон с синими полосами и сине-красным
/// проблесковым маячком на крыше. Источник
/// `assets/models/Uaz452_Police/Uaz452_Police.obj` (16 443 треугольника,
/// 3 текстурных материала: два атласа 2048² непрозрачные → JPEG, один
/// почти полностью прозрачный (линзы маячка) → PNG + alphaMode BLEND).
/// Модель уже в метрах (2.30×2.28×4.47), морда в +Z (фары/решётка на +Z —
/// проверено рендером tool/tmp_uaz452_orient.py); UV тайлятся по U до ~3 —
/// сэмплер GLB оставлен REPEAT. GLB собран tool/build_uaz452_glb.py
/// (чанки ≤20K граней — защита от Uint16-индексов flame_3d).
final CarModelSpec uaz452Police = CarModelSpec(
  name: 'УАЗ-452 «Буханка» (полиция)',
  objFile: 'traffic/uaz452_police.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.4, 0.02, 4.6),
  ownWheels: true,
);

/// Все доступные модели машин (20 дек 2026 — ЧЕТЫРЕ: ГАЗ-24 Волга,
/// ВАЗ-2101 зелёная, ВАЗ-2107, УАЗ-452 police; все в Borderlands-стиле).
/// Ford Mustang, школьный автобус и Kenworth 900 убраны из кода по
/// требованию игрока 20 дек 2026 (колёса им разделаны, GLB лежат на
/// диске в assets/models/traffic/). Остальные GLB на диске (нива,
/// ВАЗ-2113, «кэбрио» и пр.) в код и бандл НЕ входят.
final List<CarModelSpec> carModels = <CarModelSpec>[
  volga24,
  vazGreen,
  vaz2107,
  uaz452Police,
];

/// Машины на экране выбора после заставки (требование игрока 20 дек
/// 2026: «после заставки предлагаем выбрать одну из 4-х машин и
/// начинаем игру»; в тот же день Mustang убран из игры, вместо него в
/// выбор встала «буханка»). Выбор определяет стартовую машину; в
/// карточках показаны настоящие 3D-модели (CarPreviewGame,
/// lib/game/car_preview.dart).
final List<CarModelSpec> selectableCars = <CarModelSpec>[
  volga24,
  vazGreen,
  vaz2107,
  uaz452Police,
];

/// Поиск спецификации по точному имени (индексы списка хрупки — имена
/// стабильнее; при пересборке списка индексы существующих машин съезжают).
CarModelSpec? modelByName(String name) {
  for (final m in carModels) {
    if (m.name == name) {
      return m;
    }
  }
  return null;
}
