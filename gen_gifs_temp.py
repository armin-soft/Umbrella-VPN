#!/usr/bin/env python3
import json, math, os, shutil
from PIL import Image, ImageDraw, ImageFilter

REPO='.'
S=360; SS=2; W=S*SS; FRAMES=16
logo=Image.open(f'{REPO}/Android/assets/images/logo.png').convert('RGBA')
occ=json.load(open(f'{REPO}/Android/assets/data/occasions.json'))['items']
def hx(c): c=c.lstrip('#'); return tuple(int(c[i:i+2],16) for i in (0,2,4))
SYMBOL={'yalda':'pomegranate','christmas':'tree','chaharshanbe_suri':'flame','sizdah_bedar':'leaf','nowruz':'fish','mehregan':'leaf','ramadan':'crescent','eid_fitr':'crescent','eid_adha':'crescent','laylat_qadr':'crescent','muharram':'crescent','arbaeen':'crescent','mothers_day':'flower','fathers_day':'flower','girls_day':'flower','bahman22':'flag','republic_day':'flag','sadeh':'flame','tirgan':'drop','esfandegan':'flower','halloween':'pumpkin','valentine':'heart','new_year':'sparkle'}
STATES=['Connected','Connecting','Disconnected','Failed','Paused','Reconnecting','Switching-Server','No-Internet','Turbo-Speed','Weak-Signal']

def draw_symbol(d,kind,cx,cy,r,col,acc):
    if kind=='pomegranate':
        d.ellipse([cx-r,cy-r*0.75,cx+r,cy+r],fill=col)
        for dx in (-0.45,0,0.45): d.polygon([(cx+dx*r-r*0.22,cy-r*0.72),(cx+dx*r,cy-r*1.25),(cx+dx*r+r*0.22,cy-r*0.72)],fill=col)
        for a in range(0,360,45):
            x=cx+math.cos(math.radians(a))*r*0.45; y=cy+r*0.1+math.sin(math.radians(a))*r*0.42
            d.ellipse([x-r*0.16,y-r*0.16,x+r*0.16,y+r*0.16],fill=acc)
    elif kind=='crescent':
        d.ellipse([cx-r,cy-r,cx+r,cy+r],fill=acc)
        d.ellipse([cx-r*0.35,cy-r*1.05,cx+r*1.35,cy+r*0.75],fill=(0,0,0,0))
        sx,sy=cx+r*0.75,cy-r*0.75
        d.polygon([(sx,sy-r*0.35),(sx+r*0.1,sy-r*0.1),(sx+r*0.35,sy),(sx+r*0.1,sy+r*0.1),(sx,sy+r*0.35),(sx-r*0.1,sy+r*0.1),(sx-r*0.35,sy),(sx-r*0.1,sy-r*0.1)],fill=acc)
    elif kind=='tree':
        for i,w in enumerate((1.0,0.75,0.5)):
            y=cy+r-(i*r*0.62); d.polygon([(cx-w*r,y),(cx+w*r,y),(cx,y-r*0.85)],fill=col)
        d.rectangle([cx-r*0.14,cy+r*0.85,cx+r*0.14,cy+r*1.2],fill=(101,67,33,255))
        d.ellipse([cx-r*0.16,cy-r*1.35,cx+r*0.16,cy-r*1.03],fill=acc)
    elif kind=='flame':
        d.polygon([(cx,cy-r*1.3),(cx+r*0.75,cy+r*0.25),(cx+r*0.4,cy+r),(cx-r*0.4,cy+r),(cx-r*0.75,cy+r*0.25)],fill=col)
        d.polygon([(cx,cy-r*0.55),(cx+r*0.38,cy+r*0.4),(cx,cy+r*0.9),(cx-r*0.38,cy+r*0.4)],fill=acc)
    elif kind=='leaf':
        d.pieslice([cx-r,cy-r,cx+r,cy+r],start=300,end=120,fill=col)
        d.line([cx-r*0.7,cy+r*0.7,cx+r*0.75,cy-r*0.75],fill=acc,width=max(3,int(r*0.12)))
    elif kind=='fish':
        d.ellipse([cx-r*1.15,cy-r*0.6,cx+r*0.55,cy+r*0.6],fill=col)
        d.polygon([(cx+r*0.45,cy),(cx+r*1.2,cy-r*0.65),(cx+r*1.2,cy+r*0.65)],fill=acc)
        d.ellipse([cx-r*0.85,cy-r*0.18,cx-r*0.55,cy+r*0.12],fill=(255,255,255,255))
    elif kind=='flower':
        for a in range(0,360,72):
            x=cx+math.cos(math.radians(a))*r*0.55; y=cy+math.sin(math.radians(a))*r*0.55
            d.ellipse([x-r*0.48,y-r*0.48,x+r*0.48,y+r*0.48],fill=col)
        d.ellipse([cx-r*0.35,cy-r*0.35,cx+r*0.35,cy+r*0.35],fill=acc)
    elif kind=='flag':
        d.rectangle([cx-r*0.85,cy-r*1.1,cx-r*0.68,cy+r*1.1],fill=(220,220,220,255))
        d.rectangle([cx-r*0.68,cy-r*1.05,cx+r*0.95,cy-r*0.42],fill=(27,122,67,255))
        d.rectangle([cx-r*0.68,cy-r*0.42,cx+r*0.95,cy+r*0.2],fill=(245,245,245,255))
        d.rectangle([cx-r*0.68,cy+r*0.2,cx+r*0.95,cy+r*0.82],fill=(183,28,28,255))
    elif kind=='drop':
        d.polygon([(cx,cy-r*1.25),(cx+r*0.72,cy+r*0.35),(cx-r*0.72,cy+r*0.35)],fill=col)
        d.ellipse([cx-r*0.72,cy-r*0.35,cx+r*0.72,cy+r*1.05],fill=col)
        d.ellipse([cx-r*0.35,cy+r*0.05,cx-r*0.05,cy+r*0.55],fill=acc)
    elif kind=='pumpkin':
        d.ellipse([cx-r*1.05,cy-r*0.8,cx+r*1.05,cy+r*0.95],fill=col)
        d.arc([cx-r*0.55,cy-r*0.8,cx+r*0.55,cy+r*0.95],90,270,fill=acc,width=max(3,int(r*0.1)))
        d.arc([cx-r*0.55,cy-r*0.8,cx+r*0.55,cy+r*0.95],270,90,fill=acc,width=max(3,int(r*0.1)))
        d.rectangle([cx-r*0.14,cy-r*1.2,cx+r*0.14,cy-r*0.75],fill=(46,125,50,255))
        d.polygon([(cx-r*0.55,cy-r*0.25),(cx-r*0.2,cy-r*0.25),(cx-r*0.38,cy+r*0.05)],fill=(20,20,20,255))
        d.polygon([(cx+r*0.2,cy-r*0.25),(cx+r*0.55,cy-r*0.25),(cx+r*0.38,cy+r*0.05)],fill=(20,20,20,255))
    elif kind=='heart':
        d.ellipse([cx-r,cy-r*0.85,cx,cy+r*0.15],fill=col); d.ellipse([cx,cy-r*0.85,cx+r,cy+r*0.15],fill=col)
        d.polygon([(cx-r*0.92,cy-r*0.15),(cx+r*0.92,cy-r*0.15),(cx,cy+r*1.15)],fill=col)
    else: # sparkle
        for (x,y,rr) in [(cx,cy,r),(cx-r*0.85,cy-r*0.7,r*0.45),(cx+r*0.85,cy+r*0.65,r*0.4)]:
            d.polygon([(x,y-rr),(x+rr*0.22,y-rr*0.22),(x+rr,y),(x+rr*0.22,y+rr*0.22),(x,y+rr),(x-rr*0.22,y+rr*0.22),(x-rr,y),(x-rr*0.22,y-rr*0.22)],fill=acc)

def badge(d,state,cx,cy,r,phase):
    cols={'Connected':(34,197,94),'Connecting':(59,130,246),'Disconnected':(120,120,130),'Failed':(220,38,38),'Paused':(245,158,11),'Reconnecting':(59,130,246),'Switching-Server':(168,85,247),'No-Internet':(220,38,38),'Turbo-Speed':(245,158,11),'Weak-Signal':(245,158,11)}
    c=cols[state]+(255,)
    pulse=1+0.08*math.sin(phase*2*math.pi)
    d.ellipse([cx-r*pulse,cy-r*pulse,cx+r*pulse,cy+r*pulse],outline=c[:3]+(120,),width=3*SS)
    d.ellipse([cx-r,cy-r,cx+r,cy+r],fill=c,outline=(255,255,255,255),width=4*SS)
    w=max(4,int(r*0.16)); wh=(255,255,255,255)
    if state=='Connected': d.line([cx-r*0.5,cy,cx-r*0.12,cy+r*0.42,cx+r*0.55,cy-r*0.45],fill=wh,width=w,joint='curve')
    elif state in ('Connecting','Reconnecting'):
        start=phase*360; d.arc([cx-r*0.55,cy-r*0.55,cx+r*0.55,cy+r*0.55],start,start+270,fill=wh,width=w)
        a=math.radians(start+270); x,y=cx+math.cos(a)*r*0.55,cy+math.sin(a)*r*0.55
        d.polygon([(x,y),(x-r*0.35,y-r*0.1),(x-r*0.05,y+r*0.35)],fill=wh)
    elif state=='Disconnected':
        d.arc([cx-r*0.5,cy-r*0.35,cx+r*0.5,cy+r*0.65],-60,240,fill=wh,width=w); d.line([cx,cy-r*0.6,cx,cy+r*0.05],fill=wh,width=w)
    elif state=='Failed': d.line([cx-r*0.42,cy-r*0.42,cx+r*0.42,cy+r*0.42],fill=wh,width=w); d.line([cx+r*0.42,cy-r*0.42,cx-r*0.42,cy+r*0.42],fill=wh,width=w)
    elif state=='Paused': d.rectangle([cx-r*0.42,cy-r*0.5,cx-r*0.12,cy+r*0.5],fill=wh); d.rectangle([cx+r*0.12,cy-r*0.5,cx+r*0.42,cy+r*0.5],fill=wh)
    elif state=='Switching-Server':
        d.line([cx-r*0.55,cy-r*0.25,cx+r*0.4,cy-r*0.25],fill=wh,width=w); d.polygon([(cx+r*0.62,cy-r*0.25),(cx+r*0.25,cy-r*0.55),(cx+r*0.25,cy+r*0.05)],fill=wh)
        d.line([cx+r*0.55,cy+r*0.3,cx-r*0.4,cy+r*0.3],fill=wh,width=w); d.polygon([(cx-r*0.62,cy+r*0.3),(cx-r*0.25,cy+r*0.0),(cx-r*0.25,cy+r*0.6)],fill=wh)
    elif state=='No-Internet':
        for rr in (0.75,0.5,0.25): d.arc([cx-r*rr,cy-r*rr*0.6,cx+r*rr,cy+r*rr],200,340,fill=wh,width=w)
        d.line([cx-r*0.6,cy+r*0.6,cx+r*0.6,cy-r*0.6],fill=wh,width=w)
    elif state=='Turbo-Speed': d.polygon([(cx+r*0.15,cy-r*0.7),(cx-r*0.45,cy+r*0.15),(cx-r*0.02,cy+r*0.15),(cx-r*0.15,cy+r*0.7),(cx+r*0.45,cy-r*0.15),(cx+r*0.02,cy-r*0.15)],fill=wh)
    elif state=='Weak-Signal':
        for i,h in enumerate((0.35,0.6,0.85)):
            x=cx-r*0.55+i*r*0.45; col=wh if i<2 else (255,255,255,90)
            d.rectangle([x,cy+r*0.55-h*r,x+r*0.28,cy+r*0.55],fill=col)

def make(state,occasion):
    if occasion: primary,secondary,accent=hx(occasion['tint']),hx(occasion['secondary_tint']),hx(occasion['accent_tint'])
    else: primary,secondary,accent=(198,40,40),(142,27,58),(255,179,0)
    frames=[]
    lg=logo.resize((306*SS,306*SS),Image.LANCZOS)
    for f in range(FRAMES):
        ph=f/FRAMES
        img=Image.new('RGBA',(W,W),(0,0,0,0)); d=ImageDraw.Draw(img,'RGBA')
        cx=cy=W//2
        glow_r=int((170+4*math.sin(ph*2*math.pi))*SS)
        d.ellipse([cx-glow_r,cy-glow_r,cx+glow_r,cy+glow_r],fill=primary+(38,))
        med=160*SS
        d.ellipse([cx-med,cy-med,cx+med,cy+med],fill=(13,13,18,255),outline=primary+(255,),width=3*SS)
        box=[cx-170*SS,cy-170*SS,cx+170*SS,cy+170*SS]
        state_cols={'Connected':(34,197,94),'Connecting':(59,130,246),'Disconnected':(140,140,150),'Failed':(220,38,38),'Paused':(245,158,11),'Reconnecting':(59,130,246),'Switching-Server':(168,85,247),'No-Internet':(220,38,38),'Turbo-Speed':(245,158,11),'Weak-Signal':(245,158,11)}
        speed=2.0 if state in ('Connecting','Reconnecting','Switching-Server') else (0.35 if state in ('Disconnected','Paused') else 1.0)
        start=ph*360*speed
        d.arc(box,start,start+105,fill=state_cols[state]+(255,),width=8*SS)
        d.arc(box,start+130,start+205,fill=accent+(255,),width=7*SS)
        d.arc(box,start+235,start+300,fill=secondary+(255,),width=7*SS)
        for i in range(14):
            a=math.radians(i*360/14+ph*140); rr=(150+8*math.sin(ph*2*math.pi+i))*SS
            x,y=cx+math.cos(a)*rr,cy+math.sin(a)*rr; pr=(2.2 if i%3 else 3.4)*SS
            col=accent if i%2 else primary
            d.ellipse([x-pr,y-pr,x+pr,y+pr],fill=col+(210,))
        img.alpha_composite(lg,(cx-153*SS,cy-153*SS))
        d=ImageDraw.Draw(img,'RGBA')
        if occasion:
            ov=Image.new('RGBA',(W,W),(0,0,0,0)); od=ImageDraw.Draw(ov,'RGBA')
            od.ellipse([cx-158*SS,cy-158*SS,cx-62*SS,cy-62*SS],fill=(255,255,255,235),outline=primary+(255,),width=3*SS)
            draw_symbol(od,SYMBOL[occasion['id']],cx-110*SS,cy-110*SS,34*SS,primary+(255,),accent+(255,))
            img.alpha_composite(ov); d=ImageDraw.Draw(img,'RGBA')
        frames.append(img.resize((S,S),Image.LANCZOS))
    return frames

def save_gif(frames,path):
    import PIL.ImageChops as C
    pal=frames[0].convert('RGB').quantize(colors=159,method=Image.MEDIANCUT)
    out=[]; prev=None
    for fr in frames:
        q=fr.convert('RGB').quantize(palette=pal,dither=Image.NONE)
        if prev is not None:
            diff=C.difference(fr.convert('RGB'),prev.convert('RGB')).convert('L').point(lambda v:255 if v>8 else 0)
            q.paste(255,diff.point(lambda v:0 if v else 255))
        q.paste(255,fr.split()[3].point(lambda a:255 if a<128 else 0))
        out.append(q); prev=fr
    out[0].save(path,save_all=True,append_images=out[1:],duration=80,loop=0,transparency=255,disposal=1,optimize=True)

groups={'festive':((173,20,87),(255,128,171)),'mourning':((33,33,33),(141,110,99)),'national':((27,122,67),(183,28,28)),'winter':((142,27,58),(255,179,0)),'nature':((46,125,50),(253,216,53)),'ramadan':((74,20,140),(255,213,79))}
res='Android/android/app/src/main/res'
for name,(prim,acc) in groups.items():
    S2=432; img=Image.new('RGBA',(S2,S2),(0,0,0,0)); d=ImageDraw.Draw(img,'RGBA'); cx=cy=S2//2
    d.ellipse([cx-196,cy-196,cx+196,cy+196],fill=(13,13,18,255))
    d.arc([cx-204,cy-204,cx+204,cy+204],-40,150,fill=prim+(255,),width=14)
    d.arc([cx-204,cy-204,cx+204,cy+204],170,300,fill=acc+(255,),width=14)
    lg=logo.resize((330,330),Image.LANCZOS); img.alpha_composite(lg,(cx-165,cy-165))
    d=ImageDraw.Draw(img,'RGBA'); x,y=cx+138,cy-138
    d.ellipse([x-34,y-34,x+34,y+34],fill=prim+(255,),outline=(255,255,255,255),width=5)
    d.polygon([(x,y-20),(x+6,y-6),(x+20,y),(x+6,y+6),(x,y+20),(x-6,y+6),(x-20,y),(x-6,y-6)],fill=acc+(255,))
    img.save(f'{res}/drawable-nodpi/ic_launcher_foreground_{name}.png',optimize=True)

from multiprocessing import Pool
def job(args):
    occasion,state=args
    name=state+(f"-{occasion['id']}" if occasion else '')+'.gif'
    path=f'{REPO}/Android/assets/images/{name}'
    save_gif(make(state,occasion),path)
    return os.path.getsize(path)
if __name__=='__main__':
    for app in ('Android','Windows'):
        imgdir=f'{REPO}/{app}/assets/images'
        for old in os.listdir(imgdir):
            if old.endswith('.gif'): os.remove(os.path.join(imgdir,old))
    tasks=[(o,st) for o in [None]+occ for st in STATES]
    with Pool(4) as p: sizes=p.map(job,tasks)
    for o in [None]+occ:
        for st in STATES:
            name=st+(f"-{o['id']}" if o else '')+'.gif'
            shutil.copy(f'{REPO}/Android/assets/images/{name}',f'{REPO}/Windows/assets/images/{name}')
    print('files',len(sizes)*2,'per-app bytes',sum(sizes),'avg',sum(sizes)//len(sizes),'max',max(sizes))
