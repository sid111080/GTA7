
import numpy as np, os, time
from PIL import Image, ImageDraw
DIR = "assets/models/Kenworth"
t0=time.time()
V=[]; VT=[]; mats={}; cur=None
for line in open(os.path.join(DIR,"Kenworth.obj")):
    c=line[:2]
    if c=="v ":
        q=line.split(); V.append((float(q[1]),float(q[2]),float(q[3])))
    elif c=="vt":
        q=line.split(); VT.append((float(q[1]),float(q[2])))
    elif line.startswith("usemtl"):
        cur=line.split(None,1)[1].strip()
    elif c=="f " and cur:
        mats.setdefault(cur,[]).append(line.split()[1:4])
V=np.array(V); VT=np.array(VT)
print("parse %.1fs  V=%d VT=%d faces=%d"%(time.time()-t0,len(V),len(VT),sum(len(v) for v in mats.values())))
print("bounds  x[%.2f, %.2f]  y[%.2f, %.2f]  z[%.2f, %.2f]"%(V[:,0].min(),V[:,0].max(),V[:,1].min(),V[:,1].max(),V[:,2].min(),V[:,2].max()))
print("size    %.2f x %.2f x %.2f"%(np.ptp(V[:,0]),np.ptp(V[:,1]),np.ptp(V[:,2])))
# UV per material
import json
mtl={}
for line in open(os.path.join(DIR,"model.mtl")):
    if line.startswith("newmtl"): cur=line.split(None,1)[1].strip(); mtl[cur]={}
    elif line.startswith("Kd") and cur: mtl[cur]["kd"]=[float(x) for x in line.split()[1:4]]
    elif line.startswith("map_Kd") and cur: mtl[cur]["tex"]=line.split(None,1)[1].strip()
uvmax={}
for m,rows in mats.items():
    tis=[]
    for r in rows:
        for tok in r:
            p=tok.split("/")
            if len(p)>1 and p[1]: tis.append(int(p[1])-1)
    tis=np.array(tis); uv=VT[tis]
    info=mtl.get(m,{})
    print("  mat %s faces=%6d tex=%-40s u[%.2f,%.2f] v[%.2f,%.2f] kd=%s"%(
        m[:8],len(rows),info.get("tex","-")[:38],uv[:,0].min(),uv[:,0].max(),uv[:,1].min(),uv[:,1].max(),
        info.get("kd")))
print("textures:")
for f in sorted(os.listdir(DIR)):
    if f.endswith(".png"):
        im=Image.open(os.path.join(DIR,f))
        arr=np.asarray(im.convert("RGBA"))
        print("  %s %s %s alpha_min=%d"%(f[:8],im.size,im.mode,arr[:,:,3].min()))
# quick orient render: painter's algorithm with texture colors
def render(views,W=430):
    imgs=[]
    for name,view in views.items():
        img=Image.new("RGB",(W,W),(30,30,30)); dr=ImageDraw.Draw(img)
        view=np.array(view,float); view/=np.linalg.norm(view)
        up=np.array([0,1,0.]) if abs(view[1])<0.9 else np.array([0,0,-1.])
        right=np.cross(up,view); right/=np.linalg.norm(right); upv=np.cross(view,right)
        light=np.array([0.4,0.8,0.45]); light/=np.linalg.norm(light)
        kx=0.44/np.abs(V@right).max(); ky=0.44/np.abs(V@upv).max()
        raw=[]
        for m,rows in mats.items():
            n=len(rows)
            F=np.empty((n,3),int); 
            for i,r in enumerate(rows):
                for k,tok in enumerate(r): F[i,k]=int(tok.split("/")[0])-1
            tex=mtl.get(m,{}).get("tex")
            if tex:
                a=np.asarray(Image.open(os.path.join(DIR,tex)).convert("RGB"),float)/255
            else:
                kd=np.array(mtl.get(m,{}).get("kd",[0.7,0.7,0.7]))
            for tri in F:
                v=V[tri]; nrm=np.cross(v[1]-v[0],v[2]-v[0]); ln=np.linalg.norm(nrm)
                if ln<1e-12: continue
                nrm/=ln
                if nrm@view<=0.02: continue
                us=[0,0.5,1]
                cols=[]
                for j,tok in enumerate(rows[F.tolist().index(tri.tolist())] if False else []): pass
                # average uv of the tri -> need VT mapping; recompute below
                raw.append(None)
        imgs.append(img)
    return imgs
