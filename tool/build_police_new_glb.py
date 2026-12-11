#!/usr/bin/env python3
"""Сборка GLB нового полицейского интерцептора (assets/models/police/police.obj).

Источник: 1.32M полигонов, 36 материалов (3 текстурных: атлас кузова 750f5f0c,
тёмные детали 66728ee7, надписи POLICE/RESCUE 155d508a), морда в +X
(проверено рендером tool/analyze_police.py: фары/мигалка видны с +X).
Пайплайн: pymeshlab quadric-децимация до ~140K полигонов (сохраняет UV),
plain-материалы склеиваются по Kd (меньше примитивов), поворот вокруг Y
(морда +X -> +Z, тот же знак, что у физики игры), длина 5.0 м, плоские
нормали, Kd из MTL переводится sRGB -> linear (шейдер альбедо считает
линейным, как у остальных машин).

Запуск: uv run --with pymeshlab --with numpy --with pillow python3 tool/build_police_new_glb.py
"""
import io
import json
import os
import struct
import time

import numpy as np
import pymeshlab as ml
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'police')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'police_interceptor.glb')
CHECK = os.path.join(ROOT, 'police_new_check.png')
CAR_LENGTH = 5.0  # м — полный американский седан/интерцептор

# uuid-префикс материала -> целевое число полигонов после децимации
# (None/отсутствует — оставить как есть)
TARGETS = {
    '32a6e250': 18000,   # тёмный кузов (632K)
    'bb69099e': 8000,    # тёмные панели (238K)
    '750f5f0c': 18000,   # атлас кузова (129K, texture)
    '5b8fa413': 5000,
    '22161956': 4000,
    '10896fce': 4000,
    '66728ee7': 7000,    # тёмные детали (30K, texture)
    # '155d508a' (надписи POLICE, 16K) НЕ децимируем: quadric на их топологии
    # даёт segfault в MeshLab; 16K граней — приемлемо.
    '0df9f815': 5000,
    '30fbc952': 5000,
    '3dcd603b': 4000,
}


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
    """V, VT и лица по материалам: {uuid: (F (n,3) int32, FUV (n,3,2)|None)}."""
    t0 = time.time()
    V, VT = [], []
    mats = {}          # uuid -> list of (vi0,vi1,vi2, ti0,ti1,ti2)
    cur = None
    has_uv_mats = set()
    n_v = n_f = 0
    with open(os.path.join(DIR, 'police.obj')) as f:
        for line in f:
            c = line[0]
            if c == 'v':
                if line[1] == ' ':
                    q = line.split()
                    V.append((float(q[1]), float(q[2]), float(q[3])))
                    n_v += 1
                elif line[1] == 't':
                    q = line.split()
                    VT.append((float(q[1]), float(q[2])))
            elif c == 'v' and line[1] == 'n':
                continue
            elif line.startswith('usemtl'):
                cur = line.split(None, 1)[1].strip()
            elif c == 'f':
                t = line.split()
                n_f += 1
                if cur is None:
                    continue
                row = []
                for tok in t[1:4]:
                    p = tok.split('/')
                    vi = int(p[0])
                    ti = int(p[1]) if len(p) > 1 and p[1] else 0
                    row.append((vi, ti))
                mats.setdefault(cur, []).append(row)
    V = np.array(V, np.float64)
    VT = np.array(VT, np.float64) if VT else np.zeros((0, 2))
    nv = len(V)
    out = {}
    for uuid, rows in mats.items():
        n = len(rows)
        F = np.empty((n, 3), np.int64)
        T = np.empty((n, 3), np.int64)
        for i, row in enumerate(rows):
            for k, (vi, ti) in enumerate(row):
                # OBJ 1-based: положительный -> vi-1, отрицательный -> nv+vi
                F[i, k] = nv + vi if vi < 0 else vi - 1
                T[i, k] = len(VT) + ti if ti < 0 else ti - 1
        out[uuid] = (F, T)
    print('parse %.1fs: V=%d VT=%d F=%d mats=%d' % (time.time() - t0, nv,
          len(VT), n_f, len(out)), flush=True)
    return V, VT, out


def weld_corners(P, UV):
    """Corner-split -> weld по (позиция, uv) с квантованием 1e-5."""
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


def decimate(V, F, UV, target):
    """Quadric-децимация через pymeshlab; UV сохраняется фильтром."""
    if target is None or len(F) <= target:
        return V.astype(np.float32), F.astype(np.int32), UV
    kw = {'vertex_matrix': np.ascontiguousarray(V, np.float64),
          'face_matrix': np.ascontiguousarray(F, np.int32)}
    if UV is not None:
        kw['v_tex_coords_matrix'] = np.ascontiguousarray(UV, np.float64)
    ms = ml.MeshSet()
    ms.add_mesh(ml.Mesh(**kw), 'g')
    ms.meshing_decimation_quadric_edge_collapse(targetfacenum=int(target))
    out = ms.current_mesh()
    Vo = np.asarray(out.vertex_matrix(), np.float32)
    Fo = np.asarray(out.face_matrix(), np.int32)
    UVo = (np.asarray(out.vertex_tex_coord_matrix(), np.float32)
           if UV is not None and out.has_vertex_tex_coord() else None)
    if UVo is None and UV is not None:
        print('  ! UV потеряны при децимации — откат')
        return V.astype(np.float32), F.astype(np.int32), UV
    return Vo, Fo, UVo


def main():
    t0 = time.time()
    kd, maps = parse_mtl()
    V, VT, mats = parse_obj()

    groups = []  # dicts: V,F,UV|None, kd|None, tex|None
    for uuid, (F, T) in mats.items():
        tex = maps.get(uuid)
        target = None
        for pfx, tg in TARGETS.items():
            if uuid.startswith(pfx):
                target = tg
                break
        if tex is not None:
            # corner-split по (v,vt) -> weld
            P = V[F.reshape(-1)]
            UVc = VT[np.clip(T.reshape(-1), 0, max(len(VT) - 1, 0))]
            Vw, Fw, UW = weld_corners(P, UVc)
            Vd, Fd, UVd = decimate(Vw, Fw, UW, target)
            groups.append(dict(V=Vd, F=Fd, UV=UVd, kd=None, tex=tex,
                               src=uuid))
        else:
            # ре-индексация: в меш только вершины, на которые ссылается группа
            uniq, inv = np.unique(F, return_inverse=True)
            Vd, Fd, _ = decimate(V[uniq], inv.reshape(-1, 3).astype(np.int32),
                                 None, target)
            groups.append(dict(V=Vd, F=Fd, UV=None,
                               kd=kd.get(uuid, (0.5, 0.5, 0.5)), tex=None,
                               src=uuid))
        print('  %s %s: %d -> %d faces (%.1fs)' % (
            uuid[:8], 'tex' if tex else 'pln', len(F), len(Fd),
            time.time() - t0), flush=True)

    # --- склейка plain-групп по близкому Kd -------------------------------
    plain = [g for g in groups if g['tex'] is None]
    texg = [g for g in groups if g['tex'] is not None]
    plain.sort(key=lambda g: g['kd'][0])
    clusters = []
    for g in plain:
        placed = False
        for c in clusters:
            if all(abs(a - b) <= 0.045 for a, b in zip(g['kd'], c['kd'])):
                c['parts'].append(g)
                placed = True
                break
        if not placed:
            clusters.append(dict(kd=g['kd'], parts=[g]))
    merged = []
    for c in clusters:
        Vs, Fs, off = [], [], 0
        for g in c['parts']:
            Vs.append(g['V'])
            Fs.append(g['F'] + off)
            off += len(g['V'])
        merged.append(dict(V=np.concatenate(Vs), F=np.concatenate(Fs),
                           UV=None, kd=c['kd'], tex=None, src='merged'))
    groups = merged + texg
    print('merged plain: %d -> %d groups, total faces %d' % (
        len(plain), len(merged), sum(len(g['F']) for g in groups)), flush=True)

    # --- трансформ: морда +X -> +Z, длина 5 м, низ на y=0 ------------------
    allV = np.concatenate([g['V'] for g in groups])
    Rx = -allV[:, 2]
    Rz = allV[:, 0]
    xmin, xmax = Rx.min(), Rx.max()
    zmin, zmax = Rz.min(), Rz.max()
    ymin = allV[:, 1].min()
    S = CAR_LENGTH / (zmax - zmin)
    cx, cz = (xmin + xmax) / 2, (zmin + zmax) / 2
    print('bounds rx[%.2f,%.2f] rz[%.2f,%.2f] S=%.4f' % (
        xmin, xmax, zmin, zmax, S), flush=True)
    for g in groups:
        v = g['V']
        g['V'] = np.stack([( -v[:, 2] - cx) * S, (v[:, 1] - ymin) * S,
                           (v[:, 0] - cz) * S], 1).astype(np.float32)

    # --- плоские нормали по transforming-вершинам --------------------------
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

    views, accessors, materials, images, textures = [], [], [], [], []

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
    for g in groups:
        if g['tex'] is not None and g['tex'] not in tex_index:
            im = Image.open(os.path.join(DIR, g['tex']))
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
            tex_index[g['tex']] = len(textures) - 1

    prims = []
    for gi, g in enumerate(groups):
        v, F, N = g['V'], g['F'], g['N']
        # non-indexed раскладка: по 3 вершины на грань
        P = v[F.reshape(-1)]
        Nn = np.repeat(N, 3, axis=0)
        ap = acc(P, 5126, 'VEC3', minmax=True)
        an = acc(Nn, 5126, 'VEC3')
        attrs = {'POSITION': ap, 'NORMAL': an}
        if g['UV'] is not None:
            uv = g['UV'][F.reshape(-1)].astype(np.float32)
            uv[:, 1] = 1.0 - uv[:, 1]  # OBJ origin снизу -> glTF сверху
            attrs['TEXCOORD_0'] = acc(uv, 5126, 'VEC2')
        idx = acc(np.arange(len(F) * 3, dtype=np.uint32), 5125, 'SCALAR')
        mat = {}
        if g['tex'] is not None:
            mat = {'name': 'tex_' + g['src'][:8], 'doubleSided': True,
                   'pbrMetallicRoughness': {
                       'baseColorFactor': [1, 1, 1, 1],
                       'metallicFactor': 0.0, 'roughnessFactor': 0.6,
                       'baseColorTexture': {'index': tex_index[g['tex']]}}}
        else:
            r, gg, b = (min(x ** 2.2, 1.0) for x in g['kd'])  # sRGB->linear
            mat = {'name': 'kd_%.2f' % g['kd'][0], 'doubleSided': True,
                   'pbrMetallicRoughness': {
                       'baseColorFactor': [r, gg, b, 1.0],
                       'metallicFactor': 0.0, 'roughnessFactor': 0.6}}
        materials.append(mat)
        prims.append({'attributes': attrs, 'indices': len(accessors) - 1,
                      'material': len(materials) - 1, 'mode': 4})

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_police_new_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'police_interceptor'}],
        'meshes': [{'name': 'police_interceptor', 'primitives': prims}],
        'materials': materials,
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
        'images': images,
        'textures': textures,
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
    print('-> %s (%.2f MB), %d prims, %d faces' % (
        OUT, os.path.getsize(OUT) / 1e6, len(prims),
        sum(len(g['F']) for g in groups)), flush=True)


def render_check(groups):
    """Быстрая painter-алгоритмом проверка: вид спереди/сбоку/сверху."""
    W = H = 420
    imgs = []
    views = {'front(+Z)': (0, 0, 1), 'side(+X)': (1, 0, 0), 'top(+Y)': (0, 1, 0)}
    for name, view in views.items():
        img = Image.new('RGB', (W, H), (30, 30, 30))
        dr = ImageDraw.Draw(img)
        view = np.array(view, np.float64)
        # базис проекции: правый и верхний векторы экрана
        up = np.array([0, 1, 0.0]) if abs(view[1]) < 0.9 else np.array([0, 0, -1.0])
        right = np.cross(up, view)
        right /= np.linalg.norm(right)
        upv = np.cross(view, right)
        upv /= np.linalg.norm(upv)
        raw = []  # (глубина, точки многоугольника, цвет)
        light = np.array([0.4, 0.8, 0.45])
        light /= np.linalg.norm(light)
        # единый масштаб по всем вершинам всех групп
        allV = np.concatenate([g['V'] for g in groups])
        kx = 0.42 / (np.abs(allV @ right).max() + 1e-9)
        ky = 0.42 / (np.abs(allV @ upv).max() + 1e-9)
        for g in groups:
            v, F, N = g['V'], g['F'], g['N']
            Vx = (v @ right * kx + 0.5) * W
            Vy = (0.5 - v @ upv * ky) * H
            Vd = v @ view
            ctr = v[F].mean(1)
            vis = (N @ view) > 0.02
            Fv, dv = F[vis], (ctr @ view)[vis]
            if not len(Fv):
                continue
            shade = np.clip(N[vis] @ light, 0.15, 1.0)
            if g['UV'] is not None:
                im = Image.open(os.path.join(DIR, g['tex'])).convert('RGB')
                a = np.asarray(im, np.float32) / 255.0
                uvc = g['UV'][Fv].mean(1)
                uvc[:, 1] = 1.0 - uvc[:, 1]
                ui = np.clip((uvc * np.array([a.shape[1], a.shape[0]])).astype(int),
                             0, [a.shape[1] - 1, a.shape[0] - 1])
                col = a[ui[:, 1], ui[:, 0]] * shade[:, None]
            else:
                base = np.array(g['kd']) ** (1 / 2.2)
                col = base[None, :] * shade[:, None]
            col = np.clip(col, 0, 1)
            for i in range(len(Fv)):
                pts = [(Vx[j], Vy[j]) for j in Fv[i]]
                raw.append((dv[i], pts, tuple((col[i] * 255).astype(int))))
        # painter: сначала дальние (малая глубина вдоль view), ближние поверх
        raw.sort(key=lambda t: t[0])
        for _, pts, col in raw:
            dr.polygon(pts, fill=col)
        imgs.append(img)
    sheet = Image.new('RGB', (W * 3, H), (0, 0, 0))
    for i, im in enumerate(imgs):
        sheet.paste(im, (i * W, 0))
    sheet.save(CHECK)
    print('check render ->', CHECK)


if __name__ == '__main__':
    main()
