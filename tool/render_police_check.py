#!/usr/bin/env python3
"""Быстрый рендер полис-модели из /tmp-пиклей: 4 вида, материалы по Kd,
текстурированные — сэмплинг атласов (VT читаем вторым проходом)."""
import os, pickle
import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
P = os.path.join(ROOT, 'assets', 'models', 'police')
V = np.load('/tmp/police_verts.npy')
mat_faces = pickle.load(open('/tmp/police_matfaces.pkl','rb'))

kd, tex_of, cur = {}, {}, None
for line in open(os.path.join(P, 'model.mtl')):
    if line.startswith('newmtl'):
        cur = line.split(None, 1)[1].strip()
    elif line.startswith('Kd') and cur:
        kd[cur] = np.array([float(x) for x in line.split()[1:4]])
    elif line.startswith('map_Kd') and cur:
        tex_of[cur] = line.split(None, 1)[1].strip()
texs = {m: np.array(Image.open(os.path.join(P, f)).convert('RGB'))
        for m, f in tex_of.items()}

# Второй проход: VT-координаты + (u,v)-тройки для textured-материалов
need = set(texs)
vts = []
face_uv = {m: [] for m in need}
cur = None
with open(os.path.join(P, 'police.obj')) as f:
    for line in f:
        c0 = line[0]
        if c0 == 'v':
            if line[1] == 't':
                q = line.split()
                vts.append((float(q[1]), float(q[2])))
        elif c0 == 'u':
            if line.startswith('usemtl'):
                cur = line.split(None, 1)[1].strip()
                if cur not in need:
                    cur = None
        elif c0 == 'f' and cur:
            us = []
            for t in line.split()[1:4]:
                p = t.split('/')
                us.append(vts[int(p[1]) - 1] if len(p) > 1 and p[1] else (0.0, 0.0))
            face_uv[cur].append(us)
VT = np.array(vts)
print('vts', VT.shape, {m: len(v) for m, v in face_uv.items()})

CAP = 20000
def render(view, W=300, H=300):
    bases = {
        'side':  (np.array([1.0,0,0]), np.array([0,1.0,0]), np.array([0,0,-1.0])),
        'front': (np.array([0,0,-1.0]), np.array([0,1.0,0]), np.array([-1.0,0,0])),
        'top':   (np.array([1.0,0,0]), np.array([0,0,-1.0]), np.array([0,-1.0,0])),
        'rear':  (np.array([0,0,1.0]), np.array([0,1.0,0]), np.array([1.0,0,0])),
    }
    right, up, fwd = bases[view]
    c = V.mean(axis=0)
    ext = (V.max(0)-V.min(0)).max()*0.62
    s = min(W,H)/(2*ext)
    img = np.full((H,W,3), 24, np.uint8)
    zbuf = np.full((H,W), 1e18)
    for m, fs in mat_faces.items():
        F = np.asarray(fs)
        step = max(1, len(F)//CAP)
        F = F[::step]
        Pp = (V[F] - c) @ np.stack([right, up, fwd])
        sx = Pp[:,:,0]*s + W/2
        sy = H/2 - Pp[:,:,1]*s
        sz = Pp[:,:,2]
        uv = np.array(face_uv[m])[::step] if m in texs else None
        T = texs.get(m)
        col = kd.get(m, np.array([0.5,0.5,0.5]))*255
        for i in range(len(F)):
            ax, bx, cx2 = sx[i,0], sx[i,1], sx[i,2]
            ay, by, cy2 = sy[i,0], sy[i,1], sy[i,2]
            az, bz, cz2 = sz[i,0], sz[i,1], sz[i,2]
            area = (bx-ax)*(cy2-ay)-(by-ay)*(cx2-ax)
            if abs(area) < 1e-9:
                continue
            minx=max(int(min(ax,bx,cx2)),0); maxx=min(int(max(ax,bx,cx2))+1,W)
            miny=max(int(min(ay,by,cy2)),0); maxy=min(int(max(ay,by,cy2))+1,H)
            if minx>=maxx or miny>=maxy:
                continue
            xs=np.arange(minx,maxx)+0.5; ys=np.arange(miny,maxy)+0.5
            gx,gy=np.meshgrid(xs,ys)
            w0=((by-cy2)*(gx-cx2)+(cx2-bx)*(gy-cy2))/area
            w1=((cy2-ay)*(gx-cx2)+(ax-cx2)*(gy-cy2))/area
            w2=1-w0-w1
            inside=(w0>=0)&(w1>=0)&(w2>=0)
            if not inside.any():
                continue
            z=w0*az+w1*bz+w2*cz2
            sub=zbuf[miny:maxy,minx:maxx]
            hit=inside&(z<sub)
            if not hit.any():
                continue
            if T is not None:
                th,tw=T.shape[:2]
                uu=w0*uv[i,0,0]+w1*uv[i,1,0]+w2*uv[i,2,0]
                vv=w0*uv[i,0,1]+w1*uv[i,1,1]+w2*uv[i,2,1]
                tx=np.clip((uu*tw).astype(int),0,tw-1)
                ty=np.clip(((1-vv)*th).astype(int),0,th-1)
                cc=T[ty,tx]
            else:
                cc=np.broadcast_to(col,(maxy-miny,maxx-minx,3))
            reg=img[miny:maxy,minx:maxx]
            reg[hit]=np.clip(cc,0,255).astype(np.uint8)[hit]
            sub[hit]=z[hit]
    return img

gap=6; W=H=300
sheet=np.full((2*H+gap,2*W+gap,3),12,np.uint8)
for i,v in enumerate(['side','front','top','rear']):
    r,cc2=divmod(i,2)
    sheet[r*(H+gap):r*(H+gap)+H, cc2*(W+gap):cc2*(W+gap)+W]=render(v)
    print('view', v, 'done')
Image.fromarray(sheet).save('police_model_check.png')
print('-> police_model_check.png (side|front / top|rear)')
