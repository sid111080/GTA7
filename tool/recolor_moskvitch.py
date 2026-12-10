#!/usr/bin/env python3
"""Перекрашивает traffic/moskvitch.obj по запросу игрока (геометрически).

Модель originally одно­материальная (текстура Tex_2.jpg); после
tool/process_moskvitch.py она нормализована: x±0.79 (ширина), y 0..1.41
(высота), z±2.0 (длина, морда +Z). Теперь раскладываем её по материалам:
- кузов — красный;
- стёкла (лобовое/заднее/боковые) — чёрные;
- обода колёс (круги R<0.16 вокруг осей y=0.30, z=+1.0/-1.35) — белые,
  покрышки (0.16..0.30) — чёрные;
- бамперы (торцы z>1.80 / z<-1.80 при y 0.25..0.50) — хром;
- решётка радиатора (z>1.82, |x|<0.32, y 0.45..0.80) — хром;
- передние фары (круги r=0.16 вокруг (±0.55, 0.68) при z>1.75) — белые;
- задние фонари (z<-1.75, |x| 0.35..0.65, y 0.55..0.80) — красные;
- зеркала (выступающие грани |x|>0.76) — хром.

Запуск (после process_moskvitch.py): python3 tool/recolor_moskvitch.py
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'moskvitch.obj')
MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'moskvitch.mtl')

KD = {
    'body_red': '0.55 0.05 0.05',
    'glass_black': '0.02 0.02 0.02',
    'rim_white': '0.90 0.90 0.90',
    'tire_black': '0.02 0.02 0.02',
    'chrome_part': '0.83 0.83 0.83',
    'headlight_white': '1 1 1',
    'taillight_red': '0.7765 0 0',
}
WHEELS = ((0.30, 1.0), (0.30, -1.35))


def classify(cx, cy, cz):
    for wy, wz in WHEELS:
        r2 = (cy - wy) ** 2 + (cz - wz) ** 2
        if r2 <= 0.16 ** 2:
            return 'rim_white'
        if r2 <= 0.30 ** 2 and cy < 0.62:
            return 'tire_black'
    if cz > 1.75:
        for sx in (0.55, -0.55):
            if (cx - sx) ** 2 + (cy - 0.68) ** 2 <= 0.16 ** 2:
                return 'headlight_white'
    if cz < -1.75 and 0.35 <= abs(cx) <= 0.65 and 0.55 <= cy <= 0.80:
        return 'taillight_red'
    if cz > 1.82 and abs(cx) < 0.32 and 0.45 <= cy <= 0.80:
        return 'chrome_part'          # решётка радиатора
    if (cz > 1.80 or cz < -1.80) and 0.25 <= cy <= 0.50:
        return 'chrome_part'          # бамперы
    # стёкла: лобовое, заднее, боковые
    if cz > 0.25 and cz < 0.75 and cy > 0.85 and abs(cx) < 0.60:
        return 'glass_black'
    if cz < -1.00 and cy > 0.85 and abs(cx) < 0.60:
        return 'glass_black'
    if abs(cx) > 0.62 and 0.85 <= cy <= 1.25 and -1.05 < cz < 0.55:
        return 'glass_black'
    if abs(cx) > 0.76:
        return 'chrome_part'          # зеркала и прочий выступ
    return 'body_red'


def main():
    verts = []
    header = []
    groups = {}
    order = []
    counts = {}
    for line in open(OBJ):
        if line.startswith('v '):
            verts.append(line.rstrip('\n'))
            q = line.split()
            verts[-1] = line.rstrip('\n')
        elif line.startswith(('vt ', 'vn ', 's ', 'g ', 'o ')):
            header.append(line.rstrip('\n'))
        elif line.startswith('f '):
            idx = [int(t.split('/')[0]) - 1 for t in line.split()[1:4]]
            pts = [verts[i].split()[1:4] for i in idx]
            c = tuple(sum(float(p[k]) for p in pts) / 3 for k in range(3))
            new = classify(*c)
            counts[new] = counts.get(new, 0) + 1
            if new not in groups:
                groups[new] = []
                order.append(new)
            groups[new].append(line.rstrip('\n'))
    with open(OBJ, 'w') as fh:
        fh.write('mtllib moskvitch.mtl\no moskvitch\n')
        fh.write('\n'.join(header) + '\n')
        fh.write('\n'.join(verts) + '\n')
        for m in order:
            fh.write('usemtl %s\n' % m)
            fh.write('\n'.join(groups[m]) + '\n')
    with open(MTL, 'w') as fh:
        for m in order:
            fh.write('newmtl %s\nKd %s\n' % (m, KD[m]))
            if m == 'headlight_white':
                fh.write('Ke 0.3 0.3 0.3\n')
    for m, n in sorted(counts.items(), key=lambda kv: -kv[1]):
        print('%-16s %6d' % (m, n))
    print('-> %s / %s' % (OBJ, MTL))


if __name__ == '__main__':
    main()
