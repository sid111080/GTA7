import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:moscow_gta/game/entities/eva_run_clip.dart';

/// Ключи клипа бега EVA (tool/extract_eva_run.py -> assets/data/).
void main() {
  late EvaRunClip clip;

  setUpAll(() {
    clip = EvaRunClip.parse(
        File('assets/data/eva_running.json').readAsStringSync());
  });

  test('клип бега: длина и состав костей', () {
    expect(clip.duration, greaterThan(0.5));
    expect(clip.duration, lessThan(1.5));
    for (final bone in ['leg_l', 'leg_r', 'arm_l', 'arm_r', 'torso']) {
      expect(clip.bones[bone], isNotNull, reason: bone);
    }
    expect(clip.bounceTimes.length, greaterThan(10));
  });

  test('ноги качаются с большой амплитудой и в противофазе', () {
    double amplitude(String bone) {
      double min = 1e9, max = -1e9;
      for (var t = 0.0; t < clip.duration; t += 0.01) {
        final a = clip.angle(bone, t);
        if (a < min) min = a;
        if (a > max) max = a;
      }
      return max - min;
    }

    expect(amplitude('leg_l'), greaterThan(0.5),
        reason: 'бедро должно махать сильно');
    expect(amplitude('leg_r'), greaterThan(0.5));
    // В противофазе: когда leg_l-max, leg_r ниже нуля.
    double tMax = 0, aMax = -1e9;
    for (var t = 0.0; t < clip.duration; t += 0.01) {
      final a = clip.angle('leg_l', t);
      if (a > aMax) {
        aMax = a;
        tMax = t;
      }
    }
    expect(clip.angle('leg_r', tMax), lessThan(0));
  });

  test('руки в противофазе ног', () {
    // Момент, когда leg_l отведена назад максимально: координация бега
    // требует arm_l вперёд (+) и arm_r назад (-).
    double tMin = 0, aMin = 1e9;
    for (var t = 0.0; t < clip.duration; t += 0.01) {
      final a = clip.angle('leg_l', t);
      if (a < aMin) {
        aMin = a;
        tMin = t;
      }
    }
    expect(clip.angle('arm_l', tMin), greaterThan(0));
    expect(clip.angle('arm_r', tMin), lessThan(0));
  });

  test('подскок неотрицателен и мал по амплитуде', () {
    double min = 1e9, max = -1e9;
    for (var t = 0.0; t < clip.duration; t += 0.01) {
      final y = clip.bounceAt(t);
      if (y < min) min = y;
      if (y > max) max = y;
    }
    expect(min, greaterThan(-0.01));
    expect(max, lessThan(0.25));
    expect(max, greaterThan(0.02));
  });

  test('цикл зациклен: конец ≈ началу', () {
    for (final bone in ['leg_l', 'leg_r', 'arm_l', 'arm_r', 'torso']) {
      final a0 = clip.angle(bone, 0);
      final a1 = clip.angle(bone, clip.duration - 1e-6);
      expect((a0 - a1).abs(), lessThan(0.2), reason: bone);
    }
  });
}
