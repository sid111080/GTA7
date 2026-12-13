"""MIA.glb: инверсия V во всех TEXCOORD_0 (v -> 1-v), in-place в BIN-чанке.

Зачем: flame_3d 0.3.2 семплирует атласы БЕЗ glTF-флипа V (py = v_хранёное),
а UV в MIA.glb экспортированы по стандарту glTF (V снизу вверх) — в игре тело
MIA семплило перевёрнутые регионы атласов (серый свитер вместо красного
жилета). У EVA/man2/girl атласы почти симметричны по V, поэтому там бага не
было visibly. Инверсия V у MIA приводит его конвенцию к конвенции игры.

Правятся только буферы UV (3 bufferView, tight VEC2 float32); JSON не меняется,
размеры не меняются. Бэкап: MIA.glb.bak_vflip.
Запуск: venv/bin/python3 tool/build_mia_vflip.py
"""
import json, struct, shutil, os
import numpy as np

DIR = os.path.join(os.path.dirname(__file__), '..', 'assets', 'MIA')
GLB = os.path.join(DIR, 'MIA.glb')
BAK = os.path.join(DIR, 'MIA.glb.bak_vflip')

d = bytearray(open(GLB, 'rb').read())
off, json_off, chunks = 12, None, []
while off < len(d):
    clen, ctype = struct.unpack('<II', d[off:off+8])
    chunks.append((ctype, off + 8, clen))
    if ctype == 0x4E4F534A:
        json_off = off + 8
    off += 8 + clen
g = json.loads(d[json_off:json_off+chunks[0][2]].decode('utf-8'))
bin_off = next(o for t, o, l in chunks if t == 0x004E4942)

# все TEXCOORD_0 -> bufferViews (уникальные)
bvs = {}
for p in g['meshes'][0]['primitives']:
    ai = p['attributes'].get('TEXCOORD_0')
    if ai is None:
        continue
    a = g['accessors'][ai]
    bv = g['bufferViews'][a['bufferView']]
    assert a['componentType'] == 5126 and a['type'] == 'VEC2', 'ожидаю tight VEC2 f32'
    stride = bv.get('byteStride')
    assert stride in (None, 8), f'неожиданный stride {stride}'
    bvs[a['bufferView']] = bv

if not os.path.exists(BAK):
    shutil.copy2(GLB, BAK)
    print('бэкап ->', os.path.basename(BAK))

for bi, bv in bvs.items():
    start = bin_off + bv.get('byteOffset', 0)
    n = bv['byteLength'] // 8
    arr = np.frombuffer(d, dtype='<f4', count=n*2, offset=start).reshape(-1, 2).copy()
    arr[:, 1] = 1.0 - arr[:, 1]
    d[start:start+n*16] = arr.astype('<f4').tobytes()
    print(f'bufferView {bi}: flipped {n} UV, v in [{arr[:,1].min():.3f}, {arr[:,1].max():.3f}]')

open(GLB, 'wb').write(d)
print('OK', GLB, len(d), 'bytes')
