import 'package:flame_3d/game.dart';

// ---------------------------------------------------------------------------
// Описания моделей машин для low-poly города.
//
// Геометрия кузовов загружается ObjParser-ом flame_3d (`ModelParser.parse`)
// из `assets/models/`. Детализированные модели скачаны и подготовлены скриптом
// `tool/process_traffic_models.py` (масштаб в метрах, морда в +Z, низ на
// уровне земли, цвета из текстур — парсер flame_3d текстуры не грузит).
//
// Все текущие модели содержат собственные колёса в геометрии кузова
// ([CarModelSpec.ownWheels]), поэтому игровые колёса-цилиндры и колпаки к ним
// не добавляются.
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
  });

  final String name;

  /// OBJ-файл кузова (в `assets/models/`; материалы — одноимённый `.mtl`).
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
}

/// ZIL аварийной службы: модель `assets/models/ZIL_emergency/` с текстурами,
/// запечёнными в цвета граней скриптом tool/bake_zil_textures.py (палитра
/// per-текстура 256 цветов, Kd в линейном пространстве) — traffic/emergency.obj.
/// Textured-пайплайн flame не используется: в игре он давал чёрный кузов
/// (проверено на ZIL и ранее на полиции).
final CarModelSpec emergencyVehicle = CarModelSpec(
  name: 'ZIL аварийной службы',
  objFile: 'traffic/emergency.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.8, 0.02, 9.0),
  ownWheels: true,
);

/// Военный бензовоз: 8.5×3.5×3.0 м, тёмно-оливковый, цистерна за кабиной.
/// Детализированная модель из `assets/models/traffic/` (морда в +Z,
/// собственные колёса).
final CarModelSpec tankerTruck = CarModelSpec(
  name: 'Военный бензовоз',
  objFile: 'traffic/tanker.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.8, 0.02, 8.5),
  ownWheels: true,
);

/// ВАЗ «Жигули»: седан 3.9×1.6×1.3 м, серый. Детализированная модель из
/// `assets/models/traffic/` (морда в +Z, собственные колёса).
final CarModelSpec vaz = CarModelSpec(
  name: 'ВАЗ «Жигули»',
  objFile: 'traffic/vaz.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.7, 0.02, 4.0),
  ownWheels: true,
);

/// Dodge Polara 1969 — американский седан police-исполнения. Каталогная
/// модель С ТЕКСТУРАМИ из `assets/models/Dodge polarao 1969 police car/`:
/// кузов белый, бамперы/решётка серые, мигалка красно-синяя, стёкла серые,
/// шины чёрные, колпаки серые (по игроку). Файл police_textured.obj —
/// нормализованная копия model.obj: в источнике модель повёрнута вокруг Y
/// (~-142°) и опущена по Y; аффинное отображение в координаты game-space
/// (x±0.82, y 0..1.28, z±2.07 — как traffic/police.obj) выведено регрессией
/// по соответствующим вершинам (совпадение y точное, x/z — поворот).
/// Текстуры PNG запечены в цвета граней скриптом tool/bake_police_textures.py
/// (палитра 192, Kd в линейном пространстве) — textured-пайплайн flame не
/// используется (в игре он давал чёрный кузов).
final CarModelSpec police = CarModelSpec(
  name: 'Dodge Polara 1969',
  objFile: 'Dodge polarao 1969 police car/police_baked.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 5.2),
  ownWheels: true,
);

/// УАЗ — внедорожник 4.0×1.7×2.0 м. Каталог-модель из
/// assets/models/UAZ/UAZ.obj; текстуры (uaz_body/glass_smoky/uaz_int/
/// uaz_tire) запечены в цвета граней скриптом tool/bake_uaz_textures.py
/// (палитра 192, Kd в линейном пространстве) — traffic/uaz_baked.obj,
/// textured-пайплайн flame не используется.
final CarModelSpec uaz = CarModelSpec(
  name: 'УАЗ',
  objFile: 'traffic/uaz_baked.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.8, 0.02, 4.1),
  ownWheels: true,
);

/// Пожарный ЗИЛ-130 — кубовидная надстройка с лестницей.
final CarModelSpec firetruck = CarModelSpec(
  name: 'Пожарный ЗИЛ',
  objFile: 'traffic/firetruck.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.5, 0.02, 7.5),
  ownWheels: true,
);

/// Москвич — седан ~4.0×1.6×1.5 м. Каталог-модель из
/// assets/models/Moscvish/moscvish.obj, нормализованная скриптом
/// tool/process_moskvitch.py (морда +Z, длина 4.0 м, собственные колёса).
/// Текстура Tex_2.jpg запечена в цвета граней скриптом
/// tool/bake_moskvitch_texture.py (палитра 128 цветов, Kd в линейном
/// пространстве) — вид как на референсе assets/models/Moscvish/
/// moscvish.jpg: красный кузов, зелёное стекло, хром-обвес, белые фары,
/// серебристые диски; textured-пайплайн flame не используется.
final CarModelSpec moskvitch = CarModelSpec(
  name: 'Москвич',
  objFile: 'traffic/moskvitch.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.7, 0.02, 4.1),
  ownWheels: true,
);

/// Ford Mustang GT fastback (1969): 4813×1870×1340 мм — каталожная модель
/// из `assets/models/Ford Mustang /model.obj`, нормализованная скриптом
/// tool/process_mustang.py (децимация 722k -> 79k граней, игровые
/// координаты). Цвета как в источнике, без текстур («без скинов»): кузов
/// чёрный, бамперы/решётка/диски хромированные, фары белые, задние фонари
/// красные, шины чёрные. Собственные колёса в геометрии.
final CarModelSpec mustang = CarModelSpec(
  name: 'Ford Mustang',
  objFile: 'traffic/mustang2.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 4.8),
  ownWheels: true,
);

/// Все доступные модели машин.
final List<CarModelSpec> carModels = <CarModelSpec>[
  emergencyVehicle,
  tankerTruck,
  vaz,
  police,
  uaz,
  firetruck,
  moskvitch,
  mustang,
];
// ГАЗ-21 «Волга» пока отсутствует: исходник в assets/models/VOLGA — два
// меша 20×20×10 м (фон + перекошенный кузов), годного кузова в нём нет.