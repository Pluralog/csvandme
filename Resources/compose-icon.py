from PIL import Image, ImageDraw, ImageFilter, ImageChops
import sys
src = Image.open(sys.argv[1]).convert("RGBA")
r,g,b,a = src.split()
# Glow-Saum entfernen: harte Maske aus den Kristallen (hohe Deckkraft), leicht geweitet und weichgezeichnet
core = a.point(lambda v: 255 if v > 200 else 0)
core = core.filter(ImageFilter.MinFilter(5)).filter(ImageFilter.MaxFilter(7)).filter(ImageFilter.GaussianBlur(2))
a2 = ImageChops.multiply(a, core)
art = Image.merge("RGBA", (r,g,b,a2))
art = art.crop(art.getbbox())
S = 1024; body = 824; off = (S-body)//2; radius = 185
icon = Image.new("RGBA", (S,S), (0,0,0,0))
# Schatten
sh = Image.new("RGBA", (S,S), (0,0,0,0))
ImageDraw.Draw(sh).rounded_rectangle([off, off+12, off+body, off+body+12], radius, fill=(0,0,0,110))
icon.alpha_composite(sh.filter(ImageFilter.GaussianBlur(14)))
# Hintergrund mit leichtem Verlauf
bg = Image.new("RGBA", (S,S))
d = ImageDraw.Draw(bg)
for y in range(S):
    t = y/S; c = int(46 - 22*t); d.line([(0,y),(S,y)], fill=(c,c,c+2,255))
mask = Image.new("L", (S,S), 0)
ImageDraw.Draw(mask).rounded_rectangle([off, off, off+body, off+body], radius, fill=255)
icon.paste(bg, (0,0), mask)
# Kristallraster
target = 600
w,h = art.size; k = target/max(w,h)
art = art.resize((round(w*k), round(h*k)), Image.LANCZOS)
icon.alpha_composite(art, ((S-art.width)//2, (S-art.height)//2))
icon.save(sys.argv[2])
