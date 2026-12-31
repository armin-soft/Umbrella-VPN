from PIL import Image, ImageDraw
import numpy as np, math, os, colorsys, shutil
root='.'
states={
 'Connected':(0,205,120),'Connecting':(245,165,0),'Disconnected':(165,190,220),
 'Failed':(235,35,50),'Paused':(165,90,235),'Reconnecting':(45,135,255),
 'Switching-Server':(0,205,205),'No-Internet':(235,35,180),'Turbo-Speed':(145,225,0),
 'Weak-Signal':(245,205,0)}
def state_of(name):
 for k in sorted(states,key=len,reverse=True):
  if name==k+'.gif' or name.startswith(k+'-'): return k,states[k]
 raise ValueError(name)
Y,X=np.mgrid[0:360,0:360]; R=np.hypot(X-179.5,Y-179.5)
hat=(Y<125)&(X>70)&(X<335)
def clean(im,color):
 a=np.array(im).astype(np.int16); rgb=a[:,:,:3]; alpha=a[:,:,3]
 # hue match
 target=np.array(color)/255; th,ts,tv=colorsys.rgb_to_hsv(*target)
 mx=rgb.max(2); mn=rgb.min(2); diff=np.maximum(mx-mn,1)
 # approximate hue via colorsys vectorized using matplotlib? use cv2 if available
 r,g,b=[rgb[:,:,i].astype(float) for i in range(3)]
 hue=np.zeros((360,360)); d=np.maximum(mx-mn,1).astype(float)
 m=(mx==r); hue[m]=(60*((g-b)/d)%360)[m]
 m=(mx==g); hue[m]=(60*((b-r)/d)+120)[m]
 m=(mx==b); hue[m]=(60*((r-g)/d)+240)[m]
 sat=(mx-mn)/np.maximum(mx,1); val=mx/255
 dh=np.abs(hue-th*360); dh=np.minimum(dh,360-dh)
 arc=(R>146)&(dh<28)&(sat>0.32)&(val>0.22)
 pale=(R>148)&(rgb[:,:,2]>rgb[:,:,0]+18)&(mx>145)
 arc=arc|pale
 # disconnected pale arcs + any stray outer pixels beyond medallion, preserving hat
 outer=(R>157)&(~hat)
 # preserve dark medallion edge only inside 160; outer is arcs/precip
 mask=arc|outer
 alpha[mask]=0
 a[:,:,3]=alpha
 return Image.fromarray(a.astype(np.uint8),'RGBA')
def ring_layer(color,idx):
 ring=Image.new('RGBA',(720,720),(0,0,0,0)); d=ImageDraw.Draw(ring); base=idx*30
 d.ellipse((36,36,684,684),outline=color+(95,),width=10)
 for k in range(3):
  start=base+k*120
  d.arc((36,36,684,684),start=start,end=start+82,fill=color+(255,),width=18)
  a=math.radians(start+82); cx=360+324*math.cos(a); cy=360+324*math.sin(a)
  d.ellipse((cx-17,cy-17,cx+17,cy+17),fill=(255,255,255,255),outline=color+(255,),width=8)
 for k in range(24):
  start=-base+k*15
  d.arc((12,12,708,708),start=start,end=start+7,fill=color+(225,),width=7)
 return ring.resize((360,360),Image.LANCZOS)
def rebuild(path):
 name=os.path.basename(path); _,color=state_of(name); src=Image.open(path); frames=[]; durations=[]
 for i in range(src.n_frames):
  src.seek(i); durations.append(src.info.get('duration',170)); im=clean(src.convert('RGBA'),color)
  small=im.resize((316,316),Image.LANCZOS); canvas=Image.new('RGBA',(360,360),(0,0,0,0))
  canvas.alpha_composite(small,(22,22)); canvas.alpha_composite(ring_layer(color,i)); frames.append(canvas)
 mont=Image.new('RGB',(1440,1080))
 for i,f in enumerate(frames): mont.paste(f.convert('RGB'),((i%4)*360,(i//4)*360))
 pal=mont.quantize(colors=95,method=Image.MEDIANCUT); qs=[]
 for f in frames:
  q=f.convert('RGB').quantize(palette=pal,dither=Image.NONE); arr=np.array(q); arr[np.array(f.getchannel('A'))<128]=95; qs.append(arr)
 out=[]; prev=None
 for arr in qs:
  cur=arr.copy()
  if prev is not None: cur[cur==prev]=95
  im=Image.fromarray(cur,'P'); im.putpalette(pal.getpalette()); out.append(im); prev=arr
 tmp=path+'.tmp'; out[0].save(tmp,format='GIF',save_all=True,append_images=out[1:],duration=durations,loop=0,disposal=1,optimize=False,transparency=95)
 os.replace(tmp,path)
files=sorted(os.listdir(root+'/Android/assets/gifs'))
assert len(files)==240, len(files)
for i,f in enumerate(files):
 rebuild(root+'/Android/assets/gifs/'+f)
 shutil.copyfile(root+'/Android/assets/gifs/'+f,root+'/Windows/assets/gifs/'+f)
 if i%40==0: print(i,f,flush=True)
print('done')
