import numpy as np
from PIL import Image, ImageDraw

tex = np.asarray(Image.open('assets/models/AMC_AMX_1968/699636a3-c373-4c00-8cb3-96341a15e8d1.png').convert('RGB'), np.float32)/255
TH, TW = tex.shape[:2]
V=[]; UV=[]; F=[]; FUV=[]
with open('assets/models/AMC_AMX_1968/AMC_AMX_1968.obj') as f:
    for line in f:
        c = line[:2]
        if c=='v ':
            q=line.split(); V.append([float(q[1]),float(q[2]),float(q[3])])
        elif c=='vt':
            q=line.split(); UV.append([float(q[1]),float(q[2])])
        elif c=='f ':
            t=line.split()[1:4]
            vi=[]; ti=[]
            for tok in t:
                p=tok.split('/')
                vi.append(int(p[0])-1)
                ti.append(int(p[1])-1 if len(p)>1 and p[1] else 0)
            F.append(vi); FUV.append(ti)
V=np.array(V,np.float32); UV=np.array(UV,np.float32)
F=np.array(F); FUV=np.array(FUV)

def face_colors(flip):
    uv = FUV.astype(np.float64)
    u = UV[uv[:,0].astype(int),0]
    v = UV[uv[:,0].astype(int),1]
    vm = 1-v if flip else v
    x = np.clip((u*TW).astype(int),0,TW-1)
    y = np.clip((vm*(TH-1)).astype(int),0,TH-1)
    return tex[y,x]

def render(view, up, flip, W=380, H=380):
    view = np.array(view,np.float64); up = np.array(up,np.float64)
    right = np.cross(up,view); right/=np.linalg.norm(right)
    upv = np.cross(view,right); upv/=np.linalg.norm(upv)
    kx = 0.44/(np.abs(V@right).max()+1e-9); ky=0.44/(np.abs(V@upv).max()+1e-9)
    Vx=(V@right*kx+0.5)*W; Vy=(0.5-V@upv*ky)*H
    ctr=V[F].mean(1); dv=ctr@view
    light=np.array([0.4,0.8,0.45]); light/=np.linalg.norm(light)
    a,b,c=V[F[:,0]],V[F[:,1]],V[F[:,2]]
    n=np.cross(b-a,c-a); ln=np.linalg.norm(n,axis=1,keepdims=True)
    n=n/np.maximum(ln,1e-12)
    vis=(n@view)>0.01
    Fv=F[vis]; dvv=dv[vis]; nv=n[vis]
    col=face_colors(flip)[vis]
    shade=np.clip(nv@light,0.2,1.0)
    col=np.clip(col*shade[:,None],0,1)
    img=Image.new('RGB',(W,H),(25,25,28)); dr=ImageDraw.Draw(img)
    for i in np.argsort(dvv):
        pts=[(Vx[j],Vy[j]) for j in Fv[i]]
        dr.polygon(pts, fill=tuple((col[i]*255).astype(int)))
    return img

sheet=Image.new('RGB',(380*2,380*2+40),(0,0,0))
dr=ImageDraw.Draw(sheet)
cases=[((0,0,1),(0,1,0),'+Z'),((0,0,-1),(0,1,0),'-Z'),
       ((1,0,0),(0,1,0),'+X'),((-1,0,0),(0,1,0),'-X')]
for i,(vw,up,name) in enumerate(cases):
    r,c=divmod(i,2)
    sheet.paste(render(vw,up,False),(c*380,r*380+40))
    dr.text((c*380+10,r*380+10),name,fill=(255,255,255))
sheet.save('tmp_amc_orient.png')
print('saved')
