#!/usr/bin/env python3
"""Ориентация машин по цветам фар: красные материалы (задние) vs
белые/жёлтые (передние). Для каждого материала — средний цвет его текстуры
(map_Kd) или Kd, и центроид граней по длинной оси."""
import os
import struct
import zlib
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
M = os.path.join(ROOT, 'assets', 'models')


def png_avg_color(path):
    """Средний цвет RGB (без учёта альфы), грубо по пикселям."""
    try:
        d = open(path, 'rb').read()
    except OSError:
        return None
    pos, idat, w, h, ct = 8, b'', 0, 0, 0
    while pos < len(d):
        ln = struct.unpack('>I', d[pos:pos + 4])[0]
        typ = d[pos + 4:pos + 8]
        data = d[pos + 8:pos + 8 + ln]
        if typ == b'IHDR':
            w, h, _, ct = struct.unpack('>IIBB', data[:10])
        elif typ == b'IDAT':
            idat += data
        elif typ == b'IEND':
            break
        pos += 12 + ln
    raw = zlib.decompress(idat)
    ch = {0: 1, 2: 3, 3: 1, 4: 2, 6: 4}[ct]
    stride = w * ch
    rows = []
    prev = bytearray(stride)
    i = 0
    for _ in range(h):
        f = raw[i]
        i += 1
        line = bytearray(raw[i:i + stride])
        i += stride
        if f == 1:
            for x in range(ch, stride):
                line[x] = (line[x] + line[x - ch]) & 255
        elif f == 2:
            for x in range(stride):
                line[x] = (line[x] + prev[x]) & 255
        elif f == 3:
            for x in range(stride):
                a = line[x - ch] if x >= ch else 0
                line[x] = (line[x] + ((a + prev[x]) >> 1)) & 255
        elif f == 4:
            for x in range(stride):
                a = line[x - ch] if x >= ch else 0
                b = prev[x]
                c = prev[x - ch] if x >= ch else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                line[x] = (line[x] + pr) & 255
        rows.append(bytes(line))
        prev = line
    rs = gs = bs = n = 0
    for row in rows:
        for x in range(0, len(row), ch * 53 or 1):
            if x + 2 < len(row):
                rs += row[x]
                gs += row[x + 1]
                bs += row[x + 2]
                n += 1
    if n == 0:
        return None
    return (rs // n, gs // n, bs // n)


def parse_mtl(path):
    mats = {}
    cur = None
    for line in open(path, errors='ignore'):
        if line.startswith('newmtl '):
            cur = line.split(None, 1)[1].strip()
            mats[cur] = {'kd': None, 'tex': None}
        elif line.startswith('Kd ') and cur:
            q = line.split()
            mats[cur]['kd'] = (float(q[1]), float(q[2]), float(q[3]))
        elif line.startswith('map_Kd ') and cur:
            mats[cur]['tex'] = line.split(None, 1)[1].strip()
    return mats


def analyze(car_dir, long_axis=2):
    name = os.path.basename(car_dir.rstrip('/'))
    obj = os.path.join(car_dir, 'model.obj')
    mtl = os.path.join(car_dir, 'model.mtl')
    print(f'=== {name} ===')
    mats = parse_mtl(mtl)
    # Центроиды материалов по длинной оси.
    centroid = defaultdict(lambda: [0.0, 0])
    verts = []
    cur = None
    for line in open(obj, errors='ignore'):
        if line.startswith('v '):
            q = line.split()
            verts.append((float(q[1]), float(q[2]), float(q[3])))
        elif line.startswith('usemtl '):
            cur = line.split(None, 1)[1].strip()
        elif line.startswith('f '):
            q = line.split()[1:]
            if len(q) == 3 and cur:
                for t in q:
                    v = int(t.split('/')[0]) - 1
                    centroid[cur][0] += verts[v][long_axis]
                    centroid[cur][1] += 1
    # Цвета материалов.
    print(f'{"material":22s} {"color":16s} {"z-centroid":>10s}  role')
    for m, info in mats.items():
        c = centroid.get(m, [0, 0])
        cz = c[0] / c[1] if c[1] else float('nan')
        color = None
        src = 'Kd'
        if info['tex']:
            tp = os.path.join(car_dir, info['tex'])
            color = png_avg_color(tp)
            src = 'tex'
        if color is None and info['kd']:
            color = tuple(int(x * 255) for x in info['kd'])
        role = ''
        if color:
            r, g, b = color
            if r > 120 and g < 80 and b < 80:
                role = 'КРАСНЫЙ (фары задние?)'
            elif r > 180 and g > 180 and b > 150:
                role = 'белый/жёлтый (фары передние?)'
            elif r < 60 and g < 60 and b < 60:
                role = 'чёрный'
        print(f'{m[:20]:22s} {str(color):16s} {cz:10.2f}  {src} {role}')


if __name__ == '__main__':
    analyze(os.path.join(M, 'Ford Mustang '))
    analyze(os.path.join(M, 'Dodge polarao 1969 police car'))
    analyze(os.path.join(M, 'Nissan Skyline ER34 326 Power'))