import 'package:audioplayers/audioplayers.dart';

// ---------------------------------------------------------------------------
// Звук игры: двигатель и клаксон.
//
// Аудиофайлы генерируются процедурно (tool/gen_sounds.dart → assets/sounds/):
//  * engine.wav — 2-секундная петля «двигателя»; в игре тон (playbackRate)
//    и громкость меняются скоростью машины;
//  * horn.wav — двухтональный гудок.
//
// Вызовы к AudioPlayer асинхронные и дешёвые, но не каждый кадр: параметры
// двигателя применяются с порогом изменения (троттлинг внутри класса).
// ---------------------------------------------------------------------------

class SoundSystem {
  /// Включён ли звук (переключается в настройках).
  bool enabled = true;

  final AudioPlayer _engine = AudioPlayer();
  final AudioPlayer _horn = AudioPlayer();

  bool _loaded = false;

  /// Загружает ассеты и настраивает двигатель как бесшовную петлю.
  /// Ошибка загрузки (нет аудиоустройства и т.п.) не роняет игру: звук
  /// просто выключается.
  Future<void> load() async {
    try {
      await _engine.setSource(AssetSource('sounds/engine.wav'));
      await _horn.setSource(AssetSource('sounds/horn.wav'));
      await _engine.setReleaseMode(ReleaseMode.loop);
      await _engine.setVolume(0);
      _loaded = true;
    } catch (_) {
      enabled = false;
      _loaded = false;
    }
  }

  // Последний применённый тон/громкость двигателя — для троттлинга.
  double _lastRate = -1;
  double _lastVolume = -1;

  /// Обновляет звук двигателя: [speed] — скорость машины (знаковая),
  /// [maxSpeed] — максимум для нормировки. Вызывается каждый кадр; реальные
  /// вызовы к плееру — только при заметном изменении.
  Future<void> updateEngine(double speed, double maxSpeed) async {
    if (!_loaded || !enabled) {
      return;
    }
    final double norm = (speed.abs() / maxSpeed).clamp(0.0, 1.0);
    // Тон: 0.7× на месте → 1.8× на максималке; громкость 0.05..0.4.
    final double rate = 0.7 + 1.1 * norm;
    final double volume = speed.abs() < 0.3 ? 0.05 : 0.1 + 0.3 * norm;
    if ((rate - _lastRate).abs() < 0.05 &&
        (volume - _lastVolume).abs() < 0.03) {
      return;
    }
    _lastRate = rate;
    _lastVolume = volume;
    await _engine.setPlaybackRate(rate);
    await _engine.setVolume(volume);
  }

  /// Гасит двигатель (игрок вышел из машины / миссия сброшена).
  Future<void> engineOff() async {
    if (!_loaded) {
      return;
    }
    _lastRate = -1;
    _lastVolume = -1;
    await _engine.setVolume(0);
  }

  /// Гудок клаксона (повторный вызов перезапускает гудок).
  Future<void> honk() async {
    if (!_loaded || !enabled) {
      return;
    }
    await _horn.stop();
    await _horn.play(AssetSource('sounds/horn.wav'));
  }

  /// Освобождает плееры (закрытие игры).
  Future<void> dispose() async {
    await _engine.dispose();
    await _horn.dispose();
  }
}