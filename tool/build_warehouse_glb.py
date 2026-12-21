#!/usr/bin/env python3
"""Сборка GLB гаража-склада (assets/garage/warehouse.glb).

Источник: assets/models/Warehouse/UEPOE3KPRUUC6EYDML9T3MY1K.obj — склад
(ангар) с тремя створками ворот на фасаде +z; модель — одна группа/один
материал (TexMap -> texture.jpg), без нормалей.

Что делает скрипт:
  1. режет ВОРТА: треугольники фасада (z > 0.85), целиком лежащие в
     прямоугольниках ТРЁХ проёмов (local x [-1.14,-0.41], [-0.38,0.39],
     [0.42,1.14]; y от пола -0.42 до верха 0.13) — в GLB остаются реальные
     проёмы (три машиноместа), створки в игре свои, распашные (garage.dart);
     узкие gate-полосы по краям (стойки проёмов) остаются — это рама;
  2. масштаб 4.0: габарит ~10×3.3×7.6 м (вдоль фасада 10 м, высота 3.28 м,
     глубина 7.6 м) — в центре площади 46×46 м;
  3. низ модели на y=0 (ymin -0.4114 -> сдвиг +0.4114);
  4. UV уже в [0,1] (клип 0.006..0.995), flip не нужен;
  5. плоские нормали по треугольникам (vn в OBJ нет), corner-split;
  6. texture.jpg -> JPEG q88 (правило пайплайна);
  7. один примитив, индексы Uint16 (19 095 вершин < 65536).

Запуск: venv/bin/python3 tool/build_warehouse_glb.py
"""

import json
import os
import struct

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'assets', 'models', 'Warehouse')
OUT = os.path.join(ROOT, 'assets', 'garage', 'warehouse.glb')
CHECK = os.path.join(ROOT, 'warehouse_check.png')
SCALE = 4.0
YMIN = -0.411376

# Прямоугольники реза (плоскость фасада z~+0.95): ТРИ проёма по числу
# машиномест; y от пола (-0.42) до верха проёма (0.13).
CUTS = [(-1.14, -0.41, -0.42, 0.13),
        (-0.38, 0.39, -0.42, 0.13),
        (0.42, 1.14, -0.42, 0.13)]
CUT_Z = 0.85


def parse():
    V, VT, F = [], [], []
    for line in open(os.path.join(SRC, 'UEPOE3KPRUUC6EYDML9T3MY1K.obj')):
        c = line[:2]
        if c == 'v ':
            V.append([float(x) for x in line.split()[1:4]])
        elif c == 'vt':
            VT.append([float(x) for x in line.split()[1:3]])
        elif line.startswith('f '):
            q = line.split()[1:]
            idx = [int(t.split('/')[0]) - 1 for t in q]
            uv = [int(t.split('/')[1]) - 1 if '/' in t else 0 for t in q]
            for i in range(1, len(idx) - 1):
                F.append((idx[0], idx[i], idx[i + 1], uv[0], uv[i], uv[i + 1]))
    return np.array(V), np.array(VT), F


def cut(V, faces):
    keep = []
    for (a, b, c, ua, ub, uc) in faces:
        pa, pb, pc = V[a], V[b], V[c]
        if pa[2] > CUT_Z and pb[2] > CUT_Z and pc[2] > CUT_Z:
            cx = (pa[0] + pb[0] + pc[0]) / 3
            cy = (pa[1] + pb[1] + pc[1]) / 3
            if any(x0 <= cx <= x1 and y0 <= cy <= y1 for x0, x1, y0, y1 in CUTS):
                continue  # проём: треугольник фасада вырезан
        keep.append((a, b, c, ua, ub, uc))
    return keep


def main():
    V, VT, faces = parse()
    faces = cut(V, faces)
    print('faces after cut:', len(faces))
    pos = V[:, [0, 2, 1]].copy()  # y-up: модель уже y-up? OBJ y=высота — оставляем
    pos = V.copy()
    pos[:, 1] = (V[:, 1] - YMIN) * SCALE
    pos[:, 0] = V[:, 0] * SCALE
    pos[:, 2] = V[:, 2] * SCALE

    # corner-split: по треугольнику на вершину, плоская нормаль
    n = len(faces)
    positions = np.zeros((n * 3, 3), np.float32)
    normals = np.zeros((n * 3, 3), np.float32)
    uvs = np.zeros((n * 3, 2), np.float32)
    indices = np.zeros((n * 3,), np.uint16)
    for i, (a, b, c, ua, ub, uc) in enumerate(faces):
        pa, pb, pc = pos[a], pos[b], pos[c]
        fn = np.cross(pb - pa, pc - pa)
        ln = np.linalg.norm(fn)
        fn = fn / ln if ln > 1e-12 else np.array([0, 1, 0], np.float32)
        for k, (vi, uv) in enumerate(((a, ua), (b, ub), (c, uc))):
            o = i * 3 + k
            positions[o] = pos[vi]
            normals[o] = fn
            uvs[o] = VT[uv]
            indices[o] = o
    # проверка проёма: ни один выживший треугольник фасада не имеет
    # центроида внутри прямоугольников реза (вершины на кромках допустимы)
    tri = positions.reshape(-1, 3, 3)
    cen = tri.mean(axis=1)
    fac = cen[cen[:, 2] > CUT_Z * SCALE]
    for x0, x1, y0, y1 in CUTS:
        m = (fac[:, 0] > x0 * SCALE) & (fac[:, 0] < x1 * SCALE) & \
            (fac[:, 1] > (y0 - YMIN) * SCALE) & (fac[:, 1] < (y1 - YMIN) * SCALE)
        assert not m.any(), f'cut failed in bay {x0}'
    print('opening check ok; verts', len(positions))

    tex = Image.open(os.path.join(SRC, 'texture.jpg')).convert('RGB')
    import io
    buf = io.BytesIO()
    tex.save(buf, 'JPEG', quality=88)
    img = buf.getvalue()

    binb = positions.tobytes() + normals.tobytes() + uvs.tobytes() + indices.tobytes()
    off = 0
    views = []
    for arr in (positions, normals, uvs, indices):
        views.append({'buffer': 0, 'byteOffset': off, 'byteLength': arr.nbytes})
        off += arr.nbytes
    glb = {
        'asset': {'version': 2.0},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'warehouse'}],
        'meshes': [{'primitives': [{'attributes': {
            'POSITION': 0, 'NORMAL': 1, 'TEXCOORD_0': 2},
            'indices': 3, 'material': 0}]}],
        'materials': [{'name': 'TexMap', 'pbrMetallicRoughness': {
            'baseColorTexture': {'index': 0, 'texCoord': 0},
            'metallicFactor': 0.0, 'roughnessFactor': 0.9}}],
        'textures': [{'sampler': 0, 'source': 0}],
        'samplers': [{'magFilter': 9729, 'minFilter': 9987,
                      'wrapS': 33071, 'wrapT': 33071}],
        'images': [{'bufferView': 4, 'mimeType': 'image/jpeg', 'name': 't'}],
        'accessors': [
            {'bufferView': 0, 'componentType': 5126, 'count': len(positions),
             'type': 'VEC3', 'min': positions.min(0).tolist(),
             'max': positions.max(0).tolist()},
            {'bufferView': 1, 'componentType': 5126, 'count': len(normals),
             'type': 'VEC3'},
            {'bufferView': 2, 'componentType': 5126, 'count': len(uvs),
             'type': 'VEC2'},
            {'bufferView': 3, 'componentType': 5123, 'count': len(indices),
             'type': 'SCALAR'},
        ],
        'buffers': [{'byteLength': off + len(img)}],
        'bufferViews': views + [{'buffer': 0, 'byteOffset': off,
                                 'byteLength': len(img)}],
    }
    js = json.dumps(glb).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(OUT, 'wb') as f:
        f.write(struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(binb) + len(img)))
        f.write(struct.pack('<II', len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack('<II', len(binb) + len(img), 0x004E4942))
        f.write(binb)
        f.write(img)
    print('written', OUT, os.path.getsize(OUT))


if __name__ == '__main__':
    main()
