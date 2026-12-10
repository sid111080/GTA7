#!/usr/bin/env python3
"""Сборка каталожного Ford Mustang (assets/models/Ford Mustang/) в traffic/mustang.obj.

Сцена источника — glTF-экспорт на ~722k граней с interior-узлами, распахнутыми
дверями и антенной. Берём только ВНЕШНИЙ кузов (ноды-панели), масштабируем
в метры (колесо ~0.66 м), ставим низ на землю, морда в +Z. Окраска по фото
игрока: чёрный кузов, тёмные стёкла, белые полосы (боксы) по бортам/крыше/капоту.
Колёса не берём — в игре их добавляет Car (ownWheels: false).
"""
import os
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.join(ROOT, 'tool'))
from process_traffic_models import load_obj  # noqa: E402

SRC = os.path.join(ROOT, 'assets', 'models', 'Ford Mustang ')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic')

# Ноды внешнего кузова (по bbox-анализу tool/analyze_ford2.py).
BODY = {12, 34, 16, 236, 218, 4, 80, 272, 136, 204, 40, 38, 178, 36, 8, 48,
        174, 322, 92, 22, 24, 26, 18, 166, 284, 290, 2, 162, 172, 190, 300,
        288, 196, 302, 50, 164, 198, 200, 320, 318, 316, 264, 90, 32, 10,
        78, 76, 82, 116, 60, 134, 58, 192, 298, 238, 248, 206, 240, 246,
        292, 294, 104, 106, 110, 254, 234, 6, 274, 84, 132, 194, 304}
GLASS = {68, 72, 70, 260, 66, 118, 52, 296, 74, 28, 30, 20, 182, 98, 268,
         96, 186, 262, 112, 188, 214, 258, 270, 180, 184, 62, 114, 216,
         54, 266, 210}
HOOD = {42, 212, 14}
# Исключены явно: 256/168/170/46/202 (interior/плоские slab'ы), 56/64 (антенна),
# 326/330/334/338 и т.п. (колёса — добавляет игра), 142/148/150/160 (колпаки).

SCALE = 0.137  # м на единицу источника (колесо 4.71 ед. ≈ 0.65 м)


def main():
    verts, normals, faces = load_obj(os.path.join(SRC, 'model.obj'))
    keep = BODY | GLASS | HOOD
    sel = [(m, vs, vns, o) for (m, vs, vns, o) in faces
           if o and o.startswith('_gltfNode_')
           and int(o.replace('_gltfNode_', '')) in keep]
    keep_v = sorted({i for (_m, vs, _v, _o) in sel for i in vs})
    remap = {old: new for new, old in enumerate(keep_v)}
    tv = [(verts[i][0] * SCALE, verts[i][1] * SCALE, verts[i][2] * SCALE)
          for i in keep_v]
    mny = min(p[1] for p in tv)
    tv = [(x, y - mny, z) for (x, y, z) in tv]

    def role(obj):
        return 'glass' if int(obj.replace('_gltfNode_', '')) in GLASS else 'body'

    lines = ['mtllib mustang.mtl']
    by_mat = {'body': [], 'glass': [], 'white': []}
    for (m, vs, vns, o) in sel:
        if len(vs) != 3:
            continue  # квады/ниги — пропускаем (как в process_traffic_models)
        by_mat[role(o)].append(([remap[i] for i in vs],
                                [vns[k] for k in range(3)]))

    # Белые полосы по фото (GT500CR-ливрея): борта, крыша, капот.
    def box(mat, cx, cy, cz, w, h, d):
        base = len(tv)
        for sy in (-1, 1):
            for sz in (-1, 1):
                for sx in (-1, 1):
                    tv.append((cx + sx * w / 2, cy + sy * h / 2, cz + sz * d / 2))
        # 8 вершин: индексы 0..7 = (sy,sz,sx) в порядке циклов ниже.
        idx = {}
        k = 0
        for sy in (-1, 1):
            for sz in (-1, 1):
                for sx in (-1, 1):
                    idx[(sy, sz, sx)] = base + k
                    k += 1
        normals.append((0, 1, 0))
        vn_top = len(normals) - 1
        # Квады (верх, низ, +x, -x, +z, -z):
        faces_q = [
            [idx[(1, -1, -1)], idx[(1, -1, 1)], idx[(1, 1, 1)], idx[(1, 1, -1)]],
            [idx[(-1, -1, -1)], idx[(-1, 1, -1)], idx[(-1, 1, 1)], idx[(-1, -1, 1)]],
            [idx[(-1, -1, 1)], idx[(1, -1, 1)], idx[(1, 1, 1)], idx[(-1, 1, 1)]],
            [idx[(-1, -1, -1)], idx[(-1, 1, -1)], idx[(1, 1, -1)], idx[(1, -1, -1)]],
            [idx[(-1, 1, -1)], idx[(1, 1, -1)], idx[(1, 1, 1)], idx[(-1, 1, 1)]],
            [idx[(-1, -1, -1)], idx[(1, -1, -1)], idx[(1, -1, 1)], idx[(-1, -1, 1)]],
        ]
        for quad in faces_q:
            a, b, c, d = quad
            by_mat[mat].append(([a, b, c], [vn_top, vn_top, vn_top]))
            by_mat[mat].append(([a, c, d], [vn_top, vn_top, vn_top]))

    box('white', 0.905, 0.62, 0.3, 0.02, 0.07, 2.2)    # борт правый
    box('white', -0.905, 0.62, 0.3, 0.02, 0.07, 2.2)   # борт левый
    # Полосы по крыше/капоту убраны: каталожные панели искривлены, боксы
    # висели бы над поверхностью. Оставлены бортовые полосы (как на фото).

    for (x, y, z) in tv:
        lines.append(f'v {x:.5f} {y:.5f} {z:.5f}')
    for (nx, ny, nz) in normals:
        lines.append(f'vn {nx:.4f} {ny:.4f} {nz:.4f}')
    with open(os.path.join(OUT, 'mustang.obj'), 'w') as fo:
        fo.write('\n'.join(lines) + '\n')
        for mat in ('body', 'glass', 'white'):
            fo.write(f'usemtl {mat}\n')
            for vs, vns in by_mat[mat]:
                fo.write('f ' + ' '.join(f'{vs[k] + 1}//{vns[k] + 1}'
                                         for k in range(3)) + '\n')
    mtl = ('newmtl body\nKd 0.004 0.004 0.005\n'
           'newmtl glass\nKd 0.007 0.016 0.032\n'
           'newmtl white\nKd 0.85 0.85 0.85\n')
    with open(os.path.join(OUT, 'mustang.mtl'), 'w') as fm:
        fm.write(mtl)
    print(f'mustang: faces={sum(len(v) for v in by_mat.values())} verts={len(tv)}')


if __name__ == '__main__':
    main()
