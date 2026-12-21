#!/usr/bin/env python3
"""Фикс pivot'ов ПЕРЕДНИХ колёс мустanga (mustang.glb после split_wheels_glb).

split_wheels_glb.py рецентрует ось вращения по bbox всех захваченных вершин;
у передних колёс мустanga в захват попала стойка подвески (тянется вверх до
y≈0.74), из-за чего ось оказывается на ~4.5 см ВЫШЕ центра шины — при
качении колесо «виляет» («кочки», та же проблема, что была у ВАЗ-2107).

Фикс: для каждого переднего wheel_*-нода (translation z > 0) находится шина —
примитив с макс. числом вершин среди «узких и круглых» (x-ширина ≤ 0.16,
YZ-радиус ≥ 0.18) — все вершины меша сдвигаются на её локальный центр, а
translation ноды переносится в центр шины МИРОВЫХ координат (геометрия не
меняется, меняется только ось вращения). Задние колёса уже отцентрованы
верно (ось = центр шины) — не трогаются.

Запуск: venv/bin/python3 tool/fix_mustang_wheels.py
"""
import json
import struct

import numpy as np

P = 'assets/models/traffic/mustang.glb'

d = open(P, 'rb').read()
jlen, jtyp = struct.unpack('<II', d[12:20])
assert jtyp == 0x4E4F534A
g = json.loads(d[20:20 + jlen])
off = 20 + jlen
blen, btyp = struct.unpack('<II', d[off:off + 8])
assert btyp == 0x004E4942
binb = bytearray(d[off + 8:off + 8 + blen])


def shift_accessor(acc_i, shift):
    acc = g['accessors'][acc_i]
    bv = g['bufferViews'][acc['bufferView']]
    assert bv.get('byteStride') is None, 'ожидаю плотные вершины'
    o = bv['byteOffset']
    n = acc['count']
    arr = np.frombuffer(binb, dtype='<f4', count=n * 3, offset=o).reshape(n, 3)
    arr += np.array(shift, dtype='<f4')
    if acc.get('min'):
        acc['min'] = [round(acc['min'][k] + shift[k], 6) for k in range(3)]
        acc['max'] = [round(acc['max'][k] + shift[k], 6) for k in range(3)]


changed = []
for n in g['nodes']:
    name = n.get('name', '')
    if not name.startswith('wheel'):
        continue
    tr = n.get('translation')
    if tr is None or tr[2] <= 0:
        continue  # только передние (морда в +Z)
    mesh = g['meshes'][n['mesh']]
    best = None
    for prim in mesh['primitives']:
        acc = g['accessors'][prim['attributes']['POSITION']]
        mn, mx = acc['min'], acc['max']
        w = mx[0] - mn[0]
        rad = max((mx[1] - mn[1]) / 2, (mx[2] - mn[2]) / 2)
        if w <= 0.16 and rad >= 0.18:
            if best is None or acc['count'] > best[1]:
                best = (prim['attributes']['POSITION'], acc['count'], mn, mx)
    if best is None:
        print(f'{name}: шина не найдена — пропуск')
        continue
    pos_acc, cnt, mn, mx = best
    Lc = [(mn[k] + mx[k]) / 2.0 for k in range(3)]  # центр шины в локальных
    shift = [-x for x in Lc]
    for prim in mesh['primitives']:
        shift_accessor(prim['attributes']['POSITION'], shift)
    n['translation'] = [round(tr[k] + Lc[k], 6) for k in range(3)]
    changed.append((name, cnt, Lc, n['translation']))

js = json.dumps(g, separators=(',', ':')).encode('utf-8')
while len(js) % 4:
    js += b' '
total = 12 + 8 + len(js) + 8 + len(binb)
with open(P, 'wb') as f:
    f.write(struct.pack('<III', 0x46546C67, 2, total))
    f.write(struct.pack('<II', len(js), 0x4E4F534A))
    f.write(js)
    f.write(struct.pack('<II', len(binb), 0x004E4942))
    f.write(binb)

for name, cnt, Lc, tr in changed:
    print(f'{name}: шина {cnt} вершин, сдвиг вершин {[round(-x,4) for x in Lc]}, '
          f'новая ось {[round(x,3) for x in tr]}')
print('готово')
