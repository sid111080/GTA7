#!/usr/bin/env python3
"""Ford Mustang: по-объектный анализ +decode PNG-скинов."""
import os
import struct
import zlib
from collections import defaultdict

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
M = os.path.join(ROOT, 'assets', 'models')
FORD = os.path.join(M, 'Ford Mustang ')

# --- PNG decode (упрощённый, из process_traffic_models.py) ---
def png_decode(path):
    d = open(path, 'rb').read()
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
    out = []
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
        out.append(bytes(line))
        prev = line
    return w, h, ch, out


def png_info(path):
    w, h, ch, rows = png_decode(path)
    freq = defaultdict(int)
    n = 0
    for row in rows:
        for x in range(0, len(row), ch * 37 or 1):
            q = (row[x] >> 5, row[x + 1] >> 5, row[x + 2] >> 5)
            freq[q] += 1
            n += 1
    top = sorted(freq.items(), key=lambda kv: -kv[1])[:5]
    print(f'  {os.path.basename(path)}: {w}x{h} ch={ch} sampled={n}')
    for q, c in top:
        print(f'    цвет ~({q[0]*32},{q[1]*32},{q[2]*32}): {100*c//max(1,n)}%')


# --- Ford: по-объектный анализ ---
verts = []
cur_obj = None
cur_mat = None
obj_faces = defaultdict(list)   # obj -> faces
obj_mat = defaultdict(set)      # obj -> materials
high_mat = defaultdict(int)     # material -> count of verts y>4.5 at x<-5
mat_of_vert = {}

for line in open(os.path.join(FORD, 'model.obj'), errors='ignore'):
    if line.startswith('v '):
        q = line.split()
        verts.append((float(q[1]), float(q[2]), float(q[3])))
    elif line.startswith('o '):
        cur_obj = line[2:].strip()
    elif line.startswith('usemtl '):
        cur_mat = line.split(None, 1)[1].strip()
    elif line.startswith('f '):
        q = line.split()[1:]
        if len(q) == 3:
            vs = [int(t.split('/')[0]) - 1 for t in q]
            obj_faces[cur_obj].append(vs)
            obj_mat[cur_obj].add(cur_mat)
            for v in vs:
                if verts[v][1] > 4.5 and verts[v][0] < -5:
                    high_mat[cur_mat] += 1

print('=== Ford: объекты с самой большой геометрией ===')
sizes = sorted(obj_faces.items(), key=lambda kv: -len(kv[1]))[:12]
for o, fl in sizes:
    vs = set()
    for f in fl:
        vs.update(f)
    xs = [verts[i][0] for i in vs]
    ys = [verts[i][1] for i in vs]
    zs = [verts[i][2] for i in vs]
    print(f'{o:16s} faces={len(fl):7d} x[{min(xs):7.2f},{max(xs):6.2f}] '
          f'y[{min(ys):6.2f},{max(ys):5.2f}] z[{min(zs):7.2f},{max(zs):7.2f}] '
          f'mats={sorted(obj_mat[o])[0][:12] if obj_mat[o] else "-"}')

print('\n=== материалы высоких вершин (y>4.5, x<-5) ===')
for m, c in sorted(high_mat.items(), key=lambda kv: -kv[1]):
    print(f'  {m[:20]}: {c}')

print('\n=== PNG-скины Ford ===')
for f in sorted(os.listdir(FORD)):
    if f.endswith('.png'):
        png_info(os.path.join(FORD, f))

print('\n=== MTL Ford: map_Kd ===')
for line in open(os.path.join(FORD, 'model.mtl'), errors='ignore'):
    if line.startswith('newmtl') or line.startswith('map_Kd'):
        print(' ', line.strip()[:90])