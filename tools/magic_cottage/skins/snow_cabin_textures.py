"""Surface textures for the snow cabin skin, from the project's own wood and rock scans.
Writes build/magic-cottage-design/skins/snow_cabin/*.jpg for pack_workshop.gd."""
from pathlib import Path

import numpy as np
from PIL import Image

ROOT=Path(__file__).resolve().parents[3]
OUT=ROOT/"build/magic-cottage-design/skins/snow_cabin"
SCANS=ROOT/"app/godot/environments/private_beach"
SIZE=1024

def scan(name):
    with Image.open(SCANS/name) as im:
        return np.asarray(im.convert("RGB").resize((SIZE,SIZE),Image.Resampling.LANCZOS),np.float32)/255

def save(name,rgb):
    OUT.mkdir(parents=True,exist_ok=True)
    Image.fromarray((np.clip(rgb,0,1)*255).round().astype(np.uint8)).save(OUT/name,quality=88)

def grey(rgb):
    return rgb@np.array([.2126,.7152,.0722],np.float32)

def main():
    rng=np.random.default_rng(7)
    wood=scan("wood_table_001_diff_2k.jpg")
    if np.abs(np.diff(grey(wood),axis=1)).mean()>np.abs(np.diff(grey(wood),axis=0)).mean(): wood=wood.transpose(1,0,2)
    # Pale peeled pine: the scan is a dark red table top.
    lum=grey(wood)[...,None]
    pine=(wood+(lum-wood)*.68)*np.array([1.62,1.50,1.26])+.07
    save("oak.jpg",pine)
    # Boards in courses: the room maps wall height (and floor depth) to V.
    boards=6
    tall=SIZE//boards
    plank=np.empty_like(pine)
    for b in range(boards):
        rows=slice(b*tall,SIZE if b==boards-1 else (b+1)*tall)
        plank[rows]=np.roll(pine,(int(rng.integers(SIZE)),int(rng.integers(SIZE))),axis=(0,1))[rows]*(.84+.22*rng.random())
        plank[b*tall:b*tall+4]*=.40
        plank[b*tall+4:b*tall+7]*=1.08
    save("wall.jpg",plank*np.array([.96,.90,.80]))
    rock=scan("rock_boulder_dry_diff_2k.jpg")
    lum=grey(rock)[...,None]
    save("rock.jpg",(rock+(lum-rock)*.7)*1.15+.03)
    # Buffalo plaid: red and black bands crossing, with a fine cream line and a wool weave.
    y,x=np.mgrid[0:SIZE,0:SIZE]
    band=lambda v:((v//(SIZE//8))%2).astype(np.float32)
    dark=(band(x)+band(y))/2
    plaid=np.array([.62,.10,.09])*(1-dark[...,None])+np.array([.07,.05,.05])*dark[...,None]
    line=((x%(SIZE//4)<5)|(y%(SIZE//4)<5))[...,None]
    plaid=np.where(line,np.array([.80,.74,.60]),plaid)
    weave=.90+.10*(((x+y)//3)%2)+.06*(rng.random((SIZE,SIZE))-.5)
    save("fabric.jpg",plaid*weave[...,None]*1.25)
    print("SKIN TEXTURES",sorted(p.name for p in OUT.glob("*.jpg")))

if __name__=="__main__":
    main()
