"""Матрица «примитив × атлас»: рендер каждого примитива (вид спереди) с каждым
из 4 атласов — какой атлас соответствует UV-раскладке примитива. glTF-конвенция
(v=0 сверху; картинки GLB уже flipY). Запуск: venv/bin/python3 tool/mia_matrix_check.py"""
import json, struct, os
import numpy as np
from PIL import Image, ImageDraw

DIR = os.path.join(os.path.dirname(__file__), '..', 'assets', 'MIA')
d = open(os.path.join(DIR, 'MIA.glb'), 'rb').read()
off, chunks = 12, []
while off < len(d):
    clen, ctype = struct.unpack('<II', d[off:off+8])
    chunks.append((ctype, d[off+8:off+8+clen])); off += 8 + clen
g = json.loads(next(x for t, x in chunks if t == 0x4E4F534A))
bin_chunk = next(x for t, x in chunks if t == 0x004E4942)

def acc(i):
    a = g['accessors'][i]
    bv = g['bufferViews'][a['bufferView']]
    ct = {5126: '<f4', 5125: '<I', 5123: '<H'}[a['componentType']]
    nc = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3}[a['type']]
    raw = bin_chunk[bv.get('byteOffset', 0): bv.get('byteOffset', 0) + bv['byteLength']]
    return np.frombuffer(raw, ct, a['count'] * nc).reshape(a['count'], nc)

def glb_img(i):
    import io
    bv = g['bufferViews'][g['images'][i]['bufferView']]
    return Image.open(io.BytesIO(bin_chunk[bv.get('byteOffset', 0):
                                       bv.get('byteOffset', 0) + bv['byteLength']]))

ATL = {0: 'body', 5: 'arms', 6: 'hair', 7: 'haira'}
atlases = {k: np.asarray(glb_img(k).convert('RGB'), np.float32) / 255.0 for k in ATL}
pos, uvs = acc(0).astype(np.float32), acc(3).astype(np.float32)
names = [m.get('name') for m in g['materials']]
S = 260
sheet = Image.new('RGB', (S * 4 + 10, S * 13 + 10), (24, 24, 28))
dr = ImageDraw.Draw(sheet)
light = np.array([0.3, 0.8, 0.5]); light /= np.linalg.norm(light)
view = np.array([1.0, 0, 0]); up = np.array([0, 1.0, 0])
right = np.cross(up, view); right /= np.linalg.norm(right)
up2 = np.cross(view, right)
for pi, p in enumerate(g['meshes'][0]['primitives']):
    idx = acc(p['indices']).astype(np.int64).ravel()
    F = idx.reshape(-1, 3)
    n = np.cross(pos[F[:, 1]] - pos[F[:, 0]], pos[F[:, 2]] - pos[F[:, 0]])
    ln = np.linalg.norm(n, axis=1, keepdims=True); ln[ln == 0] = 1
    n /= ln
    vis = (n @ view) > 0.02
    Fv, nv = F[vis], n[vis]
    if not len(Fv):
        dr.text((5, pi * S + 8), f'{pi}:{names[p.get("material",0)][:22]}',
                fill=(255, 255, 0))
        continue
    pts = pos[Fv].reshape(-1, 3)
    x = (pts @ right).reshape(-1, 3); y = (pts @ up2).reshape(-1, 3)
    z = (pts @ view).reshape(-1, 3).mean(1)
    cx, cy = (x.min() + x.max()) / 2, (y.min() + y.max()) / 2
    for ci, (ai, aname) in enumerate(ATL.items()):
        ta = atlases[ai]
        uvc = uvs[Fv].mean(1) % 1.0
        ui = np.clip((uvc * np.array([ta.shape[1], ta.shape[0]])).astype(int),
                     0, [ta.shape[1] - 1, ta.shape[0] - 1])
        col = ta[ui[:, 1], ui[:, 0]] * np.clip(nv @ light, 0.25, 1.0)[:, None]
        sc = (S - 16) / max(np.ptp(x), np.ptp(y), 1e-6)
        ox, oy = ci * S + 5, pi * S + 5
        order = np.argsort(z)
        for oi in order:
            sx = (x[oi] - cx) * sc + ox + S / 2
            sy = -(y[oi] - cy) * sc + oy + S / 2
            dr.polygon([(float(sx[0]), float(sy[0])), (float(sx[1]), float(sy[1])),
                        (float(sx[2]), float(sy[2]))],
                       fill=tuple(int(v) for v in np.clip(col[oi] * 255, 0, 255)))
        if ai == 0:
            dr.text((5, pi * S + 8), f'{pi}:{names[p.get("material",0)][:22]}',
                    fill=(255, 255, 0))
sheet.save('mia_matrix.png')
print('-> mia_matrix.png', sheet.size)
