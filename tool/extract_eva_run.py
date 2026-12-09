#!/usr/bin/env python3
"""Извлекает clip "Running" из GLB EVA в компактный JSON для игры.

Игра не умеет скелетную анимацию (flame_3d грузит статичные OBJ-меш), а EVA
разбита на жёсткие части (туловище + 4 конечности на pivot'ах). Поэтому из
глифа-анимации берутся только «крупные» кости и проецируются на осьPitch
каждой части:
  leg_l/leg_r  <- thigh_stretchl/r,  arm_l/arm_r <- arm_stretchl/r,
  torso        <- spine_01x,  подскок <- translation узла root.

Оси/знаки выводятся численно, а не на глаз:
- направление взгляда GLB — по (toes_01l - footl) в привязанной позе;
- eva.obj (part-space) смотрит в -Z (проверено офлайн-рендером: лицо на
  панели back/side); mapping GLB -> part = Ry(+90°):
  (x, z) -> (z, -x);
- ось замаха в GLB: a = (-fz, 0, fx) (положительный угол вокруг неё
  отводит опущенную конечность вперёд, по взгляду);
- в part-space эта ось ≈ +X; pivot'ы в игре крутятся в пространстве
  root-контейнера, повёрнутого на 180° вокруг Y, поэтому углы для игры
  берутся со знаком минус.

Запуск:  python3 tool/extract_eva_run.py
Результат: assets/data/eva_running.json
"""
import json
import math
import os
import struct

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GLB = os.path.join(
    ROOT, 'assets', 'Eva Navarro 3D Animated Model', 'EVA',
    'EG5YBR35P36PFPNFQL6A0YDJ0.glb')
OUT = os.path.join(ROOT, 'assets', 'data', 'eva_running.json')

BONES = {
    'leg_l': 'thigh_stretchl',
    'leg_r': 'thigh_stretchr',
    'arm_l': 'arm_stretchl',
    'arm_r': 'arm_stretchr',
    'torso': 'spine_01x',
}


def read_glb(path):
    d = open(path, 'rb').read()
    length = struct.unpack_from('<I', d, 8)[0]
    off, js, bn = 12, None, None
    while off < length:
        clen, ctype = struct.unpack_from('<II', d, off)
        blob = d[off + 8:off + 8 + clen]
        if ctype == 0x4E4F534A:
            js = json.loads(blob)
        elif ctype == 0x004E4942:
            bn = blob
        off += 8 + clen
    return js, bn


def acc_data(g, bn, idx):
    a = g['accessors'][idx]
    bv = g['bufferViews'][a['bufferView']]
    start = bv.get('byteOffset', 0) + a.get('byteOffset', 0)
    ncomp = {'SCALAR': 1, 'VEC3': 3, 'VEC4': 4}[a['type']]
    comp = a['componentType']
    if comp != 5126:
        raise ValueError('ожидаю float32, получил %s' % comp)
    stride = bv.get('byteStride', 4 * ncomp)
    code = {1: 'f', 3: '3f', 4: '4f'}[ncomp]
    out = [struct.unpack_from('<' + code, bn, start + i * stride)
           for i in range(a['count'])]
    if ncomp == 1:
        out = [o[0] for o in out]
    return out


def qmul(a, b):
    aw, ax, ay, az = a
    bw, bx, by, bz = b
    return (aw * bw - ax * bx - ay * by - az * bz,
            aw * bx + ax * bw + ay * bz - az * by,
            aw * by - ax * bz + ay * bw + az * bx,
            aw * bz + ax * by - ay * bx + az * bw)


def qconj(a):
    return (a[0], -a[1], -a[2], -a[3])


def main():
    g, bn = read_glb(GLB)
    nodes = g['nodes']
    names = [n.get('name') for n in nodes]
    idx_of = {nm: i for i, nm in enumerate(names)}
    parent = {}
    for i, n in enumerate(nodes):
        for c in n.get('children', []):
            parent[c] = i

    def chain(i):
        path = []
        while i is not None:
            path.append(i)
            i = parent.get(i)
        path.reverse()
        return path

    anim = g['animations'][0]
    tracks = {}
    for ch in anim['channels']:
        if ch['target']['path'] != 'rotation':
            continue
        s = anim['samplers'][ch['sampler']]
        tracks[(names[ch['target']['node']], 'rotation')] = (
            acc_data(g, bn, s['input']), acc_data(g, bn, s['output']))
    rot_times = next(iter(tracks.values()))[0]
    for (nm, _p), (t, _v) in tracks.items():
        assert t == rot_times, f'{nm}: другая сетка времени'

    # Привязанные локальные трансформы узлов.
    rest = {}
    for i, n in enumerate(nodes):
        rest[i] = (n.get('rotation', [0, 0, 0, 1]),
                   n.get('translation', [0, 0, 0]))

    # Направление взгляда GLB установлено по силуэтному рендеру
    # (model_check/glb_sides.png: нос/грудь смотрят на -X, волосы сзади):
    # морда = -X, ось лево-право = Z. Ось «вперёд-положительного» замаха:
    # a_f = (0, 0, -1) — положительный угол вокруг неё отводит опущенную
    # конечность вперёд (по взгляду -X).
    ax, az = 0.0, -1.0
    print('facing GLB=(-1,0,0) (по рендеру-силуэту), swing a_f=(0,0,-1)')

    def world_quat(bone, k):
        q = (0.0, 0.0, 0.0, 1.0)
        for idx in chain(idx_of[bone]):
            nm = names[idx]
            if (nm, 'rotation') in tracks:
                q = qmul(q, tracks[(nm, 'rotation')][1][k])
            else:
                q = qmul(q, tuple(rest[idx][0]))
        return q

    bones = {}
    for part, bone in BONES.items():
        w0 = world_quat(bone, 0)
        angles = []
        for k in range(len(rot_times)):
            d = qmul(qconj(w0), world_quat(bone, k))
            dot = ax * d[1] + az * d[3]
            angles.append(-2.0 * math.atan2(dot, d[0]))  # знак для root 180°
        bones[part] = {'times': rot_times, 'angles': angles}
        print(f'{part:6s} <- {bone:16s} диапазон углов: '
              f'[{min(angles):+.2f}..{max(angles):+.2f}] рад')

    # Подскок: translation узла root.
    s = None
    for ch in anim['channels']:
        if (names[ch['target']['node']], ch['target']['path']) == \
                ('root', 'translation'):
            s = anim['samplers'][ch['sampler']]
    bt = acc_data(g, bn, s['input'])
    bv = acc_data(g, bn, s['output'])
    # GLB в сантиметрах (рост 250 юнитов): переводим подскок в метры.
    mn = [1e9] * 3
    mx = [-1e9] * 3
    for msh in g['meshes']:
        for pr in msh['primitives']:
            for v in acc_data(g, bn, pr['attributes']['POSITION']):
                for i in range(3):
                    mn[i] = min(mn[i], v[i])
                    mx[i] = max(mx[i], v[i])
    cm = 1.75 / (mx[1] - mn[1])
    y0 = bv[0][1]
    bounce = [{'times': bt, 'ys': [(v[1] - y0) * cm for v in bv]}]
    ys = bounce[0]['ys']
    print(f'bounce: [{min(ys):+.3f}..{max(ys):+.3f}] м, ключей {len(bt)}')

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    data = {
        'duration': rot_times[-1],
        'bones': bones,
        'bounce': bounce[0],
    }
    with open(OUT, 'w') as f:
        json.dump(data, f)
    print(f'-> {OUT} ({os.path.getsize(OUT)} байт)')


if __name__ == '__main__':
    main()
