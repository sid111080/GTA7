#!/usr/bin/env python3
"""Сборка GLB УАЗ-469 (военный) — assets/models/traffic/uaz469.glb.

Источник: assets/models/UAZ_469_Military/UAZ_469_Military.obj — 10 397
треугольников, 5 использованных материалов (mat_5-default-grey без граней):
  mat_0 okna.jpg   512²  — стёкла (в MTL d=0.15 — задумка прозрачности; в
                           GLB непрозрачно → затемняем baseColorFactor);
  mat_1 vnitrek_.jpg 1024² — салон;
  mat_2/3 venek_1.jpg 1024² — кузов (основной);
  mat_4 venek_2.jpg 1024² — кузов (детали).
Все атласы RGB без альфы → JPEG q88 (правило пайплайна). Kd=0.698 у всех —
дефолт экспорта, не используем: factor белый (кроме стёкол).

Габарит источника 1.22×1.30×2.50 юн. (длина沿 Z). TARGET_LEN = 4.05 м —
реальная длина УАЗ-469; scale ≈1.62 → ширина ~1.98 м, высота ~2.11 м.
Низ y=0, центр XZ в нуле. UV в [0,1] (проверено), фliп v (OBJ снизу).
Пайплайн как build_gaz24_glb.py: corner-split+weld, плоские нормали,
чанки ≤20000 граней, сэмплер CLAMP. Морда — по render-чеку (разворот
180° по Y при необходимости: FLIP_Y).

Запуск: venv/bin/python3 tool/build_uaz469_glb.py
"""

import io
import json
import os
import struct
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'UAZ_469_Military')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'uaz469.glb')
CHECK = os.path.join(ROOT, 'uaz469_check.png')
MAX_FACES = 20000
TARGET_LEN = 4.05   # реальная длина УАЗ-469, м (нормализация沿 Z)
FLIP_Y = False      # True — разворот 180° по Y, если морда не в +Z
# Стёкла (mat_0/okna.jpg): в MTL d=0.15 (прозрачные), в GLB непрозрачны —
# затемняем альбедо, чтобы панели читались как тонированное стекло.
GLASS_FACTOR = (0.40, 0.45, 0.50, 1.0)
GLASS_MATS = ('mat_0-okna.jpg',)


def parse_mtl():
    maps, cur = {}, None
    for line in open(os.path.join(DIR, 'FZNXO1SP4BVIS67EOL2SY396D.mtl')):
        if line.startswith('newmtl'):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('map_Kd') and cur:
            maps[cur] = line.split(None, 1)[1].strip()
    return maps


def parse_obj():
    t0 = time.time()
    V, VT = [], []
    mats = {}
    cur = None
    with open(os.path.join(DIR, 'UAZ_469_Military.obj')) as f:
        for line in f:
            c = line[:2]
            if c == 'v ':
                q = line.split()
                V.append((float(q[1]), float(q[2]), float(q[3])))
            elif c == 'vt':
                q = line.split()
                VT.append((float(q[1]), float(q[2])))
            elif line.startswith('usemtl'):
                cur = line.split(None, 1)[1].strip()
            elif c == 'f ' and cur:
                row = []
                for tok in line.split()[1:4]:
                    p = tok.split('/')
                    vi = int(p[0])
                    ti = int(p[1]) if len(p) > 1 and p[1] else 0
                    row.append((vi, ti))
                mats.setdefault(cur, []).append(row)
    V = np.array(V, np.float64)
    VT = np.array(VT, np.float64)
    nv = len(V)
    out = {}
    for name, rows in mats.items():
        n = len(rows)
        F = np.empty((n, 3), np.int64)
        T = np.empty((n, 3), np.int64)
        for i, row in enumerate(rows):
            for k, (vi, ti) in enumerate(row):
                F[i, k] = nv + vi if vi < 0 else vi - 1
                T[i, k] = len(VT) + ti if ti < 0 else ti - 1
        out[name] = (F, T)
    print('parse %.1fs: V=%d VT=%d mats=%d' % (time.time() - t0, nv,
          len(VT), len(out)), flush=True)
    return V, VT, out


def weld_corners(P, UV):
    key = np.concatenate([np.round(P * 1e5), np.round(UV * 1e5)],
                         axis=1).astype(np.int64)
    _, inv = np.unique(key, axis=0, return_inverse=True)
    inv = inv.ravel()
    n = int(inv.max()) + 1
    Vw = np.zeros((n, 3), np.float64)
    Vw[inv] = P
    F = inv.reshape(-1, 3).astype(np.int32)
    UW = np.zeros((n, 2), np.float64)
    UW[inv] = UV
    return Vw, F, UW


def main():
    t0 = time.time()
    maps = parse_mtl()
    V, VT, mats = parse_obj()

    # Нормализация длины沿 Z + FLIP_Y (морда в +Z).
    scale = TARGET_LEN / (V[:, 2].max() - V[:, 2].min())
    V = V * scale
    if FLIP_Y:
        V[:, 0] = -V[:, 0]
        V[:, 2] = -V[:, 2]

    groups = []
    for name, (F, T) in mats.items():
        tex = maps.get(name)
        assert tex is not None, 'материал %s без map_Kd' % name
        Ps = V[F.reshape(-1)]
        UVc = VT[np.clip(T.reshape(-1), 0, len(VT) - 1)].reshape(
            len(F), 3, 2)
        UVc = np.clip(UVc, 0.0, 1.0).reshape(-1, 2)
        Vw, Fw, UW = weld_corners(Ps, UVc)
        factor = GLASS_FACTOR if name in GLASS_MATS else (1.0, 1.0, 1.0, 1.0)
        groups.append(dict(V=Vw, F=Fw, UV=UW, tex=tex, factor=factor,
                           name=name))
        print('  %s: %d faces tex=%s' % (name, len(F), tex), flush=True)

    allV = np.concatenate([g['V'] for g in groups])
    ymin = allV[:, 1].min()
    for g in groups:
        v = g['V']
        g['V'] = np.stack([v[:, 0], v[:, 1] - ymin, v[:, 2]],
                          1).astype(np.float32)
    allV = np.concatenate([g['V'] for g in groups])
    print('габарит %.2f x %.2f x %.2f м (низ y=%.2f -> 0, scale %.3f)' % (
        np.ptp(allV[:, 0]), np.ptp(allV[:, 1]), np.ptp(allV[:, 2]),
        ymin, scale), flush=True)

    for g in groups:
        v, F = g['V'], g['F']
        a, b, c = v[F[:, 0]], v[F[:, 1]], v[F[:, 2]]
        n = np.cross(b - a, c - a)
        ln = np.linalg.norm(n, axis=1, keepdims=True)
        n = np.where(ln > 1e-12, n / np.maximum(ln, 1e-12),
                     np.array([0.0, 1.0, 0.0]))
        g['N'] = n.astype(np.float32)

    write_glb(groups)
    render_check(groups)
    print('done %.1fs' % (time.time() - t0))


def write_glb(groups):
    chunks = []

    def add(arr):
        b = arr.tobytes()
        pad = (4 - len(b) % 4) % 4
        chunks.append(b + b'\0' * pad)
        return len(chunks) - 1

    accessors, materials, images, textures = [], [], [], []

    def acc(arr, ctype, atype, minmax=False):
        bv = add(arr)
        a = {'bufferView': bv, 'componentType': ctype, 'count': len(arr),
             'type': atype}
        if minmax:
            a['min'] = arr.min(axis=0).tolist()
            a['max'] = arr.max(axis=0).tolist()
        accessors.append(a)
        return len(accessors) - 1

    tex_index = {}

    def get_tex(name):
        if name not in tex_index:
            im = Image.open(os.path.join(DIR, name))
            alpha = im.getchannel('A') if im.mode == 'RGBA' else None
            opaque = alpha is None or np.asarray(alpha).min() >= 250
            if opaque:
                im = im.convert('RGB')
                buf = io.BytesIO()
                im.save(buf, format='JPEG', quality=88)
                mime = 'image/jpeg'
            else:
                buf = io.BytesIO()
                im.save(buf, format='PNG')
                mime = 'image/png'
            bv = add(np.frombuffer(buf.getvalue(), np.uint8))
            images.append({'bufferView': bv, 'mimeType': mime})
            textures.append({'sampler': 0, 'source': len(images) - 1})
            tex_index[name] = len(textures) - 1
        return tex_index[name]

    prims = []
    for g in groups:
        v, F, N = g['V'], g['F'], g['N']
        ti = get_tex(g['tex'])
        for start in range(0, len(F), MAX_FACES):
            Fc = F[start:start + MAX_FACES]
            Nc = N[start:start + MAX_FACES]
            P = v[Fc.reshape(-1)]
            Nn = np.repeat(Nc, 3, axis=0)
            ap = acc(P, 5126, 'VEC3', minmax=True)
            an = acc(Nn, 5126, 'VEC3')
            uv = g['UV'][Fc.reshape(-1)].astype(np.float32)
            uv[:, 1] = 1.0 - uv[:, 1]  # OBJ origin снизу -> glTF сверху
            au = acc(uv, 5126, 'VEC2')
            attrs = {'POSITION': ap, 'NORMAL': an, 'TEXCOORD_0': au}
            r, gg, b, aa = g['factor']
            mat = {'name': g['name'],
                   'pbrMetallicRoughness': {
                       'baseColorTexture': {'index': ti},
                       'baseColorFactor': [r, gg, b, aa],
                       'metallicFactor': 0.0, 'roughnessFactor': 0.7}}
            materials.append(mat)
            mi = len(materials) - 1
            idx = acc(np.arange(len(Fc) * 3, dtype=np.uint32), 5125,
                      'SCALAR')
            prims.append({'attributes': attrs, 'indices': idx,
                          'material': mi, 'mode': 4})

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_uaz469_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'uaz469'}],
        'meshes': [{'name': 'uaz469', 'primitives': prims}],
        'materials': materials,
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
        'images': images,
        'textures': textures,
        'samplers': [{'magFilter': 9729, 'minFilter': 9987,
                      'wrapS': 33071, 'wrapT': 33071}],  # CLAMP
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
    print('-> %s (%.2f MB), %d prims, %d faces' % (
        OUT, os.path.getsize(OUT) / 1e6, len(prims),
        sum(len(g['F']) for g in groups)), flush=True)


def render_check(groups):
    W = H = 420
    imgs = []
    views = {'front(+Z)': (0, 0, 1), 'rear(-Z)': (0, 0, -1),
             'side(+X)': (1, 0, 0), 'top(+Y)': (0, 1, 0)}
    allV = np.concatenate([g['V'] for g in groups])
    for name, view in views.items():
        img = Image.new('RGB', (W, H), (30, 30, 30))
        dr = ImageDraw.Draw(img)
        view = np.array(view, np.float64)
        up = (np.array([0, 1, 0.0]) if abs(view[1]) < 0.9
              else np.array([0, 0, -1.0]))
        right = np.cross(up, view)
        right /= np.linalg.norm(right)
        upv = np.cross(view, right)
        upv /= np.linalg.norm(upv)
        kx = 0.42 / (np.abs(allV @ right).max() + 1e-9)
        ky = 0.42 / (np.abs(allV @ upv).max() + 1e-9)
        light = np.array([0.4, 0.8, 0.45])
        light /= np.linalg.norm(light)
        for g in groups:
            v, F, N = g['V'], g['F'], g['N']
            Vx = (v @ right * kx + 0.5) * W
            Vy = (0.5 - v @ upv * ky) * H
            ctr = v[F].mean(1)
            vis = (N @ view) > 0.02
            Fv, dv = F[vis], (ctr @ view)[vis]
            if not len(Fv):
                continue
            shade = np.clip(N[vis] @ light, 0.15, 1.0)
            order = np.argsort(dv)
            if g['tex'] is not None:
                im = Image.open(os.path.join(DIR, g['tex']))
                a = np.asarray(im.convert('RGBA'), np.uint8)
                th, tw = a.shape[:2]
                for i in order:
                    f = Fv[i]
                    u = g['UV'][f, 0].mean()
                    vv = g['UV'][f, 1].mean()
                    px = int(np.clip(u, 0, 0.999) * tw)
                    py = int(np.clip(1 - vv, 0, 0.999) * th)
                    r, gg, b, aa = a[py, px]
                    if aa < 40:
                        continue
                    fr, fg, fb, fa = g['factor']
                    col = (int(r * shade[i] * fr), int(gg * shade[i] * fg),
                           int(b * shade[i] * fb))
                    dr.polygon([(Vx[f[0]], Vy[f[0]]), (Vx[f[1]], Vy[f[1]]),
                                (Vx[f[2]], Vy[f[2]])], fill=col)
            else:
                for i in order:
                    f = Fv[i]
                    col = (int(160 * shade[i]),) * 3
                    dr.polygon([(Vx[f[0]], Vy[f[0]]), (Vx[f[1]], Vy[f[1]]),
                                (Vx[f[2]], Vy[f[2]])], fill=col)
        dr.text((8, 6), name, fill=(255, 255, 255))
        imgs.append(img)
    sheet = Image.new('RGB', (W * 2 + 20, H * 2 + 20), (12, 12, 12))
    for i, im in enumerate(imgs):
        sheet.paste(im, (8 + (i % 2) * (W + 4), 8 + (i // 2) * (H + 4)))
    sheet.save(CHECK)
    print('-> %s' % CHECK)


if __name__ == '__main__':
    main()
