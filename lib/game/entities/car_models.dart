import 'package:flame_3d/game.dart';
import 'package:flutter/material.dart' show Color;

// ---------------------------------------------------------------------------
// Описания моделей машин для low-poly города. Каждая модель — набор бокс-деталей
// кузова (позиция — центр относительно якоря машины, «морда» смотрит в +Z),
// четыре позиции колёс и размер тени. Геометрия намеренно упрощена, но
// сохраняет силуэт и опознавательные признаки реальных советских автомобилей.
// ---------------------------------------------------------------------------

/// Бокс-деталь кузова машины.
class CarBoxPart {
  CarBoxPart(this.position, this.size, this.color);

  /// Центр бокса относительно якоря машины (уровень земли, центр машины).
  final Vector3 position;

  /// Полные габариты бокса.
  final Vector3 size;

  final Color color;
}

/// Модель машины: детали кузова, колёса и тень.
class CarModelSpec {
  CarModelSpec({
    required this.name,
    required this.bodyParts,
    required this.wheelPositions,
    required this.shadowSize,
  });

  final String name;
  final List<CarBoxPart> bodyParts;
  final List<Vector3> wheelPositions;
  final Vector3 shadowSize;
}

// Общие цвета деталей.
const Color _glass = Color(0xFF2A2A32); // «стекло» остекления
const Color _chrome = Color(0xFFC9CDD2); // хромированная отделка
const Color _headlight = Color(0xFFFFE9A8); // стекло фары

CarBoxPart _box(
  double x,
  double y,
  double z,
  double w,
  double h,
  double d,
  Color color,
) => CarBoxPart(Vector3(x, y, z), Vector3(w, h, d), color);

/// Четыре позиции колёс: лево/право по X, передняя/задняя ось по Z.
List<Vector3> _wheels(double halfWidth, double axleZ, double y) => <Vector3>[
  Vector3(halfWidth, y, axleZ),
  Vector3(-halfWidth, y, axleZ),
  Vector3(-halfWidth, y, -axleZ),
  Vector3(halfWidth, y, -axleZ),
];

/// ГАЗ М-20 «Победа» (1946–1958): гладкий «понтонный» кузов с фастбэк-скошением
/// кормы и узкой хромированной решёткой. Тёмно-зелёный.
final CarModelSpec pobeda = CarModelSpec(
  name: 'ГАЗ М-20 «Победа»',
  bodyParts: <CarBoxPart>[
    _box(0, 0.5, 0, 1.7, 0.55, 4.4, const Color(0xFF24402F)),
    _box(0, 1.0, 0.15, 1.5, 0.5, 1.6, _glass),
    // Приподнятая корма ниже линии крыши — намёк на фастбэк.
    _box(0, 0.85, -1.35, 1.5, 0.3, 1.4, const Color(0xFF24402F)),
    _box(0, 0.55, 2.2, 0.9, 0.2, 0.08, _chrome),
  ],
  wheelPositions: _wheels(0.85, 1.45, 0.35),
  shadowSize: Vector3(1.9, 0.02, 4.6),
);

/// ЗАЗ-966 «Запорожец» (1964–1969): компактный «пузатый» двухдверка с
/// фирменными боковыми воздухозаборниками («ушами») за задними колёсами и
/// большим остеклением. Белый.
final CarModelSpec zaz966 = CarModelSpec(
  name: 'ЗАЗ-966 «Запорожец»',
  bodyParts: <CarBoxPart>[
    _box(0, 0.45, 0, 1.5, 0.5, 3.5, const Color(0xFFE8EDF0)),
    _box(0, 0.95, 0.1, 1.35, 0.55, 1.8, _glass),
    // «Уши» — боковые воздухозаборники за задними колёсами.
    _box(0.78, 0.5, -0.85, 0.14, 0.3, 0.6, const Color(0xFFE8EDF0)),
    _box(-0.78, 0.5, -0.85, 0.14, 0.3, 0.6, const Color(0xFFE8EDF0)),
    _box(0, 0.5, 1.75, 0.8, 0.18, 0.06, _chrome),
  ],
  wheelPositions: _wheels(0.75, 1.1, 0.35),
  shadowSize: Vector3(1.7, 0.02, 3.7),
);

/// ГАЗ-21 «Волга» (1956–1970): длинный высокий седан с широкой хромированной
/// решёткой и заметным клиренсом. Чёрный.
final CarModelSpec volga21 = CarModelSpec(
  name: 'ГАЗ-21 «Волга»',
  bodyParts: <CarBoxPart>[
    _box(0, 0.6, 0, 1.8, 0.6, 4.6, const Color(0xFF17171C)),
    _box(0, 1.15, 0, 1.6, 0.55, 2.3, _glass),
    _box(0, 0.65, 2.3, 1.5, 0.28, 0.08, _chrome),
  ],
  wheelPositions: _wheels(0.9, 1.5, 0.35),
  shadowSize: Vector3(2.0, 0.02, 4.8),
);

/// ВАЗ-2101 «Жигули»/Lada (лицензионный Fiat 124, 1970–1988): лаконичный
/// «квадратный» седан с круглыми фарами и прямоугольной решёткой. Голубой.
final CarModelSpec vaz2101 = CarModelSpec(
  name: 'ВАЗ-2101 «Lada»',
  bodyParts: <CarBoxPart>[
    _box(0, 0.5, 0, 1.6, 0.55, 4.0, const Color(0xFFAFC8DC)),
    _box(0, 1.0, -0.1, 1.5, 0.5, 1.9, _glass),
    _box(0, 0.55, 2.0, 1.1, 0.2, 0.08, const Color(0xFF3A3A40)),
    // Круглые фары.
    _box(0.55, 0.55, 2.0, 0.24, 0.2, 0.06, _headlight),
    _box(-0.55, 0.55, 2.0, 0.24, 0.2, 0.06, _headlight),
  ],
  wheelPositions: _wheels(0.8, 1.3, 0.35),
  shadowSize: Vector3(1.8, 0.02, 4.2),
);

/// Все доступные модели машин.
final List<CarModelSpec> carModels = <CarModelSpec>[
  pobeda,
  zaz966,
  volga21,
  vaz2101,
];