#!/usr/bin/env python3
"""Детальный анализ Ford Mustang: структура OBJ, материалы, распределение."""
import os
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
PATH = os.path.join(ROOT, 'assets', 'models', 'Ford Mustang ', 'model.obj')

verts = []
faces_by_mat = defaultdict(list)  # mat -> [(v0,v1,v2)]
cur = None
objects = []
for line in open(PATH, errors='ignore'):
    if line.startswith('v '):
        q = line.split()
        verts.append((float(q[1]), float(q[2]), float(q[3])))
    elif line.startswith('o '):
        objects.append(line[2:].strip())
    elif line.startswith('usemtl '):
        cur = line.split(None, 1)[1].strip()
    elif line.startswith('f '):
        q = line.split()[1:]
        if len(q) == 3:
            vs = [int(t.split('/')[0]) - 1 for t in q]
            faces_by_mat[cur].append(vs)

print(f'objects: {len(objects)} -> {objects[:10]}')
print(f'verts={len(verts)} mats={len(faces_by_mat)}')

# По каждому материалу: число граней и bbox.
print('\n--- materials ---')
for m, fl in sorted(faces_by_mat.items(), key=lambda kv: -len(kv[1])):
    vs = set()
    for f in fl:
        vs.update(f)
    xs = [verts[i][0] for i in vs]
    ys = [verts[i][1] for i in vs]
    zs = [verts[i][2] for i in vs]
    print(f'{m[:20]:22s} faces={len(fl):7d} verts={len(vs):7d} '
          f'x[{min(xs):7.2f},{max(xs):7.2f}] y[{min(ys):6.2f},{max(ys):6.2f}] '
          f'z[{min(zs):7.2f},{max(zs):7.2f}]')

# Гистограмма: где вершины с y > 4.5 (высокие части)?
print('\n--- high vertices (y>4.5) distribution ---')
hi = [v for v in verts if v[1] > 4.5]
print(f'count={len(hi)}')
if hi:
    # По зонам Z.
    zones = defaultdict(int)
    for v in hi:
        zones[round(v[2] / 5) * 5] += 1
    for z in sorted(zones):
        print(f'  z~{z:6d}: {zones[z]}')
    # По зонам X.
    zones = defaultdict(int)
    for v in hi:
        zones[round(v[0] / 2) * 2] += 1
    print('  by X:', dict(sorted(zones.items())))