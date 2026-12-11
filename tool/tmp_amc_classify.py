"""Классификация граней AMC: стёкла/хром (бамперы, решётка, зеркала) —
для последующей ретуши атласа. Рендер 4 видов классами для проверки."""
import numpy as np
from PIL import Image, ImageDraw

V=[]; UV=[]; F=[]; FUV=[]
with open('assets/models/AMC_AMX_1968/AMC_AMX_1968.obj') as f:
    for line in f:
        c=line[:2]
        if c=='v ':
            q=line.split(); V.append([float(q[1]),float(q[2]),float(q[3])])
        elif c=='vt':
            q=line.split(); UV.append([float(q[1]),float(q[2])])
        elif c=='f ':
            t=line.split()[1:4]; vi=[]; ti=[]
            for tok in t:
                p=tok.split('/'); vi.append(int(p[0])-1); ti.append(int(p[1])-1 if len(p)>1 and p[1] else 0)
            F.append(vi); FUV.append(ti)
V=np.array(V,np.float32)*0.01
UV=np.array(UV,np.float32); F=np.array(F); FUV=np.array(FUV)
ymin=V[:,1].min(); V[:,1]-=ymin
a,b,c=V[F[:,0]],V[F[:,1]],V[F[:,2]]
n=np.cross(b-a,c-a); ln=np.linalg.norm(n,axis=1,keepdims=True); n=n/np.maximum(ln,1e-12)
ctr=V[F].mean(1)
x,y,z=ctr[:,0],ctr[:,1],ctr[:,2]
nx,ny,nz=n[:,0],n[:,1],n[:,2]

# --- классы ---
GLASS = np.zeros(len(F),bool)
CHROME = np.zeros(len(F),bool)
# лобовое: наклонное вверх в зоне капота-кабины
GLASS |= (y>0.85)&(y<1.38)&(z>0.05)&(z<1.05)&(ny>0.25)&(ny<0.85)
# боковые окна: вертикальные, выше пояса, у краёв
GLASS |= (np.abs(nx)>0.7)&(y>0.92)&(y<1.32)&(np.abs(x)>0.55)
# заднее стекло: наклонное/заднее за кабиной
GLASS |= (z<-0.45)&(z>-1.6)&(y>0.95)&(y<1.38)&((nz<-0.3)|(ny>0.3))&(ny<0.85)
# крыша НЕ стекло
roof=(ny>0.7)&(y>1.22)
GLASS &= ~roof
# хром: передний бампер/решётка (низ морды)
CHROME |= (z>1.70)&(y<0.78)
# задний бампер
CHROME |= (z<-1.80)&(y<0.72)
# зеркала: выступающиеBeyond кузова у A-стоек
CHROME |= (np.abs(x)>0.80)&(y>0.88)&(y<1.20)&(z>0.1)&(z<1.0)
CHROME &= ~GLASS
print('стёкла: %d граней, хром: %d' % (GLASS.sum(), CHROME.sum()))
ys=np.array([y[GLASS].min(),y[GLASS].max()]); print('y стёкол %.2f..%.2f'%(ys[0],ys[1]))

# --- painter-рендер с классами ---
W=H=380
tex=None
sheet=Image.new('RGB',(W*2,H*2+40),(0,0,0)); dr=ImageDraw.Draw(sheet)
views=[((0,0,1),'+Z'),((0,0,-1),'-Z'),((1,0,0),'+X'),((-1,0,0),'-X')]
COL={0:(70,70,75),1:(220,60,60),2:(80,140,255)}  # прочее/стекло/хром
for i,(view,name) in enumerate(views):
    img=Image.new('RGB',(W,H),(25,25,28)); d2=ImageDraw.Draw(img)
    view=np.array(view,float)
    up=np.array([0,1,0.0]) if abs(view[1])<0.9 else np.array([0,0,-1.0])
    right=np.cross(up,view); right/=np.linalg.norm(right)
    upv=np.cross(view,right); upv/=np.linalg.norm(upv)
    kx=0.44/(np.abs(V@right).max()+1e-9); ky=0.44/(np.abs(V@upv).max()+1e-9)
    Vx=(V@right*kx+0.5)*W; Vy=(0.5-V@upv*ky)*H
    d=V[F].mean(1)@view
    vis=(n@view)>0.01
    Fv,dvv=F[vis],d[vis]
    cls=np.where(GLASS[vis],1,np.where(CHROME[vis],2,0))
    order=np.argsort(dvv)
    for j in order:
        pts=[(Vx[t],Vy[t]) for t in Fv[j]]
        d2.polygon(pts, fill=COL[cls[j]])
    r,cc=divmod(i,2)
    sheet.paste(img,(cc*W,r*H+40))
    d2.text((cc*W+10,r*H+10),name,fill=(255,255,255))
sheet.save('tmp_amc_classify.png')
print('saved tmp_amc_classify.png')
