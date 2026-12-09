import 'package:flame_3d/game.dart';

// ---------------------------------------------------------------------------
// Описания моделей машин для low-poly города.
//
// Геометрия кузова (обтекаемые крылья, стёкла, хромированные детали)
// генерируется скриптом `tool/gen_car_models.dart` в `assets/models/` и
// загружается ObjParser-ом flame_3d (`ModelParser.parse`). Этот файл описывает
// только «обвязку» машины: имя, файл модели, позиции колёс и размер тени.
// Колёса и колпаки остаются игровыми мешами — они вращаются по скорости.
// ---------------------------------------------------------------------------

/// Четыре позиции колёс: лево/право по X, передняя/задняя ось по Z.
List<Vector3> _wheels(double halfWidth, double axleZ, double y) => <Vector3>[
  Vector3(halfWidth, y, axleZ),
  Vector3(-halfWidth, y, axleZ),
  Vector3(-halfWidth, y, -axleZ),
  Vector3(halfWidth, y, -axleZ),
];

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

/// ГАЗ М-20 «Победа» (1946–1958): 4665×1695×1640 мм, фастбэк с плавным
/// переходом крыши в корму, «понтонный» кузов с плоскими бортами.
/// Тёмно-зелёная, элегантная и низкая.
final CarModelSpec pobeda = CarModelSpec(
  name: 'ГАЗ М-20 «Победа»',
  objFile: 'pobeda.obj',
  wheelPositions: _wheels(0.85, 1.45, 0.35),
  shadowSize: Vector3(1.9, 0.02, 4.7),
);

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

/// ГАЗ-21 «Волга» (1956–1970): 4830×1800×1620 мм, парадный трёхобъёмный
/// седан с выступающим багажником и широкой хромированной решёткой. Чёрный.
final CarModelSpec volga21 = CarModelSpec(
  name: 'ГАЗ-21 «Волга»',
  objFile: 'volga21.obj',
  wheelPositions: _wheels(0.9, 1.5, 0.35),
  shadowSize: Vector3(2.0, 0.02, 4.9),
);

/// ВАЗ-2101 «Жигули»/Lada (лицензионный Fiat 124, 1970–1988):
/// 4073×1611×1382 мм, компактный трёхобъёмный седан с пологой крышей и
/// выраженным багажником. Ярко голубой.
final CarModelSpec vaz2101 = CarModelSpec(
  name: 'ВАЗ-2101 «Lada»',
  objFile: 'vaz2101.obj',
  wheelPositions: _wheels(0.8, 1.3, 0.33),
  shadowSize: Vector3(1.8, 0.02, 4.2),
);

/// Все доступные модели машин.
final List<CarModelSpec> carModels = <CarModelSpec>[
  pobeda,
  zaz966,
  volga21,
  vaz2101,
];