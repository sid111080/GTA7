#!/usr/bin/env python3
"""Сборка GLB инопланетного растения (assets/Alien_Fantasy_Plant/).

Источник: Alien_Fantasy_Plant.obj — два материала (листья / стебель),
каждый со своей 4096² PNG-текстурой. Путь flame_3d OBJ+map_Kd окрасил
модель в чёрный цвет, поэтому бампим каждый материал в отдельный GLB
(проверенный конвейер кузовов): плоские нормали по обходу, UV как есть,
текстура -> JPEG q88 1024, индексы Uint32 (>65536 вершин).

Запуск: venv/bin/python3 tool/build_plant_glb.py
"""
import io
import json
import os
import struct

import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'assets', 'Alien_Fantasy_Plant')
TEX = {
    '077f8b13-aea8-453d-aa7d-219e3c060a09': ('plant_leaf.glb', 'plant_leaf.jpg'),
    'b9b7d122-e93f-4213-945f-734cad7ccf1c': ('plant_stem.glb', 'plant_stem.jpg'),
}


def parse():
    V, VT, VN = [], [], []
    groups = {k: [] for k in TEX}  # mat -> list of (a,b,c,ua,ub,uc)
    cur = None
    for line in open(os.path.join(SRC, 'Alien_Fantasy_Plant.obj'), errors='ignore'):
        c = line[:2]
        if c == 'v ':
            V.append([float(x) for x in line.split()[1:4]])
        elif c == 'vt':
            VT.append([float(x) for x in line.split()[1:3]])
        elif line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            q = line.split()[1:]
            idx = [int(t.split('/')[0]) - 1 for t in q]
            uv = [int(t.split('/')[1]) - 1 if '/' in t and len(t.split('/')) > 1 and t.split('/')[1] else 0 for t in q]
            for i in range(1, len(idx) - 1):
                if cur in groups:
                    groups[cur].append((idx[0], idx[i], idx[i + 1], uv[0], uv[i], uv[i + 1]))
    return (np.array(V), np.array(VT), {k: v for k, v in groups.items()})


def write_glb(V, VT, faces, out_path, tex_src, tex_name):
    n = len(faces)
    positions = np.zeros((n * 3, 3), np.float32)
    normals = np.zeros((n * 3, 3), np.float32)
    uvs = np.zeros((n * 3, 2), np.float32)
    indices = np.zeros((n * 3,), np.uint32)
    for i, (a, b, c, ua, ub, uc) in enumerate(faces):
        pa, pb, pc = V[a], V[b], V[c]
        fn = np.cross(pb - pa, pc - pa)
        ln = np.linalg.norm(fn)
        fn = fn / ln if ln > 1e-12 else np.array([0, 1, 0], np.float32)
        for k, (vi, uv) in enumerate(((a, ua), (b, ub), (c, uc))):
            o = i * 3 + k
            positions[o] = V[vi]
            normals[o] = fn
            uvs[o] = VT[uv]
            indices[o] = o
    im = Image.open(os.path.join(SRC, tex_src)).convert('RGB')
    im.thumbnail((1024, 1024), Image.LANCZOS)
    buf = io.BytesIO()
    im.save(buf, 'JPEG', quality=88)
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
        'nodes': [{'mesh': 0, 'name': 'plant'}],
        'meshes': [{'primitives': [{'attributes': {
            'POSITION': 0, 'NORMAL': 1, 'TEXCOORD_0': 2},
            'indices': 3, 'material': 0}]}],
        'materials': [{'name': tex_name, 'pbrMetallicRoughness': {
            'baseColorTexture': {'index': 0, 'texCoord': 0},
            'metallicFactor': 0.0, 'roughnessFactor': 0.8}}],
        'textures': [{'sampler': 0, 'source': 0}],
        'samplers': [{'magFilter': 9729, 'minFilter': 9987,
                      'wrapS': 33071, 'wrapT': 33071}],
        'images': [{'bufferView': 4, 'mimeType': 'image/jpeg', 'name': tex_name}],
        'accessors': [
            {'bufferView': 0, 'componentType': 5126, 'count': len(positions),
             'type': 'VEC3', 'min': positions.min(0).tolist(),
             'max': positions.max(0).tolist()},
            {'bufferView': 1, 'componentType': 5126, 'count': len(normals),
             'type': 'VEC3'},
            {'bufferView': 2, 'componentType': 5126, 'count': len(uvs),
             'type': 'VEC2'},
            {'bufferView': 3, 'componentType': 5125, 'count': len(indices),
             'type': 'SCALAR'},
        ],
        'buffers': [{'byteLength': off + len(img)}],
        'bufferViews': views + [{'buffer': 0, 'byteOffset': off,
                                 'byteLength': len(img)}],
    }
    js = json.dumps(glb).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(out_path, 'wb') as f:
        f.write(struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(binb) + len(img)))
        f.write(struct.pack('<II', len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack('<II', len(binb) + len(img), 0x004E4942))
        f.write(binb)
        f.write(img)
    print('written', out_path, os.path.getsize(out_path), 'faces', n)


def main():
    V, VT, groups = parse()
    for mat, (out, tex) in TEX.items():
        write_glb(V, VT, groups[mat], os.path.join(SRC, out), mat + '.png', tex)


if __name__ == '__main__':
    main()
