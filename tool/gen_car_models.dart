// Генератор OBJ-моделей советских автомобилей для игры «Финансовый квартал».
//
// Запуск из корня проекта:
//   dart run tool/gen_car_models.dart
//
// Кузов строится лофтингом суперэллиптических сечений вдоль оси Z (+Z —
// «морда»). Каждое сечение задаётся парой (z, полуширина, пол, верх,
// округлость): округлость ~2.8 даёт «пузатый» ЗАЗ, ~4.5–5 — седаны.
//
// Стёкла назначаются граням лофта правилом: выше линии остекления и в зоне
// кабины (боковые окна), а также на наклонных участках перед кабиной
// (лобовое) и за ней (заднее). Детали (бамперы, решётка, фары, зеркала,
// «уши» ЗАЗа) — простые боксы и круглые диски фонарей со своими
// материалами. Круглые фары/фонари задаются списком [CarConfig.discs].
//
// Результат: assets/models/<имя>.obj + <имя>.mtl. Файлы загружаются
// ObjParser-ом flame_3d (материалы — через newmtl/Kd).

import 'dart:io';
import 'dart:math';

// ---------------------------------------------------------------------------
// Векторы и сборщик меша
// ---------------------------------------------------------------------------

class Vec3 {
  const Vec3(this.x, this.y, this.z);

  final double x;
  final double y;
  final double z;

  Vec3 operator -(Vec3 o) => Vec3(x - o.x, y - o.y, z - o.z);

  Vec3 cross(Vec3 o) => Vec3(
    y * o.z - z * o.y,
    z * o.x - x * o.z,
    x * o.y - y * o.x,
  );

  double dot(Vec3 o) => x * o.x + y * o.y + z * o.z;

  Vec3 normalized() {
    final double l = sqrt(x * x + y * y + z * z);
    return l == 0 ? this : Vec3(x / l, y / l, z / l);
  }
}

/// Накопитель треугольников в OBJ-формате. Плоское затенение: у каждого
/// треугольника свои вершины и нормаль (низкополигональная гранёность).
class MeshBuilder {
  final List<String> _lines = <String>[];
  final List<Vec3> _vertices = <Vec3>[];
  final List<Vec3> _normals = <Vec3>[];
  String _material = '';

  /// Первая строка файла: библиотека материалов.
  void materialLibrary(String fileName) => _lines.insert(0, 'mtllib $fileName');

  void useMaterial(String name) {
    if (name == _material) {
      return;
    }
    _material = name;
    _lines.add('usemtl $name');
  }

  /// Треугольник с наружной нормалью: [ref] — точка внутри тела, нормаль
  /// направляется от неё.
  void triangle(Vec3 a, Vec3 b, Vec3 c, Vec3 ref) {
    Vec3 n = (b - a).cross(c - a).normalized();
    final Vec3 centroid = Vec3(
      (a.x + b.x + c.x) / 3,
      (a.y + b.y + c.y) / 3,
      (a.z + b.z + c.z) / 3,
    );
    if (n.dot(centroid - ref) < 0) {
      n = Vec3(-n.x, -n.y, -n.z);
    }
    _vertices
      ..add(a)
      ..add(b)
      ..add(c);
    _normals
      ..add(n)
      ..add(n)
      ..add(n);
    final int vi = _vertices.length;
    final int ni = _normals.length;
    _lines.add('f ${vi - 2}//${ni - 2} ${vi - 1}//${ni - 1} $vi//$ni');
  }

  /// Осевой параллелепипед с центром ([cx],[cy],[cz]) и габаритами
  /// ([w],[h],[d]).
  void box(
    String material,
    double cx,
    double cy,
    double cz,
    double w,
    double h,
    double d,
  ) {
    useMaterial(material);
    final double x0 = cx - w / 2,
        x1 = cx + w / 2,
        y0 = cy - h / 2,
        y1 = cy + h / 2,
        z0 = cz - d / 2,
        z1 = cz + d / 2;
    final Vec3 ref = Vec3(cx, cy, cz);

    void quad(Vec3 a, Vec3 b, Vec3 c, Vec3 e) {
      triangle(a, b, c, ref);
      triangle(a, c, e, ref);
    }

    // Шесть граней: низ, верх, лево, право, перед, зад.
    quad(Vec3(x0, y0, z0), Vec3(x1, y0, z0), Vec3(x1, y0, z1), Vec3(x0, y0, z1));
    quad(Vec3(x0, y1, z1), Vec3(x1, y1, z1), Vec3(x1, y1, z0), Vec3(x0, y1, z0));
    quad(Vec3(x0, y0, z0), Vec3(x0, y0, z1), Vec3(x0, y1, z1), Vec3(x0, y1, z0));
    quad(Vec3(x1, y0, z1), Vec3(x1, y0, z0), Vec3(x1, y1, z0), Vec3(x1, y1, z1));
    quad(Vec3(x0, y0, z1), Vec3(x1, y0, z1), Vec3(x1, y1, z1), Vec3(x0, y1, z1));
    quad(Vec3(x1, y0, z0), Vec3(x0, y0, z0), Vec3(x0, y1, z0), Vec3(x1, y1, z0));
  }

  /// Круглый фонарь (фара/стоп-сигнал): короткий цилиндр с осью вдоль Z
  /// («вперёд» машины). [r] — радиус, [d] — толщина диска.
  void disc(
    String material,
    double cx,
    double cy,
    double cz,
    double r,
    double d, {
    int segments = 10,
  }) {
    useMaterial(material);
    final double z0 = cz - d / 2, z1 = cz + d / 2;
    final Vec3 ref = Vec3(cx, cy, cz);
    final List<Vec3> ring0 = <Vec3>[];
    final List<Vec3> ring1 = <Vec3>[];
    for (int j = 0; j < segments; j++) {
      final double t = 2 * pi * j / segments;
      final double x = cx + r * cos(t);
      final double y = cy + r * sin(t);
      ring0.add(Vec3(x, y, z0));
      ring1.add(Vec3(x, y, z1));
    }
    for (int j = 0; j < segments; j++) {
      final int j2 = (j + 1) % segments;
      // Боковина диска.
      triangle(ring0[j], ring0[j2], ring1[j2], ref);
      triangle(ring0[j], ring1[j2], ring1[j], ref);
      // Передняя и задняя крышки (вектора нормалей расставит triangle()).
      triangle(Vec3(cx, cy, z1), ring1[j2], ring1[j], ref);
      triangle(Vec3(cx, cy, z0), ring0[j], ring0[j2], ref);
    }
  }

  String build() {
    final StringBuffer sb = StringBuffer();
    for (final Vec3 v in _vertices) {
      sb.writeln('v ${_f(v.x)} ${_f(v.y)} ${_f(v.z)}');
    }
    for (final Vec3 n in _normals) {
      sb.writeln('vn ${_f(n.x)} ${_f(n.y)} ${_f(n.z)}');
    }
    sb.writeln(_lines.join('\n'));
    return sb.toString();
  }

  static String _f(double v) => v.toStringAsFixed(4);
}

// ---------------------------------------------------------------------------
// Лофтинг кузова
// ---------------------------------------------------------------------------

/// Поперечное сечение кузова на позиции [z].
class Section {
  const Section(this.z, this.halfWidth, this.floorY, this.topY, this.roundness);

  final double z;
  final double halfWidth;
  final double floorY;
  final double topY;

  /// Округлость суперэллипса: меньше — «пузатее», больше — «квадратнее».
  final double roundness;
}

/// Параметры остекления для раскладки стёкол по граням лофта.
class CabinConfig {
  const CabinConfig({
    required this.cabinFront,
    required this.cabinRear,
    required this.windshieldLen,
    required this.rearWindowLen,
    required this.beltline,
    required this.roofTop,
  });

  final double cabinFront;
  final double cabinRear;
  final double windshieldLen;
  final double rearWindowLen;
  final double beltline;
  final double roofTop;
}

double _sgnPow(double v, double e) =>
    v == 0 ? 0 : (v > 0 ? 1 : -1) * pow(v.abs(), e).toDouble();

/// Полуширина кузова на позиции [z] (линейная интерполяция по сечениям).
double _halfWidthAt(List<Section> sections, double z) {
  for (int i = 0; i < sections.length - 1; i++) {
    final Section a = sections[i], b = sections[i + 1];
    if (z >= a.z && z <= b.z) {
      final double f = (z - a.z) / (b.z - a.z);
      return a.halfWidth + (b.halfWidth - a.halfWidth) * f;
    }
  }
  return sections.last.halfWidth;
}

/// Материал грани по её центру: стёкла или кузов.
String _classify(
  double cy,
  double cz,
  bool isTop,
  double absX,
  double halfWidth,
  CabinConfig c,
) {
  final bool aboveBelt = cy > c.beltline;
  final bool inCabin = cz >= c.cabinRear && cz <= c.cabinFront;
  final bool inWindshield =
      cz > c.cabinFront && cz <= c.cabinFront + c.windshieldLen;
  final bool inRearWindow =
      cz < c.cabinRear && cz >= c.cabinRear - c.rearWindowLen;

  // Лобовое и заднее стекло — верхние грани наклонных зон.
  if (isTop && aboveBelt && (inWindshield || inRearWindow)) {
    return 'glass';
  }
  // Боковые окна — боковые грани выше линии остекления, но ниже кромки крыши.
  if (!isTop &&
      aboveBelt &&
      inCabin &&
      cy < c.roofTop - 0.08 &&
      absX > 0.5 * halfWidth) {
    return 'glass';
  }
  return 'body';
}

/// Строит кузов-лофт и добавляет его в [mb]. Сечения сортируются от кормы
/// к носу.
void addLoft(MeshBuilder mb, List<Section> sections, CabinConfig cabin) {
  const int k = 20; // точек в сечении
  sections.sort((Section a, Section b) => a.z.compareTo(b.z));

  // Точки сечений (суперэллипс в плоскости XY).
  final rings = <List<Vec3>>[];
  for (final Section s in sections) {
    final double midY = (s.floorY + s.topY) / 2;
    final double halfH = (s.topY - s.floorY) / 2;
    final double e = 2 / s.roundness;
    final ring = <Vec3>[];
    for (int j = 0; j < k; j++) {
      final double t = 2 * pi * j / k;
      ring.add(
        Vec3(
          s.halfWidth * _sgnPow(cos(t), e),
          midY + halfH * _sgnPow(sin(t), e),
          s.z,
        ),
      );
    }
    rings.add(ring);
  }

  // Боковая поверхность между соседними сечениями.
  for (int i = 0; i < sections.length - 1; i++) {
    final Section s0 = sections[i], s1 = sections[i + 1];
    final List<Vec3> r0 = rings[i], r1 = rings[i + 1];
    final double midY =
        ((s0.floorY + s0.topY) / 2 + (s1.floorY + s1.topY) / 2) / 2;
    final double cz = (s0.z + s1.z) / 2;
    final Vec3 ref = Vec3(0, midY, cz);
    final double halfWidth = _halfWidthAt(sections, cz);

    for (int j = 0; j < k; j++) {
      final int j2 = (j + 1) % k;
      final double t = 2 * pi * j / k;
      final double t2 = 2 * pi * ((j + 1) % k) / k;
      // «Верхние» грани — корона крыши (и лобовое/заднее стекла на наклонных
      // зонах там же).
      final bool isTop = sin(t) > 0.7 && sin(t2) > 0.7;

      final Vec3 p00 = r0[j], p01 = r0[j2], p11 = r1[j2], p10 = r1[j];
      final double cx = (p00.x + p01.x + p11.x + p10.x) / 4;
      final double cy = (p00.y + p01.y + p11.y + p10.y) / 4;

      mb.useMaterial(
        _classify(cy, cz, isTop, cx.abs(), halfWidth, cabin),
      );
      mb.triangle(p00, p01, p11, ref);
      mb.triangle(p00, p11, p10, ref);
    }
  }

  // Крышки кормы и носа (плоские, в плоскости сечения).
  void cap(Section s, List<Vec3> ring, bool front) {
    final double midY = (s.floorY + s.topY) / 2;
    final Vec3 center = Vec3(0, midY, s.z);
    final Vec3 ref = Vec3(0, midY, front ? s.z - 0.5 : s.z + 0.5);
    mb.useMaterial('body');
    for (int j = 0; j < k; j++) {
      final int j2 = (j + 1) % k;
      mb.triangle(center, ring[j], ring[j2], ref);
    }
  }

  cap(sections.first, rings.first, false);
  cap(sections.last, rings.last, true);
}

// ---------------------------------------------------------------------------
// Описание автомобиля
// ---------------------------------------------------------------------------

/// Прямоугольная деталь (бокс) с материалом и центром.
class BoxDetail {
  const BoxDetail(
    this.material,
    this.cx,
    this.cy,
    this.cz,
    this.w,
    this.h,
    this.d,
  );

  final String material;
  final double cx, cy, cz, w, h, d;
}

/// Круглый фонарь: диск радиуса [r] и толщины [d] с центром в ([cx],[cy],[cz]),
/// ось диска — вдоль Z (морда машины). Для круглых фар и стоп-сигналов.
class DiscDetail {
  const DiscDetail(this.material, this.cx, this.cy, this.cz, this.r, this.d);

  final String material;
  final double cx, cy, cz, r, d;
}

class CarConfig {
  const CarConfig({
    required this.fileName,
    required this.bodyColor,
    required this.sections,
    required this.cabin,
    required this.details,
    this.discs = const <DiscDetail>[],
  });

  final String fileName;

  /// Цвет кузова [r, g, b] в диапазоне 0..1 (совпадает с палитрой игры).
  final List<double> bodyColor;
  final List<Section> sections;
  final CabinConfig cabin;
  final List<BoxDetail> details;

  /// Круглые фонари (фары, стоп-сигналы) — диски вдоль оси Z.
  final List<DiscDetail> discs;
}

void writeCar(Directory dir, CarConfig car) {
  final MeshBuilder mb = MeshBuilder()
    ..materialLibrary('${car.fileName}.mtl');

  addLoft(mb, car.sections, car.cabin);
  for (final BoxDetail d in car.details) {
    mb.box(d.material, d.cx, d.cy, d.cz, d.w, d.h, d.d);
  }
  for (final DiscDetail d in car.discs) {
    mb.disc(d.material, d.cx, d.cy, d.cz, d.r, d.d);
  }

  final String obj = mb.build();
  File('${dir.path}/${car.fileName}.obj').writeAsStringSync(obj);

  // ВАЖНО: шейдер flame_3d в конце применяет гамма-коррекцию pow(c, 1/2.2),
  // поэтому albedo задаётся в ЛИНЕЙНОМ пространстве: sRGB^2.2. Иначе цвета
  // выводятся washed-out (серыми). Значения ниже = (sRGB-цель)^2.2.
  final String mtl = <String>[
    'newmtl body',
    'Kd ${car.bodyColor[0]} ${car.bodyColor[1]} ${car.bodyColor[2]}',
    'newmtl glass',
    'Kd 0.007 0.016 0.032', // тёмно-синее стекло (#1A2733)
    'newmtl chrome',
    'Kd 0.796 0.816 0.839',
    'newmtl light',
    'Kd 1 0.914 0.659',
    'newmtl taillight',
    'Kd 0.66 0.023 0.023', // насыщенный красный (#D32F2F)
    'newmtl dark',
    'Kd 0.02 0.02 0.028', // тёмная отделка (#2A2A30)
    'newmtl amber',
    'Kd 0.813 0.373 0.041', // янтарные повторители (#E8A33C)
    'newmtl white',
    'Kd 0.85 0.85 0.85', // белые полосы ливреи (#E8E8E8)^2.2
    '',
  ].join('\n');
  File('${dir.path}/${car.fileName}.mtl').writeAsStringSync(mtl);

  // ignore: avoid_print
  print('Записан ${car.fileName}.obj (${obj.length} байт)');
}

// ---------------------------------------------------------------------------
// Модели (габариты — по данным Википедии, в игровом масштабе)
// ---------------------------------------------------------------------------

void main() {
  final Directory dir = Directory('assets/models');
  dir.createSync(recursive: true);

  // ГАЗ М-20 «Победа» (1946–1958): 4665×1695×1640 мм, фастбэк, «понтонный»
  // кузов с плоскими бортами без выступающих крыльев, низкий капот, крыша,
  // плавно переходящая в корму.
  writeCar(
    dir,
    CarConfig(
      fileName: 'pobeda',
      bodyColor: <double>[0.007, 0.259, 0.066], // насыщенный зелёный (#1B8A4A)
      sections: <Section>[
        Section(-2.33, 0.66, 0.36, 0.82, 4.5), // корма: узкий скруглённый срез
        Section(-2.05, 0.78, 0.32, 0.95, 4.5),
        Section(-1.70, 0.84, 0.30, 1.12, 4.5), // средний скат фастбэка
        Section(-1.30, 0.85, 0.30, 1.30, 4.5),
        Section(-0.85, 0.85, 0.30, 1.44, 4.2), // верхний скат
        Section(-0.30, 0.85, 0.30, 1.52, 4.0), // крыша, задняя кромка
        Section(0.45, 0.85, 0.30, 1.52, 4.0), // крыша, передняя кромка
        Section(0.80, 0.85, 0.30, 1.38, 4.2), // лобовое стекло, середина
        Section(1.15, 0.85, 0.30, 1.02, 4.5), // козырёк капота
        Section(1.70, 0.84, 0.32, 0.92, 4.5), // пологий понтонный капот
        Section(2.10, 0.80, 0.34, 0.86, 4.5),
        Section(2.33, 0.68, 0.36, 0.80, 4.5), // нос
      ],
      cabin: CabinConfig(
        cabinFront: 0.45,
        cabinRear: -0.30,
        windshieldLen: 0.70,
        rearWindowLen: 1.55, // длинное заднее стекло фастбэка
        beltline: 1.05,
        roofTop: 1.52,
      ),
      details: <BoxDetail>[
        // Бамперы.
        BoxDetail('chrome', 0, 0.34, 2.36, 1.50, 0.10, 0.09),
        BoxDetail('chrome', 0, 0.34, -2.36, 1.50, 0.10, 0.09),
        // Вертикальный щиток радиатора с горизонтальной планкой.
        BoxDetail('chrome', 0, 0.66, 2.34, 0.60, 0.34, 0.06),
        BoxDetail('chrome', 0, 0.70, 2.375, 0.64, 0.05, 0.03),
        // Зеркала.
        BoxDetail('dark', 0.88, 1.06, 0.45, 0.05, 0.11, 0.11),
        BoxDetail('dark', -0.88, 1.06, 0.45, 0.05, 0.11, 0.11),
      ],
      discs: <DiscDetail>[
        // Круглые фары в верхней части передка.
        DiscDetail('light', 0.50, 0.72, 2.35, 0.10, 0.07),
        DiscDetail('light', -0.50, 0.72, 2.35, 0.10, 0.07),
        // Задние фонари.
        DiscDetail('taillight', 0.56, 0.60, -2.34, 0.08, 0.06),
        DiscDetail('taillight', -0.56, 0.60, -2.34, 0.08, 0.06),
      ],
    ),
  );

  // ЗАЗ-966 «Запорожец» (1964–1969): 3730×1535×1370 мм, низкий «Corvair»
  // с широким тупым носом и зубчатой решёткой между круглыми фарами,
  // янтарными повторителями, хромированной накладкой борта и фирменным
  // «серпом»-воздухозаборником: УГЛУБЛЕНИЕМ в борту за задней дверью
  // (не выпирающими подушками). Кузов голубой, корма покатая, но не
  // «пузырьковая» — с прямой крышкой двигателя.
  writeCar(
    dir,
    CarConfig(
      fileName: 'zaz966',
      bodyColor: <double>[0.280, 0.573, 0.782], // нежно-голубой (#8FC6E4)
      sections: <Section>[
        Section(-1.865, 0.60, 0.42, 0.74, 3.2), // корма: покатая, не «пузырь»
        Section(-1.55, 0.70, 0.36, 0.90, 3.2),
        Section(-1.25, 0.76, 0.31, 1.08, 3.0), // заднее крыло (валик)
        Section(-0.95, 0.74, 0.30, 1.22, 3.0), // заднее стекло, середина
        Section(-0.80, 0.70, 0.30, 1.30, 3.0), // талия под «серпом»
        Section(-0.55, 0.74, 0.30, 1.36, 3.0), // кабина сзади (C-стойка)
        Section(0.50, 0.76, 0.30, 1.36, 3.0), // кабина спереди (A-стойка)
        Section(0.80, 0.76, 0.30, 1.20, 3.2), // лобовое, почти вертикальное
        Section(1.10, 0.76, 0.30, 1.02, 3.2), // козырёк капота
        Section(1.50, 0.74, 0.32, 0.88, 3.2), // длинный пологий капот
        Section(1.865, 0.64, 0.40, 0.78, 3.2), // тупой широкий нос
      ],
      cabin: CabinConfig(
        cabinFront: 0.50,
        cabinRear: -0.55,
        windshieldLen: 0.60,
        rearWindowLen: 0.85,
        beltline: 0.94,
        roofTop: 1.36,
      ),
      details: <BoxDetail>[
        // Хромированные бамперы-«лопасти», обхватывающие углы.
        BoxDetail('chrome', 0, 0.34, 1.88, 1.20, 0.09, 0.08),
        BoxDetail('chrome', 0, 0.36, -1.88, 1.20, 0.09, 0.08),
        // Широкая решётка с вертикальными зубцами между фарами.
        BoxDetail('chrome', 0, 0.62, 1.85, 0.80, 0.20, 0.06),
        BoxDetail('chrome', -0.32, 0.62, 1.88, 0.04, 0.16, 0.04),
        BoxDetail('chrome', -0.16, 0.62, 1.88, 0.04, 0.16, 0.04),
        BoxDetail('chrome', 0, 0.62, 1.88, 0.04, 0.16, 0.04),
        BoxDetail('chrome', 0.16, 0.62, 1.88, 0.04, 0.16, 0.04),
        BoxDetail('chrome', 0.32, 0.62, 1.88, 0.04, 0.16, 0.04),
        // Янтарные повторители по краям решётки.
        BoxDetail('amber', 0.40, 0.52, 1.86, 0.08, 0.06, 0.05),
        BoxDetail('amber', -0.40, 0.52, 1.86, 0.08, 0.06, 0.05),
        // «Серп»-воздухозаборник: тёмная прорезь в талии борта за задней
        // дверью (углубление, а не выпуклость).
        BoxDetail('dark', 0.70, 0.62, -0.85, 0.06, 0.26, 0.34),
        BoxDetail('dark', -0.70, 0.62, -0.85, 0.06, 0.26, 0.34),
        // Хромированная накладка вдоль борта (передняя половина).
        BoxDetail('chrome', 0.75, 0.98, 0.40, 0.03, 0.035, 1.60),
        BoxDetail('chrome', -0.75, 0.98, 0.40, 0.03, 0.035, 1.60),
        // Зеркала.
        BoxDetail('dark', 0.78, 1.02, 0.55, 0.05, 0.11, 0.11),
        BoxDetail('dark', -0.78, 1.02, 0.55, 0.05, 0.11, 0.11),
      ],
      discs: <DiscDetail>[
        // Круглые фары по краям решётки.
        DiscDetail('light', 0.52, 0.62, 1.86, 0.10, 0.06),
        DiscDetail('light', -0.52, 0.62, 1.86, 0.10, 0.06),
        // Круглые задние фонари на крышке двигателя.
        DiscDetail('taillight', 0.44, 0.62, -1.87, 0.09, 0.05),
        DiscDetail('taillight', -0.44, 0.62, -1.87, 0.09, 0.05),
      ],
    ),
  );

  // ГАЗ-21 «Волга» (1956–1970): 4830×1800×1620 мм, парадный трёхобъёмный
  // седан: отдельный капот, лобовое стекло, крыша, выступающий багажник;
  // широкая хромированная решётка («акулья пасть»), круглые фары.
  writeCar(
    dir,
    CarConfig(
      fileName: 'volga21',
      bodyColor: <double>[0.01, 0.01, 0.022], // глубокий чёрный-синий (#20202B)
      sections: <Section>[
        Section(-2.415, 0.82, 0.40, 0.92, 5), // багажник (корма), высокий
        Section(-2.05, 0.88, 0.36, 1.00, 5),
        Section(-1.65, 0.90, 0.33, 1.02, 5), // крышка багажника
        Section(-1.35, 0.90, 0.32, 1.05, 5), // основание заднего стекла
        Section(-1.05, 0.90, 0.31, 1.30, 5), // заднее стекло, середина
        Section(-0.75, 0.90, 0.30, 1.52, 5), // кабина сзади
        Section(0.75, 0.90, 0.30, 1.52, 5), // кабина спереди
        Section(1.05, 0.90, 0.30, 1.30, 5), // лобовое стекло, середина
        Section(1.35, 0.90, 0.30, 1.00, 5), // козырёк капота
        Section(2.05, 0.88, 0.34, 0.94, 5), // длинный капот
        Section(2.415, 0.82, 0.38, 0.88, 5),
      ],
      cabin: CabinConfig(
        cabinFront: 0.75,
        cabinRear: -0.75,
        windshieldLen: 0.60,
        rearWindowLen: 0.60,
        beltline: 1.08,
        roofTop: 1.52,
      ),
      details: <BoxDetail>[
        // Бамперы.
        BoxDetail('chrome', 0, 0.36, 2.45, 1.76, 0.11, 0.09),
        BoxDetail('chrome', 0, 0.36, -2.45, 1.76, 0.11, 0.09),
        // Широкая хромированная решётка с вертикальными зубцами.
        BoxDetail('chrome', 0, 0.72, 2.41, 1.20, 0.30, 0.07),
        BoxDetail('chrome', -0.48, 0.72, 2.44, 0.05, 0.26, 0.05),
        BoxDetail('chrome', -0.24, 0.72, 2.44, 0.05, 0.26, 0.05),
        BoxDetail('chrome', 0, 0.72, 2.44, 0.05, 0.26, 0.05),
        BoxDetail('chrome', 0.24, 0.72, 2.44, 0.05, 0.26, 0.05),
        BoxDetail('chrome', 0.48, 0.72, 2.44, 0.05, 0.26, 0.05),
        // Лёгкий хребет-«плавник» на крышке багажника.
        BoxDetail('body', 0, 1.04, -1.95, 0.12, 0.07, 0.85),
        // Хромовые накладки вдоль борта (под оконной линией).
        BoxDetail('chrome', 0.90, 1.00, 0.0, 0.03, 0.035, 1.8),
        BoxDetail('chrome', -0.90, 1.00, 0.0, 0.03, 0.035, 1.8),
        // Зеркала.
        BoxDetail('dark', 0.92, 1.14, 0.85, 0.05, 0.11, 0.11),
        BoxDetail('dark', -0.92, 1.14, 0.85, 0.05, 0.11, 0.11),
      ],
      discs: <DiscDetail>[
        // Круглые фары по краям решётки.
        DiscDetail('light', 0.70, 0.70, 2.43, 0.10, 0.07),
        DiscDetail('light', -0.70, 0.70, 2.43, 0.10, 0.07),
        // Задние фонари.
        DiscDetail('taillight', 0.68, 0.62, -2.42, 0.09, 0.06),
        DiscDetail('taillight', -0.68, 0.62, -2.42, 0.09, 0.06),
      ],
    ),
  );

  // ВАЗ-2101 «Жигули»/Lada (лицензионный Fiat 124, 1970–1988):
  // 4073×1611×1382 мм, компактный трёхобъёмный седан: отдельный капот,
  // наклонное лобовое стекло, покатая крыша, выраженный багажник;
  // прямоугольная решётка, круглые фары, бамперы с «клыками».
  writeCar(
    dir,
    CarConfig(
      fileName: 'vaz2101',
      bodyColor: <double>[0.026, 0.335, 0.686], // яркий голубой (#2E9BD6)
      sections: <Section>[
        Section(-2.036, 0.74, 0.36, 0.88, 6.5), // багажник: «квадратный» срез
        Section(-1.65, 0.80, 0.32, 0.94, 6.5),
        Section(-1.35, 0.805, 0.30, 0.96, 6.5),
        Section(-1.10, 0.805, 0.30, 0.99, 6.5),
        Section(-0.85, 0.805, 0.30, 1.16, 6.0), // заднее стекло, середина
        Section(-0.60, 0.805, 0.30, 1.34, 5.5), // кабина сзади
        Section(0.55, 0.805, 0.30, 1.34, 5.5), // кабина спереди
        Section(0.80, 0.805, 0.30, 1.14, 6.0), // лобовое стекло, середина
        Section(1.05, 0.805, 0.30, 0.94, 6.5), // козырёк капота
        Section(1.60, 0.80, 0.32, 0.88, 6.5), // плоский «квадратный» капот
        Section(2.036, 0.74, 0.36, 0.84, 6.5),
      ],
      cabin: CabinConfig(
        cabinFront: 0.55,
        cabinRear: -0.60,
        windshieldLen: 0.50,
        rearWindowLen: 0.50,
        beltline: 0.96,
        roofTop: 1.34,
      ),
      details: <BoxDetail>[
        // Бамперы.
        BoxDetail('chrome', 0, 0.32, 2.07, 1.50, 0.10, 0.08),
        BoxDetail('chrome', 0, 0.32, -2.07, 1.50, 0.10, 0.08),
        // Прямоугольная решётка с горизонтальной планкой.
        BoxDetail('dark', 0, 0.60, 2.03, 0.96, 0.16, 0.06),
        BoxDetail('chrome', 0, 0.60, 2.06, 0.96, 0.03, 0.03),
        // Задние фонари (прямоугольные, вертикальные).
        BoxDetail('taillight', 0.62, 0.58, -2.04, 0.16, 0.14, 0.06),
        BoxDetail('taillight', -0.62, 0.58, -2.04, 0.16, 0.14, 0.06),
        // Зеркала.
        BoxDetail('dark', 0.84, 1.02, 0.60, 0.05, 0.11, 0.11),
        BoxDetail('dark', -0.84, 1.02, 0.60, 0.05, 0.11, 0.11),
      ],
      discs: <DiscDetail>[
        // Круглые фары по бокам от решётки.
        DiscDetail('light', 0.60, 0.62, 2.04, 0.10, 0.06),
        DiscDetail('light', -0.60, 0.62, 2.04, 0.10, 0.06),
      ],
    ),
  );

  // Ford Mustang GT fastback (1969): 4813×1870×1340 мм. Процедурная модель
  // по фото-референсу: чёрный глянец, белые полосы на капоте/крыше и крышке багажника, а также
  // по бортам, полная решётка с парными фарами, полная панель стоп-сигналов.
  // Пишется поверх каталожной модели в traffic/ (см. CATALOG в
  // tool/process_traffic_models.py — там Mustang исключён).
  writeCar(
    Directory('assets/models/traffic'),
    CarConfig(
      fileName: 'mustang',
      bodyColor: <double>[0.004, 0.004, 0.005], // чёрный глянец (#0A0A0A)^2.2
      sections: <Section>[
        Section(-2.40, 0.80, 0.36, 0.82, 4.0), // корма: срез fastback
        Section(-2.00, 0.86, 0.32, 0.88, 4.0),
        Section(-1.55, 0.90, 0.30, 0.96, 4.0), // задние крылья + палуба
        Section(-1.10, 0.92, 0.30, 1.10, 3.5), // fastback-заднее стекло
        Section(-0.75, 0.93, 0.30, 1.22, 3.2), // C-стойка
        Section(-0.35, 0.93, 0.30, 1.28, 3.2), // крыша
        Section(0.35, 0.92, 0.30, 1.26, 3.2), // лобовое стекло
        Section(0.75, 0.90, 0.30, 1.02, 3.6), // козырёк капота
        Section(1.20, 0.88, 0.32, 0.92, 4.0), // длинный капот
        Section(1.80, 0.84, 0.34, 0.86, 4.0),
        Section(2.40, 0.78, 0.36, 0.80, 4.0), // нос
      ],
      cabin: CabinConfig(
        cabinFront: 0.35,
        cabinRear: -0.75,
        windshieldLen: 0.55,
        rearWindowLen: 0.75,
        beltline: 0.90,
        roofTop: 1.28,
      ),
      details: <BoxDetail>[
        // Бамперы.
        BoxDetail('chrome', 0, 0.34, 2.42, 1.56, 0.10, 0.08),
        BoxDetail('chrome', 0, 0.34, -2.42, 1.56, 0.10, 0.08),
        // Полная решётка радиатора с хромированной планкой.
        BoxDetail('dark', 0, 0.60, 2.38, 1.44, 0.14, 0.06),
        BoxDetail('chrome', 0, 0.60, 2.40, 1.44, 0.03, 0.04),
        // Полная панель задних фонарей.
        BoxDetail('taillight', 0, 0.60, -2.40, 1.44, 0.12, 0.05),
        // Белые полосы: капот (два сегмента по склону), крыша, палуба.
        BoxDetail('white', 0.10, 0.895, 1.60, 0.16, 0.02, 0.75),
        BoxDetail('white', -0.10, 0.895, 1.60, 0.16, 0.02, 0.75),
        BoxDetail('white', 0.10, 0.850, 2.15, 0.16, 0.02, 0.45),
        BoxDetail('white', -0.10, 0.850, 2.15, 0.16, 0.02, 0.45),
        BoxDetail('white', 0.10, 1.285, -0.20, 0.16, 0.02, 1.00),
        BoxDetail('white', -0.10, 1.285, -0.20, 0.16, 0.02, 1.00),
        BoxDetail('white', 0.10, 1.035, -1.30, 0.16, 0.02, 0.80),
        BoxDetail('white', -0.10, 1.035, -1.30, 0.16, 0.02, 0.80),
        // Боковые полосы вдоль дверей.
        BoxDetail('white', 0.935, 0.72, -0.30, 0.03, 0.07, 1.90),
        BoxDetail('white', -0.935, 0.72, -0.30, 0.03, 0.07, 1.90),
        // Зеркала.
        BoxDetail('dark', 0.95, 1.00, 0.45, 0.05, 0.10, 0.10),
        BoxDetail('dark', -0.95, 1.00, 0.45, 0.05, 0.10, 0.10),
      ],
      discs: <DiscDetail>[
        // Парные фары в решётке + одиночные по углам.
        DiscDetail('light', 0.28, 0.60, 2.40, 0.085, 0.05),
        DiscDetail('light', -0.28, 0.60, 2.40, 0.085, 0.05),
        DiscDetail('light', 0.62, 0.62, 2.39, 0.085, 0.05),
        DiscDetail('light', -0.62, 0.62, 2.39, 0.085, 0.05),
      ],
    ),
  );

  // Nissan Skyline ER34 GT-R / «326 Power» (1999–2002): ~4650×1850×1340 мм.
  // Процедурная модель: серебристо-серый кузов, широкий обвес-кит, заднее
  // антикрыло, трапеция задних фонарей, порог-юбки.
  writeCar(
    Directory('assets/models/traffic'),
    CarConfig(
      fileName: 'skyline_er34',
      bodyColor: <double>[0.350, 0.376, 0.400], // серебристо-серый (#9BA0A5)^2.2
      sections: <Section>[
        Section(-2.30, 0.80, 0.34, 0.86, 4.5), // корма
        Section(-1.90, 0.86, 0.32, 0.92, 4.5),
        Section(-1.40, 0.90, 0.30, 0.98, 4.5), // крышка багажника
        Section(-1.00, 0.90, 0.30, 1.24, 4.0), // заднее стекло
        Section(-0.60, 0.90, 0.30, 1.38, 3.5), // крыша, задняя кромка
        Section(0.30, 0.90, 0.30, 1.38, 3.5), // крыша, передняя кромка
        Section(0.70, 0.90, 0.30, 1.10, 4.0), // лобовое стекло
        Section(1.00, 0.90, 0.30, 0.95, 4.5), // козырёк капота
        Section(1.60, 0.88, 0.32, 0.90, 4.5), // капот
        Section(2.10, 0.84, 0.34, 0.84, 4.5),
        Section(2.32, 0.78, 0.36, 0.78, 4.5), // низкий нос
      ],
      cabin: CabinConfig(
        cabinFront: 0.30,
        cabinRear: -0.60,
        windshieldLen: 0.55,
        rearWindowLen: 0.50,
        beltline: 0.95,
        roofTop: 1.38,
      ),
      details: <BoxDetail>[
        // Заднее антикрыло (стиль 326 Power / Nismo).
        BoxDetail('dark', 0, 1.08, -2.10, 1.50, 0.04, 0.26),
        BoxDetail('dark', 0.55, 1.00, -2.10, 0.06, 0.14, 0.10),
        BoxDetail('dark', -0.55, 1.00, -2.10, 0.06, 0.14, 0.10),
        // Пороги-юбки широкого обвеса.
        BoxDetail('dark', 0.91, 0.34, 0.0, 0.05, 0.12, 2.60),
        BoxDetail('dark', -0.91, 0.34, 0.0, 0.05, 0.12, 2.60),
        // Передний спойлер.
        BoxDetail('dark', 0, 0.32, 2.32, 1.56, 0.10, 0.08),
        // Зеркала.
        BoxDetail('dark', 0.94, 1.02, 0.45, 0.05, 0.10, 0.10),
        BoxDetail('dark', -0.94, 1.02, 0.45, 0.05, 0.10, 0.10),
        // Трапеция задних фонарей (у R34 — характерная полоса).
        BoxDetail('taillight', 0, 0.74, -2.31, 1.30, 0.10, 0.04),
      ],
      discs: <DiscDetail>[
        // Фары (уголоватые, близко к носу).
        DiscDetail('light', 0.55, 0.62, 2.31, 0.09, 0.05),
        DiscDetail('light', -0.55, 0.62, 2.31, 0.09, 0.05),
      ],
    ),
  );
}