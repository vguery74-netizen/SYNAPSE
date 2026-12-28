"""Compte les points lumineux au centre d'une capture d'écran BMP : le cerveau est-il vraiment visible ? Usage : vue.py capture.bmp"""

import struct
import sys

d = open(sys.argv[1], "rb").read()
start, = struct.unpack_from("<I", d, 10)
w, h = struct.unpack_from("<ii", d, 18)
size = struct.unpack_from("<H", d, 28)[0] // 8
line, up, h = (w * size + 3) // 4 * 4, h > 0, abs(h)
lit = 0
for y in range(int(h * 0.36), int(h * 0.6)):
    row = start + (h - 1 - y if up else y) * line
    for x in range(int(w * 0.36), int(w * 0.64)):
        i = row + x * size
        lit += max(d[i:i + 3]) > 70
print("points visibles :", lit)
sys.exit(0 if lit > 300 else 1)
