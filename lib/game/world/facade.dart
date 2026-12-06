import 'dart:math' as math;
import 'dart:ui';

import 'package:flame_3d/resources.dart';

import 'city_map.dart';

// ---------------------------------------------------------------------------
// Палитры фасадов «старого квартала Москвы».
//
// Основаны на типичной архитектуре:
//  * сталинки — светлая оштукатурен кладка (бежевый камень, крем, бледно-
//    жёлтый, кирпич/терракота, тёпло-серая штукатурка);
//  * хрущёвки — окрашенные панельные плиты (серые, голубые, жёлтые,
//    розовато-бежевые, светло-зелёные тона).
//
// ВАЖНО: шейдер flame_3d в конце применяет гамма-коррекцию pow(c, 1/2.2),
// поэтому все цвета рисуются в ЛИНЕЙНОМ пространстве (sRGB^2.2) — иначе они
// выводятся washed-out серыми.
// ---------------------------------------------------------------------------

/// Переводит цвет из sRGB в линейное пространство (c^2.2).
Color srgbToLinear(Color c) => Color.fromARGB(
  (c.a * 255).round(),
  (255 * math.pow(c.r, 2.2)).round(),
  (255 * math.pow(c.g, 2.2)).round(),
  (255 * math.pow(c.b, 2.2)).round(),
);

/// Цвета стен сталинок (в линейном пространстве).
final List<Color> stalinkaWallColors = <Color>[
  srgbToLinear(const Color(0xFFE8DCC0)), // бежевый камень
  srgbToLinear(const Color(0xFFF2E8D5)), // кремовая штукатурка
  srgbToLinear(const Color(0xFFEED9A0)), // бледно-жёлтый
  srgbToLinear(const Color(0xFFC97B5A)), // кирпич / терракота
  srgbToLinear(const Color(0xFFDDD5C8)), // тёпло-серая штукатурка
];

/// Цвета панелей хрущёвок (в линейном пространстве).
final List<Color> khrushchyovkaWallColors = <Color>[
  srgbToLinear(const Color(0xFFB9B9B2)), // серая панель
  srgbToLinear(const Color(0xFFAFC3CC)), // бледно-голубая
  srgbToLinear(const Color(0xFFE0D6A8)), // бледно-жёлтая
  srgbToLinear(const Color(0xFFD6BFAE)), // розовато-бежевая
  srgbToLinear(const Color(0xFFBCC8B4)), // светло-зелёная
];

/// Цвет стен здания по его спецификации.
Color wallColorOf(BuildingSpec spec) {
  final List<Color> palette = switch (spec.style) {
    BuildingStyle.stalinka => stalinkaWallColors,
    BuildingStyle.khrushchyovka => khrushchyovkaWallColors,
  };
  return palette[spec.colorIndex % palette.length];
}

// Общие цвета деталей фасада (в линейном пространстве).
final Color _glass = srgbToLinear(const Color(0xFF2C3A4A)); // тёмно-синее стекло
final Color _glassLight = srgbToLinear(const Color(0xFF46586B)); // блик на стекле
final Color _frame = srgbToLinear(const Color(0xFFF5F1E6)); // белые рамы/наличники
final Color _plinth = srgbToLinear(const Color(0xFF6E6E68)); // тёмный цоколь

/// Сторона текстуры фасада в пикселях.
const int _textureSize = 512;

/// Генерирует текстуру фасада для здания [spec].
///
/// Рисуется canvas-ом (окна, цоколь, карниз, стыки панелей) и загружается на
/// GPU как [ImageTexture]; накладывается на все четыре стены бокса, поэтому
/// сетка окон растягивается под разную ширину граней — для low-poly это не
/// критично.
Future<Texture> buildFacadeTexture(BuildingSpec spec) async {
  final PictureRecorder recorder = PictureRecorder();
  final Canvas canvas = Canvas(recorder);

  // Конвенция GPU во flame_3d: v=0 (низ грани) сэмплирует ПЕРВУЮ строку
  // изображения, поэтому фасад рисуется «вверх ногами» — иначе на стене он
  // оказался бы перевёрнутым (первый этаж сверху).
  canvas
    ..translate(0, _textureSize.toDouble())
    ..scale(1, -1);

  switch (spec.style) {
    case BuildingStyle.stalinka:
      _drawStalinka(canvas, spec);
    case BuildingStyle.khrushchyovka:
      _drawKhrushchyovka(canvas, spec);
  }

  final Image image = await recorder.endRecording().toImage(
    _textureSize,
    _textureSize,
  );
  return ImageTexture.create(image);
}

// ---------------------------------------------------------------------------
// Сталинка: высокий первый этаж с арочными окнами, сетка окон с наличниками,
// светлая полоса карниза под крышей.
// ---------------------------------------------------------------------------

void _drawStalinka(Canvas canvas, BuildingSpec spec) {
  final double w = spec.width;
  final double h = spec.height;
  final double sx = _textureSize / w; // пикселей на метр по X
  final double sy = _textureSize / h; // пикселей на метр по Y

  // Wall-фон.
  canvas.drawRect(
    Rect.fromLTWH(0, 0, _textureSize.toDouble(), _textureSize.toDouble()),
    Paint()..color = wallColorOf(spec),
  );

  // Первый этаж выше остальных (4.2 м) — под магазины и почтовые отделения;
  // затемняем полосу и рисуем арочные окна.
  const double firstFloor = 4.2;
  canvas.drawRect(
    Rect.fromLTWH(0, 0, _textureSize.toDouble(), firstFloor * sy),
    Paint()..color = srgbToLinear(const Color(0x33000000)),
  );

  final int firstCols = (w / 3.4).round().clamp(3, 6);
  for (int i = 0; i < firstCols; i++) {
    final double cx = (i + 0.5) * w / firstCols;
    _drawArchedWindow(canvas, cx, sx, sy, width: 1.7, bottom: 0.7, top: 2.6);
  }

  // Межэтажный белый поясок между первым и вторым этажами.
  canvas.drawRect(
    Rect.fromLTWH(0, firstFloor * sy, _textureSize.toDouble(), 0.25 * sy),
    Paint()..color = _frame,
  );

  // Сетка окон верхних этажей.
  const double cornice = 0.6; // полоса карниза сверху
  final int rows = spec.floors - 1;
  final double rowH = (h - firstFloor - cornice) / rows;
  final int cols = (w / 3.0).round().clamp(3, 6);
  for (int r = 0; r < rows; r++) {
    final double rowY = firstFloor + 0.25 + r * rowH;
    for (int c = 0; c < cols; c++) {
      final double cx = (c + 0.5) * w / cols;
      _drawWindow(
        canvas,
        cx: cx,
        cy: rowY + rowH / 2,
        sx: sx,
        sy: sy,
        width: 1.5,
        height: 2.0,
        sill: true,
      );
    }
  }

  // Карниз: светлая полоса под самой крышей.
  canvas.drawRect(
    Rect.fromLTWH(
      0,
      (h - cornice) * sy,
      _textureSize.toDouble(),
      cornice * sy,
    ),
    Paint()
      ..color = Color.alphaBlend(
        srgbToLinear(const Color(0x66FFFFFF)),
        wallColorOf(spec),
      ),
  );
}

/// Прямоугольное окно с белым наличником, подоконником и бликом на стекле.
void _drawWindow(
  Canvas canvas, {
  required double cx,
  required double cy,
  required double sx,
  required double sy,
  required double width,
  required double height,
  bool sill = false,
}) {
  final double ww = width * sx;
  final double wh = height * sy;
  final Rect glass = Rect.fromCenter(
    center: Offset(cx * sx, cy * sy),
    width: ww,
    height: wh,
  );

  // Наличник (белая рамка чуть больше стекла).
  canvas.drawRect(
    glass.inflate(0.12 * math.min(sx, sy)),
    Paint()..color = _frame,
  );
  // Стекло.
  canvas.drawRect(glass, Paint()..color = _glass);
  // Блик: светлый треугольник в верхнем левом углу стекла.
  canvas.drawPath(
    Path()
      ..moveTo(glass.left, glass.top)
      ..lineTo(glass.right, glass.top)
      ..lineTo(glass.left, glass.bottom)
      ..close(),
    Paint()..color = _glassLight,
  );
  if (sill) {
    // Подоконник: тонкая белая планка снизу.
    canvas.drawRect(
      Rect.fromCenter(
        center: Offset(glass.center.dx, glass.bottom + 0.08 * sy),
        width: ww * 1.25,
        height: 0.16 * sy,
      ),
      Paint()..color = _frame,
    );
  }
}

/// Арочное окно первого этажа сталинки: прямоугольник + полукруглый верх.
void _drawArchedWindow(
  Canvas canvas,
  double cx,
  double sx,
  double sy, {
  required double width,
  required double bottom,
  required double top,
}) {
  final double ww = width * sx;
  final double x = cx * sx - ww / 2;
  final Rect body = Rect.fromLTRB(
    x,
    (top - width / 2) * sy,
    x + ww,
    bottom * sy,
  );
  // Арка: полукруг радиуса ww/2 над прямоугольной частью.
  final Rect archRect = Rect.fromLTWH(
    x,
    body.top - ww / 2,
    ww,
    ww,
  );

  final Paint framePaint = Paint()..color = _frame;
  final Paint glassPaint = Paint()..color = _glass;

  // Наличник чуть больше проёма.
  canvas.drawRRect(
    RRect.fromRectAndRadius(body.inflate(0.1 * math.min(sx, sy)), Radius.zero),
    framePaint,
  );
  canvas.drawArc(
    archRect.inflate(0.1 * math.min(sx, sy)),
    math.pi,
    math.pi,
    true,
    framePaint,
  );
  // Стекло.
  canvas.drawRect(body, glassPaint);
  canvas.drawArc(archRect, math.pi, math.pi, true, glassPaint);
  // Блик в арке.
  canvas.drawArc(
    archRect.deflate(ww * 0.25),
    math.pi,
    math.pi / 2,
    true,
    Paint()..color = _glassLight,
  );
}

// ---------------------------------------------------------------------------
// Хрущёвка: плоские панели со стыками, ровная сетка окон, чередование с
// лоджиями, тёмный цоколь. Минимум декора.
// ---------------------------------------------------------------------------

void _drawKhrushchyovka(Canvas canvas, BuildingSpec spec) {
  final double w = spec.width;
  final double h = spec.height;
  final double sx = _textureSize / w;
  final double sy = _textureSize / h;

  canvas.drawRect(
    Rect.fromLTWH(0, 0, _textureSize.toDouble(), _textureSize.toDouble()),
    Paint()..color = wallColorOf(spec),
  );

  // Цоколь: тёмная полоса у земли.
  const double plinth = 0.5;
  canvas.drawRect(
    Rect.fromLTWH(0, 0, _textureSize.toDouble(), plinth * sy),
    Paint()..color = _plinth,
  );

  // Стыки панелей: вертикальные швы каждые 2.5 м и горизонтальные по этажам.
  final Paint seam = Paint()
    ..color = srgbToLinear(const Color(0x2E000000))
    ..strokeWidth = 0.05 * math.min(sx, sy)
    ..style = PaintingStyle.stroke;
  for (double m = 2.5; m < w; m += 2.5) {
    canvas.drawLine(
      Offset(m * sx, 0),
      Offset(m * sx, _textureSize.toDouble()),
      seam,
    );
  }
  final int rows = spec.floors;
  final double rowH = (h - plinth) / rows;
  for (int r = 1; r < rows; r++) {
    final double y = (plinth + r * rowH) * sy;
    canvas.drawLine(
      Offset(0, y),
      Offset(_textureSize.toDouble(), y),
      seam,
    );
  }

  // Оконные ряды: чётные колонки — окна, нечётные — лоджии.
  final int cols = (w / 2.8).round().clamp(3, 6);
  final double colW = w / cols;
  for (int r = 0; r < rows; r++) {
    final double rowY = plinth + r * rowH;
    for (int c = 0; c < cols; c++) {
      final double cx = (c + 0.5) * colW;
      if (c.isOdd) {
        _drawLoggia(canvas, cx: cx, rowY: rowY, rowH: rowH, colW: colW, sx: sx, sy: sy);
      } else {
        _drawWindow(
          canvas,
          cx: cx,
          cy: rowY + rowH / 2,
          sx: sx,
          sy: sy,
          width: 1.3,
          height: 1.6,
        );
      }
    }
  }
}

/// Лоджия хрущёвки: утопанная панель во всю высоту этажа с перилами.
void _drawLoggia(
  Canvas canvas, {
  required double cx,
  required double rowY,
  required double rowH,
  required double colW,
  required double sx,
  required double sy,
}) {
  final double lw = 1.9 * sx;
  final Rect panel = Rect.fromCenter(
    center: Offset(cx * sx, (rowY + rowH / 2) * sy),
    width: lw,
    height: rowH * sy * 0.92,
  );
  // Утопленная панель чуть темнее стены.
  canvas.drawRect(panel, Paint()..color = srgbToLinear(const Color(0x26000000)));
  // Рамка лоджии.
  canvas.drawRect(
    panel,
    Paint()
      ..color = srgbToLinear(const Color(0x40000000))
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.06 * math.min(sx, sy),
  );
  // Перила: три горизонтальные линии в нижней половине.
  final Paint rail = Paint()
    ..color = _frame.withValues(alpha: 0.85)
    ..strokeWidth = 0.05 * math.min(sx, sy);
  for (int i = 0; i < 3; i++) {
    final double y = panel.bottom - (i + 1) * panel.height * 0.14;
    canvas.drawLine(
      Offset(panel.left + 2, y),
      Offset(panel.right - 2, y),
      rail,
    );
  }
  // Маленькое окно в верхней части лоджии.
  _drawWindow(
    canvas,
    cx: cx,
    cy: rowY + rowH * 0.68,
    sx: sx,
    sy: sy,
    width: 0.9,
    height: 1.0,
  );
}