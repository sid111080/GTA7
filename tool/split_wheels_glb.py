#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Постобработка GLB: вынос колёс в отдельные ноды wheel_* (для поворота
передних колёс в игре — lib/game/entities/car.dart).

Алгоритм — порт разрезки из tool/build_gaz24_glb.py (обкатан на Волге):
  1) Центры осей — либо перебор «пятна контакта» (--find), либо заданы
     вручную (--apply + 12 чисел: 4 центра xyz).
  2) Грани колёс = СВЯЗНЫЕ КОМПОНЕНТЫ (union-find по склеенным вершинам,
     ключ — позиция с округлением 1e-4; GLB non-indexed-совместимо).
     Компонента берётся, если в ней >=2 грани возле оси и >=80% её граней
     в области колеса.
  3) Клипы: |локальная x| < 0.22 (шпильки моста), YZ-радиус < clip_r
     (губки арок, брызговики). Рецентровка Y по боксу.
  4) Вершины колёса — в локальных координатах (центр в нуле), трансформ
     ноды = translation(центр): игра крутит wheel_* вокруг своей X и
     доворачивает передние (z>0) вокруг Y.

Использование:
  venv/bin/python3 tool/split_wheels_glb.py assets/models/traffic/vaz2107.glb --find
  venv/bin/python3 tool/split_wheels_glb.py assets/models/traffic/vaz2107.glb \
      --apply x y z x y z x y z x y z
Бэкап исходника: <path>.bak_wheels.
"""
import json
import shutil
import struct
import sys

import numpy as np


# ---------------------------------------------------------------------------
# Чтение/запись GLB
# ---------------------------------------------------------------------------

def load_glb(path):
    d = open(path, 'rb').read()
    assert d[:4] == b'glTF', 'не GLB'
    jlen, jtyp = struct.unpack('<II', d[12:20])
    assert jtyp == 0x4E4F534A, 'не JSON-чанк'
    js = json.loads(d[20:20 + jlen])
    off = 20 + jlen
    blen, btyp = struct.unpack('<II', d[off:off + 8])
    assert btyp == 0x004E4942, 'не BIN-чанк'
    return js, d[off + 8:off + 8 + blen]


def save_glb(path, js, buf):
    jd = json.dumps(js, separators=(',', ':')).encode('utf-8')
    jd += b' ' * ((4 - len(jd) % 4) % 4)
    buf = buf + b'\0' * ((4 - len(buf) % 4) % 4)
    with open(path, 'wb') as f:
        f.write(b'glTF')
        f.write(struct.pack('<II', 2, 0))
        f.write(struct.pack('<II', len(jd), 0x4E4F534A))
        f.write(jd)
        f.write(struct.pack('<II', len(buf), 0x004E4942))
        f.write(buf)


def acc_arr(js, buf, i, dtype, width):
    a = js['accessors'][i]
    bv = js['bufferViews'][a['bufferView']]
    arr = np.frombuffer(buf, dtype, a['count'] * width,
                        bv.get('byteOffset', 0))
    return arr.reshape(a['count'], width) if width > 1 else arr


# ---------------------------------------------------------------------------
# Сборка треугольников
# ---------------------------------------------------------------------------

class Tris:
    """Все треугольники кузова (по вершине на угол, как в GLB от write_glb)."""

    def __init__(self, js, buf):
        Ps, Ns, UVs, mats = [], [], [], []
        self.prim = []  # {mat, fstart (граней до примитива), n}
        nfaces = 0
        for m in js['meshes']:
            for p in m['primitives']:
                at = p['attributes']
                P = acc_arr(js, buf, at['POSITION'], np.float32, 3).copy()
                N = (acc_arr(js, buf, at['NORMAL'], np.float32, 3).copy()
                     if 'NORMAL' in at
                     else np.zeros((len(P), 3), np.float32))
                UV = (acc_arr(js, buf, at['TEXCOORD_0'], np.float32, 2).copy()
                      if 'TEXCOORD_0' in at else None)
                tri = (acc_arr(js, buf, p['indices'], np.uint32, 1)
                       .reshape(-1, 3) if 'indices' in p
                       else np.arange(len(P)).reshape(-1, 3))
                for t in tri:
                    Ps.append(P[t])
                    Ns.append(N[t])
                    UVs.append(UV[t] if UV is not None
                               else np.zeros((3, 2), np.float32))
                    mats.append(p['material'])
                self.prim.append({'mat': p['material'], 'fstart': nfaces,
                                  'n': len(tri)})
                nfaces += len(tri)
        # (ntri, 3, 3) — по грани на строку, как taken/cent.
        self.P = np.concatenate(Ps).reshape(-1, 3, 3)
        self.N = np.concatenate(Ns).reshape(-1, 3, 3)
        self.UV = np.concatenate(UVs).reshape(-1, 3, 2)
        self.mat = np.array(mats)
        self.cent = self.P.mean(1)

    @property
    def ntri(self):
        return len(self.cent)


def components(tris):
    """Union-find граней по склеенным вершинам (ключ — позиция, округл. 4)."""
    keys = np.round(tris.P.reshape(-1, 3), 4)
    parent = list(range(tris.ntri))

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    def union(a, b):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[rb] = ra

    vid = {}
    for fi in range(tris.ntri):
        for k in range(3):
            key = (keys[fi * 3 + k][0], keys[fi * 3 + k][1],
                   keys[fi * 3 + k][2])
            if key in vid:
                union(vid[key], fi)
            else:
                vid[key] = fi
    return [find(f) for f in range(tris.ntri)]


# ---------------------------------------------------------------------------
# Поиск центров осей («пятна контакта», порт build_gaz24_glb.py)
# ---------------------------------------------------------------------------

def find_centers(tris, rx=1.15, ry0=0.25, ry1=0.62, zmin=0.7, zmax=2.1,
                 r_wheel=0.46, dx=0.45, cy=0.95):
    allC = tris.cent
    centers = []
    for sz in (1, -1):
        quad = ((allC[:, 1] < cy) & (allC[:, 0] > 0.35)
                & (allC[:, 2] * sz > 0.35))
        qc = allC[quad]
        best, bestN = None, -1
        zrng = np.arange(zmin, zmax + 0.01, 0.05) * sz
        for x0 in np.arange(0.4, rx + 0.01, 0.05):
            for y0 in np.arange(ry0, ry1 + 0.01, 0.05):
                for z0 in zrng:
                    d2 = (qc[:, 1] - y0) ** 2 + (qc[:, 2] - z0) ** 2
                    m = (d2 < r_wheel ** 2) & (np.abs(qc[:, 0] - x0) < dx)
                    if (qc[m, 1] < 0.15).sum() < 5:
                        continue
                    n = int(m.sum())
                    if n > bestN:
                        bestN, best = n, (x0, y0, z0)
        if best is None:
            raise SystemExit('Центр оси не найден (полоса z=%s); '
                             'расширь параметры поиска' % sz)
        wx, wy, wz = best
        d2 = (qc[:, 1] - wy) ** 2 + (qc[:, 2] - wz) ** 2
        m = (d2 < r_wheel ** 2) & (np.abs(qc[:, 0] - wx) < dx)
        rc = qc[m].mean(0)
        centers.append(rc)
        centers.append(np.array([-rc[0], rc[1], rc[2]]))
    return np.array(centers, np.float32)


# ---------------------------------------------------------------------------
# Вырезание колёс
# ---------------------------------------------------------------------------

def split_wheels(tris, centers_in, near_r2=0.09, region_r2=0.1849,
                 clip_r2=0.1444, dx_stud=0.22, y_max=0.95,
                 vmax_r=0.46):
    comps = components(tris)
    comp_faces = {}
    for fid in range(tris.ntri):
        comp_faces.setdefault(comps[fid], []).append(fid)

    # Порядок нод: wheel_0 FR(+x,+z), wheel_1 FL, wheel_2 RR, wheel_3 RL.
    order = sorted(range(4),
                   key=lambda i: (centers_in[i][2] <= 0, centers_in[i][0] <= 0))
    centers = [np.array(centers_in[i], float) for i in order]

    wheel_sets = []
    for wi, c in enumerate(centers):
        near = {}
        for fid in range(tris.ntri):
            p = tris.cent[fid]
            if ((p[1] - c[1]) ** 2 + (p[2] - c[2]) ** 2 < near_r2
                    and abs(p[0] - c[0]) < 0.35):
                near[comps[fid]] = near.get(comps[fid], 0) + 1
        s = set()
        for rt, nn in near.items():
            if nn < 2:
                continue
            fl = comp_faces[rt]
            nok = 0
            for fid in fl:
                p = tris.cent[fid]
                if ((p[1] - c[1]) ** 2 + (p[2] - c[2]) ** 2 < region_r2
                        and abs(p[0] - c[0]) < 0.5 and p[1] < y_max):
                    nok += 1
            if nok >= 0.8 * len(fl):
                s |= set(fl)
        if s:
            # Рецентровка pivota по боксу VЕРШИН в Y и Z (2 итерации).
            # Центры осей из поиска «пятна контакта» смещены к бамперу/
            # крылу (у 2107 перед был смещён на 8 см вперёд) — колесо,
            # вращающееся вокруг смещённой оси, «виляет» («кочки»). Бокс
            # шины симметричен относительно истинной оси, а пятно контакта
            # лежит под ней — обе оценки сходятся.
            for _ in range(2):
                pts = tris.P[list(s)].reshape(-1, 3)
                c[1] = (pts[:, 1].min() + pts[:, 1].max()) / 2.0
                c[2] = (pts[:, 2].min() + pts[:, 2].max()) / 2.0
            # Адаптивный радиус шины по Y-боксу (шина круглая, касается
            # земли): клипы относительно нового центра.
            pts = tris.P[list(s)].reshape(-1, 3)
            R = (pts[:, 1].max() - pts[:, 1].min()) / 2.0
            idx = np.array(sorted(s))
            d = tris.P[idx] - c
            rmax_v = np.sqrt(d[:, :, 1] ** 2 + d[:, :, 2] ** 2).max(1)
            ryz_ctr = np.sqrt((tris.cent[idx][:, 1] - c[1]) ** 2
                              + (tris.cent[idx][:, 2] - c[2]) ** 2)
            keep = ((ryz_ctr <= R + 0.06) & (rmax_v <= R + 0.10)
                    & (np.abs(tris.cent[idx][:, 0] - c[0]) < dx_stud))
            s = {fid for fid, k in zip(idx, keep) if k}
        wheel_sets.append(s)
    return wheel_sets, [np.array(c, np.float32) for c in centers]


# ---------------------------------------------------------------------------
# Пересборка GLB
# ---------------------------------------------------------------------------

def emit_glb(js_in, buf_in, tris, wheel_sets, centers, body_name):
    js = {k: v for k, v in js_in.items()
          if k not in ('meshes', 'nodes', 'scenes', 'scene', 'accessors',
                       'bufferViews', 'buffers')}
    chunks = []

    def add(data):
        if isinstance(data, np.ndarray):
            data = np.ascontiguousarray(data).tobytes()
        chunks.append(data + b'\0' * ((4 - len(data) % 4) % 4))
        return len(chunks) - 1

    # КАРТИНКИ: копируем их байты в новый буфер и перенумеровываем
    # bufferView — иначе images[...]['bufferView'] укажут в старую раскладку
    # и парсер упадёт с «Invalid image data».
    for im in js.get('images', []):
        if 'uri' not in im and 'bufferView' in im:
            bv = js_in['bufferViews'][im['bufferView']]
            data = buf_in[bv['byteOffset']:bv['byteOffset'] + bv['byteLength']]
            im['bufferView'] = add(data)

    accessors = []

    def acc(arr, ctype, atype, minmax=False):
        a = {'bufferView': add(arr), 'componentType': ctype,
             'count': len(arr), 'type': atype}
        if minmax:
            a['min'] = arr.min(axis=0).tolist()
            a['max'] = arr.max(axis=0).tolist()
        accessors.append(a)
        return len(accessors) - 1

    def make_prim(P, N, UV, mat):
        attrs = {'POSITION': acc(P, 5126, 'VEC3', minmax=True),
                 'NORMAL': acc(N, 5126, 'VEC3')}
        if UV is not None:
            attrs['TEXCOORD_0'] = acc(UV, 5126, 'VEC2')
        idx = acc(np.arange(len(P), dtype=np.uint32), 5125, 'SCALAR')
        return {'attributes': attrs, 'indices': idx, 'material': mat,
                'mode': 4}

    taken = np.zeros(tris.ntri, bool)
    for s in wheel_sets:
        taken[list(s)] = True

    meshes, nodes = [], []
    body_prims = []
    for pr in tris.prim:
        lo, n = pr['fstart'], pr['n']
        keep = np.nonzero(~taken[lo:lo + n])[0]
        if not len(keep):
            continue
        P = tris.P[lo + keep].reshape(-1, 3)
        N = tris.N[lo + keep].reshape(-1, 3)
        UV = tris.UV[lo + keep].reshape(-1, 2)
        body_prims.append(make_prim(P, N, UV, pr['mat']))
    meshes.append({'name': body_name, 'primitives': body_prims})
    nodes.append({'mesh': 0, 'name': body_name})

    for wi, (s, c) in enumerate(zip(wheel_sets, centers)):
        wprims = []
        if s:
            fidx = np.array(sorted(s))
            by_mat = {}
            for fid in fidx:
                by_mat.setdefault(int(tris.mat[fid]), []).append(fid)
            for m_i in sorted(by_mat):
                fids = by_mat[m_i]
                wprims.append(make_prim(tris.P[fids].reshape(-1, 3) - c,
                                        tris.N[fids].reshape(-1, 3),
                                        tris.UV[fids].reshape(-1, 2), m_i))
        meshes.append({'name': 'wheel_%d' % wi, 'primitives': wprims})
        nodes.append({'mesh': len(meshes) - 1, 'name': 'wheel_%d' % wi,
                      'translation': [round(float(c[0]), 4),
                                      round(float(c[1]), 4),
                                      round(float(c[2]), 4)]})

    js['meshes'] = meshes
    js['nodes'] = nodes
    js['scenes'] = [{'nodes': list(range(len(nodes)))}]
    js['scene'] = 0
    buffer = b''.join(chunks)
    offs = 0
    bufferViews = []
    for c in chunks:
        bufferViews.append({'buffer': 0, 'byteOffset': offs,
                            'byteLength': len(c)})
        offs += len(c)
    js['bufferViews'] = bufferViews
    js['accessors'] = accessors
    if 'buffers' in js:
        js['buffers'] = [{'byteLength': len(buffer)}]
    return js, buffer


def main():
    if len(sys.argv) < 3:
        print(__doc__)
        sys.exit(1)
    path = sys.argv[1]
    mode = sys.argv[2]
    js, buf = load_glb(path)
    tris = Tris(js, buf)
    print('треугольников: %d, примитивов: %d' % (tris.ntri, len(tris.prim)))

    if mode == '--find':
        c = find_centers(tris)
        print('центры (сырой порядок: правая сторона, зеркала):')
        print(' '.join('%.3f' % x for row in c for x in row))
        return

    if mode == '--apply':
        vals = [float(x) for x in sys.argv[3:15]]
        if len(vals) != 12:
            raise SystemExit('нужно 12 чисел (4 центра xyz)')
        centers = np.array(vals, np.float32).reshape(4, 3)
        shutil.copy(path, path + '.bak_wheels')
        wheel_sets, centers = split_wheels(tris, centers)
        body_name = js['nodes'][0].get('name', 'car')
        for wi, (s, c) in enumerate(zip(wheel_sets, centers)):
            if s:
                fidx = np.array(sorted(s))
                P = (tris.P[fidx] - c).reshape(-1, 3)
                ext = P.max(0) - P.min(0)
                print('  wheel_%d: граней=%d центр=%s габарит=%s'
                      % (wi, len(s), np.round(c, 3).tolist(),
                         np.round(ext, 3).tolist()))
            else:
                print('  wheel_%d: ПУСТО — колесо не найдено!' % wi)
        js2, buf2 = emit_glb(js, buf, tris, wheel_sets, centers, body_name)
        save_glb(path, js2, buf2)
        print('записано: %s (бэкап %s.bak_wheels)' % (path, path))
        return

    print('режимы: --find | --apply <12 чисел>')


if __name__ == '__main__':
    main()
