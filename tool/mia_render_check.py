"""Офлайн-рендер MIA.glb (bind pose) с НАЗНАЧЕННЫМИ текстурами — диагностика
скина: какой примитив какой атлас采样ит. 4 вида + подписи примитивов.
Запуск: venv/bin/python3 tool/mia_render_check.py"""
import json, struct, os
import numpy as np
from PIL import Image, ImageDraw

DIR = os.path.join(os.path.dirname(__file__), '..', 'assets', 'MIA')
GLB = os.path.join(DIR, 'MIA.glb')

d = open(GLB, 'rb').read()
off, chunks = 12, []
while off < len(d):
    clen, ctype = struct.unpack('<II', d[off:off+8])
    chunks.append((ctype, d[off+8:off+8+clen]))
    off += 8 + clen
g = json.loads(next(x for t, x in chunks if t == 0x4E4F534A))
bin_chunk = next(x for t, x in chunks if t == 0x004E4942)

def acc_view(i):
    a = g['accessors'][i]
    bv = g['bufferViews'][a['bufferView']]
    start = bv.get('byteOffset', 0)
    data = bin_chunk[start:start + a['count'] * a['type'].count('')] if False else None
    ct = {5126: 'f4', 5125: 'u4', 5123: 'u2'}[a['componentType']]
    sf = {'f4': '<f', 'u4': '<I', 'u2': '<H'}[ct]
    nc = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3, 'VEC4': 4}[a['type']]
    stride = bv.get('byteStride', 0)
    raw = bin_chunk[bv.get('byteOffset', 0): bv.get('byteOffset', 0) + bv['byteLength']]
    if stride and stride != nc * struct.calcsize(sf):
        arr = np.zeros((a['count'], nc), np.float32 if ct == 'f4' else np.uint32)
        for r in range(a['count']):
            arr[r] = np.frombuffer(raw, sf, nc, r * stride)
        return arr
    return np.frombuffer(raw, ct, a['count'] * nc).reshape(a['count'], nc)

def img_of(mat_idx):
    tex = g['materials'][mat_idx].get('pbrMetallicRoughness', {}).get(
        'baseColorTexture', {}).get('index')
    if tex is None:
        return None
    im = g['images'][g['textures'][tex]['source']]
    bv = g['bufferViews'][im['bufferView']]
    return Image.open(__import__('io').BytesIO(
        bin_chunk[bv.get('byteOffset', 0): bv.get('byteOffset', 0) + bv['byteLength']]))

prim = g['meshes'][0]['primitives']
names = [m.get('name') for m in g['materials']]
views = [('front(+Z)', np.array([0, 0, 1.0])), ('rear(-Z)', np.array([0, 0, -1.0])),
         ('side(+X)', np.array([1.0, 0, 0])), ('top(+Y)', np.array([0, 1.0, 0]))]
light = np.array([0.3, 0.8, 0.5]); light /= np.linalg.norm(light)
S = 340
sheet = Image.new('RGB', (S * 4 + 30, S * 4 + 30), (24, 24, 28))
dr = ImageDraw.Draw(sheet)
allv = []
for pi, p in enumerate(prim):
    pos = acc_view(p['attributes']['POSITION']).astype(np.float32)
    uv = acc_view(p['attributes']['TEXCOORD_0']).astype(np.float32) if 'TEXCOORD_0' in p['attributes'] else None
    idx = acc_view(p['indices']).astype(np.int64).ravel() if 'indices' in p else None
    F = idx.reshape(-1, 3) if idx is not None else np.arange(len(pos)).reshape(-1, 3)
    tex = img_of(p.get('material', 0))
    ta = np.asarray(tex.convert('RGB'), np.float32) / 255.0 if tex else None
    iv = np.unique(F)
    ctr = pos[iv].mean(0)
    lo, hi = pos[iv].min(0), pos[iv].max(0)
    print(f'prim {pi:2d} mat={p.get("material",0):2d} {names[p.get("material",0)][:28]:28s} '
          f'F={len(F):6d} tex={"-" if tex is None else tex.size} '
          f'ctr=({ctr[0]:.1f},{ctr[1]:.1f},{ctr[2]:.1f}) '
          f'y[{lo[1]:.0f},{hi[1]:.0f}] x[{lo[0]:.0f},{hi[0]:.0f}] z[{lo[2]:.0f},{hi[2]:.0f}]')
    allv.append((pos, uv, F, ta))
lo = np.min([pos[F].min(0) for pos, uv, F, ta in allv], axis=0)
hi = np.max([pos[F].max(0) for pos, uv, F, ta in allv], axis=0)
for vi, (vn, view) in enumerate(views):
    up = np.array([0, 1.0, 0]) if vi != 3 else np.array([0, 0, -1.0])
    right = np.cross(up, view); right /= np.linalg.norm(right)
    up2 = np.cross(view, right)
    polys = []
    for pos, uv, F, ta in allv:
        n = np.cross(pos[F[:, 1]] - pos[F[:, 0]], pos[F[:, 2]] - pos[F[:, 0]])
        ln = np.linalg.norm(n, axis=1, keepdims=True); ln[ln == 0] = 1
        n /= ln
        vis = (n @ view) > 0.02
        Fv, nv = F[vis], n[vis]
        if not len(Fv):
            continue
        shade = np.clip(nv @ light, 0.25, 1.0)
        if ta is not None and uv is not None:
            uvc = uv[Fv].mean(1) % 1.0
            # glTF-конвенция: v=0 сверху строки PNG ( exporter уже flipY )
            ui = np.clip((uvc * np.array([ta.shape[1], ta.shape[0]])).astype(int),
                         0, [ta.shape[1] - 1, ta.shape[0] - 1])
            col = ta[ui[:, 1], ui[:, 0]] * shade[:, None]
        else:
            col = np.array([0.8, 0.1, 0.8])[None, :] * shade[:, None]
        pts = pos[Fv].reshape(-1, 3)
        polys.append(((pts @ right, pts @ up2, (pts @ view).reshape(-1, 3).mean(1)), col))
    faces = []
    for (px, py, pz), col in polys:
        for t in range(len(px) // 3):
            faces.append((pz[3 * t:3 * t + 3].mean(),
                          px[3 * t:3 * t + 3], py[3 * t:3 * t + 3], col[t]))
    faces.sort(key=lambda f: f[0])
    Xa = np.concatenate([f[1] for f in faces])
    Ya = np.concatenate([f[2] for f in faces])
    cx, cy = (Xa.min() + Xa.max()) / 2, (Ya.min() + Ya.max()) / 2
    sc = (S - 24) / max(np.ptp(Xa), np.ptp(Ya), 1e-6)
    ox, oy = vi * S + 12, vi * S + 12
    for _, px, py, col in faces:
        sx = (px - cx) * sc + ox + S / 2
        sy = -(py - cy) * sc + oy + S / 2
        dr.polygon([(float(sx[0]), float(sy[0])), (float(sx[1]), float(sy[1])),
                    (float(sx[2]), float(sy[2]))],
                   fill=tuple(int(v) for v in np.clip(col * 255, 0, 255)))
    dr.text((ox, vi * S + 6), vn, fill=(255, 255, 0))
sheet.save('mia_skin_check.png')
print('-> mia_skin_check.png')
