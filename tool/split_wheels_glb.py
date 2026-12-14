#!/usr/bin/env python3
"""Разрезка колёс в ноды wheel_* из готового GLB машины (14 дек 2026).

Вход — GLB с одним узлом и развёрнутыми вершинами (как из build_*_glb.py:
3 вершины на грань, индексы последовательные). Оси передаются измеренными
(пятна контакта). Алгоритм как в tool/build_gaz24_glb.py: связные
компоненты (union-find по сваренным вершинам), ≥2 грани возле оси,
≥80% компоненты в области колеса, клипы |x|<0.22 и YZ-радиус<0.38,
рецентровка только по Y. Выход — GLB: узел кузова + wheel_0..3 (локальные
координаты, translation ноды = ось). Текстурные буферы не трогаются.

Запуск: python3 split_wheels_glb.py in.glb out.glb \
    cx cy cz cx cy cz cx cy cz cx cy cz   (порядок: ПП, ПЛ, ЗП, ЗЛ)
"""
import json
import struct
import sys

import numpy as np


def load(path):
    d = open(path, 'rb').read()
    off, ch = 12, []
    while off < len(d):
        cl, ct = struct.unpack('<II', d[off:off + 8])
        off += 8
        ch.append((ct, d[off:off + cl]))
        off += cl
    js = json.loads([c for t, c in ch if t == 0x4E4F534A][0])
    bn = [c for t, c in ch if t == 0x004E4942][0]
    return js, bn


def read_acc(js, bn, i):
    a = js['accessors'][i]
    b = js['bufferViews'][a['bufferView']]
    dt = {5126: '<f4', 5125: '<u4', 5123: '<u2'}[a['componentType']]
    n = {'VEC3': 3, 'VEC2': 2, 'SCALAR': 1}[a['type']]
    o = b.get('byteOffset', 0) + a.get('byteOffset', 0)
    arr = np.frombuffer(bn, dtype=dt, count=a['count'] * n, offset=o)
    return arr.reshape(-1, n) if n > 1 else arr


def main():
    inp, outp = sys.argv[1], sys.argv[2]
    ax = np.array([[float(sys.argv[3 + i * 3 + k]) for k in range(3)]
                   for i in range(4)], dtype=np.float32)
    js, bn = load(inp)

    # --- примитивы: P/N/UV/I + центры граней -------------------------------
    prims = []
    for mi, m in enumerate(js['meshes']):
        for pi, pr in enumerate(m['primitives']):
            at = pr['attributes']
            I = read_acc(js, bn, pr['indices']).reshape(-1, 3)
            P = read_acc(js, bn, at['POSITION'])
            N = read_acc(js, bn, at['NORMAL']) if 'NORMAL' in at else None
            UV = (read_acc(js, bn, at['TEXCOORD_0'])
                  if 'TEXCOORD_0' in at else None)
            assert len(I) * 3 == len(P), 'ожидались развёрнутые вершины'
            prims.append({'mesh': mi, 'I': I, 'P': P, 'N': N, 'UV': UV,
                          'C': P[I].mean(1), 'prim': pr})
    allC = np.concatenate([p['C'] for p in prims])

    # --- union-find по сваренным вершинам (глобальные ID граней) ------------
    nfaces = sum(len(p['C']) for p in prims)
    parent = list(range(nfaces))

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a

    def union(a, b):
        ra, rb = find(a), find(b)
        if ra != rb:
            parent[rb] = ra

    gid = []  # (prim, face) -> глобальный ID
    vface = {}
    g = 0
    for pi, p in enumerate(prims):
        for f in range(len(p['C'])):
            gid.append((pi, f))
            for k in range(3):
                q = p['P'][p['I'][f][k]]
                key = (round(float(q[0]), 4), round(float(q[1]), 4),
                       round(float(q[2]), 4))
                if key in vface:
                    union(vface[key], g)
                else:
                    vface[key] = g
            g += 1
    gid_rev = {gf: i for i, gf in enumerate(gid)}
    comps = [find(i) for i in range(nfaces)]
    comp_faces = {}
    for i in range(nfaces):
        comp_faces.setdefault(comps[i], []).append(i)

    # --- наборы граней по осям ----------------------------------------------
    centers = ax.copy()
    wheel_sets = []
    for c in centers:
        near = {}
        for i in range(nfaces):
            p = allC[i]
            if ((p[1] - c[1]) ** 2 + (p[2] - c[2]) ** 2 < 0.09
                    and abs(p[0] - c[0]) < 0.35):
                rt = comps[i]
                near[rt] = near.get(rt, 0) + 1
        s = set()
        for rt, nn in near.items():
            if nn < 2:
                continue
            fl = comp_faces[rt]
            nok = sum(1 for i in fl
                      if (allC[i][1] - c[1]) ** 2 + (allC[i][2] - c[2]) ** 2
                      < 0.1849 and abs(allC[i][0] - c[0]) < 0.5
                      and allC[i][1] < 0.95)
            if nok >= 0.8 * len(fl):
                s |= set(fl)
        wheel_sets.append(s)

    def bbox_center(s):
        pts = np.concatenate([allC[i][None] for i in s])
        return (pts.min(0) + pts.max(0)) / 2.0

    for npass in range(2):
        for wi, s in enumerate(wheel_sets):
            if not s:
                continue
            c0 = centers[wi]
            bc = bbox_center(s)
            centers[wi] = np.array([c0[0], bc[1], c0[2]],
                                   dtype=np.float32)  # только Y!
        if npass == 0:
            for wi, s in enumerate(wheel_sets):
                c = centers[wi]
                wheel_sets[wi] = {i for i in s
                                  if abs(allC[i][0] - c[0]) < 0.22}
    for wi, s in enumerate(wheel_sets):
        c = centers[wi]
        wheel_sets[wi] = {i for i in s
                          if (allC[i][1] - c[1]) ** 2
                          + (allC[i][2] - c[2]) ** 2 < 0.1444}
    for wi, s in enumerate(wheel_sets):
        if s:
            bc = bbox_center(s)
            c0 = centers[wi]
            centers[wi] = np.array([c0[0], bc[1], c0[2]],
                                   dtype=np.float32)
    print('центры финал:', np.round(centers, 3).tolist())

    # --- маска «взято в колесо» по глобальным ID ---------------------------
    taken = set()
    for wi in range(4):
        taken |= wheel_sets[wi]
    keep_mask = [i not in taken for i in range(nfaces)]

    # --- запись GLB ---------------------------------------------------------
    newbn = bytearray(bn)
    views = list(js['bufferViews'])

    def add_view(data):
        pad = (4 - len(data) % 4) % 4
        off = len(newbn)
        newbn.extend(data)
        newbn.extend(b'\0' * pad)
        views.append({'buffer': 0, 'byteOffset': off, 'byteLength': len(data)})
        return len(views) - 1

    new_accs = []

    def add_acc(arr, ctype, atype):
        arr = np.ascontiguousarray(arr)
        vi = add_view(arr.tobytes())
        new_accs.append({'bufferView': vi, 'componentType': ctype,
                         'count': int(len(arr)), 'type': atype})
        return len(new_accs) - 1

    def emit(pi, faces, center=None):
        p = prims[pi]
        rows = np.array([p['I'][f] for f in faces], dtype=np.uint32)
        P = p['P'][rows.reshape(-1)]
        if center is not None:
            P = P - center
        attrs = {'POSITION': add_acc(P, 5126, 'VEC3')}
        if p['N'] is not None:
            attrs['NORMAL'] = add_acc(p['N'][rows.reshape(-1)], 5126, 'VEC3')
        if p['UV'] is not None:
            attrs['TEXCOORD_0'] = add_acc(p['UV'][rows.reshape(-1)], 5126,
                                          'VEC2')
        idx = np.arange(len(faces) * 3, dtype=np.uint32)
        prim = dict(p['prim'])
        prim['attributes'] = attrs
        prim['indices'] = add_acc(idx, 5125, 'SCALAR')
        return prim

    # сетки: кузов (все примитивы без граней колёс) + wheel_0..3
    body_prims = []
    for pi, p in enumerate(prims):
        faces = [f for f in range(len(p['C']))
                 if keep_mask[gid_rev[(pi, f)]]]
        if faces:
            body_prims.append(emit(pi, faces))
    wheel_meshes = []
    for wi in range(4):
        wfaces = wheel_sets[wi]
        byp = {}
        for i in wfaces:
            pi, f = gid[i]
            byp.setdefault(pi, []).append(f)
        wprims = [emit(pi, sorted(fl), centers[wi])
                  for pi, fl in sorted(byp.items())]
        if wprims:
            wheel_meshes.append({'name': 'wheel_%d' % wi, 'primitives': wprims})

    orig_name = js['nodes'][0].get('name') if js['nodes'] else 'body'
    nodes = [{'mesh': 0, 'name': orig_name}]
    meshes = [{'name': orig_name, 'primitives': body_prims}]
    for wm in wheel_meshes:
        meshes.append(wm)
        wi = int(wm['name'].split('_')[1])
        c = centers[wi]
        nodes.append({'mesh': len(meshes) - 1, 'name': wm['name'],
                      'translation': [round(float(c[0]), 4),
                                      round(float(c[1]), 4),
                                      round(float(c[2]), 4)]})
    js['nodes'] = nodes
    js['meshes'] = meshes
    js['scenes'] = [{'nodes': list(range(len(nodes)))}]
    js['accessors'] = new_accs
    js['bufferViews'] = views
    js['buffers'][0]['byteLength'] = len(newbn)

    out = json.dumps(js, separators=(',', ':')).encode()
    out += b' ' * ((4 - len(out) % 4) % 4)
    binpad = (4 - len(newbn) % 4) % 4
    newbn.extend(b'\0' * binpad)
    with open(outp, 'wb') as fh:
        fh.write(struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(out) + 8
                             + len(newbn)))
        fh.write(struct.pack('<II', len(out), 0x4E4F534A))
        fh.write(out)
        fh.write(struct.pack('<II', len(newbn), 0x004E4942))
        fh.write(bytes(newbn))
    print('-> %s (%.2f MB), нод=%d, сеток=%d'
          % (outp, len(newbn) / 1e6, len(nodes), len(meshes)))


if __name__ == '__main__':
    main()