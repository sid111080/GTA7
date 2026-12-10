#!/usr/bin/env python3
"""Перекрашивает traffic/vaz2101.obj по запросу игрока (геометрически).

Правила (координаты модели: x±0.78, y 0..1.30, z±1.96, морда +Z):
- покрышки: круги R=0.35 вокруг осей колёс (y=0.33, z=±1.35) -> чёрные;
- бампера: торцы z>1.80 / z<-1.80 при y 0.26..0.52 -> хром;
- радиатор (решётка): z>1.80, y 0.52..0.78, |x|<=0.40 -> хром;
- передние фары: круги r=0.17 вокруг (±0.55, 0.62) при z>1.80 -> белые;
- задние фонари: z<-1.80, y 0.53..0.80, 0.28<=|x|<=0.72 -> красные;
- ручки дверей: |x|>0.745, y 0.62..0.82, z -1.0..0.4 -> хром;
- зеркала: |x|>0.745, y 0.85..1.05 -> хром.
Остальное — прежние материалы (кузов синий, стёкла тёмные).

Запуск: python3 tool/recolor_vaz2101.py
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'vaz2101.obj')
MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'vaz2101.mtl')

BODY = '3c646759-4600-44e6-9399-246b50868c66'
GLASS = 'e68dfab0-0fb3-4884-9a1a-60ce62c89ae1'
TIRE = 'tire_black'
CHROME = 'chrome_part'
HEADL = 'headlight_white'
TAIL = 'taillight_red'


def classify(mat, cx, cy, cz):
    """Новый материал для грани с центром (cx, cy, cz); None = оставить."""
    # покрышки
    for wz in (1.35, -1.35):
        if (cy - 0.33) ** 2 + (cz - wz) ** 2 <= 0.35 ** 2 and cy < 0.72:
            return TIRE
    front = cz > 1.80
    rear = cz < -1.80
    # передние фары (приоритет над решёткой)
    if front and (abs(cx) - 0.55) ** 2 + (cy - 0.62) ** 2 <= 0.17 ** 2:
        return HEADL
    # бампера
    if (front or rear) and 0.26 <= cy <= 0.52:
        return CHROME
    # радиатор/решётка
    if front and 0.52 <= cy <= 0.78 and abs(cx) <= 0.40:
        return CHROME
    # задние фонари
    if rear and 0.53 <= cy <= 0.80 and 0.28 <= abs(cx) <= 0.72:
        return TAIL
    # зеркала
    if abs(cx) > 0.745 and 0.85 <= cy <= 1.05:
        return CHROME
    # ручки дверей
    if abs(cx) > 0.745 and 0.62 <= cy <= 0.82 and -1.0 <= cz <= 0.4:
        return CHROME
    return None


def main():
    verts = []
    header = []   # все служебные строки (v/vt/vn/s/...), кроме usemtl/f
    groups = {}   # материал -> list сырых строк f
    order = []
    cur = None
    counts = {}
    for line in open(OBJ):
        if line.startswith('v '):
            verts.append(line.rstrip('\n'))
            header.append(line.rstrip('\n'))
        elif line.startswith('usemtl '):
            cur = line.split(' ', 1)[1].strip()
            if cur not in groups:
                groups[cur] = []
                order.append(cur)
        elif line.startswith(('vt ', 'vn ', 's ', 'g ', 'o ', 'mtllib ')):
            header.append(line.rstrip('\n'))
        elif line.startswith('f ') and cur:
            idx = [int(t.split('/')[0]) - 1 for t in line.split()[1:4]]
            pts = [verts[i].split()[1:4] for i in idx]
            c = tuple(sum(float(p[k]) for p in pts) / 3 for k in range(3))
            new = classify(cur, *c)
            counts[new or cur] = counts.get(new or cur, 0) + 1
            groups.setdefault(new or cur, [])
            if new and new not in order:
                order.append(new)
            groups[new or cur].append(line.rstrip('\n'))
    with open(OBJ, 'w') as fh:
        fh.write('mtllib vaz2101.mtl\no vaz2101\n')
        fh.write('\n'.join(header) + '\n')
        for m in order:
            if not groups.get(m):
                continue
            fh.write('usemtl %s\n' % m)
            fh.write('\n'.join(groups[m]) + '\n')
    kd = {BODY: '0.0254 0.145 0.1975', GLASS: '0.017 0.0303 0.0478',
          TIRE: '0.02 0.02 0.02', CHROME: '0.83 0.83 0.83',
          HEADL: '1 1 1', TAIL: '0.7765 0 0'}
    with open(MTL, 'w') as fh:
        for m in order:
            fh.write('newmtl %s\nKd %s\n' % (m, kd[m]))
            if m == HEADL:
                fh.write('Ke 0.3 0.3 0.3\n')
    for m, n in sorted(counts.items(), key=lambda kv: -kv[1]):
        print('%-20s %6d' % (m[:20], n))
    print('-> %s / %s' % (OBJ, MTL))


if __name__ == '__main__':
    main()
