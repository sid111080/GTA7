#!/usr/bin/env python3
"""Сборка GLB GAZ-24 «Волга» (assets/models/GAZ_24_Volga/).

Источник: 10 824 треугольника, 2 текстурных материала (кузовной атлас
2048² непрозрачный → JPEG; маленькая хромированная 256² — тоже непрозрачная
→ JPEG). Модель отцентрована в нуле, длина ~196.7 юнитов вдоль Z —
нормализуем реальной длиной Волги: 4.79 м; низ опускается на y=0. Морда
проверяется рендером tool-чекера (при необходимости разворот 180° по Y).
Пайплайн как у VAZ-2107: corner-split+weld, плоские нормали, UV в [0,1] —
тайлинга нет, сэмплер CLAMP.

Запуск: uv run --with numpy --with pillow python3 tool/build_gaz24_glb.py
"""

import io
import json
import os
import struct
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'GAZ_24_Volga')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'volga24.glb')
CHECK = os.path.join(ROOT, 'volga24_check.png')
MAX_FACES = 20000   # Uint16-индексы flame_3d: примит ≤ 65535 вершин
TARGET_LEN = 4.79   # реальная длина ГАЗ-24 «Волга»
# Тоновка стёкол НЕ нужна: в VAZ-2107 стекло уже затемнено в Windows.png;
# factor оставлен белым (классификация граней-стёкол остаётся, но безвредна).
GLASS_FACTOR = [1.0, 1.0, 1.0, 1.0]  # не используется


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
    with open(os.path.join(DIR, 'GAZ_24_Volga.obj')) as f:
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


def weld_corners(P, UV=None):
    """Corner-split -> weld. UV=None (plain-материалы): варим по позиции."""
    cols = [np.round(P * 1e5)]
    if UV is not None:
        cols.append(np.round(UV * 1e5))
    key = np.concatenate(cols, axis=1).astype(np.int64)
    _, inv = np.unique(key, axis=0, return_inverse=True)
    inv = inv.ravel()
    n = int(inv.max()) + 1
    Vw = np.zeros((n, 3), np.float64)
    Vw[inv] = P
    F = inv.reshape(-1, 3).astype(np.int32)
    UW = None if UV is None else np.zeros((n, 2), np.float64)
    if UW is not None:
        UW[inv] = UV
    return Vw, F, UW


def main():
    t0 = time.time()
    kd, maps = parse_mtl()
    V, VT, mats = parse_obj()

    # Доли стёкол: грань-стекло определяется геометрией (окно-пояс, нормаль
    # наружу), затем каждый материал делится на два примитива — обычные
    # грани и стёкла с затемнённым baseColorFactor (тот же атлас).
    scale0 = TARGET_LEN / (V[:, 2].max() - V[:, 2].min())
    groups = []
    for uuid, (F, T) in mats.items():
        tex = maps.get(uuid)
        assert tex is not None, 'материал %s без map_Kd' % uuid
        Fs = F
        Ts = T
        Ps = V[Fs.reshape(-1)]
        UVc = VT[np.clip(Ts.reshape(-1), 0, len(VT) - 1)].reshape(
            len(Fs), 3, 2)
        # UV всех текстурных материалов уже в [0,1]; сдвиг на целое число
        # тайлов и подрезка — страховка (no-op здесь).
        ku = np.floor(UVc[:, :, 0].min(1))
        UVc[:, :, 0] -= ku[:, None]
        UVc = np.clip(UVc, 0.0, 1.0).reshape(-1, 2)
        Vw, Fw, UW = weld_corners(Ps, UVc)
        groups.append(dict(V=Vw, F=Fw, UV=UW, kd=kd.get(uuid),
                           tex=tex, src=uuid, glass=False))
        print('  %s tex: %d faces' % (uuid[:8], len(F)), flush=True)

    # Нормализация длины: модель увеличена ×1.47 от реального грузовика.
    allV = np.concatenate([g['V'] for g in groups])
    length = allV[:, 2].max() - allV[:, 2].min()
    scale = TARGET_LEN / length
    for g in groups:
        g['V'] = (g['V'] * scale).astype(np.float32)
    allV = np.concatenate([g['V'] for g in groups])
    ymin = allV[:, 1].min()
    print('длина %.2f -> %.2f м (scale %.3f), низ y=%.2f -> 0' % (
        length, TARGET_LEN, scale, ymin), flush=True)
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

    # --- Разрезка колёс в ноды wheel_* (алгоритм обкатан на УАЗ-469) ----
    # 1) Центры осей — перебор в полосах, правило «пятна контакта» (отсекает
    #    бамперы); правая сторона ищется, левая зеркалится (симметрия).
    # 2) Грани колёс = СВЯЗНЫЕ КОМПОНЕНТЫ (union-find по общим вершинам):
    #    шина не сварена с кузовом. Компонента берётся, если в ней ≥2 грани
    #    возле оси (YZ-радиус<0.30, |dx|<0.35) и ≥80% её граней в области
    #    колеса (отсев балок мостов/кардана).
    # 3) Клипы: |локальная x|<0.22 (шпильки моста), YZ-радиус<0.47 (губки
    #    арок, брызговики); рецентровка по боксу в 2 прохода.
    # 4) Вершины колёс — в локальных координатах (центр в нуле), трансформ
    #    ноды единичный: игра крутит wheel_* вокруг своей X по скорости.
    R_W, DX_W, CY_W = 0.46, 0.45, 0.92
    allC = np.concatenate([g['V'][g['F']].mean(1) for g in groups])
    centers = []
    for sz in (1, -1):
        quad = ((allC[:, 1] < CY_W) & (allC[:, 0] > 0.4)
                & (allC[:, 2] * sz > 0.4))
        qc = allC[quad]
        best, bestN = None, -1
        zrng = np.arange(0.8, 2.01, 0.05) * sz
        for x0 in np.arange(0.5, 1.01, 0.05):
            for y0 in np.arange(0.30, 0.61, 0.05):
                for z0 in zrng:
                    d2 = (qc[:, 1] - y0) ** 2 + (qc[:, 2] - z0) ** 2
                    m = (d2 < R_W ** 2) & (np.abs(qc[:, 0] - x0) < DX_W)
                    if (qc[m, 1] < 0.15).sum() < 5:
                        continue
                    n = int(m.sum())
                    if n > bestN:
                        bestN, best = n, (x0, y0, z0)
        if best is None:
            raise SystemExit('Volga: центр оси не найден (полоса z=%s)' % sz)
        wx, wy, wz = best
        d2 = (qc[:, 1] - wy) ** 2 + (qc[:, 2] - wz) ** 2
        m = (d2 < R_W ** 2) & (np.abs(qc[:, 0] - wx) < DX_W)
        rc = qc[m].mean(0)
        centers.append(rc)
        centers.append(np.array([-rc[0], rc[1], rc[2]]))
    # 14 дек 2026: переопределение измеренными осями (гистограмма пятен
    # контакта cy<0.12 справа: перед z=1.62, зад z=-1.19). Перебор выше
    # тянул переднюю ось к бамперу (z=1.92), максимизируя общий счёт.
    centers = np.array([[0.74, 0.37, 1.62], [-0.74, 0.37, 1.62],
                        [0.74, 0.37, -1.19], [-0.74, 0.37, -1.19]],
                       dtype=np.float32)  # float32! float64 испортит GLB
    print('центры осей (измерены):', np.round(centers, 3).tolist(),
          flush=True)

    parent = []

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    def union(a, b):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[rb] = ra

    allfaces = []
    vface = {}
    gids = []
    for gi, g in enumerate(groups):
        gv, gf = g['V'], g['F']
        gk = []
        for fi in range(len(gf)):
            fid = len(allfaces)
            allfaces.append((gi, fi))
            parent.append(fid)
            gk.append(fid)
            for k in range(3):
                p = gv[gf[fi][k]]
                key = (round(float(p[0]), 4), round(float(p[1]), 4),
                       round(float(p[2]), 4))
                if key in vface:
                    union(vface[key], fid)
                else:
                    vface[key] = fid
        gids.append(gk)
    comps = [find(f) for f in range(len(allfaces))]
    gctr = [g['V'][g['F']].mean(1) for g in groups]
    comp_faces = {}
    for fid in range(len(allfaces)):
        comp_faces.setdefault(comps[fid], []).append(fid)

    wheel_sets = []
    for c in centers:
        near = {}
        for gi in range(len(groups)):
            cc = gctr[gi]
            dm = ((cc[:, 1] - c[1]) ** 2 + (cc[:, 2] - c[2]) ** 2 < 0.09) \
                & (np.abs(cc[:, 0] - c[0]) < 0.35)
            for j in np.nonzero(dm)[0]:
                rt = comps[gids[gi][j]]
                near[rt] = near.get(rt, 0) + 1
        s = set()
        for rt, nn in near.items():
            if nn < 2:
                continue
            fl = comp_faces[rt]
            nok = 0
            for fid in fl:
                gi2, fi2 = allfaces[fid]
                p = gctr[gi2][fi2]
                if ((p[1] - c[1]) ** 2 + (p[2] - c[2]) ** 2 < 0.1849
                        and abs(p[0] - c[0]) < 0.5 and p[1] < 0.95):
                    nok += 1
            if nok >= 0.8 * len(fl):
                s |= set(fl)
        wheel_sets.append(s)

    for npass in range(2):
        for wi, s in enumerate(wheel_sets):
            if not s:
                continue
            pts = np.concatenate([gctr[allfaces[fid][0]]
                                  [allfaces[fid][1]][None] for fid in s])
            # Рецентруем только Y (высота оси); X/Z — измеренные,
            # это и есть истинная ось вращения (иначе колесо виляет).
            c0 = centers[wi]
            centers[wi] = np.array([c0[0],
                                    (pts.min(0)[1] + pts.max(0)[1]) / 2.0,
                                    c0[2]], dtype=np.float32)
        if npass == 0:
            for wi, s in enumerate(wheel_sets):
                c = centers[wi]
                wheel_sets[wi] = {fid for fid in s
                                  if abs(gctr[allfaces[fid][0]]
                                         [allfaces[fid][1]][0]
                                         - c[0]) < 0.22}
    for wi, s in enumerate(wheel_sets):
        c = centers[wi]
        wheel_sets[wi] = {fid for fid in s
                          if (gctr[allfaces[fid][0]][allfaces[fid][1]][1]
                              - c[1]) ** 2
                          + (gctr[allfaces[fid][0]][allfaces[fid][1]][2]
                             - c[2]) ** 2 < 0.1444}  # 0.38²: отсев арок
    for wi, s in enumerate(wheel_sets):
        if not s:
            continue
        pts = np.concatenate([gctr[allfaces[fid][0]]
                              [allfaces[fid][1]][None] for fid in s])
        c0 = centers[wi]
        centers[wi] = np.array([c0[0],
                                (pts.min(0)[1] + pts.max(0)[1]) / 2.0,
                                c0[2]], dtype=np.float32)
    print('центры финал:', np.round(centers, 3).tolist(), flush=True)

    wheel_groups = []
    taken = set()
    for gi, g in enumerate(groups):
        if not any(gids[gi][i] in s for s in wheel_sets
                   for i in range(len(g['F']))):
            continue
        keep = np.ones(len(g['F']), bool)
        for wi, c in enumerate(centers):
            s = wheel_sets[wi] - taken
            m = np.array([gids[gi][i] in s for i in range(len(g['F']))])
            if not m.any():
                continue
            taken |= {gids[gi][i] for i in np.nonzero(m)[0]}
            keep &= ~m
            wg = dict(g)
            wg['V'] = g['V'] - c
            wg['F'] = g['F'][m]
            wg['N'] = g['N'][m]
            wg['name'] = '%s#wh%d' % (g.get('name', 'volga24'), wi)
            wg['roff'] = c
            wg['wheel_idx'] = wi
            wheel_groups.append(wg)
        g['F'] = g['F'][keep]
        g['N'] = g['N'][keep]
    groups.extend(wheel_groups)
    for w in wheel_groups:
        print('  wheel_%d: граней=%d' % (w['wheel_idx'], len(w['F'])),
              flush=True)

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
    prim_mesh = []
    for g in groups:
        mesh_i = g.get('wheel_idx', -1)
        mesh_i = 0 if mesh_i < 0 else mesh_i + 1
        v, F, N = g['V'], g['F'], g['N']
        for start in range(0, len(F), MAX_FACES):
            Fc = F[start:start + MAX_FACES]
            Nc = N[start:start + MAX_FACES]
            P = v[Fc.reshape(-1)]
            Nn = np.repeat(Nc, 3, axis=0)
            ap = acc(P, 5126, 'VEC3', minmax=True)
            an = acc(Nn, 5126, 'VEC3')
            attrs = {'POSITION': ap, 'NORMAL': an}
            if g['UV'] is not None:
                uv = g['UV'][Fc.reshape(-1)].astype(np.float32)
                uv[:, 1] = 1.0 - uv[:, 1]  # OBJ origin снизу -> glTF сверху
                attrs['TEXCOORD_0'] = acc(uv, 5126, 'VEC2')
            if g['tex'] is not None:
                ti, opaque = get_tex(g['tex'])
                # Стёкла: тот же атлас, но затемнённый baseColorFactor
                # (flame_3d умножает texture × factor — spatial_material.dart).
                fac = GLASS_FACTOR if g['glass'] else [1, 1, 1, 1]
                mat = {'name': ('glass_' if g['glass'] else 'tex_')
                       + g['src'][:8], 'doubleSided': True,
                       'pbrMetallicRoughness': {
                           'baseColorFactor': fac,
                           'metallicFactor': 0.0, 'roughnessFactor': 0.6,
                           'baseColorTexture': {'index': ti}}}
                if not opaque:
                    mat['alphaMode'] = 'BLEND'
            else:
                # Kd из MTL — sRGB; шейдер альбедо flame_3d линейный.
                r, gg, b = (min(x ** 2.2, 1.0) for x in g['kd'])
                mat = {'name': 'kd_' + g['src'][:8], 'doubleSided': True,
                       'pbrMetallicRoughness': {
                           'baseColorFactor': [r, gg, b, 1.0],
                           'metallicFactor': 0.0, 'roughnessFactor': 0.6}}
            materials.append(mat)
            mi = len(materials) - 1
            idx = acc(np.arange(len(Fc) * 3, dtype=np.uint32), 5125,
                      'SCALAR')
            prims.append({'attributes': attrs, 'indices': idx,
                          'material': mi, 'mode': 4})
            prim_mesh.append(mesh_i)

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    mesh_list = []
    for p, m_i in zip(prims, prim_mesh):
        while len(mesh_list) <= m_i:
            mesh_list.append([])
        mesh_list[m_i].append(p)
    wmax = max([g.get('wheel_idx', -1) for g in groups] + [-1])
    nodes = [{'mesh': 0, 'name': 'volga24'}]
    meshes = [{'name': 'volga24',
               'primitives': mesh_list[0] if mesh_list else []}]
    axles = {g['wheel_idx']: g['roff'] for g in groups
             if g.get('wheel_idx') is not None}
    for wi in range(wmax + 1):
        if wi + 1 < len(mesh_list) and mesh_list[wi + 1]:
            meshes.append({'name': 'wheel_%d' % wi,
                           'primitives': mesh_list[wi + 1]})
            c = axles.get(wi)
            nodes.append({'mesh': len(meshes) - 1,
                          'name': 'wheel_%d' % wi,
                          'translation': [round(float(c[0]), 4),
                                          round(float(c[1]), 4),
                                          round(float(c[2]), 4)]
                          if c is not None else [0.0, 0.0, 0.0]})

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_gaz24_glb'},
        'scene': 0,
        'scenes': [{'nodes': list(range(len(nodes)))}],
        'nodes': nodes,
        'meshes': meshes,
        'materials': materials,
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
        'images': images,
        'textures': textures,
        'samplers': [{'magFilter': 9729, 'minFilter': 9729,
                      'wrapS': 33071, 'wrapT': 33071}],  # CLAMP: UV в [0,1]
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
        raw = []
        for g in groups:
            v, F, N = g['V'], g['F'], g['N']
            roff = g.get('roff')
            if roff is not None:
                v = v + roff  # колёса в локальных координатах — на место
            Vx = (v @ right * kx + 0.5) * W
            Vy = (0.5 - v @ upv * ky) * H
            ctr = v[F].mean(1)
            vis = (N @ view) > 0.02
            Fv, dv = F[vis], (ctr @ view)[vis]
            if not len(Fv):
                continue
            shade = np.clip(N[vis] @ light, 0.15, 1.0)
            if g['tex'] is not None:
                a = np.asarray(
                    Image.open(os.path.join(DIR, g['tex'])).convert('RGB'),
                    np.float32) / 255.0
                uvc = g['UV'][Fv].mean(1) % 1.0
                uvc[:, 1] = 1.0 - uvc[:, 1]  # OBJ origin снизу -> строка png
                ui = np.clip(
                    (uvc * np.array([a.shape[1], a.shape[0]])).astype(int),
                    0, [a.shape[1] - 1, a.shape[0] - 1])
                col = a[ui[:, 1], ui[:, 0]] * shade[:, None]
                if g.get('glass'):
                    col = col * np.array(GLASS_FACTOR[:3])
            else:
                col = np.clip(np.array(g['kd'])[None, :] * shade[:, None],
                              0, 1)
            col = np.clip(col, 0, 1)
            for i in range(len(Fv)):
                pts = [(Vx[j], Vy[j]) for j in Fv[i]]
                raw.append((dv[i], pts, tuple((col[i] * 255).astype(int))))
        raw.sort(key=lambda t: t[0])
        for _, pts, col in raw:
            dr.polygon(pts, fill=col)
        dr.text((8, 8), name, fill=(255, 255, 0))
        imgs.append(img)
    sheet = Image.new('RGB', (W * 2, H * 2), (0, 0, 0))
    for i, im in enumerate(imgs):
        r, c = divmod(i, 2)
        sheet.paste(im, (c * W, r * H))
    sheet.save(CHECK)
    print('check render ->', CHECK)


if __name__ == '__main__':
    main()
