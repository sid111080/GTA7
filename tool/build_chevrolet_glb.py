#!/usr/bin/env python3
"""Сборка текстурного GLB для старого Chevrolet (assets/models/chevrolet/).

Источник: chevrolet.obj (группа Material_683 — кузов; плоскостная тень
Plane001 исключается), атлас Tex_1.jpg 2048². Модель в источнике лежит
вдоль X (морда в +X — проверено рендером tool/render_cars_check.py:
views front/back согласованы), поэтому вокруг Y поворачиваем: x' = -z,
z' = x, чтобы морда смотрела в +Z (тот же знак, что у физики игры:
forward = (sin h, cos h)). Длина нормализуется в 4.8 м, низ модели — в y=0.
UV-конвенция та же, что у ВАЗ: OBJ origin снизу -> glTF сверху (v' = 1-v).
Текстуры перекодируются в JPEG q88 (парсер flame_3d грузит оба формата).

Запуск: uv run --with pillow --with numpy python3 tool/build_chevrolet_glb.py
"""
import io
import json
import os
import struct

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'chevrolet')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'chevrolet.glb')

M_BODY = 'Material_683'          # кузов (атлас Tex_1.jpg)
T_BODY = 'Tex_1.jpg'
CAR_LENGTH = 4.8                 # м, полный американский седан 1960-х


def parse_obj(path):
    """verts, uvs, faces=[(vi0,vi1,vi2,ti0,ti1,ti2)] для заданного usemtl."""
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
        elif line.startswith('f '):
            toks = line.split()[1:]
            if len(toks) != 3 or cur != M_BODY:
                continue
            idx = []
            for t in toks:
                p = t.split('/')
                vi = int(p[0]) - 1
                ti = int(p[1]) - 1 if len(p) > 1 and p[1] else 0
                idx.append((vi, ti))
            faces.append(idx)
    return verts, uvs, faces


def main():
    verts, uvs, faces = parse_obj(os.path.join(DIR, 'chevrolet.obj'))
    used = sorted({vi for f in faces for vi, _ in f})
    # Поворот вокруг Y: морда +X -> +Z.  rx=-z, ry=y, rz=x.
    R = np.array([(-np.array(v)[2], np.array(v)[1], np.array(v)[0])
                  for v in verts])
    P = R[used]
    xmin, ymin, zmin = P.min(axis=0)
    xmax, _, zmax = P.max(axis=0)
    S = CAR_LENGTH / (zmax - zmin)
    cx, cz = (xmin + xmax) / 2, (zmin + zmax) / 2
    print('bounds rx[%.2f,%.2f] ry[%.2f,%.2f] rz[%.2f,%.2f] S=%.3f'
          % (xmin, xmax, ymin, P[:, 1].max(), zmin, zmax, S))

    def xform(vi):
        x, y, z = R[vi]
        return np.array(((x - cx) * S, (y - ymin) * S, (z - cz) * S))

    # --- меши: плоские нормали по transformed-вершинам --------------------
    pos, nrm, uv, idx = [], [], [], []
    for f in faces:
        a, b, c = (xform(vi) for vi, _ in f)
        n = np.cross(b - a, c - a)
        ln = np.linalg.norm(n)
        n = n / ln if ln > 1e-12 else np.array([0.0, 1.0, 0.0])
        for k, (vi, ti) in enumerate(f):
            pos.append((a, b, c)[k])
            nrm.append(tuple(n))
            u_, v_ = uvs[ti]
            uv.append((u_, 1.0 - v_))  # OBJ origin снизу -> glTF сверху
        base = len(idx)
        idx.extend([base, base + 1, base + 2])
    P_ = np.array(pos, np.float32)
    N_ = np.array(nrm, np.float32)
    U_ = np.array(uv, np.float32)
    I_ = np.array(idx, np.uint32)

    # --- бинарный буфер ---------------------------------------------------
    chunks = []

    def add(arr):
        b = arr.tobytes()
        pad = (4 - len(b) % 4) % 4
        chunks.append(b + b'\0' * pad)
        return len(chunks) - 1

    views, accessors = [], []

    def acc(arr, ctype, atype, minmax=False):
        bv = add(arr)
        a = {'bufferView': bv, 'componentType': ctype, 'count': len(arr),
             'type': atype}
        if minmax:
            a['min'] = arr.min(axis=0).tolist()
            a['max'] = arr.max(axis=0).tolist()
        accessors.append(a)
        return len(accessors) - 1

    ap = acc(P_, 5126, 'VEC3', minmax=True)
    an = acc(N_, 5126, 'VEC3')
    au = acc(U_, 5126, 'VEC2')
    ai = acc(I_, 5125, 'SCALAR')
    prim = {'attributes': {'POSITION': ap, 'NORMAL': an,
                           'TEXCOORD_0': au},
            'indices': ai, 'material': 0}

    # --- текстура: JPEG q88 ------------------------------------------------
    im = Image.open(os.path.join(DIR, T_BODY)).convert('RGB')
    buf = io.BytesIO()
    im.save(buf, format='JPEG', quality=88)
    bv = add(np.frombuffer(buf.getvalue(), np.uint8))
    images = [{'bufferView': bv, 'mimeType': 'image/jpeg'}]

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_chevrolet_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'chevrolet'}],
        'meshes': [{'name': 'chevrolet', 'primitives': [prim]}],
        'materials': [
            {'name': 'body', 'doubleSided': True,
             'pbrMetallicRoughness': {
                 'baseColorFactor': [1, 1, 1, 1],
                 'metallicFactor': 0.0, 'roughnessFactor': 0.6,
                 'baseColorTexture': {'index': 0}}},
        ],
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
        'images': images,
        'textures': [{'sampler': 0, 'source': 0}],
        'samplers': [{'magFilter': 9729, 'minFilter': 9729,
                      'wrapS': 10497, 'wrapT': 10497}],
    }

    js = json.dumps(gltf, separators=(',', ':')).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    total = 12 + 8 + len(js) + 8 + len(buffer)
    with open(OUT, 'wb') as fh:
        fh.write(struct.pack('<III', 0x46546C67, 2, total))
        fh.write(struct.pack('<II', len(js), 0x4E4F534A))
        fh.write(js)
        fh.write(struct.pack('<II', len(buffer), 0x004E4942))
        fh.write(buffer)
    print('-> %s (%.1f MB), %d faces' % (OUT, os.path.getsize(OUT) / 1e6,
                                         len(faces)))


if __name__ == '__main__':
    main()
