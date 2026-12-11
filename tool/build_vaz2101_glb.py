#!/usr/bin/env python3
"""Собирает ВАЗ-2101 в GLB с настоящими текстурами (вместо запекания в цвета).

Запечённый per-face OBJ (tool/bake_vaz2101.py) давал лоскутный кузов:
centroid UV большой грани часто попадает в соседний остров атласа.
GLB-пайплайн flame_3d рендерит текстуры точно (как girl.glb/man2.glb).

Источник: assets/models/VAZ_2101/model.obj — берём синюю копию кузова
(материал 3c646759...) и её стёкла (e68dfab0..., UV-раскладка общая с
текстурой старого стекла 3dfcf7c5...). Морда в +Z (как у физики игры).
Нормализация: длина 4.0 м, низ на y=0, x центрирован.

UV: у источника origin снизу (стандартная конвенция OBJ/OpenGL), а glTF
ожидает origin сверху — поэтому V переворачивается (v' = 1 - v). Проверено
офлайн-рендером с текстурированием (tool-скрипт /tmp/vaz_texrender.py):
без фlipа кузов лоскутный, с фlipом — чистый голубой ВАЗ (решётка, фары,
бампер на месте). Per-face сэмплирование centroid UV давало ложный вывод —
решающий тест именно полнотекстурный рендер.

Запуск: uv run --with pillow --with numpy python3 tool/build_vaz2101_glb.py
"""
import io
import json
import os
import struct
import sys

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'VAZ_2101')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'vaz2101.glb')

CAR_LENGTH = 4.0

# Два варианта кузова одной geometry (источник содержит обе копии):
#  * blue  — «vaznew» (кузов 3c646759..., стёкла e68dfab0 без текстуры,
#            цвет стёкол берём из атласа старого стекла 3dfcf7c5);
#  * green — «vazold» (кузов 4566d910..., штатные стёкла 3dfcf7c5 с своей
#            текстурой). Запуск: ... build_vaz2101_glb.py [blue|green]
VARIANTS = {
    'blue': dict(
        body='3c646759-4600-44e6-9399-246b50868c66',
        glass='e68dfab0-0fb3-4884-9a1a-60ce62c89ae1',
        body_tex='3c646759-4600-44e6-9399-246b50868c66.png',
        glass_tex='3dfcf7c5-153a-4804-9edc-151ed4069612.png',
        out='vaz2101.glb',
    ),
    'green': dict(
        body='4566d910-b956-477a-b20c-8d4e09d50172',
        glass='3dfcf7c5-153a-4804-9edc-151ed4069612',
        body_tex='4566d910-b956-477a-b20c-8d4e09d50172.png',
        glass_tex='3dfcf7c5-153a-4804-9edc-151ed4069612.png',
        out='vaz2101_green.glb',
    ),
}

_name = sys.argv[1] if len(sys.argv) > 1 and sys.argv[1] in VARIANTS else 'blue'
_variant = VARIANTS[_name]
M_BODY = _variant['body']
M_GLASS = _variant['glass']
T_BODY = _variant['body_tex']
T_GLASS = _variant['glass_tex']
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', _variant['out'])


def parse_obj(path):
    verts, uvs, faces, cur = [], [], [], None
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


def main():
    verts, uvs, faces = parse_obj(os.path.join(DIR, 'model.obj'))
    keep = [(vi, ti) for vi, ti, m in faces if m in (M_BODY, M_GLASS)]
    body = [(vi, ti) for vi, ti, m in faces if m == M_BODY]
    glass = [(vi, ti) for vi, ti, m in faces if m == M_GLASS]
    print('faces total %d body %d glass %d' % (len(faces), len(body), len(glass)))

    used = sorted({i for vi, _ in keep for i in vi})
    P = np.array([verts[i] for i in used])
    xmin, ymin, zmin = P.min(axis=0)
    xmax, _, zmax = P.max(axis=0)
    S = CAR_LENGTH / (zmax - zmin)
    cx = (xmin + xmax) / 2

    def xform(i):
        x, y, z = verts[i]
        return ((x - cx) * S, (y - ymin) * S, z * S)

    def build(prims):
        pos, nrm, uv, idx = [], [], [], []
        for vi, ti in prims:
            a, b, c = (np.array(xform(i)) for i in vi)
            n = np.cross(b - a, c - a)
            ln = np.linalg.norm(n)
            n = n / ln if ln > 1e-12 else np.array([0.0, 1.0, 0.0])
            for k in range(3):
                pos.append((a, b, c)[k])
                nrm.append(tuple(n))
                u_, v_ = uvs[ti[k]]
                uv.append((u_, 1.0 - v_))  # OBJ origin снизу -> glTF сверху
            base = len(idx)
            idx.extend([base, base + 1, base + 2])
        return (np.array(pos, np.float32), np.array(nrm, np.float32),
                np.array(uv, np.float32), np.array(idx, np.uint32))

    pb, nb, ub, ib = build(body)
    pg, ng, ug, ig = build(glass)

    # --- бинарный буфер ---------------------------------------------------
    chunks = []  # (bytes, target, type)
    def add(arr, target, ctype):
        b = arr.tobytes()
        pad = (4 - len(b) % 4) % 4
        chunks.append(b + b'\0' * pad)
        return len(chunks) - 1

    views, accessors = [], []
    def acc(arr, ctype, atype, minmax=False):
        bv = add(arr, None, ctype)
        a = {'bufferView': bv, 'componentType': ctype, 'count': len(arr),
             'type': atype}
        if minmax:
            a['min'] = arr.min(axis=0).tolist()
            a['max'] = arr.max(axis=0).tolist()
        accessors.append(a)
        return len(accessors) - 1

    for (p, n_, u_, i_) in ((pb, nb, ub, ib), (pg, ng, ug, ig)):
        ap = acc(p, 5126, 'VEC3', minmax=True)
        an = acc(n_, 5126, 'VEC3')
        au = acc(u_, 5126, 'VEC2')
        ai = acc(i_, 5125, 'SCALAR')
        # примитивы ссылаются на первые 4 аксессора каждого блока
        base = len(accessors) - 4
        # сохраняем индексы для mesh
        if (p is pb):
            prim_body = {'attributes': {'POSITION': ap, 'NORMAL': an,
                                        'TEXCOORD_0': au},
                         'indices': ai, 'material': 0}
        else:
            prim_glass = {'attributes': {'POSITION': ap, 'NORMAL': an,
                                         'TEXCOORD_0': au},
                          'indices': ai, 'material': 1}

    # Все текстуры ВАЗ полностью непрозрачны (альфа=255), поэтому перекодируем
    # их в JPEG (quality 88): PNG 4096² весит 5–17 МБ, JPEG — ~1 МБ. Парсер
    # flame_3d декодирует через instantiateImageCodec (PNG и JPEG одинаково).
    images = []
    for fn in (T_BODY, T_GLASS):
        im = Image.open(os.path.join(DIR, fn)).convert('RGB')
        buf = io.BytesIO()
        im.save(buf, format='JPEG', quality=88)
        bv = add(np.frombuffer(buf.getvalue(), np.uint8), None, 5121)
        images.append({'bufferView': bv, 'mimeType': 'image/jpeg'})
    # bufferViews строим ПОСЛЕ всех add() (PNG тоже заняли чанки).
    offs = 0
    bufferViews = []
    for i, c in enumerate(chunks):
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'bake_vaz2101_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'vaz2101'}],
        'meshes': [{'name': 'vaz2101',
                    'primitives': [prim_body, prim_glass]}],
        'materials': [
            {'name': 'body', 'doubleSided': True,
             'pbrMetallicRoughness': {
                 'baseColorFactor': [1, 1, 1, 1],
                 'metallicFactor': 0.0, 'roughnessFactor': 0.65,
                 'baseColorTexture': {'index': 0}}},
            {'name': 'glass', 'doubleSided': True,
             'pbrMetallicRoughness': {
                 'baseColorFactor': [1, 1, 1, 1],
                 'metallicFactor': 0.0, 'roughnessFactor': 0.35,
                 'baseColorTexture': {'index': 1}}},
        ],
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
        'images': images,
        'textures': [{'sampler': 0, 'source': 0}, {'sampler': 0, 'source': 1}],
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
    print('-> %s (%.1f MB), body %d glass %d faces'
          % (OUT, os.path.getsize(OUT) / 1e6, len(body), len(glass)))


if __name__ == '__main__':
    main()
