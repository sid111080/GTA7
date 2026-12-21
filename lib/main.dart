import 'package:flame/game.dart';
import 'package:flame_3d/graphics.dart';
import 'package:flame_3d/model.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'game/car_preview.dart';
import 'game/entities/car_models.dart';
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

  // Заставка: видна, пока мир полностью не загружен (worldLoaded), затем
  // плавно гаснет за 700 мс; после этого — экран выбора машины
  // (требование игрока 20 дек 2026: «после заставки предлагаем выбрать
  // одну из 4-х машин и начинаем игру»). HUD появляется только после
  // выбора: игра стартует сразу в выбранной машине.
  bool _worldReady = false;
  bool _fadingOut = false;
  bool _showSelect = false;

  @override
  void initState() {
    super.initState();
    _game.worldLoaded.future.then((_) {
      if (!mounted) return;
      setState(() => _fadingOut = true);
      Future<void>.delayed(const Duration(milliseconds: 700), () {
        if (mounted) setState(() => _showSelect = true);
      });
    });
  }

  /// Выбор машины: телепорт к ней + посадка (музыка/камера — как у E),
  /// затем HUD и игра.
  void _pickCar(String carName) {
    _game.spawnInCar(carName);
    setState(() {
      _showSelect = false;
      _worldReady = true;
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
          // HUD-виджеты поверх сцены (счёт, таймер, джойстик) — только
          // после выбора машины, чтобы не лежать поверх заставки/меню.
          if (_worldReady) Positioned.fill(child: Hud(game: _game)),
          // Заставка с обложкой на время загрузки мира; гаснет за 700 мс
          // и уступает место экрану выбора машины.
          if (!_showSelect)
            Positioned.fill(
              child: AnimatedOpacity(
                opacity: _fadingOut ? 0 : 1,
                duration: const Duration(milliseconds: 700),
                child: const _SplashScreen(),
              ),
            ),
          if (_showSelect)
            Positioned.fill(
              child: _CarSelectScreen(
                onPick: _pickCar,
                bodyModels: _game.carBodyModels,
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

/// Экран выбора стартовой машины после заставки (20 дек 2026): четыре
/// карточки (selectableCars — Волга, Жигули зелёная, ВАЗ-2107, УАЗ-452
/// «буханка»; Mustang убран из игры по требованию игрока). В каждой
/// карточке — настоящая 3D-модель машины, медленно вращающаяся
/// ([CarPreviewGame]); тап по карточке = посадка в машину и старт игры.
/// Полупрозрачный фон — живой мир виден позади меню.
class _CarSelectScreen extends StatefulWidget {
  const _CarSelectScreen({
    required this.onPick,
    required this.bodyModels,
  });

  /// Callback с точным именем CarModelSpec.name.
  final ValueChanged<String> onPick;

  /// Модели кузовов, загруженные MoscowGame (общие с превью).
  final Map<String, Model> bodyModels;

  @override
  State<_CarSelectScreen> createState() => _CarSelectScreenState();
}

class _CarSelectScreenState extends State<_CarSelectScreen> {

  // Подписи и акцентные цвета карточек — по палитре кузовов.
  static const List<({String tagline, int color})> _meta =
      <({String tagline, int color})>[
    (tagline: 'Золотой седан, советская классика', color: 0xFFD89048),
    (tagline: 'Зелёные «копейки», культ автодрома', color: 0xFF4A7C3F),
    (tagline: 'Красный седан, прямоугольные фары', color: 0xFFB03030),
    (tagline: 'Фургон милиции с синими полосами', color: 0xFF3D6FD8),
  ];

  // Превью создаются один раз при показе экрана: своя мини-сцена
  // flame_3d с реальной моделью машины (модели общие с игрой).
  // GameWidget сам завершает игры при снятии экрана с дерева.
  late final List<CarPreviewGame> _previews = <CarPreviewGame>[
    for (final CarModelSpec spec in selectableCars)
      CarPreviewGame(spec: spec, bodyModel: widget.bodyModels[spec.name]!),
  ];

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black54,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const Text(
              'ВЫБЕРИ МАШИНУ',
              style: TextStyle(
                color: Colors.white,
                fontSize: 34,
                fontWeight: FontWeight.w900,
                letterSpacing: 4,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Игра начнётся в выбранной машине',
              style: TextStyle(color: Colors.white70, fontSize: 15),
            ),
            const SizedBox(height: 22),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                for (int i = 0; i < selectableCars.length; i++)
                  _CarCard(
                    spec: selectableCars[i],
                    meta: _meta[i],
                    preview: _previews[i],
                    onTap: () => widget.onPick(selectableCars[i].name),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Карточка одной машины: 3D-превью реальной модели (вращающаяся сцена
/// flame_3d в GameWidget; IgnorePointer — тапы проходят к InkWell), имя,
/// подпись, акцентная полоса цвета кузова.
class _CarCard extends StatelessWidget {
  const _CarCard({
    required this.spec,
    required this.meta,
    required this.preview,
    required this.onTap,
  });

  final CarModelSpec spec;
  final ({String tagline, int color}) meta;
  final CarPreviewGame preview;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final Color accent = Color(meta.color);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Material(
        color: Color(0xFF1F2430), // тёмный фон карточки (палитра сцены)
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            // 4 карточки × (168+12) = 720px — влезают в окно 800px
            width: 168,
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Container(
                  width: 54,
                  height: 6,
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
                const SizedBox(height: 10),
                // Реальная 3D-модель машины на «поворотном круге».
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    height: 108,
                    width: double.infinity,
                    child: IgnorePointer(
                      child: GameWidget(game: preview),
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  spec.name,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  meta.tagline,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.white60, fontSize: 11),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}