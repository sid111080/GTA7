#!/usr/bin/env python3
"""Извлекает clip "Hip Hop Dancing" из assets/Man/man_animation.glb в
компактный JSON для игры — тот же формат, что у EVA (tool/extract_eva_run.py).

Риг мужчины (RigModels.com) — те же имена костей, что у EVA:
  leg_l/leg_r  <- thigh_stretchl/r,  arm_l/arm_r <- arm_stretchl/r,
  torso        <- spine_01x,  подскок <- translation узла 'root'.

Направление взгляда вычисляется численно (мировое направление
footl -> toes_01l в привязанной позе) и обобщает extract_eva_run.py:
ось замаха a = (-fz, 0, fx) перпендикулярна взгляду в горизонтальной
плоскости (для EVA f=(-1,0) даёт a=(0,0,-1) — те же константы), а у
man f=(0,-1) даёт a=(+1,0,0): GLB man смотрит в -Z, т.е. совпадает с
part-space модели, маппинг GLB->part — единичный. Знак «минус» для
root-контейнера, повёрнутого на 180°, наследуется.

Запуск:  python3 tool/extract_man_dance.py
Результат: assets/data/man_dancing.json
"""
import json
import math
import os
import struct

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
GLB = os.path.join(ROOT, 'assets', 'Man', 'man_animation.glb')
OUT = os.path.join(ROOT, 'assets', 'data', 'man_dancing.json')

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


def qrot(q, v):
    """Поворачивает вектор v кватернионом q."""
    w, x, y, z = q
    vx, vy, vz = v
    tx = 2 * (y * vz - z * vy)
    ty = 2 * (z * vx - x * vz)
    tz = 2 * (x * vy - y * vx)
    cx = y * tz - z * ty
    cy = z * tx - x * tz
    cz = x * ty - y * tx
    return (vx + w * tx + cx, vy + w * ty + cy, vz + w * tz + cz)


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

    # Мировые позиции узлов в привязанной позе (цепочка T*R).
    def world_pos(idx):
        p = [0.0, 0.0, 0.0]
        q = (0.0, 0.0, 0.0, 1.0)
        for i in chain(idx):
            r = qrot(q, rest[i][1])
            p = [p[0] + r[0], p[1] + r[1], p[2] + r[2]]
            q = qmul(q, tuple(rest[i][0]))
        return p

    pf = world_pos(idx_of['footl'])
    pt = world_pos(idx_of['toes_01l'])
    fx, fz = pt[0] - pf[0], pt[2] - pf[2]
    ln = math.hypot(fx, fz) or 1.0
    facing = (fx / ln, fz / ln)
    print(f'facing GLB (foot->toes) = ({facing[0]:+.2f}, {facing[1]:+.2f})')
    if math.hypot(facing[0], facing[1]) < 0.5:
        raise SystemExit('взгляд почти вертикален/нулевой — не можем вывести ось')

    # Ось замаха: перпендикуляр взгляду в горизонтальной плоскости.
    # EVA f=(-1,0) -> a=(0,0,-1) (константы extract_eva_run.py);
    # man f=(0,-1) -> a=(+1,0,0) (GLB и part-space смотрят в -Z вместе).
    ax, az = -facing[1], facing[0]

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
        # Раскрутка (unwrap): atan2-проекция «перепрыгивает» через ±2π,
        # когда дельта-кватернион проходит за 180° вокруг оси. Без
        # раскрутки интерполяция между соседними ключами проегала бы
        # конечность через весь круг (рывок +π -> -π).
        unwrapped = [angles[0]]
        for a in angles[1:]:
            prev = unwrapped[-1]
            while a - prev > math.pi:
                a -= 2 * math.pi
            while prev - a > math.pi:
                a += 2 * math.pi
            unwrapped.append(a)
        angles = unwrapped
        bones[part] = {'times': rot_times, 'angles': angles}
        print(f'{part:6s} <- {bone:16s} диапазон углов: '
              f'[{min(angles):+.2f}..{max(angles):+.2f}] рад, '
              f'стык цикла {angles[0]:+.2f} -> {angles[-1]:+.2f}')

    # Подскок: translation узла 'root'.
    s = None
    for ch in anim['channels']:
        if (names[ch['target']['node']], ch['target']['path']) == \
                ('root', 'translation'):
            s = anim['samplers'][ch['sampler']]
    if s is None:
        raise SystemExit("нет канала translation у 'root' — нет подскока")
    bt = acc_data(g, bn, s['input'])
    bv = acc_data(g, bn, s['output'])
    # GLB в сантиметрах: переводим подскок в метры по росту меша.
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
    ys = [(v[1] - y0) * cm for v in bv]
    # Сдвиг так, чтобы минимум был 0: конечности жёсткие (pivot-проекции),
    # отрицательный подскок провалил бы ноги под землю. Танец
    # «приседает» вверх — feet остаются на асфальте.
    lo = min(ys)
    ys = [y - lo for y in ys]
    print(f'bounce: [{min(ys):+.3f}..{max(ys):+.3f}] м, ключей {len(bt)}')

    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    data = {
        'duration': rot_times[-1],
        'bones': bones,
        'bounce': {'times': bt, 'ys': ys},
    }
    with open(OUT, 'w') as f:
        json.dump(data, f)
    print(f'-> {OUT} ({os.path.getsize(OUT)} байт)')


if __name__ == '__main__':
    main()
