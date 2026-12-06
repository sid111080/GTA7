// Генератор звуковых ассетов игры «Финансовый квартал».
//
// Запуск из корня проекта:
//   dart run tool/gen_sounds.dart
//
// Звуки создаются процедурно (по правилу проекта — без скачанных ассетов):
//  * engine.wav — 2-секундная бесшовная петля «двигателя»: сумма гармоник
//    60/120/180/240 Гц (кратны 0.5 Гц — длина петли 2 с) с модуляцией
//    «чух-чух» 8 Гц. В игре тон и громкость меняются скоростью (playbackRate);
//  * horn.wav — гудок клаксона: два тона 440/554 Гц по 0.3 с с огибающей
//    (без щелчков).
//
// Формат: WAV, PCM 16-bit, mono, 44100 Гц.

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const int _sampleRate = 44100;

void main() {
  final Directory dir = Directory('assets/sounds');
  dir.createSync(recursive: true);

  final Uint8List engine = _engineWav();
  final Uint8List horn = _hornWav();
  File('${dir.path}/engine.wav').writeAsBytesSync(engine);
  File('${dir.path}/horn.wav').writeAsBytesSync(horn);

  // ignore: avoid_print
  print('Записаны engine.wav (${engine.length} байт) и horn.wav '
      '(${horn.length} байт)');
}

/// Петля двигателя: все частоты кратны 0.5 Гц, поэтому стык петли незаметен.
Uint8List _engineWav() {
  const double duration = 2.0;
  final int n = (_sampleRate * duration).round();
  final Int16List samples = Int16List(n);
  for (int i = 0; i < n; i++) {
    final double t = i / _sampleRate;
    double v = 0.45 * sin(2 * pi * 60 * t) +
        0.28 * sin(2 * pi * 120 * t) +
        0.16 * sin(2 * pi * 180 * t) +
        0.08 * sin(2 * pi * 240 * t);
    // Модуляция «чух-чух»: неровность оборотов на холостых.
    v *= 1 + 0.25 * sin(2 * pi * 8 * t);
    samples[i] = (v * 32767 * 0.8).round().clamp(-32768, 32767);
  }
  return _wav(samples);
}

/// Клаксон: два тона (440 и 554 Гц) с быстрой атакой и плавным спадом.
Uint8List _hornWav() {
  const double duration = 0.7;
  final int n = (_sampleRate * duration).round();
  final Int16List samples = Int16List(n);

  void tone(int start, int len, double freq) {
    for (int i = 0; i < len; i++) {
      final double t = i / _sampleRate;
      final double phase = i / len; // 0..1 внутри тона
      // Огибающая: атака 10%, затем степенной спад — без щелчков.
      final double env = phase < 0.1
          ? phase / 0.1
          : pow(1 - (phase - 0.1) / 0.9, 1.5).toDouble();
      final double v =
          (sin(2 * pi * freq * t) + 0.4 * sin(2 * pi * freq * 2 * t)) * env;
      samples[start + i] =
          (v * 32767 * 0.7).round().clamp(-32768, 32767);
    }
  }

  final int toneLen = (_sampleRate * 0.3).round();
  tone(0, toneLen, 440);
  tone((_sampleRate * 0.35).round(), toneLen, 554);
  return _wav(samples);
}

/// Собирает WAV-файл (RIFF/PCM 16-bit mono) из готовых сэмплов.
Uint8List _wav(Int16List samples) {
  final int dataSize = samples.lengthInBytes;
  final ByteData header = ByteData(44);

  // RIFF-контейнер.
  header.setUint32(0, 0x52494646, Endian.big); // 'RIFF'
  header.setUint32(4, 36 + dataSize, Endian.little);
  header.setUint32(8, 0x57415645, Endian.big); // 'WAVE'

  // fmt -chunk: PCM, mono, 44100 Гц, 16 бит.
  header.setUint32(12, 0x666d7420, Endian.big); // 'fmt '
  header.setUint32(16, 16, Endian.little); // размер chunk
  header.setUint16(20, 1, Endian.little); // формат PCM
  header.setUint16(22, 1, Endian.little); // каналов: 1
  header.setUint32(24, _sampleRate, Endian.little); // частота
  header.setUint32(28, _sampleRate * 2, Endian.little); // byte rate
  header.setUint16(32, 2, Endian.little); // block align
  header.setUint16(34, 16, Endian.little); // бит на сэмпл

  // data-chunk.
  header.setUint32(36, 0x64617461, Endian.big); // 'data'
  header.setUint32(40, dataSize, Endian.little);

  final BytesBuilder out = BytesBuilder()
    ..add(header.buffer.asUint8List())
    ..add(samples.buffer.asUint8List());
  return out.toBytes();
}