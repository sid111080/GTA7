import 'dart:convert';

import 'package:flutter/services.dart';

/// Один pitch-трек кости: ключевые кадры (время, угол вокруг оси X в
/// пространстве pivot'ов игры). Извлечён из клипа "Running" GLBA
/// `assets/Eva Navarro 3D Animated Model/EVA/EG5YBR35P36PFPNFQL6A0YDJ0.glb`
/// скриптом `tool/extract_eva_run.py`: проекция замаха кости на ось
/// «лево-право» мира GLB со знаком для root-контейнера, повёрнутого на 180°.
class EvaRunTrack {
  EvaRunTrack(this.times, this.angles);

  final List<double> times;
  final List<double> angles;

  /// Угол с линейной интерполяцией между ключами; [t] зациклен по длине
  /// трека (клип looping'ается: последний кадр ≈ первому).
  double angleAt(double t) {
    if (times.length < 2 || angles.isEmpty) {
      return angles.isEmpty ? 0 : angles.first;
    }
    double tt = t % times.last;
    if (tt < 0) {
      tt += times.last;
    }
    for (var i = 0; i < times.length - 1; i++) {
      if (tt <= times[i + 1]) {
        final double denom = times[i + 1] - times[i];
        final double f0 = denom > 0 ? (tt - times[i]) / denom : 0;
        // Smoothstep вместо линейной интерполяции: движение плавнее,
        // без «углов» на стыках ключевых кадров (просьба игрока).
        final double f = f0 * f0 * (3 - 2 * f0);
        return angles[i] * (1 - f) + angles[i + 1] * f;
      }
    }
    return angles.last;
  }
}

/// Клип бега EVA для жёстких pivot'ов: углы по костям (leg_l, leg_r, arm_l,
/// arm_r, torso) и вертикальный подскок всего тела (из translation узла
/// root GLB, в метрах).
class EvaRunClip {
  EvaRunClip({
    required this.bones,
    required this.bounceTimes,
    required this.bounceY,
  });

  final Map<String, EvaRunTrack> bones;
  final List<double> bounceTimes;
  final List<double> bounceY;

  double get duration => bounceTimes.last;

  double angle(String bone, double t) => bones[bone]!.angleAt(t);

  double bounceAt(double t) {
    if (bounceTimes.length < 2 || bounceY.isEmpty) {
      return 0;
    }
    double tt = t % bounceTimes.last;
    if (tt < 0) {
      tt += bounceTimes.last;
    }
    for (var i = 0; i < bounceTimes.length - 1; i++) {
      if (tt <= bounceTimes[i + 1]) {
        final double denom = bounceTimes[i + 1] - bounceTimes[i];
        final double f = denom > 0 ? (tt - bounceTimes[i]) / denom : 0;
        return bounceY[i] * (1 - f) + bounceY[i + 1] * f;
      }
    }
    return bounceY.last;
  }

  /// Читает клип бега EVA (`assets/data/eva_running.json`, см.
  /// tool/extract_eva_run.py).
  static Future<EvaRunClip> load() async =>
      loadFrom('assets/data/eva_running.json');

  /// Читает клип того же формата из произвольного asset-пути — например,
  /// танец мужчины `assets/data/man_dancing.json`
  /// (tool/extract_man_dance.py из assets/Man/man_animation.glb).
  /// Полный ключ: rootBundle не добавляет префикс 'assets/' сам.
  static Future<EvaRunClip> loadFrom(String path) async =>
      parse(await rootBundle.loadString(path));

  static EvaRunClip parse(String src) {
    final Map<String, dynamic> j = jsonDecode(src) as Map<String, dynamic>;
    final Map<String, dynamic> bs = j['bones'] as Map<String, dynamic>;
    final bones = <String, EvaRunTrack>{};
    for (final entry in bs.entries) {
      final Map<String, dynamic> b = entry.value as Map<String, dynamic>;
      bones[entry.key] = EvaRunTrack(
        (b['times'] as List)
            .map((e) => (e as num).toDouble())
            .toList(),
        (b['angles'] as List)
            .map((e) => (e as num).toDouble())
            .toList(),
      );
    }
    final Map<String, dynamic> bo = j['bounce'] as Map<String, dynamic>;
    return EvaRunClip(
      bones: bones,
      bounceTimes:
          (bo['times'] as List).map((e) => (e as num).toDouble()).toList(),
      bounceY:
          (bo['ys'] as List).map((e) => (e as num).toDouble()).toList(),
    );
  }
}
