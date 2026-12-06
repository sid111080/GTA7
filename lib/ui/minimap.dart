import 'dart:async';

import 'package:flutter/material.dart';

import '../game/moscow_game.dart';
import '../game/systems/mission_system.dart';
import '../game/world/city_map.dart';

// ---------------------------------------------------------------------------
// Мини-карта: 2D-проекция города в углу экрана (Flutter CustomPainter поверх
// 3D-сцены, как требует план проекта). Рисует кварталы, здания, игрока,
// машины и точки миссии. Состояние игры опрашивается таймером (10 Гц).
//
// Это обычный 2D-интерфейс — цвета здесь sRGB, без гамма-коррекции flame_3d.
// ---------------------------------------------------------------------------

/// Палитра мини-карты.
const Color _roadColor = Color(0xFF26262C); // асфальт (фон)
const Color _sidewalkColor = Color(0xFF3A3A42); // тротуары кварталов
const Color _stalinkaColor = Color(0xFF9A8A68); // сталинки (бежевые)
const Color _khrushchyovkaColor = Color(0xFF707C86); // хрущёвки (серо-голубые)
const Color _playerColor = Color(0xFF4DA3FF); // игрок (синий)
const Color _carColor = Color(0xFFE8E8F0); // машины (белые)
const Color _packageColor = Color(0xFFFFC93C); // посылки (жёлтые)
const Color _deliveryColor = Color(0xFF4CD964); // доставка (зелёная)
const Color _borderColor = Color(0xFF55555E);

/// Размер мини-карты в логических пикселях.
const double _minimapSize = 150;

/// Мини-карта города в углу экрана.
class Minimap extends StatefulWidget {
  const Minimap({required this.game, super.key});

  final MoscowGame game;

  @override
  State<Minimap> createState() => _MinimapState();
}

class _MinimapState extends State<Minimap> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Опрос состояния игры 10 раз в секунду: дёшево и плавно для точки.
    _timer = Timer.periodic(const Duration(milliseconds: 100), (_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Переключатель в настройках: виджет опрашивает игру таймером, поэтому
    // скрытие/показ срабатывают сразу.
    if (!widget.game.minimapEnabled) {
      return const SizedBox.shrink();
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(color: _borderColor, width: 1.5),
          borderRadius: BorderRadius.circular(10),
        ),
        child: CustomPaint(
          size: const Size(_minimapSize, _minimapSize),
          painter: _MinimapPainter(game: widget.game),
        ),
      ),
    );
  }
}

/// Рисовальщик мини-карты: город сверху вниз (+X — вправо, +Z — вниз).
class _MinimapPainter extends CustomPainter {
  const _MinimapPainter({required this.game});

  final MoscowGame game;

  @override
  void paint(Canvas canvas, Size size) {
    final CityMap city = game.city;
    final double side = city.maxX - city.minX;
    final double scale = size.width / side;

    Offset toMap(double x, double z) =>
        Offset((x - city.minX) * scale, (z - city.minZ) * scale);

    // Фон — асфальт дорог.
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = _roadColor,
    );

    // Кварталы (тротуарные площадки).
    final Paint sidewalk = Paint()..color = _sidewalkColor;
    for (final double bx in city.blockCenters) {
      for (final double bz in city.blockCenters) {
        final Offset o = toMap(bx - city.blockSize / 2, bz - city.blockSize / 2);
        canvas.drawRect(
          o & Size(city.blockSize * scale, city.blockSize * scale),
          sidewalk,
        );
      }
    }

    // Здания: два оттенка по стилю.
    final Paint stalinka = Paint()..color = _stalinkaColor;
    final Paint khrushchyovka = Paint()..color = _khrushchyovkaColor;
    for (final b in city.buildings) {
      final Offset o = toMap(b.x - b.width / 2, b.z - b.depth / 2);
      canvas.drawRect(
        o & Size(b.width * scale, b.depth * scale),
        b.style == BuildingStyle.stalinka ? stalinka : khrushchyovka,
      );
    }

    // Точки миссии: посылки и (в фазе доставки) точка доставки.
    final MissionSystem mission = game.mission;
    void dot(double x, double z, double r, Color color) {
      canvas.drawCircle(toMap(x, z), r, Paint()..color = color);
    }

    for (var i = 0; i < mission.packages.length; i++) {
      if (!mission.collected[i]) {
        dot(mission.packages[i].x, mission.packages[i].z, 3, _packageColor);
      }
    }
    if (mission.phase == MissionPhase.deliver) {
      dot(mission.delivery.x, mission.delivery.z, 3.5, _deliveryColor);
    }

    // Динамика рисуем только когда мир собран (late-поля созданы в onLoad).
    if (game.worldReady) {
      // Машины.
      for (final car in game.cars) {
        dot(car.position.x, car.position.z, 2.5, _carColor);
      }
      // Игрок (сверху, чтобы не терялся под точками).
      dot(game.player.position.x, game.player.position.z, 3.5, _playerColor);
    }
  }

  @override
  bool shouldRepaint(_MinimapPainter oldDelegate) => true;
}