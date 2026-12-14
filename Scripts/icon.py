"""Draw two overlapping prisms and a play button without external assets."""
from pathlib import Path
import struct
import zlib

def rgb(x, y):
    if 426 <= x <= 662 and abs(y-446) <= (662-x)*0.56:
        return (246, 250, 255)
    if abs(x-512) + abs(y-446)*1.32 < 378:
        return (212-x//5, 67+x//6, 252)
    if abs(x-512) + abs(y-590)*1.32 < 378:
        return (112, 65+x//10, 247) if abs(x-512)+abs(y-446)*1.32>460 else (37,24,95)
    glow = max(0, 45 - ((x-450)**2+(y-380)**2)//7100)
    return (11+glow//2, 14+glow//4, 28+glow)

def chunk(tag, value):
    return struct.pack(">I", len(value))+tag+value+struct.pack(">I", zlib.crc32(tag+value))

side = 1024
rows = bytearray()
for y in range(side):
    rows.append(0)
    for x in range(side):
        rows.extend(rgb(x,y))
header = struct.pack(">IIBBBBB",side,side,8,2,0,0,0)
png = b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",header)+chunk(b"IDAT",zlib.compress(rows))+chunk(b"IEND",b"")
Path("App/Assets.xcassets/AppIcon.appiconset/Icon.png").write_bytes(png)
