#!/usr/bin/env python3
"""Анализ полисейсовской модели: статистика по материалам + цветной рендер."""
import os, sys, time
import numpy as np
from PIL import Image

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
P = os.path.join(ROOT, 'assets', 'models', 'police')

t0 = time.time()
# --- MTL: material -> Kd ---
kd = {}
cur = None
for line in open(os.path.join(P, 'model.mtl')):
    if line.startswith('newmtl'):
        cur = line.split(None, 1)[1].strip()
    elif line.startswith('Kd') and cur:
        kd[cur] = tuple(float(x) for x in line.split()[1:4])
print('materials in mtl:', len(kd), flush=True)

# --- потоковый разбор OBJ ---
verts = []
mat_faces = {}   # mat -> list of (vi0,vi1,vi2)
cur_mat = None
node_of_face = []
n_verts = 0
with open(os.path.join(P, 'police.obj')) as f:
    for line in f:
        c = line[0]
        if c == 'v':
            if line[1] == ' ':
                q = line.split()
                verts.append((float(q[1]), float(q[2]), float(q[3])))
                n_verts += 1
        elif c == 'u':
            if line.startswith('usemtl'):
                cur_mat = line.split(None, 1)[1].strip()
        elif c == 'f':
            t = line.split()
            i0 = int(t[1].split('/')[0]); i1 = int(t[2].split('/')[0]); i2 = int(t[3].split('/')[0])
            mat_faces.setdefault(cur_mat, []).append((i0-1, i1-1, i2-1))
print('parse done %.1fs verts=%d mats_used=%d' % (time.time()-t0, n_verts, len(mat_faces)), flush=True)

V = np.array(verts)
print('GLOBAL bounds min', V.min(0).round(2), 'max', V.max(0).round(2), flush=True)

rows = []
for m, fs in sorted(mat_faces.items(), key=lambda kv: -len(kv[1])):
    idx = np.unique(np.array(fs).ravel())
    B = V[idx]
    rows.append((m[:8], len(fs), kd.get(m, (0.5,0.5,0.5)),
                 B.min(0).round(2), B.max(0).round(2)))
print('%-9s %8s  %-15s %-22s %-22s' % ('mat', 'faces', 'Kd', 'min', 'max'))
for r in rows:
    print('%-9s %8d  %-15s %-22s %-22s' % (r[0], r[1],
          tuple(round(x,2) for x in r[2]), tuple(r[3]), tuple(r[4])))
np.save('/tmp/police_verts.npy', V)
import pickle
with open('/tmp/police_matfaces.pkl','wb') as f:
    pickle.dump(mat_faces, f)
print('saved /tmp/police_verts.npy + matfaces', flush=True)
