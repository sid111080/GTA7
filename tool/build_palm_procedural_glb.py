#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Процедурная стилизованная пальма -> assets/palm/palm.glb (20 дек 2026).

Скан-пальма (GTV_scan, децимация quadric) после двух итераций доработок
всё равно не устраивала — заменена на генеративную модель:
  * ствол — плавно изогнутая коническая труба (кольца-шрамы модулируют
    радиус + текстурные полосы), низ на y=0;
  * крона — 11 листьев по золотому углу (137.5°), каждый: изогнутая
    центральная жилка (кубическая Безье, загиб и опущенный кончик) +
    парные черешки-листинки с V-складкой;
  * «черешок» кроны и 5 кокосов;
  * ОДИН атлас 512² (слева кора, справа листья) — правило flame_3d
    (multi-material заменяется одним атласом), JPEG, без альфы,
    сэмплер CLAMP (дефолт flame_3d), doubleSided.
UV генерируются напрямую в пространстве атласа (без V-флипа OBJ).
Высота нормализуется в TARGET_H (совпадает со скан-пальмой по footprint).
Использование: venv/bin/python3 tool/build_palm_procedural_glb.py
"""
import io
import json
import math
import os
import struct

import numpy as np
from PIL import Image, ImageDraw

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, 'assets', 'palm', 'palm.glb')
TARGET_H = 12.5          # итоговая высота модели (как у скан-пальмы)
CELL = 512               # атлас 512²
N_LEAVES = 11
TRUNK_H = 10.4
TRUNK_R0, TRUNK_R1 = 0.27, 0.155
LEAF_L = 3.3             # длина жилки листа
SEED = 20261220

# Атлас: u ∈ [0.01, 0.49] — кора, u ∈ [0.51, 0.99] — листья.
BARK_U0, BARK_U1 = 0.01, 0.49
LEAF_U0, LEAF_U1 = 0.51, 0.99


# ---------------------------------------------------------------------------
# Атлас
# ---------------------------------------------------------------------------

def make_atlas():
    rng = np.random.default_rng(SEED)
    img = Image.new('RGB', (CELL, CELL), (40, 60, 35))
    dr = ImageDraw.Draw(img)

    # --- кора (левая половина): вертикальные волокна + кольца-шрамы ---
    bx0, bx1 = int(BARK_U0 * CELL), int(BARK_U1 * CELL)
    bark = np.zeros((CELL, bx1 - bx0, 3), np.float32)
    bark[:] = np.array([122, 96, 72])
    fib = rng.normal(0, 1, CELL)
    fib = np.convolve(fib, np.ones(7) / 7, mode='same')[:, None, None]
    bark += fib * 14
    bark += rng.normal(0, 7, bark.shape)
    # горизонтальные полосы-шрамы (v = высота ствола)
    rings = (np.sin(np.linspace(0, 34 * math.pi, CELL)) > 0.55)
    bark[rings] *= 0.82
    bark = np.clip(bark, 0, 255).astype(np.uint8)
    img.paste(Image.fromarray(bark), (bx0, 0))

    # --- листья (правая половина): вертикальный градиент + вариации по u ---
    lx0, lx1 = int(LEAF_U0 * CELL), int(LEAF_U1 * CELL)
    leaf = np.zeros((CELL, lx1 - lx0, 3), np.float32)
    t = np.linspace(0, 1, CELL)[:, None]          # 0 сверху (v=0) ... 1 снизу
    # в атласе v=0 — ВЕРХ картинки; лист черенкуем: у черешка (низ v→1)
    # темнее, у кончика светлее.
    grad = t[..., None]
    base = np.array([52, 108, 46])                # тёмно-зелёный (черешок)
    tip = np.array([122, 172, 82])                # светлее (кончик)
    leaf[:] = base * (1 - grad) + tip * grad
    # лёгкая вариация оттенка по столбцам (u-джиттер даст различие черешков)
    cols = np.linspace(0, 1, lx1 - lx0)[None, :, None]
    leaf *= (0.92 + 0.16 * np.sin(cols * 9.0))
    leaf += rng.normal(0, 5, leaf.shape)
    leaf = np.clip(leaf, 0, 255).astype(np.uint8)
    img.paste(Image.fromarray(leaf), (lx0, 0))
    return img


# ---------------------------------------------------------------------------
# Геометрия
# ---------------------------------------------------------------------------

class Mesh:
    def __init__(self):
        self.V = []
        self.UV = []
        self.F = []   # (i0,i1,i2, (u0,v0),(u1,v1),(u2,v2))

    def vert(self, p, uv):
        self.V.append(p)
        self.UV.append(uv)
        return len(self.V) - 1

    def tri(self, a, b, c):
        self.F.append((a, b, c))

    def quad(self, a, b, c, d):
        self.tri(a, b, c)
        self.tri(a, c, d)

    def strip(self, ring_a, ring_b, uv_flip=False):
        """Замкнутая лента между двумя кольцами вершин."""
        n = len(ring_a)
        for k in range(n):
            k2 = (k + 1) % n
            self.quad(ring_a[k], ring_a[k2], ring_b[k2], ring_b[k])


def bez3(p0, p1, p2, p3, t):
    mt = 1 - t
    return (mt**3 * p0 + 3 * mt * mt * t * p1
            + 3 * mt * t * t * p2 + t**3 * p3)


def build():
    rng = np.random.default_rng(SEED + 1)
    m = Mesh()
    up = np.array([0.0, 1.0, 0.0])

    # --- ствол: изогнутая коническая труба с кольцами ---
    SEG, RAD = 34, 12
    lean = np.array([0.42 * math.sin(0.9), 0.0, 0.42 * math.cos(2.3)])

    def center(t):
        return np.array([lean[0] * t * t, TRUNK_H * t, lean[2] * t * t])

    rings = []
    for j in range(SEG + 1):
        t = j / SEG
        c = center(t)
        r = TRUNK_R0 + (TRUNK_R1 - TRUNK_R0) * t
        r += 0.016 * math.sin(t * TRUNK_H / 0.34 * 2 * math.pi)  # шрамы
        ring = []
        for k in range(RAD):
            a = 2 * math.pi * k / RAD
            p = c + np.array([r * math.cos(a), 0.0, r * math.sin(a)])
            uv = (BARK_U0 + (BARK_U1 - BARK_U0) * k / RAD,
                  1.0 - t)                      # v=1 у основания
            ring.append(m.vert(p, uv))
        rings.append(ring)
    for j in range(SEG):
        m.strip(rings[j], rings[j + 1])
    # крышка сверху (под черешком кроны)
    top = rings[-1]
    ctr_v = m.vert(center(1.0) + up * 0.02,
                   ((BARK_U0 + BARK_U1) / 2, 0.0))
    for k in range(RAD):
        m.tri(top[k], top[(k + 1) % RAD], ctr_v)

    # --- черешок кроны: короткая воронка от верха ствола ---
    base_c = center(1.0)
    sh_h, sh_r0, sh_r1 = 0.42, 0.16, 0.23
    s0, s1 = [], []
    for k in range(RAD):
        a = 2 * math.pi * k / RAD
        s0.append(m.vert(base_c + np.array([sh_r0 * math.cos(a), 0.05,
                                            sh_r0 * math.sin(a)]),
                         ((LEAF_U0 + LEAF_U1) / 2, 0.72)))
        s1.append(m.vert(base_c + np.array([sh_r1 * math.cos(a), sh_h,
                                            sh_r1 * math.sin(a)]),
                         ((LEAF_U0 + LEAF_U1) / 2, 0.62)))
    m.strip(s0, s1)

    # --- листья ---
    leaf_top = base_c + up * sh_h
    N_SEG = 14
    for i in range(N_LEAVES):
        phi = i * 2.399963 + 0.35            # золотой угол
        d = np.array([math.cos(phi), 0.0, math.sin(phi)])
        side = np.cross(d, up)               # перпендикуляр в плоскости
        L = LEAF_L * (0.85 + 0.3 * rng.random())
        rise = 0.55 + 0.5 * rng.random()
        droop = 0.75 + 0.55 * rng.random()
        p0 = leaf_top + d * 0.12
        p1 = p0 + d * (L * 0.38) + up * rise
        p2 = p0 + d * (L * 0.75) + up * (rise * 0.55)
        p3 = p0 + d * L - up * droop
        u_off = rng.random() * 0.12          # вариация оттенка черешка
        # жилка: лента
        prev = None
        for j in range(N_SEG + 1):
            t = j / N_SEG
            p = bez3(p0, p1, p2, p3, t)
            p_next = bez3(p0, p1, p2, p3, min(1.0, t + 0.02))
            tan = p_next - p
            tan /= max(np.linalg.norm(tan), 1e-9)
            sd = np.cross(tan, up)
            nrm = np.linalg.norm(sd)
            sd = sd / nrm if nrm > 1e-9 else side
            w = 0.035 * (1 - 0.6 * t)
            a = m.vert(p - sd * w, (LEAF_U0 + 0.02 + u_off, 1.0 - t * 0.9))
            b = m.vert(p + sd * w, (LEAF_U0 + 0.06 + u_off, 1.0 - t * 0.9))
            if prev is not None:
                m.quad(prev[0], prev[1], b, a)
            prev = (a, b)
        # листинки: парные, с V-складкой
        NL = 13
        for j in range(1, NL + 1):
            t = j / (NL + 1.6)
            p = bez3(p0, p1, p2, p3, t)
            p_next = bez3(p0, p1, p2, p3, min(1.0, t + 0.02))
            tan = p_next - p
            tan /= max(np.linalg.norm(tan), 1e-9)
            ll = 0.62 * math.sin(math.pi * min(1.0, t * 1.12)) ** 0.75 + 0.08
            for sgn in (1, -1):
                # назад вдоль жилки + в сторону + вниз (капля)
                dirv = (-tan * 0.55 + sgn * np.cross(tan, up) * 0.85
                        - up * 0.28)
                dirv /= max(np.linalg.norm(dirv), 1e-9)
                tip = p + dirv * ll
                w = 0.05
                sd = np.cross(dirv, up)
                nrm = np.linalg.norm(sd)
                sd = sd / nrm if nrm > 1e-9 else side
                ridge = (p + tip) / 2 + up * 0.035
                u = LEAF_U0 + 0.08 + u_off + 0.5 * t
                v = 1.0 - t * 0.9
                i1 = m.vert(p - sd * w, (u, v))
                i2 = m.vert(p + sd * w, (u + 0.05, v))
                i3 = m.vert(tip + sd * w * 0.35, (u + 0.08, v - 0.06))
                i4 = m.vert(tip - sd * w * 0.35, (u + 0.02, v - 0.06))
                i5 = m.vert(ridge, (u + 0.05, v - 0.03))
                m.tri(i1, i2, i5)
                m.tri(i2, i3, i5)
                m.tri(i3, i4, i5)
                m.tri(i4, i1, i5)

    # --- кокосы: 5 сфер у основания кроны ---
    def sphere(cen, r, sub=1):
        #octahedron + субдивизия
        t = (1 + 5 ** 0.5) / 2
        base = [(-1, t, 0), (1, t, 0), (-1, -t, 0), (1, -t, 0),
                (0, -1, t), (0, 1, t), (0, -1, -t), (0, 1, -t),
                (t, 0, -1), (t, 0, 1), (-t, 0, -1), (-t, 0, 1)]
        faces = [(0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11),
                 (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
                 (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
                 (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)]
        V = [np.array(p, float) / np.linalg.norm(p) for p in base]
        for _ in range(sub):
            cache = {}
            def mid(a, b):
                key = (min(a, b), max(a, b))
                if key not in cache:
                    p = (V[a] + V[b]) / 2
                    V.append(p / np.linalg.norm(p))
                    cache[key] = len(V) - 1
                return cache[key]
            nf = []
            for a, b, c in faces:
                ab, bc, ca = mid(a, b), mid(b, c), mid(c, a)
                nf += [(a, ab, ca), (b, bc, ab), (c, ca, bc), (ab, bc, ca)]
            faces = nf
        idx = [m.vert(cen + v * r, (LEAF_U0 + 0.3, 0.9)) for v in V]
        for a, b, c in faces:
            m.tri(idx[a], idx[b], idx[c])

    for k in range(5):
        a = k * 2.4
        cen = leaf_top + np.array([0.16 * math.cos(a), -0.16,
                                   0.16 * math.sin(a)])
        sphere(cen, 0.115 + 0.02 * rng.random())

    # --- нормализация: низ на y=0, высота TARGET_H ---
    V = np.array(m.V, np.float32)
    UV = np.array(m.UV, np.float32)
    ymin = V[:, 1].min()
    V[:, 1] -= ymin
    s = TARGET_H / V[:, 1].max()
    V *= s
    return m, V, UV


# ---------------------------------------------------------------------------
# GLB
# ---------------------------------------------------------------------------

def write_glb(V, UV, faces, atlas_img):
    buf = io.BytesIO()
    atlas_img.save(buf, format='JPEG', quality=88)
    img_bytes = buf.getvalue()

    # non-indexed: по вершине на угол, порядок «granь-за-гранью»
    tri_v = np.concatenate(
        [np.stack([V[f[0]], V[f[1]], V[f[2]]], axis=0) for f in faces])
    # нормали per-face (плоские)
    tv = tri_v.reshape(-1, 3, 3)
    e1 = tv[:, 1] - tv[:, 0]
    e2 = tv[:, 2] - tv[:, 0]
    N = np.cross(e1, e2)
    N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-12)
    N = np.repeat(N, 3, axis=0)
    tri_uv = np.concatenate(
        [np.stack([faces[i][3], faces[i][4], faces[i][5]], axis=0)
         for i in range(len(faces))])

    chunks = []

    def add(a):
        a = np.ascontiguousarray(a)
        b = a.tobytes()
        chunks.append(b + b'\0' * ((4 - len(b) % 4) % 4))
        return len(chunks) - 1

    def addb(b):
        chunks.append(b + b'\0' * ((4 - len(b) % 4) % 4))
        return len(chunks) - 1

    accessors, bufferViews = [], []

    def acc(a, ctype, atype, minmax=False):
        bv = add(a)
        d = {'bufferView': bv, 'componentType': ctype, 'count': len(a),
             'type': atype}
        if minmax:
            d['min'] = a.min(axis=0).tolist()
            d['max'] = a.max(axis=0).tolist()
        accessors.append(d)
        return len(accessors) - 1

    ap = acc(tri_v.astype(np.float32), 5126, 'VEC3', True)
    an = acc(N.astype(np.float32), 5126, 'VEC3')
    auv = acc(tri_uv.astype(np.float32), 5126, 'VEC2')
    aidx = acc(np.arange(len(tri_v), dtype=np.uint32), 5125, 'SCALAR')
    ab = addb(img_bytes)

    offs = 0
    for i, c in enumerate(chunks):
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    buffer = b''.join(chunks)

    gltf = {
        'asset': {'version': '2.0', 'generator': 'build_palm_procedural'},
        'scene': 0,
        'scenes': [{'nodes': [0]}],
        'nodes': [{'mesh': 0, 'name': 'palm'}],
        'meshes': [{'name': 'palm', 'primitives': [{
            'attributes': {'POSITION': ap, 'NORMAL': an,
                           'TEXCOORD_0': auv},
            'indices': aidx, 'material': 0, 'mode': 4}]}],
        'materials': [{'name': 'palm_atlas', 'doubleSided': True,
                       'pbrMetallicRoughness': {
                           'baseColorFactor': [1, 1, 1, 1],
                           'metallicFactor': 0.0, 'roughnessFactor': 0.85,
                           'baseColorTexture': {'index': 0}}}],
        'samplers': [{'magFilter': 9729, 'minFilter': 9729,
                      'wrapS': 33071, 'wrapT': 33071}],
        'textures': [{'sampler': 0, 'source': 0}],
        'images': [{'bufferView': len(chunks) - 1, 'mimeType': 'image/jpeg'}],
        'accessors': accessors,
        'bufferViews': bufferViews,
        'buffers': [{'byteLength': len(buffer)}],
    }
    js = json.dumps(gltf, separators=(',', ':')).encode()
    js += b' ' * ((4 - len(js) % 4) % 4)
    with open(OUT, 'wb') as f:
        f.write(b'glTF')
        f.write(struct.pack('<II', 2, 0))
        f.write(struct.pack('<II', len(js), 0x4E4F534A))
        f.write(js)
        f.write(struct.pack('<II', len(buffer), 0x004E4942))
        f.write(buffer)


def main():
    atlas = make_atlas()
    m, V, UV = build()
    # UV уже в координатах атласа; faces храним как (i0,i1,i2) + uv корnerов
    faces = []
    for (a, b, c) in m.F:
        faces.append((a, b, c, UV[a], UV[b], UV[c]))
    write_glb(V, UV, faces, atlas)
    print('palm.glb: faces=%d verts=%d tex=%d dims=(%.1f x %.1f x %.1f)'
          % (len(faces), len(V), 1,
             np.ptp(V[:, 0]), np.ptp(V[:, 1]), np.ptp(V[:, 2])))


if __name__ == '__main__':
    main()
