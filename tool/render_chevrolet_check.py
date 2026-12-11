#!/usr/bin/env python3
"""Проверка UV-ориентации Chevrolet: рендер видов с сэмплированием Tex_1.jpg.

Сетка 2x2: [вид сбоку без флипа | вид сбоку с флипом] /
           [вид спереди без флипа | вид спереди с флипом].
'флип' = v' = 1-v перед сэмплированием (конвенция OBJ с origin снизу,
как у ВАЗ). Какой вариант совпадает с фото 4Z2KB3S0NQ5F9Z28BK32IPFW6.jpg
(зелёный патина-кузов, чёрная виниловая крыша, хром) — та конвенция и есть
правильная для этого OBJ.

Запуск: python3 tool/render_chevrolet_check.py
"""
import os

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'chevrolet')
M = 'Material_683'


def parse_obj(path):
    verts, uvs, faces, cur = [], [], [], None
    for line in open(path):
        if line.startswith('v '):
            q = line.split()
            verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('vt '):
            q = line.split()
            uvs.append((float(q[1]), float(q[2])))
        elif line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('f ') and cur == M:
            idx = []
            for t in line.split()[1:4]:
                p = t.split('/')
                idx.append((int(p[0]) - 1,
                            int(p[1]) - 1 if len(p) > 1 and p[1] else 0))
            faces.append(idx)
    return np.array(verts), np.array(uvs), faces


def render(V, UV, faces, tex, view, flip, W=280, H=280):
    bases = {
        # камера с +Z смотрит на -Z: профиль (длина вдоль X)
        'side': (np.array([1.0, 0, 0]), np.array([0, 1.0, 0]),
                 np.array([0, 0, -1.0])),
        # камера с +X (морда) смотрит на -X
        'front': (np.array([0, 0, -1.0]), np.array([0, 1.0, 0]),
                  np.array([-1.0, 0, 0])),
    }
    right, up, fwd = bases[view]
    used = sorted({vi for f in faces for vi, _ in f})
    P = V[used]
    c = P.mean(axis=0)
    ext = (P.max(axis=0) - P.min(axis=0)).max() * 0.62
    s = min(W, H) / (2 * ext)
    img = np.full((H, W, 3), 24, np.uint8)
    zbuf = np.full((H, W), 1e18)
    th, tw = tex.shape[:2]
    for f in faces:
        pts = []
        for vi, ti in f:
            p = V[vi] - c
            sx = float(p @ right) * s + W / 2
            sy = H / 2 - float(p @ up) * s
            sz = float(p @ fwd)
            u, v = UV[ti]
            if flip:
                v = 1.0 - v
            u %= 1.0
            v %= 1.0
            tx = min(tw - 1, max(0, int(u * tw)))
            ty = min(th - 1, max(0, int(v * th)))
            pts.append((sx, sy, sz, tex[ty, tx]))
        (ax, ay, az, ca), (bx, by, bz, cb), (cx, cy, cz, cc) = pts
        area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if abs(area) < 1e-9:
            continue
        minx = max(int(min(ax, bx, cx)), 0)
        maxx = min(int(max(ax, bx, cx)) + 1, W)
        miny = max(int(min(ay, by, cy)), 0)
        maxy = min(int(max(ay, by, cy)) + 1, H)
        if minx >= maxx or miny >= maxy:
            continue
        xs = np.arange(minx, maxx) + 0.5
        ys = np.arange(miny, maxy) + 0.5
        gx, gy = np.meshgrid(xs, ys)
        w0 = ((by - cy) * (gx - cx) + (cx - bx) * (gy - cy)) / area
        w1 = ((cy - ay) * (gx - cx) + (ax - cx) * (gy - cy)) / area
        w2 = 1 - w0 - w1
        inside = (w0 >= 0) & (w1 >= 0) & (w2 >= 0)
        if not inside.any():
            continue
        z = w0 * az + w1 * bz + w2 * cz
        sub = zbuf[miny:maxy, minx:maxx]
        hit = inside & (z < sub)
        if not hit.any():
            continue
        col = (w0[..., None] * ca + w1[..., None] * cb
               + w2[..., None] * cc).astype(np.uint8)
        region = img[miny:maxy, minx:maxx]
        region[hit] = col[hit]
        sub[hit] = z[hit]
    return img


def main():
    V, UV, faces = parse_obj(os.path.join(DIR, 'chevrolet.obj'))
    tex = np.array(Image.open(os.path.join(DIR, 'Tex_1.jpg')).convert('RGB'))
    print('faces', len(faces), 'tex', tex.shape)
    W = H = 280
    gap = 6
    sheet = np.full((2 * H + gap, 2 * W + gap, 3), 12, np.uint8)
    cells = [
        render(V, UV, faces, tex, 'side', False),
        render(V, UV, faces, tex, 'side', True),
        render(V, UV, faces, tex, 'front', False),
        render(V, UV, faces, tex, 'front', True),
    ]
    for i, im in enumerate(cells):
        r, cc = divmod(i, 2)
        sheet[r * (H + gap):r * (H + gap) + H,
              cc * (W + gap):cc * (W + gap) + W] = im
    out = os.path.join(ROOT, 'chevrolet_uv_check.png')
    Image.fromarray(sheet).save(out)
    print('->', out, '(верх: сбоку без флипа | с флипом; низ: спереди)')


if __name__ == '__main__':
    main()
