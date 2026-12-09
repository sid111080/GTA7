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
}

/// ЗАЗ-966 «Запорожец» (1964–1969): 3730×1535×1370 мм, низкий «Corvair»
/// с тупым носом, зубчатой решёткой, «серпом»-воздухозаборником в борту
/// за задней дверью. Детализированная модель из `assets/models/zaz/`
/// (реальные габариты в метрах, морда в +Z, собственные колёса).
final CarModelSpec zaz966 = CarModelSpec(
  name: 'ЗАЗ-966 «Запорожец»',
  objFile: 'zaz/zaz966_car.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.7, 0.02, 3.9),
  ownWheels: true,
);

/// Военная спецмашина экстренных служб: 9.0×3.5×3.9 м, оливковая, высокая
/// кубовидная надстройка. Детализированная модель из
/// `assets/models/traffic/` (морда в +Z, собственные колёса).
final CarModelSpec emergencyVehicle = CarModelSpec(
  name: 'Военная спецмашина',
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

/// Dodge Polara 1969 — американский седан police-исполнения.
final CarModelSpec police = CarModelSpec(
  name: 'Полицейский седан',
  objFile: 'traffic/police.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 5.2),
  ownWheels: true,
);

/// ВАЗ-2101 «Копейка» — седан 4.0×1.6×1.4 м.
final CarModelSpec vaz2101 = CarModelSpec(
  name: 'ВАЗ-2101 «Копейка»',
  objFile: 'traffic/vaz2101.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.7, 0.02, 4.0),
  ownWheels: true,
);

/// Toyota Alphard — минивэн 4.8×1.8×1.9 м.
final CarModelSpec alphard = CarModelSpec(
  name: 'Минивэн',
  objFile: 'traffic/alphard.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 4.8),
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

/// Кабриолет ретро-кузов.
final CarModelSpec kabrio = CarModelSpec(
  name: 'Кабрио',
  objFile: 'traffic/kabrio.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.8, 0.02, 4.4),
  ownWheels: true,
);

/// Nissan Skyline ER34 — японский седан.
final CarModelSpec skyline = CarModelSpec(
  name: 'Nissan Skyline',
  objFile: 'traffic/skyline.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.8, 0.02, 4.6),
  ownWheels: true,
);

/// Ford Mustang — американскийmuscle-кузов.
final CarModelSpec mustang = CarModelSpec(
  name: 'Ford Mustang',
  objFile: 'traffic/mustang.obj',
  wheelPositions: const <Vector3>[],
  shadowSize: Vector3(1.9, 0.02, 4.8),
  ownWheels: true,
);

/// Все доступные модели машин.
final List<CarModelSpec> carModels = <CarModelSpec>[
  zaz966,
  emergencyVehicle,
  tankerTruck,
  vaz,
  police,
  vaz2101,
  alphard,
  firetruck,
  kabrio,
  skyline,
  mustang,
];
// ГАЗ-21 «Волга» пока отсутствует: исходник в assets/models/VOLGA — два
// меша 20×20×10 м (фон + перекошенный кузов), годного кузова в нём нет.