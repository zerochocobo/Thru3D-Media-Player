"""Draw the cabin runner, with a knotted-wool texture and a repeat of stepped diamonds."""

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw


ROOT = Path(__file__).resolve().parents[2]
SIZE = (512, 640)
canvas = Image.new("RGB", SIZE, "#553337")
draw = ImageDraw.Draw(canvas)
red, madder, navy, flax, gold, sage = "#89383c", "#af5b4e", "#303d35", "#c6ab88", "#aa8155", "#81836c"


def diamond(x, y, w, h, colour):
    draw.polygon([(x-w,y),(x,y-h),(x+w,y),(x,y+h)],fill=colour)


def flower(x, y, scale):
    diamond(x,y,11*scale,14*scale,navy)
    for sign in (-1,1):
        diamond(x+sign*10*scale,y,4*scale,3*scale,gold)
        diamond(x,y+sign*11*scale,3*scale,4*scale,flax)
    diamond(x,y,6*scale,8*scale,sage)
    diamond(x,y,2*scale,3*scale,red)


def medallion(x,y,w,h,col):
    # Half-crosses delineate the stepped edge of a woven rather than printed figure.
    quadrant=[(0,-1),(.17,-1),(.17,-.85),(.35,-.85),(.35,-.67),(.54,-.67),
              (.54,-.52),(.72,-.52),(.72,-.32),(.85,-.32),(.85,-.17),(1,-.17),(1,0)]
    ring=quadrant+[(u,-v) for u,v in reversed(quadrant)]+[(-u,-v) for u,v in quadrant]+[(-u,v) for u,v in reversed(quadrant)]
    draw.polygon([(x+u*w,y+v*h) for u,v in ring],fill=col)


for inset,colour,thickness in [(3,flax,2),(8,navy,4),(14,gold,2),(18,navy,32),(51,flax,3),(57,navy,3),(62,gold,2)]:
    draw.rectangle((inset,inset,SIZE[0]-inset-1,SIZE[1]-inset-1),outline=colour,width=thickness)
for x in range(35,500,28):
    for y in [35,604]: flower(x,y,.67)
for y in range(64,598,27):
    for x in [33,478]: flower(x,y,.70)
draw.rectangle((65,65,446,574),fill=red)
def winter_rose(cx, cy, scale):
    # Eight traditional split petals on the square grid of a Nordic wool weave.
    unit=scale*2
    sprig=[(0,3),(1,4),(1,5),(2,5),(2,8),(3,9),(3,12),(2,12),(2,14),(1,14),(1,15),(0,16),
           (-1,15),(-1,14),(-2,14),(-2,12),(-3,12),(-3,9),(-2,8),(-2,5),(-1,5),(-1,4)]
    for index in range(8):
        angle=np.pi*index/4
        sn,cs=np.sin(angle),np.cos(angle)
        def turn(x,y):
            return (cx+unit*(x*cs-y*sn),cy+unit*(x*sn+y*cs))
        draw.polygon([turn(x,y) for x,y in sprig],fill=flax if index%2==0 else "#b99c72")
        draw.line([turn(0,7),turn(0,11)],fill=navy,width=max(1,int(scale)))
    diamond(cx,cy,3.1*unit,3.1*unit,madder)
    diamond(cx,cy,1.6*unit,1.6*unit,flax)


for y in [147,320,493]:
    for w,h,col in [(125,79,flax),(119,74,navy),(109,66,gold),(105,62,navy)]:
        medallion(256,y,w,h,col)
    winter_rose(256,y,1.55)
    for x in [105,407]:
        flower(x,y-28,1.10)
        flower(x,y+28,1.10)
for y in [233,407]:
    for x in [140,198,256,314,372]:
        for k in range(3):
            width=4+3*k
            tip=y-14+6*k
            draw.polygon([(x,tip),(x+width,tip+11),(x-width,tip+11)],fill=flax)
        draw.rectangle([x-1,y+9,x+1,y+13],fill=gold)
for x in [71,440]:
    for y in range(72,572,13): diamond(x,y,3,4,gold)
rng=np.random.default_rng(2512)
y,x=np.indices((SIZE[1],SIZE[0]))
rows=rng.normal(1,.026,(SIZE[1],1))
weave=(.98+.045*np.sin(y*2.48+x*.32)+.028*np.sin(x*1.97-y*.17))*rows+rng.normal(0,.035,y.shape)
abrash=np.sin(y*.011)*.018+np.cos(y*.038)*.019
pixels=np.array(canvas)*((weave+abrash)[:,:,None])
# The other part of this atlas carries undyed herringbone. Upholstery uses
# the same wool material as the rug and receives its colour in the light bake.
atlas=Image.new("RGB",(512,1024))
rug=Image.fromarray(np.uint8(np.clip(pixels,0,255)))
atlas.paste(rug)
atlas.paste(rug.crop((0,639,512,640)).resize((512,8)),(0,640))
y,x=np.indices((376,512))
direction=np.where((x//17)%2==0,1,-1)
warp=np.cos((x+direction*y)*np.pi*.58)
weft=np.sin((x*.32-y)*np.pi*.74)
thread=.82+.051*warp+.037*weft+.037*np.cos(x*np.pi/17)+rng.normal(0,.029,x.shape)
wool=np.clip(thread[...,None]*np.array([248,241,226]),0,255).astype("uint8")
atlas.paste(Image.fromarray(wool),(0,648))
out=ROOT/"app/godot/environments/christmas_cabin/wool_runner.webp"
atlas.save(out,quality=88,method=6)
