import json, struct, sys
from io import BytesIO
import numpy as np
from PIL import Image, ImageDraw

path = sys.argv[1]
d = open(path, 'rb').read()
jl = struct.unpack('<I', d[12:16])[0]
g = json.loads(d[20:20 + jl])
bl = struct.unpack('<II', d[20 + jl:20 + jl + 8])
bin_ = d[20 + jl + 8:20 + jl + 8 + bl[0]]

def acc(i):
    a = g['accessors'][i]
    bv = g['bufferViews'][a['bufferView']]
    off, ln = bv['byteOffset'], bv['byteLength']
    dt = {5126: np.float32, 5125: np.uint32}[a['componentType']]
    n = {'SCALAR': 1, 'VEC2': 2, 'VEC3': 3}[a['type']]
    arr = np.frombuffer(bin_, dt, a['count'] * n, off)
    assert len(arr) == a['count'] * n, 'count mismatch acc %d' % i
    return arr.reshape(a['count'], n)

imgs = []
for t in g.get('textures', []):
    im = g['images'][t['source']]
    bv = g['bufferViews'][im['bufferView']]
    img = Image.open(BytesIO(bin_[bv['byteOffset']:bv['byteOffset'] + bv['byteLength']])).convert('RGB')
    imgs.append(np.asarray(img, np.float32) / 255.0)

W = H = 420
views = {'front': (0, 0, 1), 'side': (1, 0, 0), 'top': (0, 1, 0), 'rear': (0, 0, -1)}
light = np.array([0.4, 0.8, 0.45]); light /= np.linalg.norm(light)
sheet = Image.new('RGB', (W * 2, H * 2), (25, 25, 25))
prims = g['meshes'][0]['primitives']
data, allP = [], None
for p in prims:
    P = acc(p['attributes']['POSITION'])
    N = acc(p['attributes']['NORMAL'])
    UV = acc(p['attributes']['TEXCOORD_0']) if 'TEXCOORD_0' in p['attributes'] else None
    data.append((P.reshape(-1, 3, 3), N.reshape(-1, 3, 3),
                 None if UV is None else UV.reshape(-1, 3, 2),
                 g['materials'][p['material']]))
    allP = P if allP is None else np.vstack([allP, P])

for vi, (name, view) in enumerate(views.items()):
    view = np.array(view, float)
    up = np.array([0., 1, 0]) if abs(view[1]) < 0.9 else np.array([0., 0, -1])
    right = np.cross(up, view); right /= np.linalg.norm(right)
    upv = np.cross(view, right); upv /= np.linalg.norm(upv)
    kx = 0.42 / np.abs(allP @ right).max()
    ky = 0.42 / np.abs(allP @ upv).max()
    dr = ImageDraw.Draw(sheet)
    tris = []
    for V, NN, UV3, mat in data:
        ctr = V.mean(1)
        vis = (NN @ view).mean(1) > 0.02
        shade = np.clip((NN @ light).mean(1), 0.15, 1)
        base = np.array(mat['pbrMetallicRoughness'].get('baseColorFactor', [1, 1, 1, 1])[:3])
        tex = mat['pbrMetallicRoughness'].get('baseColorTexture')
        for ti in np.where(vis)[0]:
            f = V[ti]
            poly = [(((f[j] @ right) * kx + 0.5) * W + (vi % 2) * W,
                     (0.5 - (f[j] @ upv) * ky) * H + (vi // 2) * H) for j in range(3)]
            if tex is not None:
                a = imgs[g['textures'][tex['index']]['source']]
                uvs = UV3[ti].copy(); uvs[:, 1] = 1 - uvs[:, 1]
                cols = []
                for j in range(3):
                    ui = np.clip((uvs[j] * [a.shape[1], a.shape[0]]).astype(int),
                                 0, [a.shape[1] - 1, a.shape[0] - 1])
                    cols.append(a[ui[1], ui[0]] * base * shade[ti])
                col = np.mean(cols, 0)
            else:
                col = base * shade[ti]
            tris.append(((ctr[ti] @ view), poly,
                         tuple((np.clip(col, 0, 1) * 255).astype(int))))
    tris.sort(key=lambda x: -x[0])
    for _, poly, col in tris:
        dr.polygon(poly, fill=col)
    dr.text(((vi % 2) * W + 6, (vi // 2) * H + 4), name, fill=(255, 255, 0))
out = sys.argv[2] if len(sys.argv) > 2 else 'glb_check.png'
sheet.save(out)
print('ok ->', out)
