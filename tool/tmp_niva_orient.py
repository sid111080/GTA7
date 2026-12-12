
import numpy as np, os, time
from PIL import Image, ImageDraw

DIR = "assets/models/ Lada_Niva_2121"
OUT = "niva_orient.png"
t0 = time.time()
V = []; VT = []; mats = {}; cur = None
for line in open(os.path.join(DIR, " Lada_Niva_2121.obj")):
    c = line[:2]
    if c == "v ":
        q = line.split(); V.append((float(q[1]), float(q[2]), float(q[3])))
    elif c == "vt":
        q = line.split(); VT.append((float(q[1]), float(q[2])))
    elif line.startswith("usemtl"):
        cur = line.split(None, 1)[1].strip()
    elif c == "f " and cur:
        mats.setdefault(cur, []).append(line.split()[1:4])
V = np.array(V); VT = np.array(VT)
print("parse %.1fs  V=%d VT=%d faces=%d" % (time.time()-t0, len(V), len(VT),
      sum(len(v) for v in mats.values())))
print("bounds  x[%.2f, %.2f]  y[%.2f, %.2f]  z[%.2f, %.2f]" % (
    V[:,0].min(), V[:,0].max(), V[:,1].min(), V[:,1].max(), V[:,2].min(), V[:,2].max()))
print("size    %.2f x %.2f x %.2f" % (np.ptp(V[:,0]), np.ptp(V[:,1]), np.ptp(V[:,2])))

mtl = {}
for line in open(os.path.join(DIR, "model.mtl")):
    if line.startswith("newmtl"):
        cur = line.split(None, 1)[1].strip(); mtl[cur] = {}
    elif line.startswith("Kd") and cur:
        mtl[cur]["kd"] = [float(x) for x in line.split()[1:4]]
    elif line.startswith("map_Kd") and cur:
        mtl[cur]["tex"] = line.split(None, 1)[1].strip()

G = {}   # material -> (F, UVc) faces x3x2
for m, rows in mats.items():
    n = len(rows)
    F = np.empty((n,3), int); T = np.empty((n,3), int)
    for i, r in enumerate(rows):
        for k, tok in enumerate(r):
            p = tok.split("/")
            F[i,k] = int(p[0])-1
            T[i,k] = int(p[1])-1 if len(p)>1 and p[1] else 0
    uvmax = ""
    info = mtl.get(m, {})
    uv = VT[T.reshape(-1)]
    print("  mat %s faces=%6d tex=%-38s u[%.2f,%.2f] v[%.2f,%.2f]" % (
        m[:8], n, info.get("tex","-")[:36], uv[:,0].min(), uv[:,0].max(),
        uv[:,1].min(), uv[:,1].max()))
    G[m] = (F, VT[T])

print("textures:")
for f in sorted(os.listdir(DIR)):
    if f.endswith(".png"):
        im = Image.open(os.path.join(DIR, f))
        arr = np.asarray(im.convert("RGBA"))
        print("  %s %s %s alpha_min=%d" % (f[:8], im.size, im.mode, arr[:,:,3].min()))

def render(view, W=430):
    img = Image.new("RGB", (W, W), (28,28,28)); dr = ImageDraw.Draw(img)
    view = np.array(view, float); view /= np.linalg.norm(view)
    up = np.array([0,1,0.]) if abs(view[1]) < 0.9 else np.array([0,0,-1.])
    right = np.cross(up, view); right /= np.linalg.norm(right)
    upv = np.cross(view, right)
    light = np.array([0.35,0.8,0.5]); light /= np.linalg.norm(light)
    kx = 0.44/np.abs(V@right).max(); ky = 0.44/np.abs(V@upv).max()
    raw = []
    for m, (F, UVc) in G.items():
        info = mtl.get(m, {})
        if "tex" in info:
            a = np.asarray(Image.open(os.path.join(DIR, info["tex"])).convert("RGB"), float)/255
        else:
            a = None
        ctr = V[F].mean(1)
        nrm = np.cross(V[F[:,1]]-V[F[:,0]], V[F[:,2]]-V[F[:,0]])
        ln = np.linalg.norm(nrm, axis=1, keepdims=True)
        ok = ln[:,0] > 1e-12
        nrm = np.where(ln>1e-12, nrm/np.maximum(ln,1e-12), 0)
        vis = (nrm@view > 0.02) & ok
        shade = np.clip(np.abs(nrm@light), 0.18, 1.0)
        for i in np.where(vis)[0]:
            pts = [(( V[F[i,j]]@right)*kx+0.5)*W for j in range(3)]
            pys = [(0.5 - (V[F[i,j]]@upv)*ky)*W for j in range(3)]
            uvm = UVc[i].mean(0)
            if a is None:
                col = np.array(info["kd"])
            else:
                ui = np.clip((np.array([uvm[0]%1.0, 1.0-uvm[1]%1.0])*np.array([a.shape[1],a.shape[0]])).astype(int), 0, [a.shape[1]-1, a.shape[0]-1])
                col = a[ui[1], ui[0]]
            col = np.clip(col*shade[i], 0, 1)
            raw.append(((ctr[i]@view), list(zip(pts,pys)), tuple((col*255).astype(int))))
    raw.sort(key=lambda t: t[0])
    for _, pts, col in raw:
        dr.polygon(pts, fill=col)
    return img

views = {"front(+Z)": (0,0,1), "rear(-Z)": (0,0,-1), "side(+X)": (1,0,0), "top(+Y)": (0,1,0.001)}
sheet = Image.new("RGB", (430*2, 430*2), (0,0,0))
for i, (name, view) in enumerate(views.items()):
    img = render(view)
    ImageDraw.Draw(img).text((8,8), name, fill=(255,255,0))
    r, c = divmod(i, 2)
    sheet.paste(img, (c*430, r*430))
sheet.save(OUT)
print("render ->", OUT, "%.1fs" % (time.time()-t0))
