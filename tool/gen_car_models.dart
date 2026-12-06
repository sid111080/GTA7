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
// «уши» ЗАЗа) — простые боксы со своими материалами.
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

class CarConfig {
  const CarConfig({
    required this.fileName,
    required this.bodyColor,
    required this.sections,
    required this.cabin,
    required this.details,
  });

  final String fileName;

  /// Цвет кузова [r, g, b] в диапазоне 0..1 (совпадает с палитрой игры).
  final List<double> bodyColor;
  final List<Section> sections;
  final CabinConfig cabin;
  final List<BoxDetail> details;
}

void writeCar(Directory dir, CarConfig car) {
  final MeshBuilder mb = MeshBuilder()
    ..materialLibrary('${car.fileName}.mtl');

  addLoft(mb, car.sections, car.cabin);
  for (final BoxDetail d in car.details) {
    mb.box(d.material, d.cx, d.cy, d.cz, d.w, d.h, d.d);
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
        Section(-2.25, 0.72, 0.35, 0.85, 4),
        Section(-1.90, 0.82, 0.32, 0.95, 4),
        Section(-1.45, 0.85, 0.30, 1.12, 4), // средний скат фастбэка
        Section(-1.00, 0.85, 0.30, 1.32, 4), // верхний скат фастбэка
        Section(-0.60, 0.85, 0.30, 1.45, 4), // кабина сзади
        Section(0.55, 0.85, 0.30, 1.45, 4), // кабина спереди
        Section(0.90, 0.85, 0.30, 1.28, 4), // лобовое стекло, середина
        Section(1.20, 0.85, 0.30, 0.90, 4), // капот (козырёк)
        Section(1.90, 0.82, 0.32, 0.80, 4),
        Section(2.25, 0.72, 0.35, 0.75, 4),
      ],
      cabin: CabinConfig(
        cabinFront: 0.55,
        cabinRear: -0.60,
        windshieldLen: 0.65,
        rearWindowLen: 1.30,
        beltline: 1.0,
        roofTop: 1.45,
      ),
      details: <BoxDetail>[
        // Бамперы.
        BoxDetail('chrome', 0, 0.32, 2.30, 1.62, 0.10, 0.10),
        BoxDetail('chrome', 0, 0.32, -2.30, 1.62, 0.10, 0.10),
        // Плоская решётка, продолжающая борта.
        BoxDetail('chrome', 0, 0.62, 2.27, 0.70, 0.16, 0.08),
        // Фары в верхней части передка.
        BoxDetail('light', 0.55, 0.68, 2.26, 0.20, 0.13, 0.08),
        BoxDetail('light', -0.55, 0.68, 2.26, 0.20, 0.13, 0.08),
        // Задние фонари.
        BoxDetail('taillight', 0.60, 0.55, -2.26, 0.20, 0.12, 0.08),
        BoxDetail('taillight', -0.60, 0.55, -2.26, 0.20, 0.12, 0.08),
        // Зеркала.
        BoxDetail('dark', 0.88, 1.02, 0.50, 0.06, 0.12, 0.12),
        BoxDetail('dark', -0.88, 1.02, 0.50, 0.06, 0.12, 0.12),
      ],
    ),
  );

  // ЗАЗ-966 «Запорожец» (1964–1969): 3730×1535×1370 мм, низкий обтекаемый
  // «Corvair» с опоясывающей подоконной линией, скошенной кормой и фирменными
  // «ушами»-воздухозаборниками позади задних колёс.
  writeCar(
    dir,
    CarConfig(
      fileName: 'zaz966',
      bodyColor: <double>[0.893, 0.927, 0.942], // холодный белый (#F2F6F8)
      sections: <Section>[
        Section(-1.865, 0.42, 0.40, 0.72, 2.8), // корма
        Section(-1.50, 0.62, 0.34, 0.90, 2.8),
        Section(-1.10, 0.77, 0.32, 1.08, 2.8), // заднее крыло (выпуклое)
        Section(-0.80, 0.76, 0.30, 1.24, 2.8), // заднее стекло, середина
        Section(-0.50, 0.74, 0.30, 1.32, 2.8), // кабина сзади
        Section(0.60, 0.76, 0.30, 1.32, 2.8), // кабина спереди
        Section(0.90, 0.76, 0.30, 1.16, 2.8), // лобовое стекло, середина
        Section(1.20, 0.76, 0.30, 0.98, 2.8), // капот (козырёк)
        Section(1.60, 0.62, 0.34, 0.82, 2.8),
        Section(1.865, 0.42, 0.40, 0.70, 2.8), // нос
      ],
      cabin: CabinConfig(
        cabinFront: 0.60,
        cabinRear: -0.50,
        windshieldLen: 0.60,
        rearWindowLen: 1.00,
        beltline: 0.92,
        roofTop: 1.32,
      ),
      details: <BoxDetail>[
        // Узкие бамперы-«лопасти».
        BoxDetail('chrome', 0, 0.32, 1.87, 0.95, 0.09, 0.09),
        BoxDetail('chrome', 0, 0.34, -1.87, 0.95, 0.09, 0.09),
        // Фальшрешётка (двигатель сзади — решётка декоративная).
        BoxDetail('chrome', 0, 0.52, 1.84, 0.60, 0.13, 0.07),
        // Фары.
        BoxDetail('light', 0.42, 0.56, 1.83, 0.17, 0.11, 0.07),
        BoxDetail('light', -0.42, 0.56, 1.83, 0.17, 0.11, 0.07),
        // Задние фонари.
        BoxDetail('taillight', 0.40, 0.58, -1.84, 0.16, 0.10, 0.06),
        BoxDetail('taillight', -0.40, 0.58, -1.84, 0.16, 0.10, 0.06),
        // «Уши»-воздухозаборники позади задних колёс.
        BoxDetail('body', 0.80, 0.55, -0.85, 0.14, 0.30, 0.60),
        BoxDetail('body', -0.80, 0.55, -0.85, 0.14, 0.30, 0.60),
        // Зеркала.
        BoxDetail('dark', 0.78, 0.98, 0.62, 0.06, 0.12, 0.12),
        BoxDetail('dark', -0.78, 0.98, 0.62, 0.06, 0.12, 0.12),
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
        Section(-2.39, 0.80, 0.38, 0.90, 5), // багажник (корма)
        Section(-2.00, 0.86, 0.34, 0.98, 5),
        Section(-1.60, 0.88, 0.32, 1.00, 5),
        Section(-1.30, 0.88, 0.32, 1.02, 5),
        Section(-1.00, 0.885, 0.31, 1.28, 5), // заднее стекло, середина
        Section(-0.75, 0.89, 0.30, 1.50, 5), // кабина сзади
        Section(0.75, 0.89, 0.30, 1.50, 5), // кабина спереди
        Section(1.00, 0.885, 0.30, 1.28, 5), // лобовое стекло, середина
        Section(1.30, 0.88, 0.30, 0.98, 5), // капот (козырёк)
        Section(2.00, 0.86, 0.34, 0.92, 5),
        Section(2.39, 0.80, 0.38, 0.85, 5),
      ],
      cabin: CabinConfig(
        cabinFront: 0.75,
        cabinRear: -0.75,
        windshieldLen: 0.55,
        rearWindowLen: 0.55,
        beltline: 1.05,
        roofTop: 1.50,
      ),
      details: <BoxDetail>[
        // Бамперы.
        BoxDetail('chrome', 0, 0.35, 2.43, 1.72, 0.11, 0.09),
        BoxDetail('chrome', 0, 0.35, -2.43, 1.72, 0.11, 0.09),
        // Широкая решётка «акулья пасть».
        BoxDetail('chrome', 0, 0.70, 2.38, 1.50, 0.28, 0.08),
        // Круглые фары.
        BoxDetail('light', 0.62, 0.68, 2.38, 0.20, 0.13, 0.08),
        BoxDetail('light', -0.62, 0.68, 2.38, 0.20, 0.13, 0.08),
        // Задние фонари.
        BoxDetail('taillight', 0.65, 0.60, -2.38, 0.20, 0.12, 0.07),
        BoxDetail('taillight', -0.65, 0.60, -2.38, 0.20, 0.12, 0.07),
        // Зеркала.
        BoxDetail('dark', 0.92, 1.12, 0.85, 0.06, 0.12, 0.12),
        BoxDetail('dark', -0.92, 1.12, 0.85, 0.06, 0.12, 0.12),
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
        Section(-2.035, 0.72, 0.36, 0.85, 4.5), // багажник (корма)
        Section(-1.60, 0.78, 0.32, 0.92, 4.5),
        Section(-1.30, 0.80, 0.30, 0.95, 4.5),
        Section(-1.05, 0.80, 0.30, 0.98, 4.5),
        Section(-0.80, 0.80, 0.30, 1.18, 4.5), // заднее стекло, середина
        Section(-0.55, 0.80, 0.30, 1.35, 4.5), // кабина сзади
        Section(0.60, 0.80, 0.30, 1.35, 4.5), // кабина спереди
        Section(0.85, 0.80, 0.30, 1.15, 4.5), // лобовое стекло, середина
        Section(1.10, 0.80, 0.30, 0.92, 4.5), // капот (козырёк)
        Section(1.60, 0.78, 0.32, 0.85, 4.5),
        Section(2.035, 0.72, 0.36, 0.80, 4.5),
      ],
      cabin: CabinConfig(
        cabinFront: 0.60,
        cabinRear: -0.55,
        windshieldLen: 0.50,
        rearWindowLen: 0.50,
        beltline: 0.95,
        roofTop: 1.35,
      ),
      details: <BoxDetail>[
        // Бамперы.
        BoxDetail('chrome', 0, 0.32, 2.07, 1.52, 0.10, 0.08),
        BoxDetail('chrome', 0, 0.32, -2.07, 1.52, 0.10, 0.08),
        // Прямоугольная решётка.
        BoxDetail('dark', 0, 0.58, 2.02, 1.00, 0.17, 0.07),
        // Круглые фары.
        BoxDetail('light', 0.55, 0.60, 2.02, 0.22, 0.13, 0.07),
        BoxDetail('light', -0.55, 0.60, 2.02, 0.22, 0.13, 0.07),
        // Задние фонари.
        BoxDetail('taillight', 0.60, 0.55, -2.02, 0.20, 0.12, 0.06),
        BoxDetail('taillight', -0.60, 0.55, -2.02, 0.20, 0.12, 0.06),
        // Зеркала.
        BoxDetail('dark', 0.84, 1.02, 0.60, 0.06, 0.12, 0.12),
        BoxDetail('dark', -0.84, 1.02, 0.60, 0.06, 0.12, 0.12),
      ],
    ),
  );
}