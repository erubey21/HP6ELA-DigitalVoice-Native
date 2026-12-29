#!/usr/bin/env python3
"""Genera Resources/AppIcon.iconset (PNG) para iconutil. Diseno propio: antena con ondas y el indicativo."""
import os, sys
from PIL import Image, ImageDraw, ImageFont
out = sys.argv[1] if len(sys.argv) > 1 else "Resources/AppIcon.iconset"
os.makedirs(out, exist_ok=True)
def draw(sz):
    S = 1024
    im = Image.new("RGBA", (S, S), (0, 0, 0, 0)); d = ImageDraw.Draw(im)
    d.rounded_rectangle([64, 64, S - 64, S - 64], radius=200, fill=(18, 30, 52, 255))
    d.rounded_rectangle([64, 64, S - 64, S - 64], radius=200, outline=(52, 120, 220, 255), width=14)
    cx, cy = S // 2, 470
    for i, r in enumerate((120, 210, 300)):
        a = 255 - i * 55
        d.arc([cx - r, cy - r, cx + r, cy + r], 210, 330, fill=(80, 200, 255, a), width=34)
        d.arc([cx - r, cy - r, cx + r, cy + r], 30, 150, fill=(80, 200, 255, a), width=34)
    d.ellipse([cx - 42, cy - 42, cx + 42, cy + 42], fill=(240, 90, 70, 255))
    d.polygon([(cx - 22, cy + 30), (cx + 22, cy + 30), (cx + 70, 820), (cx - 70, 820)], fill=(200, 210, 225, 255))
    try:
        f = ImageFont.truetype("DejaVuSans-Bold.ttf", 120)
    except OSError:
        f = ImageFont.load_default()
    t = "HP6ELA"; w = d.textlength(t, font=f)
    d.text(((S - w) / 2, 830), t, font=f, fill=(235, 240, 250, 255))
    return im.resize((sz, sz), Image.LANCZOS)
for base in (16, 32, 128, 256, 512):
    draw(base).save(os.path.join(out, "icon_%dx%d.png" % (base, base)))
    draw(base * 2).save(os.path.join(out, "icon_%dx%d@2x.png" % (base, base)))
print(out)
