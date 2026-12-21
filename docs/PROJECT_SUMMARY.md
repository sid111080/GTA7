# PROJECT_SUMMARY — Финансовый квартал (Moscow GTA)

_Обновлено: 2026-12-10. Заменяет устаревший `.qwen/PROJECT_SUMMARY.md` (от 2026-12-06)._ 

## Цель
3D open-world гонка на Flutter + flame_3d: советский автопарк, московская архитектура, трафик-AI, пешеходы. Платформы: macOS (основная) и Android.

## Стек
- **Flutter 3.47.3 / Dart 3.13.3** (macOS, darwin-arm64, Homebrew)
- **flame_3d 0.3.2** (flutter_gpu/Context3D/Impeller), **flame 1.38.2**, **audioplayers 6.8.1**
- Android: `ru.moscow.moscow_gta`, landscape

## Архитектура
- Чистый Dart: `MissionSystem`, `TrafficSystem`, `CityMap`, `SoundSystem`, `CarModels` (спеки машин)
- Flame-компоненты: `Car`, `Player` (EVA), `Pedestrian`, `Building`, `Tree`, `Lamp`
- Процедурная генерация: `tool/gen_car_models.dart` → OBJ+MTL; `tool/gen_sounds.dart` → WAV
- Текстуры фасадов рисуются canvas-ом в рантайме (`buildFacadeTexture`)
- Город: 4×4 квартала, blockSize=20, roadWidth=6, карты ±55м

## Критичные грабли flame_3d (проверено)
1. **Цветовое пространство**: шейдер делает `pow(c, 1/2.2)` → albedo должен быть LINEAR (sRGB^2.2). Хелпер `srgbToLinear` в `lib/game/world/facade.dart`
2. **Ориентация текстур**: v=0 семплирует ПЕРВУЮ строку canvas → рисовать перевёрнутыми (`scale(1,-1)`)
3. **Изменения дерева в рантайме**: `removeFromParent()`/`add()` внутри `update()` тихо замораживает ВСЕ апдейты. Свет — чистые данные `Light` через `world.addLight`/`removeLight` (@internal, нужен `// ignore: invalid_use_of_internal_member`)
4. **Лимитshader'а**: максимум 8 point lights (`array<vec3,8>` в WGSL)
5. **LightSource.color/intensity финальные** → подменять весь объект `Light` квантованными шагами

## Текущее состояние игры (после последних правок)
- **Только день** — ночной режим убран по просьбе пользователя
- **Миссия с посылками и таймером убрана**; грузовики только в трафике, не на старте
- **ZAZ полностью удалён** (spec, carModels, ассеты `zaz/zaz966_car.*`, pubspec, тест)
- **Машины процедурные** (не каталожные GLB): каталожные мешки «кривые» (распахнутые двери, interior-узлы) — исключены из `process_traffic_models.py`
- **Ford Mustang** пересоздан процедурно по фото: чёрный глянец, fastback, белые полосы, решётка, парные фары, хромированные бамперы; лист проверки `model_check/mustang_check.png`
- **Трафик: 10 машин** на кольцах. Баг «Kabrio/Mustang стоят» исправлен: спавнились поверх других машин в тех же waypoint'ах. car8 → кольцо 0 wp2, car9 → кольцо 1 wp0
- **Парковка у старта**: Жигули, Police, ВАЗ-2101, минивэн
- **EVA**: шаг короче в 2 раза (просьба пользователя)

## Build & Test
- `flutter analyze` — должен быть чистым (конвенция проекта)
- `flutter test` — ⚠️ **ТЕКУЩЕЕ СОСТОЯНИЕ: ПАДАЕТ** (последний прогон не зелёный; детали не сняты)
- `flutter build macos --debug`; Android: `flutter build apk`
- Android emulator: Pixel_10a AVD

## 🔥 Актуальный TODO
1. Снять точный текст падения `flutter test` (после удаления ZAZ и переиндексации трафика)
2. Прогнать `flutter analyze`, починить ошибки
3. Пересобрать `flutter build macos` и перезапустить игру
4. Проверить в игре: весь трафик (10 машин) двигается; Mustang выглядит правильно
5. Удалить debug-принты из `moscow_game.dart` (`_debugTick`, `DBG` — остались с диагностики Android)
6. Почистить устаревшие тесты (`night_lights_test.dart` — ночного режима больше нет)

## Из бэклога (не начато)
- Колёсная физика / дрифт
- Полиция / wanted level
- Зеркала заднего вида
- Оптимизация производительности для мобильных (цель 60 FPS)

## Предпочтения пользователя
- Общение на **русском**
- Быстрые итерации: пользователь тестирует → сообщает проблемы → агент чинит
- Коммиты с короткими русскими сообщениями
