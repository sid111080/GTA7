#!/usr/bin/env python3
"""Пересобирает Ford Mustang для игры из каталожной модели.

Источник: `assets/models/Ford Mustang /model.obj` (451k вершин, 722k граней,
112 МБ) — тяжело для игры, поэтому каждый материал декацимируется pymeshlab
(QEM) до суммарно ~80k граней, а модель нормализуется в игровые координаты
(длина 4.84 м по Z, ширина по X, низ на Y=0, морда +Z — красные задние
фары в источнике на -Z).

Цвета сохраняются как есть («цвета такие же, без всяких скинов»): model.mtl
копируется с вырезанными строками map_Kd (текстурные материалы откатываются
на Kd — белый).

Запуск:  uv run --python 3.13 --with pymeshlab python3 tool/process_mustang.py
Результат: assets/models/traffic/mustang2.obj + mustang2.mtl
"""
import os
import shutil

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'assets', 'models', 'Ford Mustang ', 'model.obj')
SRC_MTL = os.path.join(ROOT, 'assets', 'models', 'Ford Mustang ', 'model.mtl')
OUT_OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'mustang2.obj')
OUT_MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'mustang2.mtl')
TMP = os.path.join(ROOT, 'tool', 'tmp_mustang')

S = 2.42 / 17.70          # метров на единицу источника (длина 4.84 м)
Y_SHIFT = 5.40            # низ источника (нижняя точка шин) -> Y=0


def read_obj(path):
    pos = []
    mats = {}   # материал -> list[(a,b,c)] (0-based индексы вершин)
    order = []
    cur = None
    for line in open(path):
        if line.startswith('v '):
            q = line.split()
            pos.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('usemtl '):
            cur = line.split(' ', 1)[1].strip()
            if cur not in mats:
                mats[cur] = []
                order.append(cur)
        elif line.startswith('f ') and cur:
            idx = [int(t.split('/')[0]) - 1 for t in line.split()[1:4]]
            mats[cur].append(tuple(idx))
    return pos, mats, order


def read_obj_simple(path):
    pos = []
    faces = []
    for line in open(path):
        if line.startswith('v '):
            q = line.split()
            pos.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('f '):
            faces.append(tuple(int(t.split('/')[0]) - 1
                               for t in line.split()[1:4]))
    return pos, faces


def decimate(in_obj, out_obj, face_count):
    import pymeshlab as ml
    ms = ml.MeshSet()
    ms.load_new_mesh(in_obj)
    ms.meshing_decimation_quadric_edge_collapse(targetfacenum=face_count)
    ms.save_current_mesh(out_obj)


def main():
    os.makedirs(TMP, exist_ok=True)
    pos, mats, order = read_obj(SRC)
    print('источник: %d вершин, %d граней, %d материалов'
          % (len(pos), sum(len(v) for v in mats.values()), len(order)))

    g_pos = []          # глобальные вершины (нормализованные)
    g_faces = {}        # материал -> list[(a,b,c)] глобальные индексы
    total = 0
    for mat in order:
        faces = mats[mat]
        budget = max(300, min(24000, int(len(faces) * 0.11)))
        used = sorted({i for f in faces for i in f})
        remap = {v: k for k, v in enumerate(used)}
        tin = os.path.join(TMP, 'in.obj')
        with open(tin, 'w') as fh:
            for i in used:
                fh.write('v %.6f %.6f %.6f\n' % pos[i])
            for a, b, c in faces:
                fh.write('f %d %d %d\n'
                         % (remap[a] + 1, remap[b] + 1, remap[c] + 1))
        tout = os.path.join(TMP, 'out.obj')
        if len(faces) > budget:
            decimate(tin, tout, budget)
            v2, f2 = read_obj_simple(tout)
        else:
            v2 = [pos[i] for i in used]
            f2 = [(remap[a], remap[b], remap[c]) for a, b, c in faces]
        base = len(g_pos)
        g_pos += [(x * S, (y + Y_SHIFT) * S, z * S) for (x, y, z) in v2]
        g_faces[mat] = [(a + base, b + base, c + base)
                        for (a, b, c) in f2]
        total += len(f2)
        print('%-15s %7d -> %6d' % (mat[:13], len(faces), len(f2)))

    # --- Покраска по запросу игрока -------------------------------------
    # 1) Покрышки: материал 8486b4ad (серый 0.2863) — это только колёса
    #    (проверено проекцией сбоку): перекрашиваем в чёрный через MTL.
    # 2) Фары: в круге линзы (спереди, вокруг центра каждой линзы) все
    #   NON-хромированные грани переносим в новый материал headlight_glass
    #    (чисто белый) — линза и reflektor-чашка становятся белыми, а хромы
    #    ободок/решётка остаются хромом.
    TIRE = '8486b4ad-a2bb-4523-a353-03bce0ce8047'
    CHROME = ('b4bee590-f46a-4c6c-939a-88cb9e392ad1',
              'dd0924a1-b072-4c78-950c-f7c6e9033a86')
    LENS = ('7659bd72-5363-4be7-8404-0f0815059f86',
            '26df6678-af44-4e75-ac1b-3e90db7418c3')
    HL = 'headlight_glass'

    def centroid(f):
        a, b, c = f
        return tuple((g_pos[a][k] + g_pos[b][k] + g_pos[c][k]) / 3.0
                     for k in range(3))

    lens_l = lens_r = None
    for m in LENS:
        for f in g_faces.get(m, ()):
            c = centroid(f)
            if c[2] > 1.9:  # только морда
                if c[0] < 0:
                    lens_l = c if lens_l is None else lens_l
                else:
                    lens_r = c if lens_r is None else lens_r
    centers = [c for c in (lens_l, lens_r) if c]
    # уточняем центры средним по всем линзовым граням каждой стороны
    if centers:
        acc = {id(c): [0.0, 0.0, 0] for c in centers}
        for m in LENS:
            for f in g_faces.get(m, ()):
                c = centroid(f)
                if c[2] <= 1.9:
                    continue
                near = min(centers, key=lambda k: (k[0] - c[0]) ** 2
                           + (k[1] - c[1]) ** 2)
                acc[id(near)][0] += c[0]
                acc[id(near)][1] += c[1]
                acc[id(near)][2] += 1
        centers = [(v[0] / v[2], v[1] / v[2], 0) for v in acc.values()
                   if v[2]]
    R2 = 0.15 ** 2
    moved = 0
    for m in list(g_faces):
        if m in CHROME or m == HL:
            continue
        keep, hl = [], []
        for f in g_faces[m]:
            c = centroid(f)
            if c[2] > 1.9 and any((c[0] - k[0]) ** 2 + (c[1] - k[1]) ** 2
                                  < R2 for k in centers):
                hl.append(f)
            else:
                keep.append(f)
        if hl:
            g_faces[m] = keep
            g_faces.setdefault(HL, []).extend(hl)
            moved += len(hl)
    if HL not in order:
        order.append(HL)
    print('фары: %d граней -> %s, центры линз %s'
          % (moved, HL, [(round(c[0], 2), round(c[1], 2)) for c in centers]))

    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib mustang2.mtl\no mustang\n')
        for (x, y, z) in g_pos:
            fh.write('v %.5f %.5f %.5f\n' % (x, y, z))
        for mat in order:
            if mat not in g_faces or not g_faces[mat]:
                continue
            fh.write('usemtl %s\n' % mat)
            for a, b, c in g_faces[mat]:
                fh.write('f %d %d %d\n' % (a + 1, b + 1, c + 1))

    # MTL: цвета как есть, map_Kd-строки убраны («без скинов»);
    # покрышки (8486b4ad) — чёрные, headlight_glass — белый.
    with open(SRC_MTL) as fin, open(OUT_MTL, 'w') as fout:
        cur = None
        for line in fin:
            if line.startswith('newmtl'):
                cur = line.split()[1]
            if line.startswith('map_Kd'):
                continue
            if line.startswith('Kd') and cur == TIRE:
                fout.write('Kd 0.03 0.03 0.03\n')
                continue
            fout.write(line)
        if HL in order:
            fout.write('\nnewmtl %s\nKd 1 1 1\nKe 0.35 0.35 0.35\n'
                       % HL)

    shutil.rmtree(TMP, ignore_errors=True)
    print('-> %s: %d вершин, %d граней' % (OUT_OBJ, len(g_pos), total))
    print('-> %s' % OUT_MTL)


if __name__ == '__main__':
    main()
