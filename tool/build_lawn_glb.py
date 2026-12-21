#!/usr/bin/env python3
"""Газоны (20 дек 2026): два GLB с процедурными мультяшными текстурами.

1. assets/lawn/lawn_slab.glb — плита травы 17.6×0.02×17.6 м (квартал 20 м
   минус бордюр 1.2 м с двух сторон), низ на y=0, UV каждой грани в [0,1]
   (атлас 1024² тайлится вручную рисованием wrap-around), один материал,
   JPEG q88. Ставится ПОСЛЕ тротуара: position.y = sidewalkHeight.
2. assets/lawn/lawn_tuft.glb — 3D-кочка из модели пользователя
   assets/lawn/model.obj (9676 вершин / 3360 граней, белая маска-текстура —
   не годится: flame_3d без альфы, а маска белая). Геометрия OBJ берётся
   как есть: низ опущен на y=0, UV нормализованы в [0,1] (u/umax, v=1−v по
   конвенции OBJ→GLB), гранёные нормали (flat shading — мультяшность),
   doubleSided (тонкие листья), текстура травы 512² (вертикальный градиент
   тёмный низ → светлый верх + полосы). Масштаб — в игре через
   ModelComponent.scale (0.12..0.17).

Стиль: насыщенные плоские цвета без фото-шума (как tool/stylize_cartoon.py:
cel-палитра, тёплые зелёные).

Запуск: venv/bin/python3 tool/build_lawn_glb.py
"""
import json
import os
import struct

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT_DIR = os.path.join(ROOT, 'assets', 'lawn')
SLAB = 17.6   # blockSize 20 − 2×1.2 (бордюр под фонари)
THICK = 0.02


# ---------------------------------------------------------------------------
# Текстуры
# ---------------------------------------------------------------------------
def _wrap_ellipse(dr, cx, cy, rx, ry, color, size):
    """Эллипс с wrap-around по краям (тайлимость)."""
    for dx in (-size, 0, size):
        for dy in (-size, 0, size):
            x, y = cx + dx, cy + dy
            if -rx < x < size + rx and -ry < y < size + ry:
                dr.ellipse([x - rx, y - ry, x + rx, y + ry], fill=color)


def grass_slab_tex(size=1024, seed=5):
    rng = np.random.default_rng(seed)
    img = Image.new('RGB', (size, size), (88, 169, 60))   # база #58A93C
    dr = ImageDraw.Draw(img)
    # крупные цветовые пятна (flat, без градиентов)
    tones = [(76, 154, 51), (102, 184, 74), (116, 196, 85), (82, 161, 56)]
    for _ in range(46):
        c = tones[int(rng.integers(len(tones)))]
        rx = float(rng.integers(40, 150)); ry = rx * float(rng.uniform(0.5, 0.9))
        _wrap_ellipse(dr, float(rng.integers(size)), float(rng.integers(size)),
                      rx, ry, c, size)
    # травинки-штрихи
    for _ in range(2600):
        x = float(rng.integers(size)); y = float(rng.integers(size))
        a = float(rng.uniform(-0.9, 0.9)) - np.pi / 2      # вверх с разбросом
        ln = float(rng.uniform(4, 11))
        x2 = x + np.cos(a) * ln; y2 = y + np.sin(a) * ln
        c = [(63, 138, 44), (131, 206, 99), (168, 221, 127), (95, 178, 66)][int(rng.integers(4))]
        for dx in (-size, 0, size):
            for dy in (-size, 0, size):
                if -20 < x + dx < size + 20 and -20 < y + dy < size + 20:
                    dr.line([x + dx, y + dy, x2 + dx, y2 + dy], fill=c, width=2)
    # редкие цветы
    for _ in range(26):
        x = float(rng.integers(size)); y = float(rng.integers(size))
        c = (255, 250, 235) if rng.random() < 0.6 else (255, 224, 102)
        for dx in (-size, 0, size):
            for dy in (-size, 0, size):
                dr.ellipse([x + dx - 3, y + dy - 3, x + dx + 3, y + dy + 3], fill=c)
                dr.ellipse([x + dx - 1, y + dy - 1, x + dx + 1, y + dy + 1],
                           fill=(232, 163, 60))
    return img


def grass_tuft_tex(size=512, seed=9):
    rng = np.random.default_rng(seed)
    img = Image.new('RGB', (size, size), (70, 145, 52))
    dr = ImageDraw.Draw(img)
    # вертикальный градиент: тёмный низ → светлый верх
    for y in range(size):
        t = y / size
        r = int(52 + 60 * t); g = int(120 + 80 * t); b = int(40 + 40 * t)
        dr.line([(0, y), (size, y)], fill=(r, g, b))
    # полосы-листья (вертикальные штрихи, wrap по x)
    for _ in range(700):
        x = float(rng.integers(size)); y0 = float(rng.integers(int(size * 0.3), size))
        ln = float(rng.uniform(30, 120))
        w = int(rng.integers(1, 4))
        shade = float(rng.uniform(-25, 35))
        base = (70, 145, 52)
        c = tuple(int(np.clip(base[i] + shade, 0, 255)) for i in range(3))
        for dx in (-size, 0, size):
            dr.line([x + dx, y0, x + dx + rng.uniform(-3, 3), y0 - ln], fill=c, width=w)
    # светлые кончики сверху
    for _ in range(300):
        x = float(rng.integers(size)); y = float(rng.uniform(0, size * 0.25))
        dr.line([x, y, x + rng.uniform(-2, 2), y - rng.uniform(6, 16)],
                fill=(150, 214, 110), width=1)
    return img


# ---------------------------------------------------------------------------
# GLB-сборка (минимальная: 1 меш, 1 материал, текстура JPEG)
# ---------------------------------------------------------------------------
class GlbBuf:
    def __init__(self):
        self.chunks = []

    def add(self, data: bytes, target=34962):
        # выравнивание начала чанка по 4 байтам (требование bufferView)
        pad = (4 - sum(len(c) for c in self.chunks) % 4) % 4
        self.chunks.append(b'\0' * pad)
        off = sum(len(c) for c in self.chunks)
        bv = {'buffer': 0, 'byteOffset': off, 'byteLength': len(data), 'target': target}
        self.chunks.append(data)
        return bv

    def blob(self):
        return b''.join(self.chunks)


def glb_from_mesh(name, pos, nrm, uv, idx, img_bytes, mime='image/jpeg',
                  double_sided=False, rough=0.9):
    buf = GlbBuf()
    pos_a = np.asarray(pos, np.float32)
    nrm_a = np.asarray(nrm, np.float32)
    uv_a = np.asarray(uv, np.float32)
    idx_a = np.asarray(idx, np.uint16)
    bvs = []
    bvs.append(buf.add(pos_a.tobytes()))
    bvs.append(buf.add(nrm_a.tobytes()))
    bvs.append(buf.add(uv_a.tobytes()))
    bvs.append(buf.add(idx_a.tobytes(), 34963))
    bv_img = buf.add(img_bytes, 34962)
    bvs.append(bv_img)  # БЕЗ ЭТОГО images[0].bufferView=4 УКАЗЫВАЕТ В ПУСТОТУ
    b = buf.blob()
    mn = pos_a.min(0).tolist(); mx = pos_a.max(0).tolist()
    g = {
        'asset': {'version': '2.0', 'generator': 'build_lawn_glb.py'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'name': name, 'mesh': 0}],
        'meshes': [{'name': name, 'primitives': [{
            'attributes': {'POSITION': 0, 'NORMAL': 1, 'TEXCOORD_0': 2},
            'indices': 3, 'material': 0}]}],
        'materials': [{'name': name, 'doubleSided': double_sided,
                       'pbrMetallicRoughness': {
                           'baseColorTexture': {'index': 0},
                           'metallicFactor': 0.0, 'roughnessFactor': rough}}],
        'textures': [{'sampler': 0, 'source': 0}],
        'samplers': [{'magFilter': 9729, 'minFilter': 9987}],  # flame_3d clamp всё равно
        'images': [{'bufferView': 4, 'mimeType': mime, 'byteLength': len(img_bytes)}],
        'buffers': [{'byteLength': len(b)}],
        'bufferViews': bvs,
        'accessors': [
            {'bufferView': 0, 'componentType': 5126, 'count': len(pos_a), 'type': 'VEC3', 'min': mn, 'max': mx},
            {'bufferView': 1, 'componentType': 5126, 'count': len(nrm_a), 'type': 'VEC3'},
            {'bufferView': 2, 'componentType': 5126, 'count': len(uv_a), 'type': 'VEC2'},
            {'bufferView': 3, 'componentType': 5123, 'count': len(idx_a), 'type': 'SCALAR'},
        ],
    }
    js = json.dumps(g, separators=(',', ':')).encode()
    while len(js) % 4:
        js += b' '
    total = 12 + 8 + len(js) + 8 + len(b)
    return (struct.pack('<III', 0x46546C67, 2, total)
            + struct.pack('<II', len(js), 0x4E4F534A) + js
            + struct.pack('<II', len(b), 0x004E4942) + b)


def build_slab():
    S, H = SLAB, THICK
    h = S / 2
    P = []; N = []; T = []; I = []

    def quad(p0, p1, p2, p3, n, uv):
        b = len(P)
        for p in (p0, p1, p2, p3):
            P.append(p); N.append(n)
        T.extend(uv)
        I.extend([b, b + 1, b + 2, b, b + 2, b + 3])

    u01 = [(0, 0), (1, 0), (1, 1), (0, 1)]
    # верх (+Y), обход CCW сверху
    quad((-h, H, -h), (-h, H, h), (h, H, h), (h, H, -h), (0, 1, 0), u01)
    # борта: +Z, -X, -Z, +X (низ y=0 открыт — его не видно)
    quad((-h, 0, h), (h, 0, h), (h, H, h), (-h, H, h), (0, 0, 1), u01)
    quad((-h, 0, -h), (-h, 0, h), (-h, H, h), (-h, H, -h), (-1, 0, 0), u01)
    quad((h, 0, -h), (-h, 0, -h), (-h, H, -h), (h, H, -h), (0, 0, -1), u01)
    quad((h, 0, h), (h, 0, -h), (h, H, -h), (h, H, h), (1, 0, 0), u01)

    img = grass_slab_tex()
    import io
    ib = io.BytesIO(); img.save(ib, 'JPEG', quality=88)
    data = glb_from_mesh('lawn_slab', P, N, T, I, ib.getvalue(), double_sided=False)
    out = os.path.join(OUT_DIR, 'lawn_slab.glb')
    open(out, 'wb').write(data)
    print(f'{out}: {len(data)//1024} КБ, граней {len(I)//3}, bbox '
          f'{np.asarray(P).max(0).round(2)} / {np.asarray(P).min(0).round(2)}')


def parse_obj(path):
    V = []; VT = []; F = []
    for line in open(path):
        if line.startswith('v '):
            V.append([float(x) for x in line.split()[1:4]])
        elif line.startswith('vt '):
            t = line.split()[1:3]
            VT.append([float(t[0]), float(t[1]) if len(t) > 1 else 0.0])
        elif line.startswith('f '):
            verts = []
            for tok in line.split()[1:]:
                parts = tok.split('/')
                vi = int(parts[0]) - 1
                ti = (int(parts[1]) - 1) if len(parts) > 1 and parts[1] else None
                verts.append((vi, ti))
            F.append(verts)
    return np.array(V), np.array(VT) if VT else None, F


def build_tuft():
    V, VT, F = parse_obj(os.path.join(OUT_DIR, 'model.obj'))
    umax = VT[:, 0].max() if VT is not None else 1.0
    ymin = V[:, 1].min()
    P = []; N = []; T = []; I = []
    for face in F:
        # триангуляция веером
        for k in range(1, len(face) - 1):
            tri = [face[0], face[k], face[k + 1]]
            b = len(P)
            pts = np.array([V[vi] for vi, _ in tri], np.float64)
            pts[:, 1] -= ymin                      # низ на y=0
            e1 = pts[1] - pts[0]; e2 = pts[2] - pts[0]
            n = np.cross(e1, e2)
            ln = np.linalg.norm(n)
            n = n / ln if ln > 1e-12 else np.array([0.0, 1.0, 0.0])
            for p in pts:
                P.append(p.tolist()); N.append(n.tolist())
            for vi, ti in tri:
                if ti is not None and VT is not None:
                    u, v = VT[ti]
                    T.append([u / umax, 1.0 - v])   # нормализация + конвенция v=1−v
                else:
                    T.append([0.5, 0.5])
            I.extend([b, b + 1, b + 2])
    assert len(P) < 65536, f'вершин {len(P)} >= 65536 — нужны Uint32'
    img = grass_tuft_tex()
    import io
    ib = io.BytesIO(); img.save(ib, 'JPEG', quality=88)
    data = glb_from_mesh('lawn_tuft', P, N, T, I, ib.getvalue(), double_sided=True)
    out = os.path.join(OUT_DIR, 'lawn_tuft.glb')
    open(out, 'wb').write(data)
    a = np.asarray(P)
    print(f'{out}: {len(data)//1024} КБ, граней {len(I)//3}, вершин {len(P)}, '
          f'bbox {a.max(0).round(2)} / {a.min(0).round(2)}, umax={umax:.3f}')


if __name__ == '__main__':
    os.makedirs(OUT_DIR, exist_ok=True)
    build_slab()
    build_tuft()
    print('готово')
