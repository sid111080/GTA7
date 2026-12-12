#!/usr/bin/env python3
"""Сборка GLB Lada Niva 2121 (assets/models/ Lada_Niva_2121/).

Каталог и OBJ-файл — с ведущим пробелом (' Lada_Niva_2121',
' Lada_Niva_2121.obj'); пути резолвятся через listdir. Источник:
33 781 треугольник, 55 plain-материалов БЕЗ текстур — склеиваются по
точному Kd в 7 групп (тёмно-зелёный кузов, чёрный пластик/шины,
серые, красные фонари). Модель уже в метрах (3.94×1.69×2.12 — длина с
бамперами), морда была в +X — поворот вокруг Y (x'=-z, z'=x, тот же
знак, что у police_interceptor) так, что морда смотрит в +Z; низ
опускается на y=0. Kd из MTL переводится sRGB -> linear (×^2.2 — шейдер
альбедо линейный, как у plain-примитивов интерцептора). Пайплайн:
corner-split+weld по позиции, плоские нормали, чанки ≤20000 граней
(Uint16-индексы flame_3d).

Запуск: uv run --with numpy --with pillow python3 tool/build_niva_glb.py
"""
import io
import json
import os
import struct
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'niva.glb')
CHECK = os.path.join(ROOT, 'niva_check.png')
MAX_FACES = 20000   # Uint16-индексы flame_3d: примит ≤ 65535 вершин


def resolve_dir():
    models = os.path.join(ROOT, 'assets', 'models')
    d = [x for x in os.listdir(models) if 'niva' in x.lower()][0]
    path = os.path.join(models, d)
    obj = [f for f in os.listdir(path) if f.endswith('.obj')][0]
    return path, os.path.join(path, obj)


def parse_mtl(path):
    kd, cur = {}, None
    for line in open(os.path.join(path, 'model.mtl')):
        if line.startswith('newmtl'):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('Kd') and cur:
            kd[cur] = tuple(float(x) for x in line.split()[1:4])
    return kd


def parse_obj(obj_path):
    t0 = time.time()
    V = []
    mats = {}
    cur = None
    with open(obj_path) as f:
        for line in f:
            c = line[:2]
            if c == 'v ':
                q = line.split()
                V.append((float(q[1]), float(q[2]), float(q[3])))
            elif line.startswith('usemtl'):
                cur = line.split(None, 1)[1].strip()
            elif c == 'f ' and cur:
                mats.setdefault(cur, []).append(
                    [int(t.split('/')[0]) for t in line.split()[1:4]])
    V = np.array(V, np.float64)
    nv = len(V)
    out = {}
    for uuid, rows in mats.items():
        n = len(rows)
        F = np.empty((n, 3), np.int64)
        for i, row in enumerate(rows):
            for k, vi in enumerate(row):
                F[i, k] = nv + vi if vi < 0 else vi - 1
        out[uuid] = F
    print('parse %.1fs: V=%d mats=%d faces=%d' % (
        time.time() - t0, nv, len(out), sum(len(f) for f in out.values())),
        flush=True)
    return V, out


def weld_position(P):
    """Corner-split -> weld по позиции (текстур нет, UV не нужно)."""
    key = np.round(P * 1e5).astype(np.int64)
    _, inv = np.unique(key, axis=0, return_inverse=True)
    inv = inv.ravel()
    n = int(inv.max()) + 1
    Vw = np.zeros((n, 3), np.float64)
    Vw[inv] = P
    F = inv.reshape(-1, 3).astype(np.int32)
    return Vw, F


def make_body_texture(seed=12):
    """Коричневый кузов в стиле ГАЗ-24 «Волга» (по требованию игрока).

    Стиль Волги: выцветшая лакокрасочная база с мультиоктавенными тоновыми
    переходами, мягкие грязевые пятна, лёгкие вертикальные потёки и
    НЕМНОГО паттины — редкие острова с рваными каймами и зернистой
    серединой, но в БУРОЙ гамме (не рыжей, как у Chevrolet): тёмный
    умбра-коричневый каймой, средний шоколадный — серединой, редкие
    светло-песочные задиры. База — шоколадно-коричневая (тёплый тёмный
    орех). Детерминирован по seed.
    """
    rng = np.random.default_rng(seed)
    H = W = 1024

    def octave(cells, amp):
        small = (rng.random((cells, cells)) * 255).astype(np.uint8)
        big = np.asarray(
            Image.fromarray(small).resize((W, H), Image.BILINEAR),
            np.float32) / 255.0
        return (big - 0.5) * amp

    # 1) База: шоколадно-коричневая с мягкими тоновыми переходами
    noise = octave(5, 0.6) + octave(13, 0.3) + octave(41, 0.15)
    g = np.array([112, 74, 44], np.float32) / 255.0
    rgb = g[None, None, :] * (1.0 + noise[..., None] * 0.18)

    # 2) Мягкие грязевые пятна (тёпло-серо-коричневые)
    dirt = np.array([0.40, 0.34, 0.26], np.float32)
    gm = np.clip(noise * 1.4 - 0.12, 0, 0.30)[..., None]
    rgb = rgb * (1 - gm) + (rgb * 0.6 + dirt * 0.4) * gm

    # 3) Лёгкие вертикальные потёки (дождь с крыши)
    cols = (rng.random((max(W // 24, 8), 1)) * 255).astype(np.uint8)
    streak = np.asarray(
        Image.fromarray(cols).resize((W, H), Image.BILINEAR),
        np.float32) / 255.0
    ygrad = np.linspace(0.15, 1.0, H, dtype=np.float32)[:, None]
    sm = np.clip(streak - 0.55, 0, 1) * 1.6 * ygrad * 0.35
    rgb *= (1.0 - sm[..., None] * 0.18)

    # 4) Патина «немного» (стиль Волги, БУРОВАЯ гамма): редкие острова с
    #    тёмной умбра-каймой и зернистой шоколадной серединой; три октавы —
    #    рваный контур
    rust_n = octave(9, 1.0) + octave(23, 0.5) + octave(57, 0.25)
    speck = rng.random((H, W), dtype=np.float32)
    edge = np.clip((rust_n - 0.18) * 2.6, 0, 1) * 0.5       # тонкая кайма
    core = (np.clip((rust_n - 0.34) * 3.0, 0, 1)
            * (0.55 + speck * 0.9))                          # середина
    rm = np.clip(edge + core * 0.8, 0, 0.9)
    dark = np.array([0.19, 0.11, 0.055], np.float32)        # умбра
    bright = np.array([0.50, 0.31, 0.14], np.float32)       # шоколад
    rc = (dark[None, None, :] * (1 - core[..., None])
          + bright[None, None, :] * core[..., None])
    rgb = rgb * (1 - rm[..., None]) + (rgb * 0.3 + rc * 0.7) * rm[..., None]

    return Image.fromarray(
        (np.clip(rgb, 0, 1) * 255).astype(np.uint8), 'RGB')


def main():
    t0 = time.time()
    dirpath, obj_path = resolve_dir()
    kd = parse_mtl(dirpath)
    V, mats = parse_obj(obj_path)

    # Склейка материалов по точному Kd (55 -> 7 групп).
    by_kd = {}
    for uuid, F in mats.items():
        assert uuid in kd, 'материал %s без Kd' % uuid
        by_kd.setdefault(kd[uuid], []).append(F)
    print('материалов %d -> групп по Kd: %d' % (len(mats), len(by_kd)),
          flush=True)

    groups = []
    for k, Fs in by_kd.items():
        F = np.concatenate(Fs)
        P = V[F.reshape(-1)]
        Vw, Fw = weld_position(P)
        groups.append(dict(V=Vw, F=Fw, kd=k, src='kd'))

    # Поворот вокруг Y: морда +X -> +Z (x'=-z, z'=x; без зеркалирования).
    for g in groups:
        v = g['V']
        g['V'] = np.stack([-v[:, 2], v[:, 1], v[:, 0]], 1).astype(np.float32)

    allV = np.concatenate([g['V'] for g in groups])
    print('габариты после поворота: %.2f x %.2f x %.2f м (модель уже в метрах)' % (
        np.ptp(allV[:, 0]), np.ptp(allV[:, 1]), np.ptp(allV[:, 2])),
        flush=True)
    ymin = allV[:, 1].min()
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

    # Стиль «Волги» (по требованию игрока): светло-серый trim/фары/бамперные
    # накладки (0.8) -> яркий хром; диски колёс из тёмно-серой группы
    # (0.133) -> серебро под хромированные колпаки, остальной пластик
    # (картер/тоннели) остаётся тёмным.
    CHROME = (0.92, 0.92, 0.95)
    DISC = (0.72, 0.72, 0.75)
    new_groups = []
    for g in groups:
        k = g['kd']
        if k[0] >= 0.79 and k[1] >= 0.79 and k[2] >= 0.79:
            g = dict(g, kd=CHROME)
        elif (abs(k[0] - 0.132868) < 1e-4 and abs(k[1] - 0.132868) < 1e-4):
            v, F, N = g['V'], g['F'], g['N']
            ctr = v[F].mean(1)
            # колёса: |x|>0.55, в радиусе 0.42 от (z=±1.30, y=0.34)
            d = np.sqrt((np.abs(ctr[:, 2]) - 1.30) ** 2
                        + (ctr[:, 1] - 0.34) ** 2)
            disc = (np.abs(ctr[:, 0]) > 0.55) & (d < 0.42)
            if disc.any() and (~disc).any():
                new_groups.append(dict(g, F=F[disc], N=N[disc], kd=DISC))
                new_groups.append(dict(g, F=F[~disc], N=N[~disc], kd=k))
                continue
        new_groups.append(g)
    groups = new_groups
    print('волга-стиль: хром/диски применены', flush=True)

    # Кузов (зелёный Kd в MTL): коричневая патина в стиле Волги —
    # текстура запечена, UV бокс-проекцией в [0,1] (flame_3d clamp).
    body = None
    for gr in groups:
        r, gg, b = gr['kd']
        if gg > r * 1.4 and gg > b * 1.2 and gg < 0.3:
            body = gr
    assert body is not None, 'зелёная группа кузова не найдена'
    tex = make_body_texture()
    tex.save(os.path.join(ROOT, 'niva_body_tex.png'))
    body['tex'] = tex
    v = body['V']
    lo = v.min(0)
    dx, dy, dz = (max(float(x), 1e-6) for x in np.ptp(v, 0))
    F, N = body['F'], body['N']
    Pc = v[F]                          # (n,3,3) позиции углов
    an = np.abs(N)
    dom = an.argmax(1)                 # 0:x 1:y 2:z
    uv = np.empty((len(F), 3, 2), np.float32)
    for i in range(len(F)):
        if dom[i] == 2:
            uu, vv = (Pc[i, :, 0] - lo[0]) / dx, (Pc[i, :, 1] - lo[1]) / dy
        elif dom[i] == 0:
            uu, vv = (Pc[i, :, 2] - lo[2]) / dz, (Pc[i, :, 1] - lo[1]) / dy
        else:
            uu, vv = (Pc[i, :, 0] - lo[0]) / dx, (Pc[i, :, 2] - lo[2]) / dz
        uv[i, :, 0] = uu
        uv[i, :, 1] = vv
    body['UV'] = uv
    print('кузов: UV бокс-проекция, текстура 1024² ->', flush=True)

    write_glb(groups)
    render_check(groups)
    print('done %.1fs' % (time.time() - t0))


def write_glb(groups):
    chunks = []

    def add(arr):
        b = arr if isinstance(arr, bytes) else arr.tobytes()
        pad = (4 - len(b) % 4) % 4
        chunks.append(b + b'\0' * pad)
        return len(chunks) - 1

    accessors, materials = [], []

    def acc(arr, ctype, atype, minmax=False):
        bv = add(arr)
        a = {'bufferView': bv, 'componentType': ctype, 'count': len(arr),
             'type': atype}
        if minmax:
            a['min'] = arr.min(axis=0).tolist()
            a['max'] = arr.max(axis=0).tolist()
        accessors.append(a)
        return len(accessors) - 1

    prims = []
    images, textures, samplers = [], [], []
    for g in groups:
        v, F, N = g['V'], g['F'], g['N']
        has_tex = 'tex' in g
        if has_tex:
            if not images:                 # одна общая текстура кузова
                bio = io.BytesIO()
                g['tex'].save(bio, 'JPEG', quality=88)
                images.append({'bufferView': add(bio.getvalue()),
                               'mimeType': 'image/jpeg'})
                samplers.append({'magFilter': 9729, 'minFilter': 9729,
                                 'wrapS': 33071, 'wrapT': 33071})
                textures.append({'sampler': 0, 'source': 0})
            pbr = {'baseColorFactor': [1.0, 1.0, 1.0, 1.0],
                   'baseColorTexture': {'index': 0},
                   'metallicFactor': 0.0, 'roughnessFactor': 0.6}
        else:
            r, gg, b = (min(x ** 2.2, 1.0) for x in g['kd'])  # sRGB->linear
            pbr = {'baseColorFactor': [r, gg, b, 1.0],
                   'metallicFactor': 0.0, 'roughnessFactor': 0.6}
        mat = {'name': 'body_tex' if has_tex
               else 'kd_%.2f_%.2f_%.2f' % g['kd'],
               'doubleSided': True, 'pbrMetallicRoughness': pbr}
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
            if has_tex:
                UVc = g['UV'][start:start + MAX_FACES].reshape(-1, 2)
                attrs['TEXCOORD_0'] = acc(UVc, 5126, 'VEC2')
            idx = acc(np.arange(len(Fc) * 3, dtype=np.uint32), 5125,
                      'SCALAR')
            prims.append({'attributes': attrs,
                          'indices': idx, 'material': mi, 'mode': 4})

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_niva_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'niva'}],
        'meshes': [{'name': 'niva', 'primitives': prims}],
        'materials': materials,
        'images': images,
        'textures': textures,
        'samplers': samplers,
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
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
            Vx = (v @ right * kx + 0.5) * W
            Vy = (0.5 - v @ upv * ky) * H
            ctr = v[F].mean(1)
            vis = (N @ view) > 0.02
            Fv, dv = F[vis], (ctr @ view)[vis]
            if not len(Fv):
                continue
            if 'tex' in g:
                ta = np.asarray(g['tex'], np.float32) / 255
                th, tw = ta.shape[:2]
                cu = g['UV'].mean(1)
                ui = np.clip((cu[:, 0] * (tw - 1)).astype(int), 0, tw - 1)
                vi = np.clip((cu[:, 1] * (th - 1)).astype(int), 0, th - 1)
                fcol = ta[vi, ui]
            else:
                fcol = np.tile(np.array(g['kd'], np.float32), (len(F), 1))
            shade = np.clip(N[vis] @ light, 0.15, 1.0)
            col = np.clip(fcol[vis] * shade[:, None], 0, 1)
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
