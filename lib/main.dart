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

  // Заставка: видна, пока мир полностью не загружен (worldReady), затем
  // плавно гаснет за 700 мс и убирается из дерева.
  bool _worldReady = false;
  bool _fadingOut = false;

  @override
  void initState() {
    super.initState();
    _game.worldLoaded.future.then((_) {
      if (!mounted) return;
      setState(() => _fadingOut = true);
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _worldReady = true);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Финансовый квартал',
      home: Stack(
        children: [
          // 3D-сцена на весь экран.
          Positioned.fill(child: GameWidget(game: _game)),
          // HUD-виджеты поверх сцены (счёт, таймер, джойстик) — только после
          // загрузки мира, чтобы не лежать поверх заставки.
          if (_worldReady) Positioned.fill(child: Hud(game: _game)),
          // Заставка с обложкой на время загрузки мира.
          if (!_worldReady)
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: _fadingOut ? 0 : 1,
                duration: const Duration(milliseconds: 700),
                child: const _SplashScreen(),
              ),
            ),
        ],
      ),
    );
  }
}

/// Полноэкранная заставка с обложкой (assets/images/BMM_best.jpeg) на время
/// загрузки мира; BoxFit.contain — обложка видна ЦЕЛИКОМ (вместе с названием),
/// недостающие поля экрана чёрные (требование игрока 14 дек 2026).
class _SplashScreen extends StatelessWidget {
  const _SplashScreen();

  @override
  Widget build(BuildContext context) {
    return const ColoredBox(
      color: Colors.black,
      child: Image(
        image: AssetImage('assets/images/BMM_best.jpeg'),
        fit: BoxFit.contain,
        alignment: Alignment.center,
      ),
    );
  }
}