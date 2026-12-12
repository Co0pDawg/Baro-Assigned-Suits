"""Draw the 512x512 Workshop preview for Assigned Suits. Usage: python tools/make_preview.py <out.png>

Drawn from shapes only (no game art), so the image can be committed. Needs Pillow.
"""
import sys

from PIL import Image, ImageDraw, ImageFont

out = sys.argv[1]
W = 512
img = Image.new("RGB", (W, W))
px = img.load()
top, bottom = (16, 40, 52), (4, 10, 16)
for y in range(W):
    t = y / (W - 1)
    row = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    for x in range(W):
        px[x, y] = row
d = ImageDraw.Draw(img)


def font(size):
    try:
        return ImageFont.truetype("C:/Windows/Fonts/bahnschrift.ttf", size)
    except OSError:
        return ImageFont.load_default()


title, tag, foot = font(54), font(22), font(24)


def centered(text, y, fnt, fill):
    d.text(((W - d.textlength(text, font=fnt)) / 2, y), text, font=fnt, fill=fill)


centered("ASSIGNED SUITS", 34, title, (232, 244, 240))

# three lockers, each with a suit and its owner's name tag
names = [("MECHANIC", (240, 176, 64)), ("CAPTAIN", (110, 190, 255)), ("MEDIC", (120, 230, 150))]
LW, LH, gap = 130, 270, 24
x0 = (W - (3 * LW + 2 * gap)) // 2
y0 = 120
for i, (name, colour) in enumerate(names):
    x = x0 + i * (LW + gap)
    d.rounded_rectangle([x, y0, x + LW, y0 + LH], radius=10, fill=(24, 52, 62), outline=(96, 140, 146), width=4)
    cx = x + LW // 2
    # helmet
    d.ellipse([cx - 30, y0 + 22, cx + 30, y0 + 82], fill=(70, 96, 104), outline=colour, width=4)
    d.rounded_rectangle([cx - 18, y0 + 40, cx + 18, y0 + 62], radius=6, fill=(10, 26, 34))
    # body, arms and legs
    d.rounded_rectangle([cx - 34, y0 + 86, cx + 34, y0 + 170], radius=12, fill=(70, 96, 104), outline=colour, width=4)
    d.rounded_rectangle([cx - 52, y0 + 90, cx - 38, y0 + 160], radius=7, fill=(70, 96, 104))
    d.rounded_rectangle([cx + 38, y0 + 90, cx + 52, y0 + 160], radius=7, fill=(70, 96, 104))
    d.rounded_rectangle([cx - 30, y0 + 172, cx - 6, y0 + 222], radius=7, fill=(70, 96, 104))
    d.rounded_rectangle([cx + 6, y0 + 172, cx + 30, y0 + 222], radius=7, fill=(70, 96, 104))
    # name tag
    d.rounded_rectangle([x + 8, y0 + LH - 38, x + LW - 8, y0 + LH - 8], radius=6, fill=colour)
    d.text((cx - d.textlength(name, font=tag) / 2, y0 + LH - 34), name, font=tag, fill=(8, 18, 24))

centered("Every suit has an owner and a home", 414, foot, (170, 214, 208))
centered("F7 assign  ·  F8 suit up", 452, foot, (130, 240, 190))
img.save(out, optimize=True)
