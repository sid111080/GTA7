#!/usr/bin/env python3
"""Готовит UAZ для игры из assets/models/UAZ/UAZ.obj.

Источник: 8368 вершин, 7665 граней, 4 материала (кузов/стёкла/салон/
шины). Ось длины в источнике — X (морда на -X), высота Y, ширина Z;
модель нормализуется в игровые координаты: морда +Z, низ на Y=0,
длина 4.0 м (S=1.667).

Покраска по запросу игрока (геометрически, координаты источника):
- шины (Material004) и диск-запаска — чёрные;
- обода колёс (кузовные грани в круге R=0.17 вокруг осей x=-0.84/+0.85,
  y=-0.34) — чёрные;
- бамперы (x<-1.05 / x>1.05 при y<-0.25) — чёрные;
- передние фары (круги r=0.18 вокруг (z=±0.28, y=0.02) на x<-1.0) — белые;
- задние фонари (x>1.05, |z| 0.15..0.60, y -0.15..0.35) — красные;
- кузов — зелёный, стёкла дымчатые, салон тёмно-коричневый.

Запуск: python3 tool/process_uaz.py
"""
import os

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'assets', 'models', 'UAZ', 'UAZ.obj')
OUT_OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'uaz.obj')
OUT_MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'uaz.mtl')

S = 4.0 / 2.4
Y0 = 0.6   # низ источника (y=-0.6) -> y=0

M_TIRE = 'Model001_Material004'
M_GLASS = 'Model001_Material002'
M_INT = 'Model001_Material003'

KD = {
    # болотно-зелёный кузов (по игроку)
    'body_green': '0.16 0.22 0.08',
    # стёкла чёрные (по игроку)
    'glass_smoky': '0.02 0.02 0.02',
    'interior': '0.16 0.13 0.10',
    'tire_black': '0.02 0.02 0.02',
    'rim_black': '0.03 0.03 0.03',
    'bumper_black': '0.03 0.03 0.03',
}


def classify(mat, x, y, z):
    """Материал грани в координатах источника; None = оставить mat."""
    if mat == M_TIRE:
        return 'tire_black'
    if mat == M_GLASS:
        return 'glass_smoky'
    if mat == M_INT:
        return 'interior'
    # обода колёс
    for cx in (-0.84, 0.85):
        if (x - cx) ** 2 + (y + 0.34) ** 2 <= 0.17 ** 2:
            return 'rim_black'
    # фары и задние фонари не перекрашиваем (по игроку): они остаются
    # в цвет кузова; бамперы — чёрные.
    if (x < -1.05 or x > 1.05) and y < -0.25:
        return 'bumper_black'
    return 'body_green'


def main():
    verts = []      # нормализованные (x, y, z) для записи
    header = []     # vt/vn/s-строки
    groups = {}
    order = []
    cur = None
    counts = {}
    for line in open(SRC):
        if line.startswith('v '):
            q = line.split()
            x, y, z = float(q[1]), float(q[2]), float(q[3])
            verts.append('v %.5f %.5f %.5f' % (z * S, (y + Y0) * S,
                                               -x * S))
            counts.setdefault('v', 0)
        elif line.startswith(('vt ', 'vn ', 's ', 'g ', 'o ')):
            header.append(line.rstrip('\n'))
        elif line.startswith('usemtl '):
            cur = line.split(' ', 1)[1].strip()
        elif line.startswith('f ') and cur:
            idx = [int(t.split('/')[0]) - 1 for t in line.split()[1:4]]
            pts = [verts[i].split()[1:4] for i in idx]
            c = tuple(sum(float(p[k]) for p in pts) / 3 for k in range(3))
            # координаты источника для классификации
            sx, sy, sz = -c[2] / S, c[1] / S - Y0, c[0] / S
            new = classify(cur, sx, sy, sz)
            counts[new] = counts.get(new, 0) + 1
            if new not in groups:
                groups[new] = []
                order.append(new)
            groups[new].append(line.rstrip('\n'))
    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib uaz.mtl\no uaz\n')
        fh.write('\n'.join(header) + '\n')
        fh.write('\n'.join(verts) + '\n')
        for m in order:
            fh.write('usemtl %s\n' % m)
            fh.write('\n'.join(groups[m]) + '\n')
    with open(OUT_MTL, 'w') as fh:
        for m in order:
            fh.write('newmtl %s\nKd %s\n' % (m, KD[m]))
    for m, n in sorted(counts.items(), key=lambda kv: -kv[1]):
        if m != 'v':
            print('%-16s %6d' % (m, n))
    print('-> %s / %s' % (OUT_OBJ, OUT_MTL))


if __name__ == '__main__':
    main()
