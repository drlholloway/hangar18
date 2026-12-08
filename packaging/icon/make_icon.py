#!/usr/bin/env python3
"""Draw the Hangar 18 icon (a steel probe in front of a lit hangar) and write
the platform masters.

Outputs (in apps/obd2tech/assets/icon/):
  icon_1024.png        full-bleed square, rounded corners baked in
  icon_android_fg.png  transparent, artwork inside the adaptive-icon safe zone
  icon_macos.png       transparent canvas, Apple-style rounded square at 824/1024
  icon_256.png         small copy for the About row
Run with: just icons   (uv fetches Pillow)
"""
import math
import os

from PIL import Image, ImageChops, ImageDraw, ImageFilter

SS = 4  # supersampling factor
OUT = os.path.join(os.path.dirname(__file__), "..", "..", "apps", "obd2tech", "assets", "icon")

BG = (13, 27, 33, 255)          # night sky; also the adaptive icon background
GROUND = (9, 19, 23, 255)
HANGAR = (38, 60, 68, 255)      # corrugated steel in the dark
RIB = (58, 86, 95, 255)
GLOW = (126, 255, 178)          # whatever is inside
STEEL = (203, 212, 219, 255)
STEEL_DARK = (118, 131, 141, 255)
SHINE = (250, 252, 253, 255)
GRIP = (46, 54, 61, 255)
GRIP_LINE = (84, 96, 106, 255)


def draw_art(img, box, with_background):
    """Draw the artwork into `box` = (x, y, size) of `img` (already supersampled)."""
    x0, y0, size = box
    s = size / 1000.0

    def P(x, y):
        return (x0 + x * s, y0 + y * s)

    base = 770  # ground line
    cx, rx, ry = 500, 400, 340

    # Light spilling from the door, behind everything else.
    glow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    g = ImageDraw.Draw(glow)
    g.ellipse([P(cx - 210, base - 330), P(cx + 210, base + 60)], fill=GLOW + (150,))
    glow = glow.filter(ImageFilter.GaussianBlur(70 * s))

    d = ImageDraw.Draw(img)
    if with_background:
        d.rectangle([P(0, base), P(1000, 1000)], fill=GROUND)

    # The hangar: a half-barrel with ribs.
    d.pieslice([P(cx - rx, base - ry), P(cx + rx, base + ry)], 180, 360, fill=HANGAR)
    for k in (0.8, 0.6):
        d.arc([P(cx - rx * k, base - ry * k), P(cx + rx * k, base + ry * k)],
              180, 360, fill=RIB, width=max(1, int(10 * s)))
    d.arc([P(cx - rx, base - ry), P(cx + rx, base + ry)], 180, 360, fill=RIB,
          width=max(1, int(16 * s)))
    img.alpha_composite(glow)
    d = ImageDraw.Draw(img)
    # The door, ajar.
    d.rectangle([P(cx - 92, base - 235), P(cx + 92, base)], fill=GLOW + (255,))
    d.rectangle([P(cx - 92, base - 235), P(cx - 30, base)], fill=(24, 40, 46, 255))
    d.line([P(60, base), P(940, base)], fill=RIB, width=max(1, int(12 * s)))

    # The probe: grip top right, ball tip low left, across the door.
    ax, ay, bx, by = 835, 150, 395, 640
    length = math.hypot(bx - ax, by - ay)
    ux, uy = (bx - ax) / length, (by - ay) / length
    nx, ny = -uy, ux

    def Q(t, off):
        return P(ax + ux * length * t + nx * off, ay + uy * length * t + ny * off)

    def band(t0, t1, w0, w1, fill, shift=0.0):
        d.polygon([Q(t0, shift - w0 / 2), Q(t1, shift - w1 / 2),
                   Q(t1, shift + w1 / 2), Q(t0, shift + w0 / 2)], fill=fill)

    def ball(t, r, fill, shift=0.0):
        c = Q(t, shift)
        d.ellipse([c[0] - r * s, c[1] - r * s, c[0] + r * s, c[1] + r * s], fill=fill)

    # soft shadow so the probe reads against the lit door
    shadow = Image.new("RGBA", img.size, (0, 0, 0, 0))
    sd = ImageDraw.Draw(shadow)
    sd.line([Q(0.0, 26), Q(1.0, 26)], fill=(0, 0, 0, 150), width=max(1, int(70 * s)))
    img.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(18 * s)))
    d = ImageDraw.Draw(img)

    ball(0.0, 48, GRIP)                        # rounded end of the grip
    band(0.0, 0.30, 96, 96, GRIP)
    for i in range(1, 7):                      # knurling
        t = 0.30 * i / 7
        d.line([Q(t, -44), Q(t, 44)], fill=GRIP_LINE, width=max(1, int(9 * s)))
    band(0.30, 0.36, 118, 118, STEEL_DARK)     # collar
    band(0.30, 0.36, 40, 40, STEEL, shift=-22)
    band(0.36, 0.90, 46, 46, STEEL_DARK)       # shaft
    band(0.36, 0.90, 26, 26, STEEL, shift=-6)
    band(0.38, 0.88, 7, 7, SHINE, shift=-11)
    band(0.90, 0.985, 46, 16, STEEL_DARK)      # taper
    band(0.90, 0.985, 26, 9, STEEL, shift=-4)
    ball(1.0, 30, STEEL_DARK)                  # ball tip
    ball(1.0, 22, STEEL, shift=-5)
    ball(0.995, 8, SHINE, shift=-11)


def rounded_mask(size, radius):
    m = Image.new("L", (size, size), 0)
    ImageDraw.Draw(m).rounded_rectangle([0, 0, size - 1, size - 1], radius=radius, fill=255)
    return m


def render(px, art_scale, with_background, corner=0.0):
    """A px-square image with the artwork centered at `art_scale` of the canvas."""
    big = px * SS
    img = Image.new("RGBA", (big, big), BG if with_background else (0, 0, 0, 0))
    a = big * art_scale
    draw_art(img, ((big - a) / 2, (big - a) / 2, a), with_background)
    if corner:
        mask = rounded_mask(big, int(big * corner))
        img.putalpha(ImageChops.multiply(img.getchannel("A"), mask))
    return img.resize((px, px), Image.LANCZOS)


def main():
    os.makedirs(OUT, exist_ok=True)
    full = render(1024, 1.0, True, corner=0.18)
    full.save(os.path.join(OUT, "icon_1024.png"))
    full.resize((256, 256), Image.LANCZOS).save(os.path.join(OUT, "icon_256.png"))

    # Android adaptive foreground: launchers crop to the middle two thirds.
    render(1024, 0.60, False).save(os.path.join(OUT, "icon_android_fg.png"))

    # macOS: the rounded square sits at 824/1024 with a transparent margin.
    tile = render(824, 1.0, True, corner=0.225)
    mac = Image.new("RGBA", (1024, 1024), (0, 0, 0, 0))
    mac.alpha_composite(tile, (100, 100))
    mac.save(os.path.join(OUT, "icon_macos.png"))
    print("wrote icons to", os.path.normpath(OUT))


if __name__ == "__main__":
    main()
