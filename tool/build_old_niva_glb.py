#!/usr/bin/env python3
"""Сборка GLB старой Нивы (assets/models/old_niva/).

Источник: 87 616 треугольников, 6 текстурных материала (4 непрозрачных
4096²/2048² → JPEG; 2 с альфой — стёкла/фары → PNG BLEND). Модель
отцентрована в нуле, длина ~13.93 юнитов вдоль Z — нормализуем реальной
длиной старой Нивы: 3.94 м; низ опускается на y=0. Морда проверяется
рендером tool-чекера (при необходимости разворот 180° по Y). Пайплайн как
у VAZ-2107: corner-split+weld, плоские нормали, UV в [0,1] — тайлинга нет,
сэмплер CLAMP. Чанки ≤20000 граней (самый большой материал 29 173 — режется).

Запуск: uv run --with numpy --with pillow python3 tool/build_old_niva_glb.py
"""

import io
import json
import os
import struct
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'old_niva')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'old_niva.glb')
CHECK = os.path.join(ROOT, 'old_niva_check.png')
MAX_FACES = 20000   # Uint16-индексы flame_3d: примит ≤ 65535 вершин
TARGET_LEN = 3.94   # реальная длина старой Нивы (с бамперами)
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
    with open(os.path.join(DIR, 'old_niva.obj')) as f:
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



BODY_ATLAS = '2087b8b0-3e80-4b8b-98ec-f5e95d05803f'
ORANGE_ATLASES = ('2087b8b0-3e80-4b8b-98ec-f5e95d05803f',
                  '5192f28e-2400-4777-8b9c-96c15b23e638')
_TEX_CACHE = {}


def _rgb2hsv(rgb):
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    mx = rgb.max(-1)
    mn = rgb.min(-1)
    d = mx - mn
    h = np.zeros_like(mx)
    m = d > 1e-6
    i = m & (mx == r)
    h[i] = ((g - b)[i] / d[i]) % 6
    i = m & (mx == g) & (mx != r)
    h[i] = (b - r)[i] / d[i] + 2
    i = m & (mx == b) & (mx != r) & (mx != g)
    h[i] = (r - g)[i] / d[i] + 4
    h *= 60.0
    s = np.where(mx > 1e-6, d / np.maximum(mx, 1e-6), 0.0)
    return h, s, mx


def _hsv2rgb(h, s, v):
    c = v * s
    hp = np.clip(h, 0, 359.999) / 60.0
    x = c * (1 - np.abs(hp % 2 - 1))
    z = np.zeros_like(hp)
    sec = np.floor(hp).astype(int) % 6
    r = np.select([sec == 0, sec == 1, sec == 2, sec == 3, sec == 4],
                  [c, x, z, z, x], default=c)
    g = np.select([sec == 0, sec == 1, sec == 2, sec == 3, sec == 4],
                  [x, c, c, x, z], default=z)
    b = np.select([sec == 0, sec == 1, sec == 2, sec == 3, sec == 4],
                  [z, z, x, c, c], default=x)
    m0 = v - c
    return np.stack([r + m0, g + m0, b + m0], -1)


def recolor_brown(rgb, seed=7):
    """Оранжевый кузов -> коричневый (требование игрока 12 дек 2026).

    По Hue: оранжевые/янтарные пиксели (12-55 град, S>0.28, V>0.12)
    уходят в красно-коричневый (H-8 град, S*0.85, V*0.58). Хром/зелень/
    стёкла/серые диски не затрагиваются. Детерминирован (seed не влияет
    на сам перекрас — только на грязь ниже).
    """
    h, s, v = _rgb2hsv(rgb)
    orange = (h >= 12) & (h <= 55) & (s > 0.28) & (v > 0.12)
    h2 = h.copy()
    s2 = s.copy()
    v2 = v.copy()
    h2[orange] = np.clip(h[orange] - 8.0, 4.0, 60.0)
    s2[orange] = s[orange] * 0.85
    v2[orange] = v[orange] * 0.58
    return np.clip(_hsv2rgb(h2, s2, v2), 0, 1)


def add_grime(rgb, amount=1.0, seed=9):
    """Грязь «более чем у Волги»: тёмная грязь + пыль + потёки.

    Мультиоктавенная шумовая маска (до ~55% покрытия при amount=1),
    вертикальные потёки с крыши и мелкая пыль-крапинка.
    """
    rng = np.random.default_rng(seed)
    H, W = rgb.shape[:2]

    def octave(cells, amp):
        small = (rng.random((cells, cells)) * 255).astype(np.uint8)
        big = np.asarray(
            Image.fromarray(small).resize((W, H), Image.BILINEAR),
            np.float32) / 255.0
        return (big - 0.5) * amp

    noise = octave(6, 0.7) + octave(17, 0.45) + octave(47, 0.25)
    mud = np.array([0.17, 0.13, 0.09], np.float32)   # сырая тёмная грязь
    dust = np.array([0.45, 0.37, 0.26], np.float32)  # сухая пыль
    m = np.clip(noise * 1.7 - 0.06, 0, 0.55) * amount
    dry = np.clip(noise * 1.1 + 0.15, 0, 1)[..., None]
    gcol = mud[None, None, :] * (1 - dry * 0.5) + dust[None, None, :] * (dry * 0.5)
    out = rgb * (1 - m[..., None]) + gcol * m[..., None]
    cols = (rng.random((max(W // 20, 8), 1)) * 255).astype(np.uint8)
    streak = np.asarray(
        Image.fromarray(cols).resize((W, H), Image.BILINEAR),
        np.float32) / 255.0
    ygrad = np.linspace(0.15, 1.0, H, dtype=np.float32)[:, None]
    sm = np.clip(streak - 0.52, 0, 1) * 1.8 * ygrad * 0.45 * amount
    out *= (1.0 - sm[..., None] * 0.35)
    speck = (rng.random((H, W)) > 0.996).astype(np.float32)
    out += speck[..., None] * 0.10 * amount
    return np.clip(out, 0, 1)


def processed_texture(name):
    """Загруженный+обработанный атлас: даунскейл<=2048, оранжевый->коричневый,
    грязь на кузовном. Кэшируется (используется и GLB, и render_check)."""
    if name in _TEX_CACHE:
        return _TEX_CACHE[name]
    im = Image.open(os.path.join(DIR, name))
    if max(im.size) > 2048:
        im = im.resize((2048, 2048), Image.LANCZOS)
    alpha = im.getchannel('A') if im.mode == 'RGBA' else None
    rgb = np.asarray(im.convert('RGB'), np.float32) / 255.0
    if name.startswith(ORANGE_ATLASES):
        rgb = recolor_brown(rgb)
    if name.startswith(BODY_ATLAS):
        rgb = add_grime(rgb, amount=1.0)
    out = Image.fromarray((rgb * 255).astype(np.uint8), 'RGB')
    if alpha is not None:
        out.putalpha(alpha)
    _TEX_CACHE[name] = out
    return out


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
            im = processed_texture(name)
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

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_old_niva_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'old_niva'}],
        'meshes': [{'name': 'old_niva', 'primitives': prims}],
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
                    processed_texture(g['tex']).convert('RGB'),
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
