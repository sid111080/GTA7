import 'dart:async';

import 'package:flutter/material.dart';

import '../game/moscow_game.dart';
import '../game/systems/input_system.dart';

/// HUD поверх 3D-сцены: верхняя панель со счётом и таймером и экранный
/// джойстик слева снизу.
///
/// Реализован обычными Flutter-виджетами в [Stack] поверх игрового виджета —
/// не внутри 3D-сцены, как требует план проекта.
class Hud extends StatelessWidget {
  const Hud({required this.game, super.key});

  final MoscowGame game;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Верхняя панель: счёт и таймер (пока статичные, Шаг 1).
        Positioned(
          top: 12,
          left: 12,
          right: 12,
          child: _TopBar(game: game),
        ),
        // Виртуальный джойстик слева снизу.
        Positioned(
          left: 24,
          bottom: 24,
          child: _Joystick(input: game.input),
        ),
        // Кнопка посадки/высадки справа снизу (напротив джойстика).
        Positioned(
          right: 24,
          bottom: 24,
          child: _EnterExitButton(game: game),
        ),
      ],
    );
  }
}

/// Верхняя строка со счётом и таймером.
class _TopBar extends StatelessWidget {
  const _TopBar({required this.game});

  final MoscowGame game;

  /// Форматирует секунды в «ММ:СС».
  String _formatTime(double seconds) {
    final int total = seconds.round();
    final int minutes = total ~/ 60;
    final int secs = total % 60;
    return '${minutes.toString().padLeft(2, '0')}:'
        '${secs.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          const Icon(Icons.monetization_on, color: Colors.amber, size: 26),
          const SizedBox(width: 8),
          Text(
            '${game.score}',
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Spacer(),
          const Icon(Icons.timer, color: Colors.white70, size: 26),
          const SizedBox(width: 8),
          Text(
            _formatTime(game.timeRemaining),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }
}

/// Экранный виртуальный джойстик: пишет нормированный вектор движения в
/// [InputSystem]. Управляется перетаскиванием; при отпускании возвращается в
/// центр и сбрасывает ввод.
class _Joystick extends StatefulWidget {
  const _Joystick({required this.input});

  final InputSystem input;

  @override
  State<_Joystick> createState() => _JoystickState();
}

class _JoystickState extends State<_Joystick> {
  static const double _baseRadius = 74; // радиус подставки
  static const double _knobRadius = 32; // радиус ручки
  static const double _maxTravel = _baseRadius - _knobRadius; // ход ручки

  /// Смещение ручки от центра (экранные координаты, Y вниз).
  Offset _knob = Offset.zero;

  void _handlePan(Offset globalPosition) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) {
      return;
    }
    final center = box.size.center(Offset.zero);
    final local = box.globalToLocal(globalPosition);
    var delta = local - center;

    // Ограничиваем ход ручки кругом радиуса _maxTravel.
    final len = delta.distance;
    if (len > _maxTravel) {
      final factor = _maxTravel / len;
      delta = Offset(delta.dx * factor, delta.dy * factor);
    }

    setState(() => _knob = delta);
    // Переводим смещение в вектор мира: вправо — +X, вниз по экрану — +Z
    // (к камере), вверх — -Z (от камеры).
    widget.input.setJoystick(delta.dx / _maxTravel, delta.dy / _maxTravel);
  }

  void _reset() {
    setState(() => _knob = Offset.zero);
    widget.input.setJoystick(0, 0);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onPanStart: (DragStartDetails d) => _handlePan(d.globalPosition),
      onPanUpdate: (DragUpdateDetails d) => _handlePan(d.globalPosition),
      onPanEnd: (_) => _reset(),
      onPanCancel: _reset,
      child: Container(
        width: _baseRadius * 2,
        height: _baseRadius * 2,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.12),
          border: Border.all(color: Colors.white24, width: 2),
        ),
        child: Stack(
          children: [
            // Ручка джойстика.
            Positioned(
              left: _baseRadius - _knobRadius + _knob.dx,
              top: _baseRadius - _knobRadius + _knob.dy,
              child: IgnorePointer(
                child: Container(
                  width: _knobRadius * 2,
                  height: _knobRadius * 2,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.85),
                    boxShadow: const [
                      BoxShadow(
                        color: Colors.black38,
                        blurRadius: 6,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Кнопка посадки/высадки из машины. Периодически опрашивает состояние игры
/// через [Timer], чтобы показывать актуальную надпись «Сесть [E]» / «Выйти [E]»
/// или скрываться, когда рядом нет машины и игрок не за рулём.
class _EnterExitButton extends StatefulWidget {
  const _EnterExitButton({required this.game});

  final MoscowGame game;

  @override
  State<_EnterExitButton> createState() => _EnterExitButtonState();
}

class _EnterExitButtonState extends State<_EnterExitButton> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    // Опрос состояния игры, чтобы кнопка отражала текущую ситуацию.
    _timer = Timer.periodic(const Duration(milliseconds: 150), (_) {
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
    final MoscowGame game = widget.game;
    final bool driving = game.isDriving;
    final bool canEnter = game.canEnterCar;

    // Когда ни сесть, ни выйти нельзя — прячем кнопку.
    if (!driving && !canEnter) {
      return const SizedBox.shrink();
    }

    return GestureDetector(
      onTap: game.toggleEnterExit,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 16),
        decoration: BoxDecoration(
          color: driving ? const Color(0xFFC0392B) : const Color(0xFF2E7D32),
          borderRadius: BorderRadius.circular(16),
          boxShadow: const [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 8,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: Text(
          driving ? 'Выйти [E]' : 'Сесть [E]',
          style: const TextStyle(
            color: Colors.white,
            fontSize: 20,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
    );
  }
}