#!/usr/bin/env python3
"""Сборка GLB школьного автобуса (assets/models/school_bus/school_bus.obj).

Источник: 58K полигонов, 12 материалов (5 текстурных: атлас кузова 4096²
с надписями WEST LAKE HIGH SCHOOL / STOP / SCHOOL BUS, колёса, интерьер,
стёкла фар, номерной знак). Морда УЖЕ в +Z (wheel_FL/FR при z~+5,
rear_door при z~-5.7, фары при z~+5.6), габариты 3.02×2.76×11.67 м —
модель уже в метрах, поворот не нужен. Децимация не требуется. Пайплайн:
corner-split+weld для текстурных материалов, склейка plain-материалов
по Kd, низ на y=0, плоские нормали, Kd sRGB -> linear, текстуры в JPEG q88.
По требованию игрока текстуры «стареют» (age_texture): каталожно-жёлтый
приглушается к пыльно-охристому, добавляются мягкие пятна грязи, лёгкие
вертикальные потёки и редкая ржавчина (палитра патинированного
Chevrolet) — как потёртая зелёная ВАЗ-2101. Seed детерминирован
по имени файла текстур.

Запуск: uv run --with numpy --with pillow python3 tool/build_school_bus_glb.py
"""
import io
import json
import os
import struct
import time
import zlib

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'school_bus')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'school_bus.glb')
CHECK = os.path.join(ROOT, 'school_bus_check.png')

# Децимация не нужна: 58K полигонов — приемлемо для игры как есть.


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
    with open(os.path.join(DIR, 'school_bus.obj')) as f:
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


def age_texture(im, name, strength=1.0):
    """Потёртый вид: десатурация, затемнение, грязевые пятна, потёки.

    Делает каталожно-яркий школьный жёлтый приглушённым и слегка грязным —
    референс: потёртая зелёная ВАЗ-2101. Alpha-канал сохраняется. Одинаковый
    результат для одного и того же имени файла (seed = crc32) — контрольный
    рендер и GLB видят одну и ту же текстуру.
    """
    rng = np.random.default_rng(zlib.crc32(os.path.basename(name).encode()))
    alpha = im.getchannel('A') if im.mode == 'RGBA' else None
    rgb = np.asarray(im.convert('RGB'), np.float32) / 255.0
    H, W = rgb.shape[:2]
    s = float(strength)

    # 1) Десатурация (28% к серому) + общее затемнение до 88%
    lum = rgb @ np.array([0.299, 0.587, 0.114], np.float32)
    rgb = lum[..., None] + (rgb - lum[..., None]) * (1.0 - 0.28 * s)
    rgb *= 1.0 - 0.12 * s

    # 2) Мультиоктавенная грязь: мягкие тёпло-серые пятна
    noise = np.zeros((H, W), np.float32)
    for cells, amp in ((5, 0.55), (13, 0.30), (39, 0.15)):
        small = (rng.random((cells, max(cells * H // max(W, 1), 2)))
                 * 255).astype(np.uint8)
        big = np.asarray(
            Image.fromarray(small).resize((W, H), Image.BILINEAR),
            np.float32) / 255.0
        noise += (big - 0.5) * amp
    spots = np.clip(noise - 0.10, 0, 1) * 2.6 * s          # только выпуклости
    dirt = np.array([0.42, 0.37, 0.29], np.float32)
    gm = np.clip(spots, 0, 0.38)[..., None]
    rgb = rgb * (1 - gm) + (rgb * 0.60 + dirt * 0.40) * gm

    # 3) Вертикальные потёки (дождь с крыши): полосы по X, размытые по Y
    cols = (rng.random((max(W // 24, 8), 1)) * 255).astype(np.uint8)
    streak = np.asarray(
        Image.fromarray(cols).resize((W, H), Image.BILINEAR), np.float32) / 255.0
    ygrad = np.linspace(0.15, 1.0, H, dtype=np.float32)[:, None]
    rgb *= (1.0 - np.clip(streak - 0.55, 0, 1) * 0.16 * ygrad * s)[..., None]

    # 4) Ржавчина (как патина Chevrolet): редкие рыжевато-коричневые
    #    острова с рваной каймой и зернистой серединой
    rust_n = np.zeros((H, W), np.float32)
    for cells, amp in ((7, 1.0), (19, 0.7), (45, 0.4)):
        small = (rng.random((cells, max(cells * H // max(W, 1), 2)))
                 * 255).astype(np.uint8)
        big = np.asarray(
            Image.fromarray(small).resize((W, H), Image.BILINEAR),
            np.float32) / 255.0
        rust_n += (big - 0.5) * amp
    rust_mask = np.clip(rust_n - 0.09, 0, 1) * 4.5
    # зернистость внутри островов — ржавчина не плоская
    speck = rng.random((H, W), dtype=np.float32)
    rust_mask = np.clip(rust_mask * (0.45 + speck * 1.2), 0, 0.82)
    # палитра Chevrolet: тёмный бурый (90,45,35) -> ярко-рыжий (155,80,35);
    # краснее и темнее грязи, чтобы читалась как ржавчина, а не пятно
    t = np.clip(noise + 0.5, 0, 1)[..., None]
    rust_col = (np.array([0.35, 0.18, 0.14], np.float32) * (1 - t)
                + np.array([0.61, 0.31, 0.14], np.float32) * t)
    rm = (rust_mask * 0.95 * s)[..., None]
    rgb = rgb * (1 - rm) + (rgb * 0.30 + rust_col * 0.70) * rm

    # 5) Мелкий песок/шум
    rgb += (rng.random((H, W, 1), dtype=np.float32) - 0.5) * 0.025 * s

    rgb = np.clip(rgb, 0, 1)
    out = Image.fromarray((rgb * 255).astype(np.uint8))
    if alpha is not None:
        out = out.convert('RGBA')
        out.putalpha(alpha)
    return out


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
    """Автобус: децимация не нужна — возвращаем как есть."""
    return V.astype(np.float32), F.astype(np.int32), UV


def main():
    t0 = time.time()
    kd, maps = parse_mtl()
    V, VT, mats = parse_obj()

    groups = []  # dicts: V,F,UV|None, kd|None, tex|None
    for uuid, (F, T) in mats.items():
        tex = maps.get(uuid)
        if tex is not None:
            # corner-split по (v,vt) -> weld
            P = V[F.reshape(-1)]
            UVc = VT[np.clip(T.reshape(-1), 0, max(len(VT) - 1, 0))]
            Vw, Fw, UW = weld_corners(P, UVc)
            Vd, Fd, UVd = decimate(Vw, Fw, UW, None)
            groups.append(dict(V=Vd, F=Fd, UV=UVd, kd=None, tex=tex,
                               src=uuid))
        else:
            # ре-индексация: в меш только вершины, на которые ссылается группа
            uniq, inv = np.unique(F, return_inverse=True)
            Vd, Fd, _ = decimate(V[uniq], inv.reshape(-1, 3).astype(np.int32),
                                 None, None)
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

    # --- трансформ: поворот не нужен (морда уже +Z, метры); низ на y=0 ----
    allV = np.concatenate([g['V'] for g in groups])
    ymin = allV[:, 1].min()
    print('bounds y[%.2f,%.2f] -> сдвиг +%.2f' % (
        allV[:, 1].min(), allV[:, 1].max(), -ymin), flush=True)
    for g in groups:
        v = g['V']
        g['V'] = np.stack([v[:, 0], v[:, 1] - ymin, v[:, 2]],
                          1).astype(np.float32)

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
            im = age_texture(Image.open(os.path.join(DIR, g['tex'])), g['tex'])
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
        'asset': {'version': '2.0', 'generator': 'build_school_bus_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'school_bus'}],
        'meshes': [{'name': 'school_bus', 'primitives': prims}],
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
    views = {'front(+Z)': (0, 0, 1), 'rear(-Z)': (0, 0, -1),
             'side(+X)': (1, 0, 0), 'top(+Y)': (0, 1, 0)}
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
                im = age_texture(Image.open(os.path.join(DIR, g['tex'])),
                                 g['tex']).convert('RGB')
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
    sheet = Image.new('RGB', (W * 2, H * 2), (0, 0, 0))
    for i, im in enumerate(imgs):
        r, c = divmod(i, 2)
        sheet.paste(im, (c * W, r * H))
    sheet.save(CHECK)
    print('check render ->', CHECK)


if __name__ == '__main__':
    main()
