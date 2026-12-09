#!/usr/bin/env python3
"""Оффлайн-рендер головы персонажа для проверки ориентации текстур.

Рисует передний вид (камера смотрит с +Z на -Z, персонаж смотрит в +Z)
материал головы с Z-буфером, сэмплируя текстуру по UV. Позволяет определить,
правильно ли ориентированы UV: у корректно ориентированной головы волосы
(тёмные пиксели) должны быть СВЕРХУ, а не снизу.

Запуск:
  python3 tool/render_check.py eva   # без доп. флипа
  python3 tool/render_check.py eva --flip
"""
import os
import struct
import sys
import zlib

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from process_traffic_models import png_decode  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CHAR = os.path.join(ROOT, 'assets', 'characters')


def load_obj(path):
    verts, vts = [], []
    faces = []  # (mat, [(vi, ti) x3])
    cur = None
    for line in open(path, errors='ignore'):
        if line.startswith('v '):
            q = line.split()
            verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('vt '):
            q = line.split()
            vts.append((float(q[1]), float(q[2])))
        elif line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            corners = []
            for tok in line.split()[1:]:
                p = tok.split('/')
                corners.append((int(p[0]) - 1,
                                int(p[1]) - 1 if len(p) > 1 and p[1] else -1))
            if len(corners) == 3:
                faces.append((cur, corners))
    return verts, vts, faces


def write_png(path, w, h, rgb_rows):
    """rgb_rows: список байтовых строк (w*3)."""
    def chunk(typ, data):
        c = struct.pack('>I', len(data)) + typ + data
        return c + struct.pack('>I', zlib.crc32(typ + data) & 0xFFFFFFFF)

    raw = b''.join(b'\x00' + row for row in rgb_rows)
    png = (b'\x89PNG\r\n\x1a\n'
           + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 2, 0, 0, 0))
           + chunk(b'IDAT', zlib.compress(raw, 6))
           + chunk(b'IEND', b''))
    open(path, 'wb').write(png)


def render(name, mat_filter, flip, out_path, y_min=None):
    verts, vts, faces = load_obj(os.path.join(CHAR, f'{name}.obj'))
    # Текстура материала.
    tex_path = None
    for m, _ in faces:
        if m == mat_filter:
            # Имя материала содержит имя текстуры: mat_N-<file>.
            tex_name = m.split('-', 1)[1] if '-' in m else None
            if tex_name:
                tex_path = os.path.join(CHAR, f'{name}_{tex_name}')
            break
    if not tex_path or not os.path.exists(tex_path):
        print(f'нет текстуры для {mat_filter}')
        return
    # Конвертация jpg -> png через sips, если нужно.
    if tex_path.lower().endswith(('.jpg', '.jpeg')):
        import subprocess
        import tempfile
        tmp = tempfile.NamedTemporaryFile(suffix='.png', delete=False)
        tmp.close()
        subprocess.run(['sips', '-s', 'format', 'png', tex_path, '--out',
                        tmp.name], check=True, capture_output=True)
        tw, th, tch, trows = png_decode(tmp.name)
        os.unlink(tmp.name)
    else:
        tw, th, tch, trows = png_decode(tex_path)

    # Отбор граней материала (и только голова, если y_min).
    sel = []
    for m, corners in faces:
        if m != mat_filter:
            continue
        ys = [verts[vi][1] for vi, _ in corners if vi >= 0]
        if y_min is not None and max(ys) < y_min:
            continue
        sel.append(corners)

    # Границы для проекции.
    head_vs = [verts[vi] for c in sel for vi, _ in c if vi >= 0]
    if not head_vs:
        print('нет граней')
        return
    xs = [p[0] for p in head_vs]
    ys = [p[1] for p in head_vs]
    zs = [p[2] for p in head_vs]
    x0, x1 = min(xs), max(xs)
    y0, y1 = min(ys), max(ys)

    W, H = 256, 256
    # Z-буфер и цветовой буфер.
    zbuf = [[-1e9] * W for _ in range(H)]
    cbuf = [[(20, 20, 30)] * W for _ in range(H)]

    def sample_tex(u, v):
        if flip:
            v = 1.0 - v
        u = u - int(u // 1) if u >= 0 else u  # fract
        tx = min(tw - 1, max(0, int(u * tw)))
        ty = min(th - 1, max(0, int(v * th)))
        row = trows[ty]
        return row[tx * tch], row[tx * tch + 1], row[tx * tch + 2]

    for corners in sel:
        # Проекция: экран x = мир x, экран y (вниз) = -мир y.
        pts = []
        for vi, ti in corners:
            x, y, z = verts[vi]
            sx = (x - x0) / (x1 - x0 + 1e-9) * (W - 1)
            sy = (1 - (y - y0) / (y1 - y0 + 1e-9)) * (H - 1)
            u, v = vts[ti] if ti >= 0 else (0.5, 0.5)
            pts.append((sx, sy, z, u, v))
        # Orintation для rasterization (порядок вершин).
        (ax, ay, az, au, av) = pts[0]
        (bx, by, bz, bu, bv) = pts[1]
        (cx, cy, cz, cu, cv) = pts[2]
        area = (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
        if abs(area) < 1e-9:
            continue
        min_x = max(0, int(min(ax, bx, cx)))
        max_x = min(W - 1, int(max(ax, bx, cx)) + 1)
        min_y = max(0, int(min(ay, by, cy)))
        max_y = min(H - 1, int(max(ay, by, cy)) + 1)
        for py in range(min_y, max_y + 1):
            for px in range(min_x, max_x + 1):
                # Барифоординические координаты.
                w0 = ((bx - ax) * (py - ay) - (by - ay) * (px - ax)) / area
                w1 = ((px - ax) * (cy - ay) - (py - ay) * (cx - ax)) / area
                w2 = 1 - w0 - w1
                if w0 < 0 or w1 < 0 or w2 < 0:
                    continue
                z = w0 * az + w1 * bz + w2 * cz
                if z <= zbuf[py][px]:
                    continue
                zbuf[py][px] = z
                u = w0 * au + w1 * bu + w2 * cu
                v = w0 * av + w1 * bv + w2 * cv
                cbuf[py][px] = sample_tex(u, v)

    # Вывод PNG + вертикальный профиль тёмных пикселей.
    rows = []
    for py in range(H):
        row = bytearray()
        for px in range(W):
            r, g, b = cbuf[py][px]
            row += bytes((r, g, b))
        rows.append(bytes(row))
    write_png(out_path, W, H, rows)

    # Профиль: доля тёмных пикселей по строкам (сверху вниз).
    print(f'{name} flip={flip} -> {out_path}')
    print('  вертикальный профиль тёмных пикселей (сверху вниз):')
    for i in range(0, H, H // 8):
        n = tot = 0
        for py in range(i, min(i + H // 8, H)):
            for px in range(0, W, 2):
                r, g, b = cbuf[py][px]
                tot += 1
                if (r + g + b) / 3 < 70:
                    n += 1
        frac = n / tot if tot else 0
        print(f'    строки {i:3d}-{i + H // 8:3d}: {frac * 100:5.1f}% '
              f'{"#" * int(frac * 50)}')


if __name__ == '__main__':
    name = sys.argv[1] if len(sys.argv) > 1 else 'eva'
    flip = '--flip' in sys.argv
    mat = {'eva': 'mat_2-Tex_0650_0.jpg',
           'man': 'mat_0-T_CH_MNPCLondonersGangSoldier1_cm.jpg'}[name]
    render(name, mat, flip, f'/tmp/render_{name}{"_flip" if flip else ""}.png',
           y_min=1.3)