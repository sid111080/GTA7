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
    this.glb = false,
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

  /// Файл — GLB с зашитыми текстурами (tool/build_vaz2101_glb.py): грузится
  /// ModelParser-ом, после чего albedo-текстуры переводятся sRGB -> linear
  /// (как у скинованных персонажей, иначе кузов пересвечен).
  final bool glb;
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

/// Военный бензовоз: 8.0×3.3×2.9 м, оливковая кабина, ржавая цистерна.
/// С 12 дек 2026 — новая модель `assets/models/Benzovoz/Benzovoz.obj`
/// (28 256 треугольников, 5 атласов: 4 непрозрачных → JPEG, 1 с альфой →
/// PNG): GLB собран tool/build_benzovoz_glb.py, длина нормализована в
/// 8.0 м (модель была уже ~в метрах), морда была уже в +Z, низ опущен на
/// y=0. Собственные колёса. (Старая traffic/tanker.obj больше не
/// используется.)
final CarModelSpec tankerTruck = CarModelSpec(
  name: 'Военный бензовоз',
  objFile: 'traffic/benzovoz.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(3.3, 0.02, 8.0),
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
/// tool/process_mustang.py (децимация 722k -> 79k граней). По требованию
/// игрока кузов ЖЁЛТЫЙ и состаренный «в стиле Chevrolet»: GLB собран
/// tool/build_mustang_glb.py — запечённая жёлтая патина (выцветание,
/// грунт, грязь, ржавчина) на оба материала кузова (645e6619 + 2d0ead31,
/// бокс-проекция UV), остальное как было: хром 0.83, фары белые с
/// эмиссией, стёкла, салон, чёрные шины. Собственные колёса в геометрии.
final CarModelSpec mustang = CarModelSpec(
  name: 'Ford Mustang',
  objFile: 'traffic/mustang.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 4.8),
  ownWheels: true,
);

/// Старый Chevrolet — полный американский седан конца 1960-х с патинированной
/// зелёной краской и ржавчиной. Источник `assets/models/chevrolet/chevrolet.obj`
/// (атлас Tex_1.jpg 2048², группа Material_683; плоскостная тень Plane001
/// исключена — у машин в игре свои тени). В источнике модель лежала вдоль X
/// (морда в +X — проверено рендером tool/render_cars_check.py); GLB собран
/// скриптом tool/build_chevrolet_glb.py: поворот вокруг Y так, что морда
/// смотрит в +Z (тот же знак, что у физики: forward = (sin h, cos h)),
/// длина нормализована в 4.8 м, JPEG-текстура зашита внутрь.
final CarModelSpec chevrolet = CarModelSpec(
  name: 'Chevrolet',
  objFile: 'traffic/chevrolet.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.0, 0.02, 4.8),
  ownWheels: true,
);

/// Новый полицейский интерцептор — детализированная модель из
/// `assets/models/police/police.obj` (1.32M полигонов, 36 материалов:
/// атлас кузова, надписи POLICE/RESCUE, сине-красная мигалка, толкачик).
/// GLB собран скриптом tool/build_police_new_glb.py: pymeshlab-децимация
/// до ~156K полигонов, plain-материалы склеены по Kd (18 примитивов),
/// поворот вокруг Y так, что морда смотрит в +Z (в источнике морда была
/// в +X — проверено рендером: фары и мигалка видны с +X), длина 5.0 м,
/// Kd из MTL переведён sRGB -> linear (шейдер альбедо линейный, как у
/// остальных машин).
final CarModelSpec policeInterceptor = CarModelSpec(
  name: 'Police Interceptor',
  objFile: 'traffic/police_interceptor.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.0, 0.02, 5.0),
  ownWheels: true,
);

/// Школьный автобус — детализированная модель из
/// `assets/models/school_bus/school_bus.obj` (58K полигонов, 12 материалов:
/// атлас кузова 4096² с надписями WEST LAKE HIGH SCHOOL / STOP / SCHOOL BUS,
/// колёса, интерьер, фары, номерной знак). GLB собран скриптом
/// tool/build_school_bus_glb.py: децимация не потребовалась, морда была
/// уже в +Z (габариты 3.02×2.76×11.67 м — модель в метрах), низ опущен
/// на y=0, Kd из MTL переведён sRGB -> linear.
final CarModelSpec schoolBus = CarModelSpec(
  name: 'School Bus',
  objFile: 'traffic/school_bus.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.5, 0.02, 11.5),
  ownWheels: true,
);

/// AMC AMX 1968 — американский спутниковый two-seat GT: длинный нос,
/// fastback-крыша, тёмно-зелёная краска с патиной. Источник
/// `assets/models/AMC_AMX_1968/AMC_AMX_1968.obj` (160K треугольников, один
/// текстурный атлас 4096² RGBA — альфа не используется). Модель была в
/// сантиметрах, центрирована в нуле; GLB собран скриптом
/// tool/build_amc_glb.py: масштаб ×0.01 (габариты 1.77×1.37×4.16 м), морда
/// была уже в +Z (решётка/фары на +Z, проверен рендером), низ опущен на
/// y=0, атлас зашит как JPEG q88. «Патинирование» не добавлялось — ржавые
/// потёртости уже вшиты в атлас источника.
final CarModelSpec amcAmx = CarModelSpec(
  name: 'AMC AMX 1968',
  objFile: 'traffic/amc_amx_1968.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 4.4),
  ownWheels: true,
);

/// УАЗ-452 «Буханка» police — белый фургон с синими полосами и сине-красным
/// проблесковым маячком на крыше. Источник
/// `assets/models/Uaz452_Police/Uaz452_Police.obj` (16 443 треугольника,
/// 3 текстурных материала: два атласа 2048² непрозрачные → JPEG, один
/// почти полностью прозрачный (линзы маячка) → PNG + alphaMode BLEND).
/// Модель уже в метрах (2.30×2.28×4.47), морда в +Z (фары/решётка на +Z —
/// проверен рендером tool/tmp_uaz452_orient.py); UV тайлятся по U до ~3 —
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

/// Стилизованный полицейский пикап: чёрно-белая расцветка с надписями
/// POLICE, синий спейкл-стекло, красные проблесковые колпаки на крыше,
/// хром-решётка/бампер, госномера. Источник
/// `assets/models/Police_Car_Stylized/Police_Car_Stylized.obj` (78 631
/// треугольник, 9 текстурных материала, все атласы 2048² непрозрачные →
/// JPEG). Модель в юнитах: масштаб ×0.1 → 5.0×2.0×1.7 м, морда в +Z, верх
/// в +Y (проверено рендером проекций). UV тайлятся по U до ~2 — сдвинуты
/// в [0,1] по лицу (flame_3d игнорирует сэмплер GLB). GLB собран
/// tool/build_police_stylized_glb.py (чанки ≤20K граней).
final CarModelSpec policeCarStylized = CarModelSpec(
  name: 'Полицейский пикап',
  objFile: 'traffic/police_stylized.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.1, 0.02, 5.1),
  ownWheels: true,
);

/// Грузовик Kenworth 900 6×6 — классический американский самосвал: тёмно-
/// бордовый кузов, хромированные выхлопные трубы, брезентовый тент. Источник
/// `assets/models/Kenworth/Kenworth.obj` (73 460 треугольников, 15
/// материалов: 8 текстурных атласов — все непрозрачные, до 4096² → JPEG;
/// 7 plain-Kd — стёкла кабины, зеркала, кузов, днище, фары). Модель была
/// увеличена ×1.47 (длина 10.86 м при реальной ~7.4) — GLB собран
/// tool/build_kenworth_glb.py: длина нормализована в 7.4 м, морда была уже
/// в +Z, низ опущен на y=0, Kd переведён sRGB -> linear (как у
/// police_interceptor). UV текстурных материалов лежат в [0,1] — тайлинга
/// нет, сэмплер CLAMP.
final CarModelSpec kenworth = CarModelSpec(
  name: 'Kenworth 900 6×6',
  objFile: 'traffic/kenworth.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.4, 0.02, 7.5),
  ownWheels: true,
);

/// VAZ-2013 — классический зелёный седан (в источнике подписан VAZ-2013:
/// двойные круглые фары, хромированная решётка и бамперы). Источник
/// `assets/models/VAZ-2013 /VAZ-2013.obj` (в имени каталога пробел на
/// конце!), 213 850 треугольников, 5 текстурных атласов 4096² — все
/// непрозрачные → JPEG. Модель была в сантиметрах (длина 409 юнитов) — GLB
/// собран tool/build_vaz2013_glb.py: длина нормализована в 4.2 м, морда
/// была уже в +Z, низ опущен на y=0. UV лежат в [0,1] — тайлинга нет.
final CarModelSpec vaz2013 = CarModelSpec(
  name: 'VAZ-2013',
  objFile: 'traffic/vaz2013.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.8, 0.02, 4.3),
  ownWheels: true,
);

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

/// Lada Niva (старая, 3-дверная) — оранжевый внедорожник с багажником на
/// крыше (по требованию игрока 12 дек 2026 заменила прежнюю Ниву 2121).
/// Источник `assets/models/old_niva/old_niva.obj` (116 510 треугольников,
/// 6 текстурных атласов: 4 непрозрачных → JPEG, 2 с альфой → PNG BLEND;
/// 4096²-атласы даунскейлены до 2048² — экономия ~22 МБ). Модель была
/// отцентрована в нуле (длина ~13.93 юнитов вдоль Z) — GLB собран
/// tool/build_old_niva_glb.py: длина нормализована реальной 3.94 м,
/// морда была уже в +Z, низ опущен на y=0. UV в [0,1], сэмплер CLAMP.
/// (Старая Нива 2121 «коричневая в стиле Волги» убрана из игры; её
/// traffic/niva.glb и tool/build_niva_glb.py остались на диске — можно
/// вернуть одной строкой.)
final CarModelSpec niva = CarModelSpec(
  name: 'Lada Niva (старая)',
  objFile: 'traffic/old_niva.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 4.0),
  ownWheels: true,
);

/// Buick — чёрный классический американский седан 40-х (водопадный
/// хром-радиатор, «BUICK» на борту). Источник `assets/models/Buick/Buick.obj`
/// (109 999 треугольников, 19 материалов: 7 текстурных — Metallic
/// хром/молдинги, CHASSIS днище, tyre/hub_bake колёса, seats салон,
/// numberplate, textureford.001 приборы; 12 plain-Kd — кузов
/// paint_black, стёкла Glass чёрные, tail light красные). Модель уже в
/// метрах (5.93 м), морда была в +Z (фары при z~+2.6) — GLB собран
/// tool/build_buick_glb.py: длина нормализована реальной 5.4 м, низ
/// опущен на y=0, текстуры JPEG (непрозрачные)/PNG (с альфой), UV в
/// [0,1] — тайлинга нет.
final CarModelSpec buick = CarModelSpec(
  name: 'Buick',
  objFile: 'traffic/buick.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.1, 0.02, 5.4),
  ownWheels: true,
);

/// УАЗ-469 (военный) — новинка 13 дек 2026: источник
/// `assets/models/UAZ_469_Military/UAZ_469_Military.obj` (10 397
/// треугольников, 5 использованных атласов 512²/1024² — все непрозрачные →
/// JPEG q88; стёкла mat_0/okna.jpg в MTL имели d=0.15 (задумка
/// прозрачности), в GLB непрозрачны → затемнены baseColorFactor
/// 0.40/0.45/0.50. Модель 1.22×1.30×2.50 юн. — GLB собран
/// tool/build_uaz469_glb.py: длина нормализована реальной 4.05 м (габарит
/// 1.96×2.10×4.05 м), морда в +Z, низ y=0, UV в [0,1]. Колёса в модели —
/// ownWheels: true.
final CarModelSpec uaz469 = CarModelSpec(
  name: 'УАЗ-469 (военный)',
  objFile: 'traffic/uaz469.glb',
  glb: true,
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(2.0, 0.02, 4.2),
  ownWheels: true,
);

/// Все доступные модели машин.
final List<CarModelSpec> carModels = <CarModelSpec>[
  emergencyVehicle,
  tankerTruck,
  police,
  uaz,
  firetruck,
  moskvitch,
  mustang,
  vazGreen,
  chevrolet,
  policeInterceptor,
  schoolBus,
  amcAmx,
  uaz452Police,
  policeCarStylized,
  kenworth,
  vaz2013,
  vaz2107,
  niva,
  buick,
  volga24, // новый — в конце списка, индексы существующих машин не сдвигает
  uaz469, // новинка 13 дек 2026 — в конце списка (индекс 20)
];
// Старая ГАЗ-21 «Волга» так и отсутствует: исходник в assets/models/VOLGA —
// два меша 20×20×10 м (фон + перекошенный кузов), годного кузова в нём нет.
// Вместо неё добавлена ГАЗ-24 (assets/models/GAZ_24_Volga/, carModels[19]).