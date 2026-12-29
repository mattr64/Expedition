from PIL import Image, ImageDraw, ImageFilter
import numpy as np
im=Image.open('/Users/matt/projects_local/DuoBrowser/Design/jimothy-transparent.png').convert('RGBA'); W,H=im.size
a=np.array(im).astype(float); yy,xx=np.mgrid[0:H,0:W]; k=W/1000
rgb=a[...,:3]; sat=(rgb.max(2)-rgb.min(2))
r=np.hypot(xx-500*k,yy-490*k)
disc=r<=393*k
# the ear that pokes out past the disc
ear=(xx>745*k)&(xx<850*k)&(yy>195*k)&(yy<330*k)&(sat<70)&(rgb.max(2)<130)
sel=((disc&((sat<75)|(r<375*k)))|ear)
m=Image.fromarray((sel*255).astype('uint8'))
# keep the biggest blob
from collections import deque
arr=np.array(m)>0; seen=np.zeros_like(arr); q=deque([(int(490*k),int(500*k))]); seen[q[0]]=1
while q:
    y,x=q.popleft()
    for dy,dx in((1,0),(-1,0),(0,1),(0,-1)):
        Y,X=y+dy,x+dx
        if 0<=Y<H and 0<=X<W and arr[Y,X] and not seen[Y,X]: seen[Y,X]=1; q.append((Y,X))
m=Image.fromarray((seen*255).astype('uint8')).filter(ImageFilter.MaxFilter(3)).filter(ImageFilter.GaussianBlur(.8))
ma=np.array(m)/255
body=a.copy(); body[...,3]*=ma
# soften colour fringe: edge pixels of the body become navy
navy=np.array([33,33,48]); edge=(ma>0)&((ma<.98)|((sat>60)&(r>360*k)))
body[edge,:3]=navy
ring=a.copy(); ring[...,3]*=(ma<.6)
low=(sat<45)|(rgb.max(2)<75); ring[...,3][low]=0
b=Image.fromarray(body.astype('uint8'),'RGBA'); rg=Image.fromarray(ring.astype('uint8'),'RGBA')
# glints out: sample the mask colour beside each
d=ImageDraw.Draw(b)
for cx,cy in((695,390),(797,388)):
    c=b.getpixel((int((cx-3)*k),int((cy+28)*k))); print(c)
    d.ellipse([(cx-16)*k,(cy-16)*k,(cx+16)*k,(cy+17)*k],fill=c)
b.save('body.png'); rg.save('ring.png')
def eyes(img,look=(0,0),wide=1,closed=False):
    s=4; o=img.resize((W*s,H*s),Image.LANCZOS); d=ImageDraw.Draw(o); K=k*s
    for cx,cy,rx,ry in((688,402,29,32),(800,393,20,29)):
        if closed: d.arc([(cx-rx)*K,(cy-ry*.9)*K,(cx+rx)*K,(cy+ry*.5)*K],20,160,fill=(250,248,235,255),width=int(8*K)); continue
        d.ellipse([(cx-rx)*K,(cy-ry)*K,(cx+rx)*K,(cy+ry)*K],fill=(250,248,235,255))
        px,py=cx+look[0]*rx*.42,cy+look[1]*ry*.42; p=.58
        d.ellipse([(px-rx*p)*K,(py-rx*p)*K,(px+rx*p)*K,(py+rx*p)*K],fill=(24,24,36,255))
        d.ellipse([(px)*K,(py-rx*.4)*K,(px+rx*.34)*K,(py-rx*.06)*K],fill=(255,255,255,255))
    return o.resize((W,H),Image.LANCZOS)
cells=[im, Image.alpha_composite(rg,b), Image.alpha_composite(rg,eyes(b,(-1,0))), Image.alpha_composite(rg,eyes(b,(.7,.8))), Image.alpha_composite(rg,eyes(b,closed=True)), Image.alpha_composite(rg,eyes(b,(0,-1)).rotate(-120,center=(500*k,490*k),resample=Image.BICUBIC))]
sh=Image.new('RGBA',(1200,820),'white')
for i,c in enumerate(cells):
    t=c.resize((400,400),Image.LANCZOS); bg=Image.new('RGBA',(400,400),'white' if i<3 else (28,28,30,255)); bg.alpha_composite(t); sh.paste(bg,((i%3)*400,(i//3)*410))
sh.save('sheet.png')
