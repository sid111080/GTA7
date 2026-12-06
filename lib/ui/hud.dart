import 'dart:async';

import 'package:flutter/material.dart';

import '../game/moscow_game.dart';
import '../game/systems/input_system.dart';
import '../game/systems/mission_system.dart';
import 'minimap.dart';

/// HUD поверх 3D-сцены: верхняя панель (счёт, здоровье, статус миссии,
/// таймер), экранный джойстик слева снизу, кнопка посадки справа снизу и
/// экран завершения миссии.
///
/// Реализован обычными Flutter-виджетами в [Stack] поверх игрового виджета —
/// не внутри 3D-сцены, как требует план проекта. Состояние миссии виджеты
/// опрашивают таймером (игра — источник истины).
class Hud extends StatelessWidget {
  const Hud({required this.game, super.key});

  final MoscowGame game;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        // Верхняя панель: счёт, здоровье, статус посылок, таймер.
        Positioned(
          top: 12,
          left: 12,
          right: 12,
          child: _TopBar(game: game),
        ),
        // Мини-карта справа под верхней панелью.
        Positioned(
          top: 68,
          right: 12,
          child: Minimap(game: game),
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
        // Клаксон над кнопкой посадки/высадки.
        Positioned(
          right: 32,
          bottom: 100,
          child: _HornButton(game: game),
        ),
        // Настройки под мини-картой.
        Positioned(
          right: 12,
          top: 226,
          child: _SettingsButton(game: game),
        ),
        // Экран победы/поражения поверх всего (пока миссия активна — пустой).
        _MissionEndOverlay(game: game),
      ],
    );
  }
}

/// Верхняя строка: счёт, полоса здоровья, статус миссии и таймер.
///
/// Опрашивает [MoscowGame] каждые 100 мс, чтобы цифры жили.
class _TopBar extends StatefulWidget {
  const _TopBar({required this.game});

  final MoscowGame game;

  @override
  State<_TopBar> createState() => _TopBarState();
}

class _TopBarState extends State<_TopBar> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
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

  /// Форматирует секунды в «ММ:СС».
  String _formatTime(double seconds) {
    final int total = seconds.round();
    final int minutes = total ~/ 60;
    final int secs = total % 60;
    return '${minutes.toString().padLeft(2, '0')}:'
        '${secs.toString().padLeft(2, '0')}';
  }

  /// Короткий статус миссии для центральной части панели.
  (String, Color) _missionStatus(MissionSystem mission) {
    switch (mission.phase) {
      case MissionPhase.collect:
        return ('Посылки: ${mission.collectedCount}/3', Colors.amber);
      case MissionPhase.deliver:
        return ('Доставь посылку!', const Color(0xFF4CD964));
      case MissionPhase.won:
        return ('Миссия выполнена', const Color(0xFF4CD964));
      case MissionPhase.lost:
        return ('Миссия провалена', const Color(0xFFE74C3C));
    }
  }

  @override
  Widget build(BuildContext context) {
    final MoscowGame game = widget.game;
    final MissionSystem mission = game.mission;
    final (String statusText, Color statusColor) = _missionStatus(mission);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        children: [
          // Счёт.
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
          const SizedBox(width: 24),
          // Полоса здоровья.
          const Icon(Icons.favorite, color: Color(0xFFE74C3C), size: 22),
          const SizedBox(width: 8),
          SizedBox(
            width: 120,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(6),
              child: LinearProgressIndicator(
                value: mission.health / 100,
                minHeight: 12,
                backgroundColor: Colors.white24,
                valueColor: AlwaysStoppedAnimation<Color>(
                  mission.health > 50
                      ? const Color(0xFF4CD964)
                      : mission.health > 25
                      ? Colors.amber
                      : const Color(0xFFE74C3C),
                ),
              ),
            ),
          ),
          const Spacer(),
          // Статус миссии.
          Text(
            statusText,
            style: TextStyle(
              color: statusColor,
              fontSize: 18,
              fontWeight: FontWeight.bold,
            ),
          ),
          const Spacer(),
          // Таймер.
          const Icon(Icons.timer, color: Colors.white70, size: 26),
          const SizedBox(width: 8),
          Text(
            _formatTime(game.timeRemaining),
            style: TextStyle(
              color: game.timeRemaining < 30
                  ? const Color(0xFFE74C3C)
                  : Colors.white,
              fontSize: 22,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(width: 16),
          // FPS (цель Шага 4 — стабильные 60).
          Text(
            '${game.fps} FPS',
            style: TextStyle(
              color: game.fps >= 55
                  ? Colors.white38
                  : game.fps >= 30
                  ? Colors.amber
                  : const Color(0xFFE74C3C),
              fontSize: 14,
            ),
          ),
        ],
      ),
    );
  }
}

/// Экран завершения миссии: результат, итоговый счёт, таблица рекордов
/// (в памяти) и кнопка рестарта. Пока миссия активна — невидим.
class _MissionEndOverlay extends StatefulWidget {
  const _MissionEndOverlay({required this.game});

  final MoscowGame game;

  @override
  State<_MissionEndOverlay> createState() => _MissionEndOverlayState();
}

class _MissionEndOverlayState extends State<_MissionEndOverlay> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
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
    final MissionPhase phase = game.mission.phase;
    if (phase != MissionPhase.won && phase != MissionPhase.lost) {
      return const SizedBox.shrink();
    }
    final bool won = phase == MissionPhase.won;

    return Container(
      color: Colors.black.withValues(alpha: 0.7),
      alignment: Alignment.center,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
        decoration: BoxDecoration(
          color: const Color(0xFF1E1E28),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: won ? const Color(0xFF4CD964) : const Color(0xFFE74C3C),
            width: 2,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              won ? Icons.emoji_events : Icons.cancel,
              size: 56,
              color: won ? const Color(0xFF4CD964) : const Color(0xFFE74C3C),
            ),
            const SizedBox(height: 12),
            Text(
              won ? 'Миссия выполнена!' : 'Миссия провалена',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 28,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Счёт: ${game.score}',
              style: const TextStyle(
                color: Colors.amber,
                fontSize: 22,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 16),
            // Таблица рекордов (в памяти, лучшие 5).
            const Text(
              'Рекорды',
              style: TextStyle(
                color: Colors.white70,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            for (int i = 0; i < MissionSystem.highScores.length; i++)
              Text(
                '${i + 1}. ${MissionSystem.highScores[i]}',
                style: TextStyle(
                  color: MissionSystem.highScores[i] == game.score
                      ? Colors.amber
                      : Colors.white70,
                  fontSize: 16,
                ),
              ),
            const SizedBox(height: 20),
            GestureDetector(
              onTap: game.restartMission,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 32,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFF2E7D32),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: const Text(
                  'Играть заново',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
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

/// Кнопка клаксона (гудок по тапу; на клавиатуре — H).
class _HornButton extends StatelessWidget {
  const _HornButton({required this.game});

  final MoscowGame game;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: game.honk,
      child: Container(
        width: 56,
        height: 56,
        decoration: const BoxDecoration(
          color: Color(0xFFB8860B),
          shape: BoxShape.circle,
          boxShadow: [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 8,
              offset: Offset(0, 3),
            ),
          ],
        ),
        child: const Icon(Icons.campaign, color: Colors.white, size: 28),
      ),
    );
  }
}

/// Кнопка настроек: открывает диалог с переключателями (звук, день/ночь,
/// мини-карта). Состояние пишется прямо в [MoscowGame] — виджеты игры
/// опрашивают его своими таймерами.
class _SettingsButton extends StatelessWidget {
  const _SettingsButton({required this.game});

  final MoscowGame game;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _showSettings(context),
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.55),
          shape: BoxShape.circle,
          border: Border.all(color: const Color(0xFF55555E)),
        ),
        child: const Icon(Icons.settings, color: Colors.white70, size: 24),
      ),
    );
  }

  void _showSettings(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (BuildContext dialogContext) {
        return StatefulBuilder(
          builder: (BuildContext context, StateSetter setState) {
            return AlertDialog(
              backgroundColor: const Color(0xFF1E1E28),
              title: const Text(
                'Настройки',
                style: TextStyle(color: Colors.white),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _SwitchRow(
                    label: 'Звук',
                    value: game.sound.enabled,
                    onChanged: (bool v) => setState(() {
                      game.sound.enabled = v;
                      if (!v) {
                        game.sound.engineOff();
                      }
                    }),
                  ),
                  _SwitchRow(
                    label: 'День/ночь',
                    value: game.dayNightEnabled,
                    onChanged: (bool v) =>
                        setState(() => game.dayNightEnabled = v),
                  ),
                  _SwitchRow(
                    label: 'Мини-карта',
                    value: game.minimapEnabled,
                    onChanged: (bool v) =>
                        setState(() => game.minimapEnabled = v),
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: const Text('Закрыть'),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

/// Строка переключателя в диалоге настроек.
class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SwitchListTile(
      title: Text(label, style: const TextStyle(color: Colors.white)),
      value: value,
      onChanged: onChanged,
      activeThumbColor: const Color(0xFF4CD964),
      contentPadding: EdgeInsets.zero,
    );
  }
}