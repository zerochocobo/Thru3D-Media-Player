"""Original paper, basket and textile swatches for the static Christmas decorations."""
import math

import numpy as np
from PIL import Image, ImageDraw


def surface_atlas():
    """Four by two tiles. The last tile is neutral for the baked metal and glass."""
    size = 256
    atlas = Image.new("RGB", (4*size, 2*size))
    yy, xx = np.mgrid[:size, :size]
    rng = np.random.default_rng(2312)
    bases = [(130, 42, 40), (173, 142, 96), (48, 80, 64), (145, 104, 65),
             (142, 43, 44), (223, 207, 177), (112, 30, 34), (255, 255, 255)]
    for i, base in enumerate(bases):
        noise = rng.normal(0, 1.8, (size, size))
        if i == 3:  # Split willow, with each row passing in front of the next stake.
            row = (yy // 10) % 2
            basket = .5 + .5*np.cos((xx+row*11)*math.pi/11)
            noise += 13*basket + 2.4*np.sin(xx*.91) - 26*np.exp(-((yy%10)/1.3)**2)
        elif i == 4:  # A stocking's knitted V stitches.
            noise += 6*np.cos(2*math.pi*((yy/7) + np.abs(xx%8 - 4)/9)) + 2*np.cos(xx*math.pi)
        elif i == 5:
            noise += rng.normal(0, 8, (size, size))
        elif i == 6:  # Plaid wool.
            stripe = ((xx%64 < 24).astype(float) + (yy%64 < 22))
            noise -= stripe * 17
            noise += ((xx%32 < 2).astype(float) + (yy%32 < 2))*26
        if i == 7:
            noise[:] = 0
        pixels = np.clip(np.array(base) + noise[:, :, None], 0, 255).astype(np.uint8)
        tile = Image.fromarray(pixels)
        draw = ImageDraw.Draw(tile)
        if i in (0, 1, 2):
            for row in range(5):
                for column in range(5):
                    x, y = column*58 + (row%2)*24, row*58 + 7
                    if i == 0:  # Small printed snow crystals.
                        for arm in range(6):
                            a = arm*math.tau/6
                            dx, dy = math.cos(a), math.sin(a)
                            c = (204, 160, 108)
                            draw.line((x, y, x+11*dx, y+11*dy), fill=c, width=2)
                            for side in (-1, 1):
                                draw.line((x+6*dx, y+6*dy, x+8*dx-side*3*dy, y+8*dy+side*3*dx), fill=c)
                    elif i == 1:  # Old-fashioned pine sprig print.
                        draw.line((x-5,y+11,x+5,y-11), fill=(93,94,62), width=2)
                        for k in range(5):
                            p, q = x-3+k*1.7,y+7-k*3.5
                            draw.line((p-6+k*.6,q-5,p,q,p+7-k*.6,q-1),fill=(90,100,69),width=2)
                    else:
                        draw.polygon([(x,y-6),(x+1,y-1),(x+5,y),(x+1,y+1),(x,y+6),(x-1,y+1),(x-5,y),(x-1,y-1)],fill=(181,156,99))
        atlas.paste(tile, ((i%4)*size, (i//4)*size))
    return atlas
