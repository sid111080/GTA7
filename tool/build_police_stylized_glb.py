#!/usr/bin/env python3
"""Сборка GLB полицейского пикапа Police_Car_Stylized.

Источник: 78 631 треугольник, 9 текстурных материала, все атласы 2048²
непрозрачные → JPEG. Модель НЕ в метрах: масштаб ×0.1 (50×23.6×19.8 юнитов
→ 5.0×2.36×1.98 м), морда в +Z, верх в +Y (проверено рендером 4 проекций).
UV тайлятся по U до ~2.0 — сдвигаются в [0,1] по лицу (flame_3d игнорирует
сэмплер GLB).
Модель УЖЕ в метрах (2.30×2.28×4.47 — габариты «Буханки»), морда в +Z
(фары/решётка на +Z, проверено tool/tmp_uaz452_orient.py), центрирована
в нуле. UV источника тайлятся по U до ~3.0, но flame_3d игнорирует
сэмплер GLB (texture.dart: TODO «consider other parameters, such as
sampler») — текстура clamp'ится, и лица с U>1 (задние колёса, правый бок)
мазались в край атласа. Поэтому UV каждого лица сдвигаются на целое число
тайлов в [0,1] (лица не пересекают границу тайла — проверено): рендер
идентичен REPEAT при любом wrap движка.
Пайплайн как у AMC: corner-split+weld, низ на y=0, плоские нормали,
чанки ≤20000 граней на примит (flame_3d Surface хранит индексы Uint16List —
>65535 вершин ломают геометрию), непрозрачные атласы в JPEG q88.

Запуск: uv run --with numpy --with pillow python3 tool/build_uaz452_glb.py
"""
import io
import json
import os
import struct
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'Police_Car_Stylized')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'police_stylized.glb')
CHECK = os.path.join(ROOT, 'pcs_check.png')
MAX_FACES = 20000  # Uint16-индексы flame_3d: примит ≤ 65535 вершин
SCALE = 0.1  # юниты источника -> метры (длина 50 -> 5.0 м)


def parse_mtl():
    kd, maps, cur = {}, {}, None
    for line in open(os.path.join(DIR, 'model.mtl')):
        if line.startswith('newmtl'):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('Kd') and cur:
            kd[cur] = tuple(float(x) for x in line.split()[1:4])
        elif line.startswith('map_Kd') and cur:
            maps[cur] = line.split(None, 1)[1].strip()
    return kd, maps


def parse_obj():
    t0 = time.time()
    V, VT = [], []
    mats = {}
    cur = None
    with open(os.path.join(DIR, 'Police_Car_Stylized.obj')) as f:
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
                t = line.split()[1:4]
                row = []
                for tok in t:
                    p = tok.split('/')
                    vi = int(p[0])
                    ti = int(p[1]) if len(p) > 1 and p[1] else 0
                    row.append((vi, ti))
                mats.setdefault(cur, []).append(row)
    V = np.array(V, np.float64)
    VT = np.array(VT, np.float64)
    nv = len(V)
    out = {}
    for uuid, rows in mats.items():
        n = len(rows)
        F = np.empty((n, 3), np.int64)
        T = np.empty((n, 3), np.int64)
        for i, row in enumerate(rows):
            for k, (vi, ti) in enumerate(row):
                F[i, k] = nv + vi if vi < 0 else vi - 1
                T[i, k] = len(VT) + ti if ti < 0 else ti - 1
        out[uuid] = (F, T)
    print('parse %.1fs: V=%d VT=%d mats=%d' % (time.time() - t0, nv,
          len(VT), len(out)), flush=True)
    return V, VT, out


def weld_corners(P, UV):
    key = np.concatenate([
        np.round(P * 1e5), np.round(UV * 1e5)], axis=1).astype(np.int64)
    _, inv = np.unique(key, axis=0, return_inverse=True)
    inv = inv.ravel()
    n = int(inv.max()) + 1
    Vw = np.zeros((n, 3), np.float64)
    UW = np.zeros((n, 2), np.float64)
    Vw[inv] = P
    UW[inv] = UV
    F = inv.reshape(-1, 3).astype(np.int32)
    return Vw, F, UW


def main():
    t0 = time.time()
    kd, maps = parse_mtl()
    V, VT, mats = parse_obj()

    groups = []
    for uuid, (F, T) in mats.items():
        tex = maps.get(uuid)
        assert tex is not None, 'у UAZ-452 все материалы текстурные'
        P = V[F.reshape(-1)]
        UVc = VT[np.clip(T.reshape(-1), 0, len(VT) - 1)].reshape(len(F), 3, 2)
        # Сдвиг каждого лица на целое число тайлов: эквивалент REPEAT-семантики,
        # но UV лежат в [0,1] — clamp-движок рисует то же самое.
        ku = np.floor(UVc[:, :, 0].min(1))
        UVc[:, :, 0] -= ku[:, None]
        # В источнике UV выступали за [0,1] на ~0.005 (≈10 px из 2048) —
        # подрезаем, это визуально незаметно.
        UVc = np.clip(UVc, 0.0, 1.0).reshape(-1, 2)
        Vw, Fw, UW = weld_corners(P, UVc)
        groups.append(dict(V=Vw, F=Fw, UV=UW, kd=kd.get(uuid), tex=tex,
                           src=uuid))
        print('  %s tex: %d faces' % (uuid[:8], len(F)), flush=True)

    for g in groups:
        g['V'] = (g['V'] * SCALE).astype(np.float64)
    allV = np.concatenate([g['V'] for g in groups])
    ymin = allV[:, 1].min()
    print('bounds y[%.2f,%.2f] -> сдвиг +%.2f' % (
        allV[:, 1].min(), allV[:, 1].max(), -ymin), flush=True)
    for g in groups:
        v = g['V']
        g['V'] = np.stack([v[:, 0], v[:, 1] - ymin, v[:, 2]],
                          1).astype(np.float32)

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
            tex_index[name] = (len(textures) - 1, opaque)
        return tex_index[name]

    prims = []
    for g in groups:
        v, F, N = g['V'], g['F'], g['N']
        ti, opaque = get_tex(g['tex'])
        mat = {'name': 'tex_' + g['src'][:8], 'doubleSided': True,
               'pbrMetallicRoughness': {
                   'baseColorFactor': [1, 1, 1, 1],
                   'metallicFactor': 0.0, 'roughnessFactor': 0.6,
                   'baseColorTexture': {'index': ti}}}
        if not opaque:
            mat['alphaMode'] = 'BLEND'
        materials.append(mat)
        mi = len(materials) - 1
        for start in range(0, len(F), MAX_FACES):
            Fc = F[start:start + MAX_FACES]
            Nc = N[start:start + MAX_FACES]
            P = v[Fc.reshape(-1)]
            Nn = np.repeat(Nc, 3, axis=0)
            ap = acc(P, 5126, 'VEC3', minmax=True)
            an = acc(Nn, 5126, 'VEC3')
            attrs = {'POSITION': ap, 'NORMAL': an}
            uv = g['UV'][Fc.reshape(-1)].astype(np.float32)
            uv[:, 1] = 1.0 - uv[:, 1]  # OBJ origin снизу -> glTF сверху
            attrs['TEXCOORD_0'] = acc(uv, 5126, 'VEC2')
            idx = acc(np.arange(len(Fc) * 3, dtype=np.uint32), 5125, 'SCALAR')
            prims.append({'attributes': attrs, 'indices': len(accessors) - 1,
                          'material': mi, 'mode': 4})

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_police_stylized_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'police_stylized'}],
        'meshes': [{'name': 'police_stylized', 'primitives': prims}],
        'materials': materials,
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
        'images': images,
        'textures': textures,
        'samplers': [{'magFilter': 9729, 'minFilter': 9729,
                      'wrapS': 10497, 'wrapT': 10497}],  # REPEAT: UV тайлятся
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
        up = np.array([0, 1, 0.0]) if abs(view[1]) < 0.9 else np.array([0, 0, -1.0])
        right = np.cross(up, view)
        right /= np.linalg.norm(right)
        upv = np.cross(view, right)
        upv /= np.linalg.norm(upv)
        kx = 0.42 / (np.abs(allV @ right).max() + 1e-9)
        ky = 0.42 / (np.abs(allV @ upv).max() + 1e-9)
        light = np.array([0.4, 0.8, 0.45])
        light /= np.linalg.norm(light)
        raw = []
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
            im = Image.open(os.path.join(DIR, g['tex'])).convert('RGB')
            a = np.asarray(im, np.float32) / 255.0
            uvc = g['UV'][Fv].mean(1) % 1.0   # UV тайлятся — берём модуль
            uvc[:, 1] = 1.0 - uvc[:, 1]
            ui = np.clip((uvc * np.array([a.shape[1], a.shape[0]])).astype(int),
                         0, [a.shape[1] - 1, a.shape[0] - 1])
            col = a[ui[:, 1], ui[:, 0]] * shade[:, None]
            col = np.clip(col, 0, 1)
            for i in range(len(Fv)):
                pts = [(Vx[j], Vy[j]) for j in Fv[i]]
                raw.append((dv[i], pts, tuple((col[i] * 255).astype(int))))
        raw.sort(key=lambda t: t[0])
        for _, pts, col in raw:
            dr.polygon(pts, fill=col)
        imgs.append(img)
    sheet = Image.new('RGB', (W * 2, H * 2), (0, 0, 0))
    for i, im in enumerate(imgs):
        r, c = divmod(i, 2)
        sheet.paste(im, (c * W, r * H))
    sheet.save(CHECK)
    print('check render ->', CHECK)


if __name__ == '__main__':
    main()
