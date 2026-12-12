#!/usr/bin/env python3
"""Сборка GLB Ford Mustang (assets/models/traffic/mustang2.obj)

По требованию игрока: кузов ЖЁЛТЫЙ и состаренный «в стиле Chevrolet» —
та же патинированная палитра, что у Buick (сильное выцветание/пыль,
острова грунта, грязь, потёки, ржавчина Chevrolet), только база жёлтая.
Остальные материалы как были: бамперы/решётка/диски хром (0.83), стёкла
серые, фары белые с эмиссией, покрышки чёрные.

Исходник mustang2.obj (результат tool/process_mustang.py) уже в игровых
координатах: длина 4.84 м, низ на y=0, морда +Z — нормализация не нужна.
UV в OBJ нет — кузову бокс-проекция в [0,1] (flame_3d clamp), остальные
plain-Kd (sRGB -> linear как везде). Чанки <=20000 граней (Uint16).

Запуск: uv run --with numpy --with pillow python3 tool/build_mustang_glb.py
"""
import io
import json
import os
import struct
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, 'assets', 'models', 'traffic', 'mustang2.obj')
MTL = os.path.join(ROOT, 'assets', 'models', 'traffic', 'mustang2.mtl')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'mustang.glb')
CHECK = os.path.join(ROOT, 'mustang_check.png')
MAX_FACES = 20000
# Кузов разбит на два материала (проверено рендером mustang_mats2.png):
# 645e6619 — основные панели (крыша/капот/крылья), 2d0ead31 — двери и
# нижние боковины. Оба красим жёлтой патиной; 6618a5af — стёкла (не
# трогаем), 8f277bdf — салон, dd0924a1/b4bee590 — хром.
BODIES = ['645e6619-66f5-49b5-a3db-0986682e171d',
          '2d0ead31-27c2-43b0-b87e-32a9267fe314']


def parse_mtl():
    kd, ke, cur = {}, {}, None
    for line in open(MTL):
        if line.startswith('newmtl'):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('Kd') and cur:
            kd[cur] = tuple(float(x) for x in line.split()[1:4])
        elif line.startswith('Ke') and cur:
            ke[cur] = tuple(float(x) for x in line.split()[1:4])
    return kd, ke


def parse_obj():
    t0 = time.time()
    V, mats, cur = [], {}, None
    for line in open(SRC):
        c = line[:2]
        if c == 'v ':
            q = line.split()
            V.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('usemtl'):
            cur = line.split(None, 1)[1].strip()
        elif c == 'f ' and cur:
            mats.setdefault(cur, []).append(
                [int(t.split('/')[0]) - 1 for t in line.split()[1:4]])
    V = np.array(V, np.float64)
    print('parse %.1fs: V=%d mats=%d' % (time.time() - t0, len(V),
                                         len(mats)), flush=True)
    return V, mats


def make_body_skin(seed=7):
    """Жёлтый кузов «старина в стиле Chevrolet».

    ВАЖНО: бокс-проекция UV рвётся на рёбрах/скруглениях, поэтому все
    пятна текстуры должны быть МЕЛКИМИ (октавы 40..180) и
    низкоконтрастными — иначе соседние факеты дают «камуфляж».
    Детерминирован."""
    rng = np.random.default_rng(seed)
    H = W = 1024

    def octave(cells, amp):
        small = (rng.random((cells, cells)) * 255).astype(np.uint8)
        big = np.asarray(
            Image.fromarray(small).resize((W, H), Image.BILINEAR),
            np.float32) / 255.0
        return (big - 0.5) * amp

    # 1) База: жёлтый, мягкие перетекания тона крупномасштабно и
    #    ОЧЕНЬ слабые
    noise = octave(9, 0.5) + octave(23, 0.3) + octave(59, 0.2)
    g = np.array([212, 172, 58], np.float32) / 255.0
    rgb = g[None, None, :] * (1.0 + noise[..., None] * 0.10)

    # 2) Лёгкое выцветание/пыль
    lum = rgb @ np.array([0.299, 0.587, 0.114], np.float32)
    rgb = lum[..., None] + (rgb - lum[..., None]) * 0.85
    rgb *= 1.0 - 0.05 * np.clip(noise, 0, 1)[..., None]

    # 3) Мелкозернистая «усталость» краски: мрамор 41..163 клетки,
    #    амплитуда ~+-8% — на любом масштабе UV выглядит однородно
    marble = octave(41, 0.7) + octave(89, 0.5) + octave(163, 0.35)
    rgb *= (1.0 + marble[..., None] * 0.16)

    # 4) Мелкие очажки ржавчины (палитра Chevrolet): высокие частоты,
    #    редкие, умеренный контраст
    rust_n = octave(53, 0.9) + octave(127, 0.5)
    rust_s = rng.random((H, W), dtype=np.float32)
    core = np.clip((rust_n - 0.30) * 3.2, 0, 1) * (0.4 + rust_s * 0.6)
    rm = np.clip(core * 0.85, 0, 0.75)[..., None]
    dark = np.array([0.38, 0.22, 0.15], np.float32)
    bright = np.array([0.62, 0.35, 0.16], np.float32)
    rc = dark[None, None, :] * (1 - core[..., None]) \
        + bright[None, None, :] * core[..., None]
    rgb = rgb * (1 - rm) + rc * rm

    # 5) Мелкие задиры грунта (краска стёрта): редкие
    pr_n = octave(97, 0.8) + octave(181, 0.4)
    pm = np.clip((pr_n - 0.36) * 2.5, 0, 0.55)[..., None]
    prim_col = np.array([0.56, 0.55, 0.53], np.float32)[None, None, :]
    rgb = rgb * (1 - pm) + prim_col * pm

    # 6) Пыль-грязь равномерно (крупномасштабно, слабо)
    dirt = np.array([0.50, 0.46, 0.38], np.float32)
    gm = np.clip(noise * 1.1 - 0.12, 0, 0.18)[..., None]
    rgb = rgb * (1 - gm) + (rgb * 0.8 + dirt * 0.2) * gm

    return Image.fromarray(
        (np.clip(rgb, 0, 1) * 255).astype(np.uint8), 'RGB')


def main():
    t0 = time.time()
    kd, ke = parse_mtl()
    V, mats = parse_obj()

    # Низ на y=0 (после process_mustang уже так, но проверим)
    ymin = V[:, 1].min()
    if abs(ymin) > 1e-6:
        V = V - np.array([0, ymin, 0])

    groups = []
    for uuid, faces in mats.items():
        F = np.array(faces, np.int64)
        P = V[F.reshape(-1)]
        # варим по позиции (UV нет)
        key = np.round(P * 1e5).astype(np.int64)
        _, inv = np.unique(key, axis=0, return_inverse=True)
        inv = inv.ravel()
        n = int(inv.max()) + 1
        Vw = np.zeros((n, 3), np.float64)
        Vw[inv] = P
        Fw = inv.reshape(-1, 3).astype(np.int32)
        a, b, c = Vw[Fw[:, 0]], Vw[Fw[:, 1]], Vw[Fw[:, 2]]
        nn = np.cross(b - a, c - a)
        ln = np.linalg.norm(nn, axis=1, keepdims=True)
        nn = np.where(ln > 1e-12, nn / np.maximum(ln, 1e-12),
                      np.array([0.0, 1.0, 0.0]))
        groups.append(dict(V=Vw.astype(np.float32), F=Fw, UV=None,
                           kd=kd.get(uuid, (0.5, 0.5, 0.5)),
                           ke=ke.get(uuid), src=uuid))
        print('  %s: %d faces' % (uuid[:16], len(Fw)), flush=True)

    # Кузов (оба материала) -> жёлтый возраст-скин. UV — бокс-проекция
    # по ВЕРШИННОЙ нормали (не по нормали грани!): на скруглениях гранная
    # normal рwёт dom между соседними факетами и даёт рваный «камуфляж».
    # Вершинная normal плавно меняется, dom стабилен — UV непрерывны.
    skin = make_body_skin()
    skin.save(os.path.join(ROOT, 'mustang_body_tex.png'))
    for src in BODIES:
        body = next(g for g in groups if g['src'] == src)
        body['texobj'] = skin
        v, F = body['V'], body['F']
        lo = v.min(0)
        d = (max(float(x), 1e-6) for x in np.ptp(v, 0))
        dx, dy, dz = d
        # вершинные нормали (сумма векторных площадей)
        a, b, c = v[F[:, 0]], v[F[:, 1]], v[F[:, 2]]
        fn = np.cross(b - a, c - a)
        nV = len(v)
        vn = np.zeros((nV, 3))
        for k in range(3):
            np.add.at(vn, F[:, k], fn)
        vn /= np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-12)
        dom = np.abs(vn).argmax(1)          # (nV,)
        uv = np.empty((len(F), 3, 2), np.float32)
        for k in range(3):                  #corner of each face
            p = v[F[:, k]]
            dm = dom[F[:, k]]
            u = np.where(dm == 2, (p[:, 0] - lo[0]) / dx,
                         np.where(dm == 0, (p[:, 2] - lo[2]) / dz,
                                  (p[:, 0] - lo[0]) / dx))
            w = np.where(dm == 2, (p[:, 1] - lo[1]) / dy,
                         np.where(dm == 0, (p[:, 2] - lo[2]) / dz,
                                  (p[:, 1] - lo[1]) / dy))
            uv[:, k, 0] = u
            uv[:, k, 1] = w
        body['UV'] = uv
        print('кузов %s: жёлтый скин, UV по вершинной нормали' % src[:8],
              flush=True)

    write_glb(groups)
    render_check(groups)
    print('done %.1fs' % (time.time() - t0))


def _normals(v, F):
    a, b, c = v[F[:, 0]], v[F[:, 1]], v[F[:, 2]]
    n = np.cross(b - a, c - a)
    ln = np.linalg.norm(n, axis=1, keepdims=True)
    # ВАЖНО: fallback float64 тянул бы весь np.where в float64 — GLB
    # получил бы 8-байтовые нормали при VEC3/float32 и GPU читал бы
    # мусор («камуфляж» из чёрных треугольников). Явно float32!
    return np.where(ln > 1e-12, n / np.maximum(ln, 1e-12),
                    np.array([0.0, 1.0, 0.0])).astype(np.float32)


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

    img_cache = {}

    def get_img(img):
        key = id(img)
        if key in img_cache:
            return img_cache[key]
        buf = io.BytesIO()
        img.save(buf, format='JPEG', quality=88)
        bv = add(np.frombuffer(buf.getvalue(), np.uint8))
        images.append({'bufferView': bv, 'mimeType': 'image/jpeg'})
        textures.append({'sampler': 0, 'source': len(images) - 1})
        img_cache[key] = len(textures) - 1
        return img_cache[key]

    prims = []
    for g in groups:
        v, F = g['V'], g['F']
        N = _normals(v, F)
        for start in range(0, len(F), MAX_FACES):
            Fc = F[start:start + MAX_FACES]
            Nc = N[start:start + MAX_FACES]
            P = v[Fc.reshape(-1)]
            Nn = np.repeat(Nc, 3, axis=0)
            ap = acc(P, 5126, 'VEC3', minmax=True)
            an = acc(Nn, 5126, 'VEC3')
            attrs = {'POSITION': ap, 'NORMAL': an}
            if g.get('texobj') is not None:
                # UV запечены ПО ГРАНЯМ (nF,3,2) — срез по тем же
                # граням, что и Fc, reshape в углы. (Индексация по ID
                # вершин здесь была багом: GPU получал мусор.)
                uv = g['UV'][start:start + MAX_FACES] \
                    .reshape(-1, 2).astype(np.float32)
                uv[:, 1] = 1.0 - uv[:, 1]
                attrs['TEXCOORD_0'] = acc(uv, 5126, 'VEC2')
                mat = {'name': 'skin_' + g['src'][:8], 'doubleSided': True,
                       'pbrMetallicRoughness': {
                           'baseColorFactor': [1, 1, 1, 1],
                           'metallicFactor': 0.0, 'roughnessFactor': 0.6,
                           'baseColorTexture': {'index': get_img(
                               g['texobj'])}}}
            else:
                r, gg, b = (min(x ** 2.2, 1.0) for x in g['kd'])
                mat = {'name': 'kd_' + g['src'][:8], 'doubleSided': True,
                       'pbrMetallicRoughness': {
                           'baseColorFactor': [r, gg, b, 1.0],
                           'metallicFactor': 0.0, 'roughnessFactor': 0.6}}
                if g['ke'] is not None:
                    mat['emissiveFactor'] = [min(x, 1.0) for x in g['ke']]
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
        'asset': {'version': '2.0', 'generator': 'build_mustang_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'mustang'}],
        'meshes': [{'name': 'mustang', 'primitives': prims}],
        'materials': materials,
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
        'images': images,
        'textures': textures,
        'samplers': [{'magFilter': 9729, 'minFilter': 9729,
                      'wrapS': 33071, 'wrapT': 33071}],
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
            v, F = g['V'], g['F']
            N = _normals(v, F)
            Vx = (v @ right * kx + 0.5) * W
            Vy = (0.5 - v @ upv * ky) * H
            ctr = v[F].mean(1)
            vis = (N @ view) > 0.02
            Fv, dv = F[vis], (ctr @ view)[vis]
            if not len(Fv):
                continue
            shade = np.clip(N[vis] @ light, 0.15, 1.0)
            if g.get('texobj') is not None:
                a = np.asarray(g['texobj'].convert('RGB'),
                               np.float32) / 255.0
                U = g['UV']
                uvc = U.mean(1)[vis] % 1.0
                ui = np.clip(
                    (uvc * np.array([a.shape[1], a.shape[0]])).astype(int),
                    0, [a.shape[1] - 1, a.shape[0] - 1])
                col = a[ui[:, 1], ui[:, 0]] * shade[:, None]
            else:
                col = np.clip(np.array(g['kd'])[None, :] * shade[:, None],
                              0, 1)
            col = np.clip(col, 0, 1)
            order = Fv[np.argsort(-dv)]
            for f in order:
                dr.polygon([(Vx[i], Vy[i]) for i in f],
                           fill=tuple((col[np.where((Fv == f).all(1))
                                       [0][0]] * 255).astype(int).tolist()))
        dr.text((6, 4), name, fill=(255, 255, 0))
        imgs.append(img)
    sheet = Image.new('RGB', (W * 2, H * 2), (30, 30, 30))
    for i, im in enumerate(imgs):
        sheet.paste(im, ((i % 2) * W, (i // 2) * H))
    sheet.save(CHECK)
    print('check render -> %s' % CHECK)


if __name__ == '__main__':
    main()
