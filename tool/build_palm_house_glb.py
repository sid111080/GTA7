#!/usr/bin/env python3
"""Сборка GLB пальмы и дома (assets/palm, assets/house1).

19 дек 2026 (переработка по требованию игрока):
  * houses 2/3 убраны из игры — печём только palm и house1;
  * V-флип: OBJ-текстуры имеют origin снизу, flame_3d семплирует glTF
    без флипа — без перевода дверь/окна дома и крона пальмы в игре
    оказывались ВВЕРХ НОГАМИ (как в конвейере машин build_gaz24_glb.py);
  * пальма децимируется КАЧЕСТВЕННО: листья — quadric-децимация
    fast_simplification ПО КАЖДОМУ МАТЕРИАЛУ отдельно, с переносом UV
    через историю коллапсов (union-find): упрощённая вершина наследует
    UV исходной вершины, в которую её схлопнули — в отличие от старой
    кластеризации со средним UV (клетка 0.2 м!) это не размывает
    текстуры листьев (прежний «мыльный» результат); ствол и сухие
    ветки (скан-меш, quadric на них застревает) — кластеризация по
    позиции с мелкой клеткой 0.08 м;
  * материалы с ОДНИМ и тем же текстурным файлом делят одну ячейку
    атласа (у house1 mat_0/mat_1 — одна текстура, раньше занимали две);
  * нормали сглаживаются: среднее нормалей граней, общие углы
    (позиция+UV) — убирает диагональные полосы flat-шейдинга;
  * дома нормализуются: низ на y=0, максимальный горизонтальный габарит
    12 м (в dart коллизии берут оттуда же печатаемые размеры).

Запуск: venv/bin/python3 tool/build_palm_house_glb.py
"""
import glob
import io
import json
import os
import struct

import numpy as np
from PIL import Image

import fast_simplification as fs

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CELL = 512  # сторона ячейки атласа

MODELS = [
    # 20 дек 2026: пальму больше НЕ здесь — её запечатывает процедурный
    # генератор tool/build_palm_procedural_glb.py (скан-вариант не устраивал;
    # бэкап скана: assets/palm/palm_scan_backup.glb). Здесь остаётся только дом.
    ('house1', 'house1', 'house1.glb', 12.0),
]
SRC = {
    'palm': ('palm/model.obj', 'palm/model.mtl'),
    'house1': ('house1/WRELQB5ZIDWBDO4UCIR67ZBEH.obj',
               'house1/WRELQB5ZIDWBDO4UCIR67ZBEH.mtl'),
}

# Пальма: бюджет граней на материал.
# Крона-листья — quadric-децимация fast_simplification (UV через историю
# коллапсов). Ствол и ветки — скан-меш с non-manifold-геометрией, где
# quadric застревает на 60%+: там кластеризация вершин по позиции
# (UV — среднее по ячейке; на коре/ветках размытие не заметно).
# GTV_upper_bark_Mat — 665 граней, оставляем целиком.
# 19 дек 2026 (итерация 2 по жалобе «пальма выглядит ужасно»):
# сухие/мёртвые листья (чёрные осколки в кроне и у основания) УБРАНЫ
# из запечённой модели; зелёные листья — бюджет выше (гуще крона) и
# подкраска атласа в зелёный (исходные текстуры желтовато-сухие);
# стволу (GTV_scan_trunk_Mat без map_Kd) генерируется процедурная
# волокнистая кора вместо однотонной заливки.
# Итог ≈ 19k граней на пальму.
PALM_BUDGET = {
    'GTV_leaf_1_Mat': 4000,
    'GTV_leaf_2_Mat': 4000,
    'GTV_leaf_3_Mat': 4000,
}
PALM_CLUSTER = {  # материал -> клетка кластеризации по позиции (м)
    'GTV_scan_trunk_Mat': 0.08,
    'GTV_branch_Mat': 0.08,
}
PALM_SKIP = {  # не запечём: сухие/мёртвые листья — чёрные осколки
    'GTV_dry_leaf_Mat',
    'GTV_Dead_Leaf_Mat',
    'GTV_branch_dry_Mat',
}
# Подкраска атласа: материал -> (сдвиг тона PIL HSV 0..255, насиченность).
# 20 дек: приглушили «неоновость» (было 28/1.25) — тон +20, насиченность ×1.1.
PALM_RECOLOR = {
    'GTV_leaf_1_Mat': (20, 1.1),
    'GTV_leaf_2_Mat': (20, 1.1),
    'GTV_leaf_3_Mat': (20, 1.1),
}
# 20 дек 2026: тёмные точки у основания пальм — упавшие на землю карточки
# листьев из скана (y в исходнике 0.02..0.3). Обрезаем грани листьев,
# целиком лежащие ниже этой высоты; ствол/ветки не трогаем (низ ствола и так
# уходит под землю после нормализации ymin->0).
PALM_GROUND_CUT = 0.4


def _bark_texture(size=CELL):
    """Процедурная кора: вертикальные волокна + крапинка (ствол пальмы
    без map_Kd в исходнике)."""
    rng = np.random.default_rng(7)
    cols = rng.normal(0, 1, (size, 1))
    cols = np.convolve(cols.ravel(), np.ones(9) / 9, mode='same')[:, None]
    speck = rng.normal(0, 14, (size, size))
    ring = 6.0 * np.sin(np.linspace(0, 40 * np.pi, size))[:, None]
    base = np.array([128, 108, 88], float)
    img = base[None, None, :] + cols * 16 + speck[..., None] + ring[..., None]
    return Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))


def _recolor(img, hue_shift, sat):
    """Сдвиг тона и насиченности текстуры (PIL HSV: тона 0..255)."""
    hsv = np.asarray(img.convert('HSV'), np.int16)
    hsv[..., 0] = (hsv[..., 0] + hue_shift) % 256
    hsv[..., 1] = np.clip(hsv[..., 1] * sat, 0, 255)
    return Image.fromarray(hsv.astype(np.uint8), 'HSV').convert('RGB')


def find_tex(d, name):
    p = os.path.join(ROOT, 'assets', d, name)
    if os.path.exists(p):
        return p
    hits = glob.glob(os.path.join(ROOT, 'assets', d,
                                  os.path.splitext(name)[0] + '*'))
    return hits[0] if hits else None


def parse(obj_path):
    V, VT = [], []
    faces = []  # (mat, a, b, c, ua, ub, uc); uv == -1 → UV вершины
    cur = None
    for line in open(obj_path, errors='ignore'):
        c = line[:2]
        if c == 'v ':
            V.append([float(x) for x in line.split()[1:4]])
        elif line.startswith('vt '):
            VT.append([float(x) for x in line.split()[1:3]])
        elif line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            q = line.split()[1:]
            idx = [int(t.split('/')[0]) - 1 for t in q]
            uv = [int(t.split('/')[1]) - 1
                  if '/' in t and len(t.split('/')) > 1 and t.split('/')[1] else -1
                  for t in q]
            for i in range(1, len(idx) - 1):
                faces.append((cur, idx[0], idx[i], idx[i + 1],
                              uv[0], uv[i], uv[i + 1]))
    return np.array(V), np.array(VT), faces


def parse_mtl(mtl_path):
    mat = {}
    cur = None
    for line in open(mtl_path):
        if line.startswith('newmtl '):
            cur = line.split(None, 1)[1].strip()
            mat[cur] = None
        elif line.startswith('map_Kd ') and cur:
            mat[cur] = line.split(None, 1)[1].strip()
    return mat


class Pool:
    """Общий пул вершин/UV; грань = (mat, i0, i1, i2, (u0,v0),(u1,v1),(u2,v2))."""

    def __init__(self):
        self.V = []
        self.VT = []
        self.faces = []

    def add_block(self, V, VT, faces):
        off = sum(v.shape[0] for v in self.V)
        self.V.append(V)
        self.VT.append(VT)
        for (m, a, b, c, ua, ub, uc) in faces:
            self.faces.append((m, a + off, b + off, c + off, ua, ub, uc))
        return off


def trunk_cluster(V, VT, flist, cell):
    """Ствол: слияние вершин по ячейке позиции, UV — среднее по ячейке."""
    key, reps, acc = {}, [], []
    remap = np.full(len(V), -1, np.int64)
    for i in range(len(V)):
        k = (round(V[i][0] / cell), round(V[i][1] / cell), round(V[i][2] / cell))
        j = key.get(k)
        if j is None:
            key[k] = j = len(reps)
            reps.append(V[i])
            acc.append([VT[i][0], VT[i][1], 1.0])
        else:
            acc[j][0] += VT[i][0]
            acc[j][1] += VT[i][1]
            acc[j][2] += 1
        remap[i] = j
    R = np.array(reps)
    UV = np.array([[a[0] / a[2], a[1] / a[2]] for a in acc])
    faces = []
    # Грани со слишком длинными рёбрами — артефакты скан-меша (одиночные
    # точки/шум, склеенные кластером): в игре выглядели чёрными осколками
    # у основания ствола. Отбрасываем рёбра длиннее 4 клеток.
    max_edge = 4.0 * cell
    for (m, a, b, c, _ua, _ub, _uc) in flist:
        ra, rb, rc = remap[a], remap[b], remap[c]
        if ra == rb or rb == rc or ra == rc:
            continue
        if (max(np.linalg.norm(R[ra] - R[rb]),
                np.linalg.norm(R[rb] - R[rc]),
                np.linalg.norm(R[rc] - R[ra])) > max_edge):
            continue
        faces.append((m, ra, rb, rc, (-1, -1), (-1, -1), (-1, -1)))
    return R, UV, faces


def quadric(V, VT, flist, target, agg=7.0):
    """Quadric-децимация одного материала; UV переносится через историю
    коллапсов (union-find), швы текстур при этом сохраняются."""
    if len(flist) <= target:
        faces = [(m, a, b, c, (-1, -1), (-1, -1), (-1, -1))
                 for (m, a, b, c, _, _, _) in flist]
        return V, VT, faces
    tri = np.array([[f[1], f[2], f[3]] for f in flist])
    uniq = np.unique(tri)
    remap = -np.ones(len(V), np.int64)
    remap[uniq] = np.arange(len(uniq))
    P = V[uniq].astype(np.float64)
    T = remap[tri].astype(np.int32)
    VT_local = VT[uniq]
    P2, T2, collapses = fs.simplify(P, T, target_count=target,
                                    return_collapses=True, agg=agg)
    parent = np.arange(len(P))
    for a, b in collapses:
        ra, rb = int(a), int(b)
        while parent[ra] != ra:
            ra = parent[ra]
        while parent[rb] != rb:
            rb = parent[rb]
        if ra != rb:
            parent[max(ra, rb)] = min(ra, rb)

    def root(i):
        r = i
        while parent[r] != r:
            r = parent[r]
        while parent[i] != r:
            parent[i], i = r, parent[i]
        return r

    roots = np.array([root(i) for i in range(len(P2))])
    faces = [(flist[0][0], int(a), int(b), int(c),
              (-1, -1), (-1, -1), (-1, -1)) for (a, b, c) in T2]
    return P2.astype(np.float64), VT_local[roots], faces


def build(name, d, out, target):
    obj_rel, mtl_rel = SRC[name]
    V, VT, faces = parse(os.path.join(ROOT, 'assets', obj_rel))
    mats = parse_mtl(os.path.join(ROOT, 'assets', mtl_rel))

    pool = Pool()
    if name == 'palm':
        by_mat = {}
        for f in faces:
            if f[0] in PALM_SKIP:
                continue
            if f[0] not in PALM_CLUSTER:  # листья/кора: срез у земли
                if all(V[i][1] < PALM_GROUND_CUT for i in f[1:4]):
                    continue
            by_mat.setdefault(f[0], []).append(f)
        for m, flist in by_mat.items():
            if m in PALM_CLUSTER:
                R, UV, f2 = trunk_cluster(V, VT, flist, PALM_CLUSTER[m])
                pool.add_block(R, UV, f2)
            else:
                V2, VT2, f2 = quadric(V, VT, flist,
                                      PALM_BUDGET.get(m, 800))
                pool.add_block(V2, VT2, f2)
        PV = np.vstack(pool.V)
        PT = np.vstack(pool.VT)
        faces = pool.faces
    else:
        # дом: без децимации, UV per-corner из OBJ
        PV, PT = V, VT
        faces_out = []
        for (m, a, b, c, ua, ub, uc) in faces:
            uv = lambda t: (VT[t][0], VT[t][1]) if t >= 0 else (-1, -1)
            faces_out.append((m, a, b, c, uv(ua), uv(ub), uv(uc)))
        faces = faces_out

    used_mats = []
    for f in faces:
        if f[0] not in used_mats:
            used_mats.append(f[0])

    # Нормализация позиции: низ на y=0, горизонтальный габарит -> target.
    ymin = PV[:, 1].min()
    span = max(np.ptp(PV[:, 0]), np.ptp(PV[:, 2]))
    s = target / span
    # Нормализация UV в [0,1] + V-флип (OBJ origin снизу -> glTF сверху).
    # Диапазон UV — ПО МАТЕРИАЛУ (у ствола и листьев разные UV-пространства;
    # общая нормализация сплющила бы текстуру одного в другую).
    mat_span = {}
    for m in used_mats:
        us, vs = [], []
        for f in faces:
            if f[0] != m:
                continue
            for (vi, uv) in ((f[1], f[4]), (f[2], f[5]), (f[3], f[6])):
                u, v = uv if uv[0] >= 0 else PT[vi]
                us.append(u)
                vs.append(v)
        umin, umax = min(us), max(us)
        vmin, vmax = min(vs), max(vs)
        mat_span[m] = (umin, vmin,
                       max(umax - umin, 1e-9), max(vmax - vmin, 1e-9))

    # Атлас: каждая уникальная текстура — своя ячейка (общие файлы делят).
    tex_paths = {}
    for m in used_mats:
        t = mats.get(m)
        p = find_tex(d, t) if t else None
        tex_paths[m] = p
    uniq_tex = []
    tex_cell = {}
    for m in used_mats:
        p = tex_paths[m]
        if p not in uniq_tex:
            uniq_tex.append(p)
        tex_cell[m] = uniq_tex.index(p)
    n = len(uniq_tex)
    cols = int(np.ceil(np.sqrt(max(n, 1))))
    rows = int(np.ceil(n / cols)) if n else 1
    atlas = Image.new('RGB', (cols * CELL, rows * CELL), (60, 60, 60))
    for ci, p in enumerate(uniq_tex):
        cx, cy = (ci % cols) * CELL, (ci // cols) * CELL
        if p:
            img = Image.open(p).convert('RGB').resize((CELL, CELL), Image.LANCZOS)
        else:
            # Без map_Kd (ствол пальмы): процедурная кора.
            img = _bark_texture()
        # Подкраска зелёных листьев (исходник желтовато-сухой).
        for m in used_mats:
            if tex_paths[m] == p and m in PALM_RECOLOR:
                hs, sat = PALM_RECOLOR[m]
                img = _recolor(img, hs, sat)
                break
        atlas.paste(img, (cx, cy))

    # Сборка вершин/нормалей/UV по граням.
    nf = len(faces)
    pos = np.zeros((nf * 3, 3), np.float32)
    nrm = np.zeros((nf * 3, 3), np.float32)
    uvs = np.zeros((nf * 3, 2), np.float32)
    idx = np.zeros((nf * 3,), np.uint32)
    fn = np.zeros((nf, 3), np.float32)
    for i, (m, a, b, c, uva, uvb, uvc) in enumerate(faces):
        pa = PV[a] * s
        pa[1] = (PV[a][1] - ymin) * s
        pb = PV[b] * s
        pb[1] = (PV[b][1] - ymin) * s
        pc = PV[c] * s
        pc[1] = (PV[c][1] - ymin) * s
        pos[i * 3] = pa
        pos[i * 3 + 1] = pb
        pos[i * 3 + 2] = pc
        nv = np.cross(pb - pa, pc - pa)
        ln = np.linalg.norm(nv)
        fn[i] = nv / ln if ln > 1e-12 else np.array([0, 1, 0], np.float32)
        ci = tex_cell[m]
        ox, oy = (ci % cols) / cols, (ci // cols) / rows
        cw, ch = 1.0 / cols, 1.0 / rows
        for k, (vi, uv) in enumerate(((a, uva), (b, uvb), (c, uvc))):
            o = i * 3 + k
            if uv[0] < 0:
                u, v = PT[vi]
            else:
                u, v = uv
            umin, vmin, uspan, vspan = mat_span[m]
            u = (u - umin) / uspan
            v = (v - vmin) / vspan
            v = 1.0 - v  # V-флип
            uvs[o] = (ox + u * cw, oy + v * ch)
            idx[o] = o

    # Сглаженные нормали: среднее нормалей граней с общими углами (позиция+UV).
    gkey = np.stack([np.round(pos[:, 0], 4), np.round(pos[:, 1], 4),
                     np.round(pos[:, 2], 4), np.round(uvs[:, 0], 4),
                     np.round(uvs[:, 1], 4)], axis=1)
    _, inv = np.unique(gkey, axis=0, return_inverse=True)
    inv = inv.ravel()
    accn = np.zeros((inv.max() + 1, 3), np.float64)
    np.add.at(accn, inv, fn.repeat(3, axis=0))
    ln = np.linalg.norm(accn, axis=1, keepdims=True)
    accn = accn / np.maximum(ln, 1e-12)
    nrm = accn[inv].astype(np.float32)

    buf = io.BytesIO()
    atlas.save(buf, 'JPEG', quality=88)
    imgb = buf.getvalue()
    binb = pos.tobytes() + nrm.tobytes() + uvs.tobytes() + idx.tobytes()
    off = 0
    views = []
    for arr in (pos, nrm, uvs, idx):
        views.append({'buffer': 0, 'byteOffset': off,
                      'byteLength': arr.nbytes})
        off += arr.nbytes
    glb = {
        'asset': {'version': 2.0}, 'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': name}],
        'meshes': [{'primitives': [{'attributes': {
            'POSITION': 0, 'NORMAL': 1, 'TEXCOORD_0': 2},
            'indices': 3, 'material': 0}]}],
        'materials': [{'name': 'atlas', 'pbrMetallicRoughness': {
            'baseColorTexture': {'index': 0, 'texCoord': 0},
            'metallicFactor': 0.0, 'roughnessFactor': 0.85}}],
        'textures': [{'sampler': 0, 'source': 0}],
        'samplers': [{'magFilter': 9729, 'minFilter': 9987,
                      'wrapS': 33071, 'wrapT': 33071}],
        'images': [{'bufferView': 4, 'mimeType': 'image/jpeg',
                    'name': 'atlas'}],
        'accessors': [
            {'bufferView': 0, 'componentType': 5126, 'count': len(pos),
             'type': 'VEC3', 'min': pos.min(0).tolist(),
             'max': pos.max(0).tolist()},
            {'bufferView': 1, 'componentType': 5126, 'count': len(nrm),
             'type': 'VEC3'},
            {'bufferView': 2, 'componentType': 5126, 'count': len(uvs),
             'type': 'VEC2'},
            {'bufferView': 3, 'componentType': 5125, 'count': len(idx),
             'type': 'SCALAR'}],
        'buffers': [{'byteLength': off + len(imgb)}],
        'bufferViews': views + [{'buffer': 0, 'byteOffset': off,
                                 'byteLength': len(imgb)}],
    }
    js = json.dumps(glb).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    path = os.path.join(ROOT, 'assets', d, out)
    with open(path, 'wb') as f:
        f.write(struct.pack('<III', 0x46546C67, 2,
                            12 + 8 + len(js) + 8 + len(binb) + len(imgb)))
        f.write(struct.pack('<II', len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack('<II', len(binb) + len(imgb), 0x004E4942))
        f.write(binb)
        f.write(imgb)
    print(f'{out}: faces={nf} verts={len(pos)} mats={len(used_mats)} '
          f'tex={len(uniq_tex)} atlas={cols}x{rows} '
          f'size={os.path.getsize(path)} '
          f'dims=({np.ptp(pos[:, 0]):.1f} x {pos[:, 1].max():.1f} x '
          f'{np.ptp(pos[:, 2]):.1f})')


if __name__ == '__main__':
    for name, d, out, target in MODELS:
        build(name, d, out, target)
