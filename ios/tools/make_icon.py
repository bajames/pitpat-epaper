import sys
from PIL import Image, ImageDraw
S = 1024
img = Image.new("RGB", (S, S), (21, 36, 72))
d = ImageDraw.Draw(img)
# treadmill deck: a rounded belt in the lower third
d.rounded_rectangle((150, 690, 874, 790), radius=50, fill=(46, 196, 182))
for x in range(230, 820, 90):
    d.line((x, 712, x - 30, 768), fill=(21, 36, 72), width=14)
# play triangle above it
d.polygon([(400, 230), (400, 590), (700, 410)], fill=(255, 255, 255))
img.save(sys.argv[1])
