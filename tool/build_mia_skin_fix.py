"""Патч скина MIA.glb (запрос игрока 12 дек 2026: «скин надо доделать»).

Диагноз (tool/mia_render_check.py + tool/mia_matrix_check.py):
  * примитив 5 (__arms, 27112 граней, руки+кисти до |z|=112) и 12 (144 грани)
    имеют UV, не попадающие ни в один атлас; атлас __arms НЕПРОЗРАЧНЫЙ (alpha==0
    нет вовсе) — в игре руки/кисти рендерятся ЧЁРНОЙ оболочкой поверх кожи;
  * примитив 2 (__face) семплит серый padding атласа вместо лица/кожи головы;
  * остальные примитивы (0,1,3,4,6..11) сидят на своих атласах верно.

Патч (скелет + клип «Running» не трогаем — движения игрока уже устраивают):
  1. Для примитивов 2/5/12 переносим UV ближайших вершин корректно
    .textured-примитивов (3→2, 11→5, 4→12) в НОВЫЙ TEXCOORD_0-акцессор
     (старый общий буфер остаётся нетронутым для остальных примитивов);
  2. Материал 5 перепривязываем к атласу кузова (tex 0), т.к. его UV теперь
     в пространстве кузова, а старый атлас рук пуст.
Запуск: venv/bin/python3 tool/build_mia_skin_fix.py  (бэкап: MIA.glb.bak_skin)
"""
import json
import os
import struct

import numpy as np

DIR = os.path.join(os.path.dirname(__file__), '..', 'assets', 'MIA')
GLB = os.path.join(DIR, 'MIA.glb')

d = open(GLB, 'rb').read()
off, chunks = 12, []
while off < len(d):
    clen, ctype = struct.unpack('<II', d[off:off + 8])
    chunks.append((ctype, d[off + 8:off + 8 + clen]))
    off += 8 + clen
g = json.loads(next(x for t, x in chunks if t == 0x4E4F534A))
bin_chunk = bytearray(next(x for t, x in chunks if t == 0x004E4942))


def acc(i):
    a = g['accessors'][i]
    bv = g['bufferViews'][a['bufferView']]
    ct = {5126: '<f4', 5125: '<I', 5123: '<H'}[a['componentType']]
    nc = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3}[a['type']]
    raw = bytes(bin_chunk[bv.get('byteOffset', 0):
                          bv.get('byteOffset', 0) + bv['byteLength']])
    return np.frombuffer(raw, ct, a['count'] * nc).reshape(a['count'], nc)


pos = acc(0).astype(np.float32)
uv0 = acc(3).astype(np.float32)
prims = g['meshes'][0]['primitives']
ivs = [np.unique(acc(p['indices']).astype(np.int64)) for p in prims]

# (target, source): кому переносим UV и у кого берём
TRANSFERS = [(5, 11), (2, 3), (12, 4)]
CHUNK = 4096
new_accessors = []
for tgt, src in TRANSFERS:
    vt, vs = ivs[tgt], ivs[src]
    uv_new = uv0.copy()
    P, U = pos[vs], uv0[vs]
    out = np.empty((len(vt), 2), np.float32)
    for s in range(0, len(vt), CHUNK):
        blk = pos[vt[s:s + CHUNK]]                      # (b,3)
        dist = ((blk[:, None, :] - P[None, :, :]) ** 2).sum(-1)
        out[s:s + CHUNK] = U[dist.argmin(1)]
    uv_new[vt] = out
    raw = np.asarray(uv_new, '<f4').tobytes()
    bvo = len(bin_chunk)
    bin_chunk.extend(raw)
    while len(bin_chunk) % 4:
        bin_chunk.append(0)
    g['bufferViews'].append({'buffer': 0, 'byteOffset': bvo,
                             'byteLength': len(raw)})
    g['accessors'].append({'bufferView': len(g['bufferViews']) - 1,
                           'componentType': 5126, 'count': len(uv0),
                           'type': 'VEC2'})
    prims[tgt]['attributes']['TEXCOORD_0'] = len(g['accessors']) - 1
    print(f'prim {tgt}: UV перенесены с prim {src} ({len(vt)} вершин)')

# материал рук теперь семплит атлас кузова (tex 0 -> img 0)
g['materials'][5]['pbrMetallicRoughness']['baseColorTexture'] = {'index': 0}
print('material 5 -> tex 0 (атлас кузова)')

if not os.path.exists(GLB + '.bak_skin'):
    open(GLB + '.bak_skin', 'wb').write(d)
    print('бэкап:', GLB + '.bak_skin')

js = json.dumps(g, separators=(',', ':')).encode()
js += b' ' * ((4 - len(js) % 4) % 4)
bb = bytes(bin_chunk)
bb += b'\x00' * ((4 - len(bb) % 4) % 4)
out = struct.pack('<III', 0x46546C67, 2, 12 + 8 + len(js) + 8 + len(bb))
out += struct.pack('<II', len(js), 0x4E4F534A) + js
out += struct.pack('<II', len(bb), 0x004E4942) + bb
open(GLB, 'wb').write(out)
print(f'-> {GLB} ({len(out)/1e6:.2f} MB)')
