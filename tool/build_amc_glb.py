#!/usr/bin/env python3
"""Сборка GLB AMC AMX 1968 (assets/models/AMC_AMX_1968/AMC_AMX_1968.obj).

Источник: 159 794 треугольника, ОДИН текстурный материал (атлас 4096² RGBA,
альфа не используется — полностью непрозрачен). Модель в сантиметрах,
центрирована в нуле (габариты 1.77×1.37×4.16 м после масштабирования —
AMC AMX 1968). Морда УЖЕ в +Z (проверено офлайн-рендером tool/tmp_amc_orient.py:
решётка и фары на +Z-конце, фонари на -Z), поворот не нужен. Пайплайн как у
автобуса: corner-split+weld, масштаб *0.01 (см->м), низ на y=0, плоские
нормали, текстура в JPEG q88. «Патинирование» не добавляем — ржавые потёртости
уже вшиты в атлас источника (зелёный AMC с патиной, как Chevrolet).
По требованию игрока стёкла делаются дымчато-тёмными, бамперы/решётка/зеркала
— хромированными. ВАЖНО: рисовать ретушь прямо в атлас нельзя — UV-острова
между классами ГРАНИ Sharing (краска острова задевала кузовные панели;
проверено оверлеем tmp_amc_mask_overlay.png). Поэтому меши режутся на
примитивы по классам граней (classify_faces), и каждый класс получает свой
материал: кузов — оригинальный атлас; стёкла — тот же атлас с затемняющим
baseColorFactor (шейдер flame_3d умножает factor × текстура); хром — копия
атласа с высветлением (её сэмплируют только грани хрома, sharing не мешает).

Запуск: uv run --with numpy --with pillow python3 tool/build_amc_glb.py
"""
import io
import json
import os
import struct
import time

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DIR = os.path.join(ROOT, 'assets', 'models', 'AMC_AMX_1968')
OUT = os.path.join(ROOT, 'assets', 'models', 'traffic', 'amc_amx_1968.glb')
CHECK = os.path.join(ROOT, 'amc_check.png')
SCALE = 0.01  # сантиметры -> метры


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
    with open(os.path.join(DIR, 'AMC_AMX_1968.obj')) as f:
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
    print('parse %.1fs: V=%d VT=%d mats=%d' % (time.time() - t0, nv, len(VT),
                                               len(out)), flush=True)
    return V, VT, out


def classify_faces(V, F, N):
    """Маски граней: стёкла и хром (бамперы, решётка, зеркала).

    Координаты — метры после SCALE и опускания низа на y=0 (габариты
    1.77×1.37×4.16, z±2.078). Пороги подобраны по 4-видовому painter-рендеру
    (tool/tmp_amc_classify.py): лобовое — наклонное вверх перед кабиной;
    боковые — вертикальные у краёв выше пояса; заднее — за кабиной; крыша
    (ny>0.7, y>1.22) остаётся краской. Хром: передний/задний клин низа +
    выступающие зеркала у A-стоек.
    """
    ctr = V[F].mean(1)
    x, y, z = ctr[:, 0], ctr[:, 1], ctr[:, 2]
    nx, ny, nz = N[:, 0], N[:, 1], N[:, 2]
    glass = np.zeros(len(F), bool)
    chrome = np.zeros(len(F), bool)
    # лобовое стекло
    glass |= (y > 0.88) & (y < 1.38) & (z > 0.05) & (z < 1.05) \
             & (ny > 0.25) & (ny < 0.85)
    # боковые окна: только выше пояса дверей (иначе тёмная полоса на кузове)
    glass |= (np.abs(nx) > 0.7) & (y > 0.98) & (y < 1.32) & (np.abs(x) > 0.55)
    # заднее стекло
    glass |= (z < -0.45) & (z > -1.6) & (y > 0.98) & (y < 1.38) \
             & ((nz < -0.3) | (ny > 0.3)) & (ny < 0.85)
    glass &= ~((ny > 0.7) & (y > 1.22))          # крыша — не стекло
    # передний бампер (по всей ширине, низко)
    chrome |= (z > 1.80) & (y < 0.55)
    # решётка: центральная полоса между фарами
    chrome |= (z > 1.90) & (y >= 0.50) & (y < 0.80) & (np.abs(x) < 0.52)
    # задний бампер
    chrome |= (z < -1.85) & (y < 0.60)
    # зеркала у A-стоек
    chrome |= (np.abs(x) > 0.80) & (y > 0.88) & (y < 1.20) & (z > 0.1) & (z < 1.0)
    chrome &= ~glass
    return glass, chrome


def make_chrome_atlas(im):
    """Копия атласа с высветлением до хромированного серебра.

    Сэмплируется ТОЛЬКО примитивом хрома, поэтому общий с кузовом
    пространство островов не важно — кузов рисует оригинальным атласом.
    """
    rgb = np.asarray(im.convert('RGB'), np.float32) / 255.0
    lum = np.clip(rgb @ np.array([0.299, 0.587, 0.114], np.float32), 0, 1)
    silver = 0.18 + 0.88 * np.power(lum, 0.60)
    out = rgb * 0.15 + np.repeat(silver[..., None], 3, 2) * 0.85
    return Image.fromarray((np.clip(out, 0, 1) * 255).astype(np.uint8))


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
        assert tex is not None, 'у AMC один текстурный материал'
        P = V[F.reshape(-1)] * SCALE
        UVc = VT[np.clip(T.reshape(-1), 0, len(VT) - 1)]
        Vw, Fw, UW = weld_corners(P, UVc)
        groups.append(dict(V=Vw, F=Fw, UV=UW, kd=None, tex=tex, src=uuid))
        print('  %s tex: %d faces' % (uuid[:8], len(F)), flush=True)

    # низ на y=0 (модель уже в метрах после SCALE, поворот не нужен)
    allV = np.concatenate([g['V'] for g in groups])
    ymin = allV[:, 1].min()
    print('bounds y[%.3f,%.3f] -> сдвиг +%.3f' % (
        allV[:, 1].min(), allV[:, 1].max(), -ymin), flush=True)
    for g in groups:
        v = g['V']
        g['V'] = np.stack([v[:, 0], v[:, 1] - ymin, v[:, 2]],
                          1).astype(np.float32)

    # плоские нормали
    for g in groups:
        v, F = g['V'], g['F']
        a, b, c = v[F[:, 0]], v[F[:, 1]], v[F[:, 2]]
        n = np.cross(b - a, c - a)
        ln = np.linalg.norm(n, axis=1, keepdims=True)
        n = np.where(ln > 1e-12, n / np.maximum(ln, 1e-12),
                     np.array([0.0, 1.0, 0.0]))
        g['N'] = n.astype(np.float32)

    # --- классы граней дляSplitа по материалам (стёкла/хром/кузов) ----------
    for g in groups:
        if g['tex'] is not None:
            g['glass'], g['chrome'] = classify_faces(g['V'], g['F'], g['N'])
            print('  классы: стёкла %d, хром %d, кузов %d' % (
                g['glass'].sum(), g['chrome'].sum(),
                len(g['F']) - g['glass'].sum() - g['chrome'].sum()),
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

    # Две текстуры на материал-группу: 'orig' (кузов + стёкла через затемняющий
    # baseColorFactor) и 'bright' (хром — высветленная копия; её сэмплируют
    # только грани хрома, поэтому общий с кузовом атласное пространство не
    # важно). Кодируем по требованию, дедупликация по (имя, вариант).
    tex_index = {}

    def get_tex(g, variant):
        key = (g['tex'], variant)
        if key not in tex_index:
            im = Image.open(os.path.join(DIR, g['tex']))
            if variant == 'bright':
                im = make_chrome_atlas(im)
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
            tex_index[key] = len(textures) - 1
        return tex_index[key]

    # ВАЖНО: рендер flame_3d хранит индексы примитива как Uint16List
    # (third_party/flame_3d/.../mesh/surface.dart) — вершины с индексами
    # >65535 молча ломают геометрию (крыша AMC пропала именно из-за этого:
    # 479K вершин одним примитивом). Режем на чанки <= 20000 граней
    # (60K вершин, ~2 МБ буфер).
    MAX_FACES = 20000
    prims = []
    for gi, g in enumerate(groups):
        v, F, N = g['V'], g['F'], g['N']
        nF = len(F)
        classes = [
            ('glass', g.get('glass', np.zeros(nF, bool)), 'orig',
             [0.22, 0.24, 0.30, 1.0], 0.35),
            ('chrome', g.get('chrome', np.zeros(nF, bool)), 'bright',
             [1.0, 1.0, 1.0, 1.0], 0.25),
            ('body', np.ones(nF, bool), 'orig',
             [1.0, 1.0, 1.0, 1.0], 0.55),
        ]
        assigned = np.zeros(nF, bool)
        for cname, sel, variant, factor, rough in classes:
            sel = sel & ~assigned          # классы не пересекаются, порядок важен
            assigned |= sel
            idxs = np.nonzero(sel)[0]
            if not len(idxs):
                continue
            mat = {'name': cname + '_' + g['src'][:8], 'doubleSided': True,
                   'pbrMetallicRoughness': {
                       'baseColorFactor': factor,
                       'metallicFactor': 0.0, 'roughnessFactor': rough,
                       'baseColorTexture': {'index': get_tex(g, variant)}}}
            materials.append(mat)
            mi = len(materials) - 1
            for start in range(0, len(idxs), MAX_FACES):
                Fi = idxs[start:start + MAX_FACES]
                Fc = F[Fi]
                Nc = N[Fi]
                P = v[Fc.reshape(-1)]
                Nn = np.repeat(Nc, 3, axis=0)
                ap = acc(P, 5126, 'VEC3', minmax=True)
                an = acc(Nn, 5126, 'VEC3')
                attrs = {'POSITION': ap, 'NORMAL': an}
                if g['UV'] is not None:
                    uv = g['UV'][Fc.reshape(-1)].astype(np.float32)
                    uv[:, 1] = 1.0 - uv[:, 1]  # OBJ origin снизу -> glTF сверху
                    attrs['TEXCOORD_0'] = acc(uv, 5126, 'VEC2')
                idx = acc(np.arange(len(Fc) * 3, dtype=np.uint32), 5125,
                          'SCALAR')
                prims.append({'attributes': attrs,
                              'indices': len(accessors) - 1,
                              'material': mi, 'mode': 4})

    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_amc_glb'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'amc_amx_1968'}],
        'meshes': [{'name': 'amc_amx_1968', 'primitives': prims}],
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
    """Painter-алгоритмом: вид спереди/сзади/сбоку/сверху (цвет — сэмпл UV)."""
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
        # по классам граней: свой атлас/фактор (как в GLB-материалах)
        atlas_cache = {}
        for g in groups:
            v, F, N = g['V'], g['F'], g['N']
            Vx = (v @ right * kx + 0.5) * W
            Vy = (0.5 - v @ upv * ky) * H
            ctr = v[F].mean(1)
            vis = (N @ view) > 0.02
            shade_all = np.clip(N @ light, 0.15, 1.0)
            nF = len(F)
            for cname, sel, variant, factor, _rough in [
                    ('glass', g.get('glass', np.zeros(nF, bool)), 'orig',
                     np.array([0.22, 0.24, 0.30]), 0),
                    ('chrome', g.get('chrome', np.zeros(nF, bool)), 'bright',
                     np.ones(3), 0),
                    ('body', np.ones(nF, bool), 'orig', np.ones(3), 0)]:
                sel = sel & vis
                idxs = np.nonzero(sel)[0]
                if not len(idxs):
                    continue
                if (g['tex'], variant) not in atlas_cache:
                    im = Image.open(os.path.join(DIR, g['tex']))
                    if variant == 'bright':
                        im = make_chrome_atlas(im)
                    atlas_cache[(g['tex'], variant)] = np.asarray(
                        im.convert('RGB'), np.float32) / 255.0
                a = atlas_cache[(g['tex'], variant)]
                Fv = F[idxs]
                dv = (ctr[idxs] @ view)
                shade = shade_all[idxs]
                uvc = g['UV'][Fv].mean(1)
                uvc[:, 1] = 1.0 - uvc[:, 1]
                ui = np.clip((uvc * np.array([a.shape[1], a.shape[0]])).astype(int),
                             0, [a.shape[1] - 1, a.shape[0] - 1])
                col = a[ui[:, 1], ui[:, 0]] * factor[None, :] * shade[:, None]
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
