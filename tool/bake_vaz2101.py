#!/usr/bin/env python3
"""Запекает VAZ-2101 (assets/models/VAZ_2101/model.obj) в цвета граней.

Источник содержит ДВЕ копии кузова: «vazold» (зелёная, x>0, материал
4566d910...) и «vaznew» (синяя, x<0, материал 3c646759...). Берём синюю
копию + её стёкла (материал e68dfab0, без map_Kd — цвет сэмплируем из
текстуры старого стекла 3dfcf7c5, UV-раскладка у копий общая).

Нормализация (как UAZ/полиция): морда в источнике смотрит в +Z (проверено
офлайн-рендером: ROUND-фары и решётка на +Z-конце), низ y -> 0, длина 4.0 м.
Цвета граней — средний сэмпл UV в текстуре, квантование палитрой 256
(per-текстура), Kd в линейном пространстве (шейдер flame_3d применяет
pow(c, 1/2.2) на выходе).

Запуск: uv run --with pillow --with numpy python3 tool/bake_vaz2101.py
"""
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'VAZ_2101')
OUT_OBJ = os.path.join(ROOT, 'assets', 'models', 'traffic', 'vaz2101_baked.obj')
OUT_MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'vaz2101_baked.mtl')

M_BODY = '3c646759-4600-44e6-9399-246b50868c66'   # синий кузов (vaznew)
M_GLASS = 'e68dfab0-0fb3-4884-9a1a-60ce62c89ae1'  # стёкла (vaznew, без текстуры)
M_GLASS_TEX = '3dfcf7c5-153a-4804-9edc-151ed4069612'  # текстура стекла (vazold)

CAR_LENGTH = 4.0  # м, габаритная длина ВАЗ-2101


def parse_obj(path):
    verts = []
    uvs = []
    faces = []  # (vi, ti, mat)
    cur = None
    for line in open(path):
        if line.startswith('v '):
            q = line.split()
            verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('vt '):
            q = line.split()
            uvs.append((float(q[1]), float(q[2])))
        elif line.startswith('usemtl'):
            cur = line.split(' ', 1)[1].strip()
        elif line.startswith('f ') and cur:
            vi, ti = [], []
            for t in line.split()[1:4]:
                p = t.split('/')
                vi.append(int(p[0]) - 1)
                ti.append(int(p[1]) - 1 if len(p) > 1 and p[1] else 0)
            faces.append((vi, ti, cur))
    return verts, uvs, faces


def load_tex(mat_name):
    p = os.path.join(DIR, mat_name + '.png')
    if not os.path.exists(p):
        return None
    im = Image.open(p).convert('RGB')
    return (np.asarray(im), im.size)


def sample(tex, u, v):
    """Средний цвет по трём UV вершины грани (усреднение 3x3 для шума).

    ВНИМАНИЕ: у этого OBJ V не перевёрнут (origin UV сверху, как в
    DirectX-конвенции экспорта) — строка пикселя = v * (H-1) БЕЗ (1 - v).
    Проверено: без flip 36.7% «синеватых» сэмплов кузова против 13.6% с
    flip (flip давал серую кашу вместо голубого кузова).
    """
    im, (W, H) = tex
    rs = gs = bs = 0.0
    n = 0
    for uu, vv in ((u, v),):
        x = min(W - 1, max(0, int(uu * W)))
        y = min(H - 1, max(0, int(vv * (H - 1))))
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                r, g, b = im[min(H - 1, max(0, y + dy)),
                             min(W - 1, max(0, x + dx))]
                rs += r; gs += g; bs += b; n += 1
    return (rs / n, gs / n, bs / n)


def build_palette(colors, n):
    """Палитра mediancut из цветов граней (PIL-квантование изображения)."""
    # PIL трактует 2D-массив как grayscale (mode L)! Нужен 3D-массив
    # (1, N, 3) — одна строка из N RGB-пикселей, тогда mode = RGB.
    arr = np.stack(colors, axis=1).astype(np.uint8)  # 3 x N
    im = Image.fromarray(np.ascontiguousarray(arr.T.reshape(1, -1, 3)))
    q = im.quantize(colors=n, method=Image.MEDIANCUT)
    pal = q.getpalette()[: 3 * n]
    return np.array(pal, dtype=np.float32).reshape(-1, 3)


def main():
    verts, uvs, faces = parse_obj(os.path.join(DIR, 'model.obj'))
    tex_body = load_tex(M_BODY)
    tex_glass = load_tex(M_GLASS_TEX)

    keep = [(vi, ti, m) for vi, ti, m in faces if m in (M_BODY, M_GLASS)]
    print('kept faces:', len(keep))

    # Границы по оставляемым вершинам (синяя копия: x<0).
    used = sorted({i for vi, _, _ in keep for i in vi})
    P = np.array([verts[i] for i in used])
    xmin, ymin, zmin = P.min(axis=0)
    xmax, _, zmax = P.max(axis=0)
    S = CAR_LENGTH / (zmax - zmin)
    cx = (xmin + xmax) / 2
    print('bounds x[%.1f,%.1f] y[%.1f,%.1f] z[%.1f,%.1f] S=%.5f'
          % (xmin, xmax, ymin, P[:, 1].max(), zmin, zmax, S))

    # Средние цвета граней по текстуре.
    cols = []
    for vi, ti, m in keep:
        u = sum(uvs[t][0] for t in ti) / len(ti)
        v = sum(uvs[t][1] for t in ti) / len(ti)
        tex = tex_body if m == M_BODY else (tex_glass or tex_body)
        r, g, b = sample(tex, u, v)
        cols.append((r, g, b))
    cols = np.array(cols)

    # Квантование: кузов — 256, стёкла — 32 (однородные).
    body_idx = [i for i, (_, _, m) in enumerate(keep) if m == M_BODY]
    glass_idx = [i for i, (_, _, m) in enumerate(keep) if m == M_GLASS]
    pal_body = build_palette(cols[body_idx], 256)
    pal_glass = build_palette(cols[glass_idx], 32)

    def nearest(pal, c):
        d = ((pal - c) ** 2).sum(axis=1)
        return pal[int(d.argmin())]

    q_cols = np.zeros_like(cols)
    for i in body_idx:
        q_cols[i] = nearest(pal_body, cols[i])
    for i in glass_idx:
        q_cols[i] = nearest(pal_glass, cols[i])

    # Группировка граней по цвету.
    groups = {}
    order = []
    for (vi, ti, m), c in zip(keep, q_cols):
        r, g, b = (int(round(x)) for x in c)
        name = 'mat_%03d_%03d_%03d' % (r, g, b)
        if name not in groups:
            groups[name] = []
            order.append(name)
        groups[name].append(vi)

    # Запись OBJ (морда +Z: z без инверсии; x центрируем; низ на 0).
    vid = {}
    out_v = []
    with open(OUT_OBJ, 'w') as fh:
        fh.write('mtllib vaz2101_baked.mtl\no vaz2101\n')
        for i in used:
            x, y, z = verts[i]
            out_v.append(((x - cx) * S, (y - ymin) * S, z * S))
        for (x, y, z) in out_v:
            fh.write('v %.5f %.5f %.5f\n' % (x, y, z))
        remap = {old: new for new, old in enumerate(used)}
        for name in order:
            fh.write('usemtl %s\n' % name)
            for vi in groups[name]:
                a, b, c = (remap[i] + 1 for i in vi)
                fh.write('f %d %d %d\n' % (a, b, c))
    with open(OUT_MTL, 'w') as fh:
        for name in order:
            r, g, b = (int(name.split('_')[i]) for i in (1, 2, 3))
            fh.write('newmtl %s\nKd %.4f %.4f %.4f\n'
                     % (name, (r / 255) ** 2.2, (g / 255) ** 2.2,
                        (b / 255) ** 2.2))
    print('-> %s: %d граней, %d материалов, %d вершин'
          % (OUT_OBJ, len(keep), len(order), len(out_v)))


if __name__ == '__main__':
    main()
