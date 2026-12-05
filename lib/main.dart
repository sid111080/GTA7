import 'package:flame/game.dart';
import 'package:flame_3d/graphics.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game/moscow_game.dart';
import 'ui/hud.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Инициализация GPU-бэкенда обязательна для flame_3d: рендер идёт через
  // Flutter GPU (Impeller), а не через обычный Canvas.
  await GpuBackend.initialize();

  // Ландшафтная ориентация — под неё заточена игровая сцена и HUD.
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  // Скрываем системные панели для полного погружения (immersive).
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

  runApp(const MoscowGtaApp());
}

/// Корневой виджет приложения: 3D-сцена и HUD в одном [Stack].
class MoscowGtaApp extends StatefulWidget {
  const MoscowGtaApp({super.key});

  @override
  State<MoscowGtaApp> createState() => _MoscowGtaAppState();
}

class _MoscowGtaAppState extends State<MoscowGtaApp> {
  // Игра создаётся один раз и переиспользуется между перерисовками виджета.
  late final MoscowGame _game = MoscowGame();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Финансовый квартал',
      home: Stack(
        children: [
          // 3D-сцена на весь экран.
          Positioned.fill(child: GameWidget(game: _game)),
          // HUD-виджеты поверх сцены (счёт, таймер, джойстик).
          Positioned.fill(child: Hud(game: _game)),
        ],
      ),
    );
  }
}