"""Construct the Windows resource icon from an original four-point star."""
import math, struct
from pathlib import Path
from PIL import Image, ImageDraw
from io import BytesIO
images=[]
for n in (16,20,24,32,40,48,64,128,256):
    size=n*4
    icon=Image.new("RGBA",(size,size))
    draw=ImageDraw.Draw(icon)
    def flare(cx,cy,r,color):
        points=[]
        for i in range(120):
            a=math.tau*i/120
            points.append((size*(cx+r*math.cos(a)**3),size*(cy+r*math.sin(a)**3)))
        draw.polygon(points,fill=color)
    flare(.43,.56,.435,"#9556ff")
    flare(.43,.56,.33,"#e7dcff")
    flare(.79,.18,.18,"#c49aff")
    flare(.81,.8,.115,"#a685ff")
    b=BytesIO()
    icon.resize((n,n),Image.Resampling.LANCZOS).save(b,format="PNG")
    images.append((n,b.getvalue()))
header=struct.pack('<HHH',0,1,len(images))
offset=6+16*len(images)
for n,code in images:
    header+=struct.pack('<BBBBHHII',n%256,n%256,0,0,1,32,len(code),offset)
    offset+=len(code)
Path('Astra.ico').write_bytes(header+b''.join(b for _,b in images))
