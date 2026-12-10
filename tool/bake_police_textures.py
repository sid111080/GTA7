#!/usr/bin/env python3
"""Запекает текстуры полиции в цвета граней (как Москвич).

Источник геометрии/UV: police_textured.obj (нормализованная копия
model.obj, tool/process_police_textured.py); текстуры — PNG из model.mtl
(map_Kd). Текс­турный пайплайн flame в игре давал сбой (чёрный кузов),
поэтому каждый цвет грани берётся из её UV в текстуре материала и
квантуется в палитру; Kd пишется в линейном пространстве (шейдер
flame_3d в конце применяет pow(c, 1/2.2)).

Результат: police_baked.obj/.mtl рядом с исходниками; spec переходит на
них (textured=false), PNG-текстуры из бандла больше не нужны.

Запуск: uv run --with pillow --with numpy python3 tool/bake_police_textures.py
"""
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'Dodge polarao 1969 police car')
SRC_OBJ = os.path.join(DIR, 'police_textured.obj')
SRC_MTL = os.path.join(DIR, 'police_textured.mtl')
OUT_OBJ = os.path.join(DIR, 'police_baked.obj')
OUT_MTL = os.path.join(DIR, 'police_baked.mtl')

PALETTE = 192


def main():
    # материал -> PNG-текстура (или None для плоского Kd)
    tex = {}
    kd_plain = {}
    cur = None
    for line in open(SRC_MTL):
        if line.startswith('newmtl'):
            cur = line.split()[1]
        elif line.startswith('map_Kd') and cur:
            tex[cur] = line.split(' ', 1)[1].strip()
        elif line.startswith('Kd') and cur:
            kd_plain[cur] = [float(x) for x in line.split()[1:4]]
    imgs = {}
    for m, f in tex.items():
        im = Image.open(os.path.join(DIR, f)).convert('RGB')
        imgs[m] = (im, im.size, im.load())
    # общая палитра по всем текстурам
    small = []
    for m, (im, size, _) in imgs.items():
        small.append(im.resize((size[0] // 2, size[1] // 2)))
    total_w = max(s.size[0] for s in small)
    montage = Image.new('RGB', (total_w, sum(s.size[1] for s in small)))
    y = 0
    for s in small:
        montage.paste(s, (0, y))
        y += s.size[1]
    q = montage.quantize(colors=PALETTE, method=Image.MEDIANCUT)
    pal = [tuple(q.getpalette()[i * 3:i * 3 + 3]) for i in range(PALETTE)]

    verts = []
    uvs = []
    faces = []   # (vi, ti, mat)
    cur = None
    for line in open(SRC_OBJ):
        if line.startswith('v '):
            q2 = line.split()
            verts.append((float(q2[1]), float(q2[2]), float(q2[3])))
        elif line.startswith('vt '):
            q2 = line.split()
            uvs.append((float(q2[1]), float(q2[2])))
        elif line.startswith('usemtl'):
            cur = line.split(' ', 1)[1].strip()
        elif line.startswith('f ') and cur:
            vi, ti = [], []
            for t in line.split()[1:4]:
                p = t.split('/')
                vi.append(int(p[0]) - 1)
                ti.append(int(p[1]) - 1 if len(p) > 1 and p[1] else 0)
            faces.append((vi, ti, cur))

    groups = {}
    order = []
    plain_used = set()
    for vi, ti, m in faces:
        if m in imgs:
            im, size, px = imgs[m]
            u = sum(uvs[t][0] for t in ti) / 3
            v = sum(uvs[t][1] for t in ti) / 3
            r, g, b = px[min(size[0] - 1, max(0, int(u * size[0]))),
                         min(size[1] - 1, max(0, int((1 - v) * (size[1] - 1))))]
        else:
            r, g, b = [int(round(c * 255)) for c in kd_plain.get(m, (1, 1, 1))]
            plain_used.add(m)
        best = min(range(PALETTE),
                   key=lambda i: (pal[i][0] - r) ** 2
                   + (pal[i][1] - g) ** 2 + (pal[i][2] - b) ** 2)
        name = 'mat_%03d' % best
        if name not in groups:
            groups[name] = []
            order.append(name)
        groups[name].append(vi)

    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib police_baked.mtl\no police\n')
        for (x, y_, z) in verts:
            fh.write('v %.5f %.5f %.5f\n' % (x, y_, z))
        for name in order:
            fh.write('usemtl %s\n' % name)
            for (a, b, c) in groups[name]:
                fh.write('f %d %d %d\n' % (a + 1, b + 1, c + 1))
    with open(OUT_MTL, 'w') as fh:
        for name in order:
            r, g, b = pal[int(name[4:])]
            fh.write('newmtl %s\nKd %.4f %.4f %.4f\n'
                     % (name, (r / 255) ** 2.2, (g / 255) ** 2.2,
                        (b / 255) ** 2.2))
    print('-> %s: %d граней, %d материалов, плоских Kd: %s'
          % (OUT_OBJ, len(faces), len(order), sorted(plain_used)))


if __name__ == '__main__':
    main()
