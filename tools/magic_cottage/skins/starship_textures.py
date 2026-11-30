"""Surface textures for the starship skin, drawn here or made from the attic's coverlet.
Writes build/magic-cottage-design/skins/starship/*.jpg for pack_workshop.gd."""
from pathlib import Path

import numpy as np
from PIL import Image, ImageFilter

ROOT=Path(__file__).resolve().parents[3]
OUT=ROOT/"build/magic-cottage-design/skins"
SCANS=ROOT/"app/godot/environments/private_beach"
COVERLET=ROOT/"app/godot/environments/magic_cottage/coverlet.jpg"
SIZE=1024

def scan(name):
    with Image.open(SCANS/name) as im:
        return np.asarray(im.convert("RGB").resize((SIZE,SIZE),Image.Resampling.LANCZOS),np.float32)/255

def save(skin,name,rgb):
    folder=OUT/skin
    folder.mkdir(parents=True,exist_ok=True)
    Image.fromarray((np.clip(rgb,0,1)*255).round().astype(np.uint8)).save(folder/name,quality=88)

def grey(rgb):
    return rgb@np.array([.2126,.7152,.0722],np.float32)

def soft(noise,radius):
    return np.asarray(Image.fromarray((noise*255).astype(np.uint8)).filter(ImageFilter.GaussianBlur(radius)),np.float32)/255

def starship():
    rng=np.random.default_rng(11)
    brushed=soft(rng.random((SIZE,SIZE)),(14,.6))
    blotch=soft(rng.random((SIZE,SIZE)),40)
    plate=.66+(brushed-.5)*.34+(blotch-.5)*.5
    y,x=np.mgrid[0:SIZE,0:SIZE]
    cell=SIZE//2
    for axis in (x,y):
        edge=axis%cell
        plate=np.where(edge<4,plate*.35,np.where(edge<7,plate*1.18,plate))
        plate=np.where(edge>cell-3,plate*.75,plate)
    for cx in (34,cell-34):
        for cy in (34,cell-34):
            d=np.hypot(x%cell-cx,y%cell-cy)
            plate=np.where(d<7,plate*(.55+.09*d),plate)
    save("starship","rock.jpg",plate[...,None]*np.array([.96,1.,1.05]))
    weave=.5+.5*np.sin((x+y)*np.pi/6)*np.sin((x-y)*np.pi/6)
    panel=.60+(weave-.5)*.16+(soft(rng.random((SIZE,SIZE)),(1,10))-.5)*.3
    save("starship","oak.jpg",panel[...,None]*np.array([.97,1.,1.04]))
    with Image.open(COVERLET) as im: cloth=np.asarray(im.convert("RGB"),np.float32)/255
    lum=grey(cloth)
    lum=(lum-lum.min())/(lum.max()-lum.min())
    save("starship","cloth.jpg",np.array([.16,.17,.20])+lum[...,None]**1.6*np.array([.30,.62,.70]))

if __name__=="__main__":
    starship()
    print("SKIN TEXTURES",sorted(p.name for p in (OUT/"starship").glob("*.jpg")))
