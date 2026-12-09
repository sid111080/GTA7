#!/usr/bin/env python3
"""Оффлайн-рендер обработанных моделей машин для проверки.

Рисует 4 ортогональных вида (спереди / сзади / сбоку / сверху) плоскими
цветами материалов с Z-буфером — чтобы визуально проверить ориентацию
(морда/корма), масштаб и читаемость цветов. Текстуры не используются:
парсер flame_3d их тоже не грузит, цвета уже запечены в MTL-и.

Запуск:
  python3 tool/render_cars_check.py police            # все виды
  python3 tool/render_cars_check.py mustang --stride 3  # прореживание
"""
import os
import struct
import sys
import zlib

import numpy as np

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, 'model_check')


def write_png(path, rows):
    def chunk(typ, data):
        return (struct.pack('>I', len(data)) + typ + data +
                struct.pack('>I', zlib.crc32(typ + data) & 0xFFFFFFFF))
    raw = b''.join(b'\x00' + r for r in rows)
    h, w = len(rows), len(rows[0]) // 3
    png = (b'\x89PNG\r\n\x1a\n' +
           chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0)) +
           chunk(b'IDAT', zlib.compress(raw, 6)) + chunk(b'IEND', b''))
    open(path, 'wb').write(png)


def load_model(path):
    verts = []
    norms = []
    faces = []  # (mat, (i0,i1,i2), (n0,n1,n2))
    cur = None
    for line in open(path, errors='ignore'):
        if line.startswith('v ') and line[1] == ' ':
            verts.append(tuple(float(x) for x in line.split()[1:4]))
        elif line.startswith('vn ') and line[1] == ' ':
            norms.append(tuple(float(x) for x in line.split()[1:4]))
        elif line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            toks = line.split()[1:]
            if len(toks) != 3:
                continue
            vi = [int(t.split('/')[0]) - 1 for t in toks]
            ni = []
            for t in toks:
                p = t.split('/')
                ni.append(int(p[2]) - 1 if len(p) > 2 and p[2] else -1)
            faces.append((cur, vi, ni))
    mats = {}
    mtl = path[:-4] + '.mtl'
    if os.path.exists(mtl):
        cur = None
        for line in open(mtl, errors='ignore'):
            if line.startswith('newmtl '):
                cur = line.split(None, 1)[1].strip()
                mats[cur] = (0.7, 0.7, 0.7)
            elif line.startswith('Kd ') and cur:
                q = line.split()
                mats[cur] = (float(q[1]), float(q[2]), float(q[3]))
    return np.array(verts), np.array(norms) if norms else None, faces, mats


def render_view(verts, norms, faces, mats, view, w, h, light):
    # Базис камеры: view -> (right, up, forward) в мировых координатах.
    bases = {
        'front': ((-1, 0, 0), (0, 1, 0), (0, 0, -1)),
        'back': ((1, 0, 0), (0, 1, 0), (0, 0, 1)),
        'side': ((0, 0, 1), (0, 1, 0), (-1, 0, 0)),
        'top': ((1, 0, 0), (0, 0, -1), (0, -1, 0)),
    }
    right, up, fwd = [np.array(v, float) for v in bases[view]]
    img = np.full((h, w, 3), 24, np.uint8)
    zbuf = np.full((h, w), 1e18, np.float32)
    center = verts.mean(axis=0)
    ext = max(verts.max(axis=0) - verts.min(axis=0)) * 0.62
    scale = min(w, h) / (2 * ext)
    ox, oy = w / 2, h / 2
    p = verts - center
    sx = p @ right * scale + ox
    sy = oy - (p @ up) * scale
    sz = p @ fwd
    for mat, vi, ni in faces:
        x0, x1, x2 = sx[vi[0]], sx[vi[1]], sx[vi[2]]
        y0, y1, y2 = sy[vi[0]], sy[vi[1]], sy[vi[2]]
        zx0, zx1, zx2 = sz[vi[0]], sz[vi[1]], sz[vi[2]]
        minx = max(int(min(x0, x1, x2)), 0)
        maxx = min(int(max(x0, x1, x2)) + 1, w)
        miny = max(int(min(y0, y1, y2)), 0)
        maxy = min(int(max(y0, y1, y2)) + 1, h)
        if minx >= maxx or miny >= maxy:
            continue
        # Нормаль грани для затенения.
        n = None
        if norms is not None and all(k >= 0 for k in ni):
            n = norms[ni[0]] + norms[ni[1]] + norms[ni[2]]
        if n is None or not n.any():
            n = np.cross(verts[vi[1]] - verts[vi[0]],
                         verts[vi[2]] - verts[vi[0]])
        n = n / (np.linalg.norm(n) + 1e-12)
        shade = 0.35 + 0.65 * max(0.0, float(n @ light))
        col = np.array(mats.get(mat, (0.7, 0.7, 0.7))) ** (1 / 2.2) * 255
        col = np.clip(col * shade, 0, 255).astype(np.uint8)
        # З-буферное растеризование по bbox.
        xs = np.arange(minx, maxx) + 0.5
        ys = np.arange(miny, maxy) + 0.5
        gx, gy = np.meshgrid(xs, ys)
        d = (y1 - y2) * (x0 - x2) + (x2 - x1) * (y0 - y2)
        if abs(d) < 1e-9:
            continue
        w0 = ((y1 - y2) * (gx - x2) + (x2 - x1) * (gy - y2)) / d
        w1 = ((y2 - y0) * (gx - x2) + (x0 - x2) * (gy - y2)) / d
        w2 = 1 - w0 - w1
        inside = (w0 >= 0) & (w1 >= 0) & (w2 >= 0)
        if not inside.any():
            continue
        z = w0 * zx0 + w1 * zx1 + w2 * zx2
        sub = zbuf[miny:maxy, minx:maxx]
        hit = inside & (z < sub)
        if not hit.any():
            continue
        sub[hit] = z[hit]
        img[miny:maxy, minx:maxx][hit] = col
    return img


def main():
    names = [a for a in sys.argv[1:] if not a.startswith('--')]
    stride = 1
    if '--stride' in sys.argv:
        stride = int(sys.argv[sys.argv.index('--stride') + 1])
    os.makedirs(OUT_DIR, exist_ok=True)
    cell = 300
    gap = 6
    for name in names:
        verts, norms, faces, mats = load_model(
            os.path.join(ROOT, 'assets', 'models', 'traffic',
                         f'{name}.obj'))
        if stride > 1:
            faces = faces[::stride]
        light = np.array([-0.4, 0.8, 0.45])
        light /= np.linalg.norm(light)
        views = ['front', 'back', 'side', 'top']
        imgs = [render_view(verts, norms, faces, mats, v, cell, cell, light)
                for v in views]
        W = cell * 2 + gap
        H = cell * 2 + gap
        sheet = np.full((H, W, 3), 12, np.uint8)
        for i, im in enumerate(imgs):
            r, c = divmod(i, 2)
            sheet[r * (cell + gap):r * (cell + gap) + cell,
                  c * (cell + gap):c * (cell + gap) + cell] = im
        out = os.path.join(OUT_DIR, f'{name}_check.png')
        write_png(out, [row.tobytes() for row in sheet])
        print(f'{name}: faces={len(faces)} -> {out} '
              f'(виды: front|back / side|top)')


if __name__ == '__main__':
    main()
