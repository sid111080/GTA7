import numpy as np
from PIL import Image, ImageDraw
DIR='assets/models/Uaz452_Police'
tex={}
for m in ('1b3f4dc0-d65f-4aa0-8391-b451cf2023a3',
          '8eef7979-234d-451f-ac6a-085e9d7127b1',
          '8c5cfa7e-1cb3-44d5-ad1d-4814e3bc49c7'):
    tex[m]=np.asarray(Image.open(f'{DIR}/{m}.png').convert('RGB'),np.float32)/255
V=[]; UV=[]; F=[]; FUV=[]; FM=[]
cur=None
with open(f'{DIR}/Uaz452_Police.obj') as f:
    for line in f:
        c=line[:2]
        if c=='v ':
            q=line.split(); V.append([float(q[1]),float(q[2]),float(q[3])])
        elif c=='vt':
            q=line.split(); UV.append([float(q[1]),float(q[2])])
        elif line.startswith('usemtl'): cur=line.split(None,1)[1].strip()
        elif c=='f ':
            t=line.split()[1:4]; vi=[]; ti=[]
            for tok in t:
                p=tok.split('/'); vi.append(int(p[0])-1); ti.append(int(p[1])-1 if len(p)>1 and p[1] else 0)
            F.append(vi); FUV.append(ti); FM.append(cur)
V=np.array(V,np.float32); UV=np.array(UV,np.float32); F=np.array(F); FUV=np.array(FUV)
FM=np.array(FM)
print('VT range', UV.min(0).round(3), UV.max(0).round(3))
def face_colors(flip):
    out=np.zeros((len(F),3),np.float32)
    for m,tp in tex.items():
        sel=FM==m
        if not sel.any(): continue
        TH,TW=tp.shape[:2]
        u0=FUV[sel][:,0]
        u=UV[u0,0]; v=UV[u0,1]
        vm=1-v if flip else v
        x=np.clip((u*TW).astype(int),0,TW-1)
        y=np.clip((vm*(TH-1)).astype(int),0,TH-1)
        out[sel]=tp[y,x]
    return out
def render(view,flip,W=380,H=380):
    view=np.array(view,float); up=np.array([0,1,0.0])
    right=np.cross(up,view); right/=np.linalg.norm(right)
    upv=np.cross(view,right); upv/=np.linalg.norm(upv)
    kx=0.44/(np.abs(V@right).max()+1e-9); ky=0.44/(np.abs(V@upv).max()+1e-9)
    Vx=(V@right*kx+0.5)*W; Vy=(0.5-V@upv*ky)*H
    ctr=V[F].mean(1); dv=ctr@view
    light=np.array([0.4,0.8,0.45]); light/=np.linalg.norm(light)
    a,b,c=V[F[:,0]],V[F[:,1]],V[F[:,2]]
    n=np.cross(b-a,c-a); ln=np.linalg.norm(n,axis=1,keepdims=True); n=n/np.maximum(ln,1e-12)
    vis=(n@view)>0.01
    Fv,dvv,nv=F[vis],dv[vis],n[vis]
    col=face_colors(flip)[vis]
    shade=np.clip(nv@light,0.2,1.0)
    col=np.clip(col*shade[:,None],0,1)
    img=Image.new('RGB',(W,H),(25,25,28)); dr=ImageDraw.Draw(img)
    for i in np.argsort(dvv):
        dr.polygon([(Vx[j],Vy[j]) for j in Fv[i]], fill=tuple((col[i]*255).astype(int)))
    return img
sheet=Image.new('RGB',(380*2,380*2+40),(0,0,0)); dr=ImageDraw.Draw(sheet)
for i,(vw,name) in enumerate([((0,0,1),'+Z'),((0,0,-1),'-Z'),((1,0,0),'+X'),((-1,0,0),'-X')]):
    r,c=divmod(i,2)
    sheet.paste(render(vw,False),(c*380,r*380+40))
    dr.text((c*380+10,r*380+10),name+' (v без flip)',fill=(255,255,255))
sheet.save('tmp_uaz452_orient.png')
print('saved')
