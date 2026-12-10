#!/usr/bin/env python3
"""Готовит police_textured.obj/.mtl из каталожной модели
`assets/models/Dodge polarao 1969 police car/model.obj`:

1. Нормализация: в источнике модель повёрнута вокруг Y (~-142°) и опущена
   по Y; аффинное отображение в game-space (x±0.82, y 0..1.28, z±2.07 —
   как traffic/police.obj, морда +Z) выведено регрессией по соответствующим
   вершинам (совпадение y точное, x/z — чистый поворот, ошибка <1e-5).
2. Мигалка-светобара по фото игрока: поперёк крыши — синее стекло, 
   серебристая середина, красное стекло, на тёмном основании с ножками.

Идемпотентно: каждый запуск пересобирает police_textured.* из model.obj
с нуля (исходники не трогаются).

Запуск:  python3 tool/process_police_textured.py
"""
import os
import shutil

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'Dodge polarao 1969 police car')
SRC_OBJ = os.path.join(DIR, 'model.obj')
REF_OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'police.obj')
OUT_OBJ = os.path.join(DIR, 'police_textured.obj')
OUT_MTL = os.path.join(DIR, 'police_textured.mtl')


def box(cx, cy, cz, sx, sy, sz):
    hx, hy, hz = sx / 2, sy / 2, sz / 2
    vs = [
        (cx - hx, cy - hy, cz - hz), (cx + hx, cy - hy, cz - hz),
        (cx + hx, cy - hy, cz + hz), (cx - hx, cy - hy, cz + hz),
        (cx - hx, cy + hy, cz - hz), (cx + hx, cy + hy, cz - hz),
        (cx + hx, cy + hy, cz + hz), (cx - hx, cy + hy, cz + hz),
    ]
    tris = [
        (0, 3, 2), (0, 2, 1),  # низ
        (4, 5, 6), (4, 6, 7),  # верх
        (3, 7, 6), (3, 6, 2),  # перед (+Z)
        (0, 1, 5), (0, 5, 4),  # зад (-Z)
        (1, 2, 6), (1, 6, 5),  # право (+X)
        (0, 4, 7), (0, 7, 3),  # лево (-X)
    ]
    return vs, tris


# Мигалка-светобара: игрок откатил (два варианта не подошли) — полиции
# оставляем каталожный вид без мигалки. Список пуст — скрипт только
# нормализует модель.
LIGHTBAR: list = []

MTL_EXTRA = ''


def main():
    old = []
    new = []
    for line in open(REF_OBJ):
        if line.startswith('v '):
            q = line.split()
            old.append((float(q[1]), float(q[2]), float(q[3])))
    for line in open(SRC_OBJ):
        if line.startswith('v '):
            q = line.split()
            new.append((float(q[1]), float(q[2]), float(q[3])))
    o = np.array(old)
    n = np.array(new)
    assert len(o) == len(n), 'число вершин не совпало'

    # Аффин new_xz = M·old_xz + t; new_y = old_y + sy.
    A = np.column_stack([o[:, 0], o[:, 2], np.ones(len(o))])
    sx, _, _, _ = np.linalg.lstsq(A, n[:, 0], rcond=None)
    sz, _, _, _ = np.linalg.lstsq(A, n[:, 2], rcond=None)
    sy = (n[:, 1] - o[:, 1]).mean()
    M = np.array([[sx[0], sx[1]], [sz[0], sz[1]]])
    Minv = np.linalg.inv(M)
    t = np.array([sx[2], sz[2]])
    old_xz = (n[:, [0, 2]] - t) @ Minv.T
    old_y = n[:, 1] - sy

    src = open(SRC_OBJ).read().split('\n')
    out = []
    vi = 0
    for line in src:
        if line.startswith('v '):
            out.append('v %.5f %.5f %.5f'
                       % (old_xz[vi, 0], old_y[vi], old_xz[vi, 1]))
            vi += 1
        elif line.startswith('mtllib '):
            out.append('mtllib police_textured.mtl')
        else:
            out.append(line)

    # Мигалка: вершины дописываются в конец (индексы граней — со смещением).
    nverts = len(old)
    by_mat = {}
    for mat, cx, cy, cz, sx_, sy_, sz_ in LIGHTBAR:
        vs, tris = box(cx, cy, cz, sx_, sy_, sz_)
        for v in vs:
            out.append('v %.5f %.5f %.5f' % v)
        for a, b, c in tris:
            by_mat.setdefault(mat, []).append(
                'f %d %d %d' % (nverts + a + 1, nverts + b + 1,
                                nverts + c + 1),
            )
        nverts += 8
    for mat, faces in by_mat.items():
        out.append('usemtl ' + mat)
        out += faces
    open(OUT_OBJ, 'w').write('\n'.join(out) + '\n')

    shutil.copy(os.path.join(DIR, 'model.mtl'), OUT_MTL)
    with open(OUT_MTL, 'a') as f:
        f.write(MTL_EXTRA)
    print(f'-> {OUT_OBJ} ({nverts} вершин, '
          f'{len(by_mat)} групп мигалки)')
    print(f'-> {OUT_MTL}')


if __name__ == '__main__':
    main()
