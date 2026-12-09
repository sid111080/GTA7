#!/usr/bin/env python3
"""Анализ новых моделей машин и man.obj: габариты, ориентация, связность."""
import os
import sys
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
M = os.path.join(ROOT, 'assets', 'models')


def load_obj(path):
    verts, uvs, norms = [], [], []
    faces = []  # (mat, [(v, t, n)])
    cur = None
    for line in open(path, errors='ignore'):
        if line.startswith('v '):
            q = line.split()
            verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('vt '):
            q = line.split()
            uvs.append((float(q[1]), float(q[2])))
        elif line.startswith('vn '):
            q = line.split()
            norms.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            corners = []
            for tok in line.split()[1:]:
                p = tok.split('/')
                v = int(p[0]) - 1 if p[0] else -1
                t = int(p[1]) - 1 if len(p) > 1 and p[1] else -1
                n = int(p[2]) - 1 if len(p) > 2 and p[2] else -1
                corners.append((v, t, n))
            faces.append((cur, corners))
    return verts, uvs, norms, faces


def bbox(verts):
    xs = [v[0] for v in verts]
    ys = [v[1] for v in verts]
    zs = [v[2] for v in verts]
    return (min(xs), max(xs), min(ys), max(ys), min(zs), max(zs))


def height_profile(verts, axis, slices=24):
    """Профиль максимальной высоты вдоль оси (0=x, 2=z)."""
    lo = min(v[axis] for v in verts)
    hi = max(v[axis] for v in verts)
    step = (hi - lo) / slices
    prof = []
    for i in range(slices):
        a, b = lo + i * step, lo + (i + 1) * step
        m = 0.0
        for v in verts:
            if a <= v[axis] <= b and v[1] > m:
                m = v[1]
        prof.append(round(m, 2))
    return prof, lo, hi


def analyze_car(name, path):
    verts, uvs, norms, faces = load_obj(path)
    print(f'=== {name} ===')
    print(f'verts={len(verts)} uvs={len(uvs)} norms={len(norms)} faces={len(faces)}')
    mnx, mxx, mny, mxy, mnz, mxz = bbox(verts)
    print(f'bbox x[{mnx:.2f},{mxx:.2f}] y[{mny:.2f},{mxy:.2f}] z[{mnz:.2f},{mxz:.2f}]')
    print(f'dims: dx={mxx-mnx:.2f} dy={mxy-mny:.2f} dz={mxz-mnz:.2f}')
    # Профиль высоты вдоль Z и X.
    for axis, label in ((2, 'Z'), (0, 'X')):
        prof, lo, hi = height_profile(verts, axis)
        print(f'height along {label} ({lo:.1f}..{hi:.1f}): {prof}')
    # Материалы с текстурами.
    mats = defaultdict(int)
    for m, _ in faces:
        mats[m] += 1
    print(f'materials used: {len(mats)}')
    # Треугольники/полигоны.
    poly_counts = defaultdict(int)
    for _, c in faces:
        poly_counts[len(c)] += 1
    print(f'polygon sizes: {dict(poly_counts)}')
    return verts, faces


def analyze_man(path):
    verts, uvs, norms, faces = load_obj(path)
    print('=== man.obj ===')
    print(f'verts={len(verts)} uvs={len(uvs)} norms={len(norms)} faces={len(faces)}')
    mnx, mxx, mny, mxy, mnz, mxz = bbox(verts)
    print(f'bbox x[{mnx:.2f},{mxx:.2f}] y[{mny:.2f},{mxy:.2f}] z[{mnz:.2f},{mxz:.2f}]')
    # Связность: общие ли вершины между частями?
    parent = list(range(len(verts)))

    def find(x):
        while parent[x] != x:
            parent[x] = parent[parent[x]]
            x = parent[x]
        return x

    def union(a, b):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[ra] = rb

    for _, corners in faces:
        vs = [c[0] for c in corners if c[0] >= 0]
        for v in vs[1:]:
            union(vs[0], v)
    comps = defaultdict(set)
    for i in range(len(verts)):
        comps[find(i)].add(i)
    sizes = sorted((len(c) for c in comps.values()), reverse=True)
    print(f'connected components: {len(comps)}, sizes(top10)={sizes[:10]}')
    # Центроиды крупных компонент.
    for root, vs in sorted(comps.items(), key=lambda kv: -len(kv[1]))[:12]:
        cx = sum(verts[v][0] for v in vs) / len(vs)
        cy = sum(verts[v][1] for v in vs) / len(vs)
        cz = sum(verts[v][2] for v in vs) / len(vs)
        print(f'  comp n={len(vs)} centroid=({cx:.2f},{cy:.2f},{cz:.2f})')


if __name__ == '__main__':
    analyze_car('Ford Mustang', os.path.join(M, 'Ford Mustang ', 'model.obj'))
    analyze_car('Dodge Polara', os.path.join(M, 'Dodge polarao 1969 police car', 'model.obj'))
    analyze_car('Nissan Skyline', os.path.join(M, 'Nissan Skyline ER34 326 Power', 'model.obj'))
    analyze_man(os.path.join(ROOT, 'assets', 'characters', 'man.obj'))