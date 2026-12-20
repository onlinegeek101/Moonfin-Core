#!/usr/bin/env python3
"""Generate Roxy launcher icons and the Android TV banner.

Original artwork, drawn from geometry only (no fonts, no third-party art):
a movie-palace marquee sign -- a burgundy panel with a gold border and a
track of cream marquee bulbs -- carrying "ROXY" (TV banner) or a single
"R" (square launcher icon) in cream block letters.

Usage (from the repo root):
    python3 tools/branding/generate_roxy_icons.py            # write Android res
    python3 tools/branding/generate_roxy_icons.py --preview DIR  # previews only

Requires Pillow (pip install pillow). The Android files keep their upstream
names (ic_launcher*.png, moonfin_tv_banner.png) so the manifest and the
adaptive-icon XML need no changes.
"""
import argparse
import math
import os

from PIL import Image, ImageDraw

# Palette
NEAR_BLACK = (18, 5, 9)        # #120509 sign surround / adaptive background
BURGUNDY = (92, 14, 32)        # #5C0E20 marquee panel
GOLD = (212, 162, 76)          # #D4A24C border
CREAM = (248, 233, 196)        # #F8E9C4 letters and bulbs
BULB_RIM = (226, 184, 104)     # warm rim around each bulb

SS = 4  # supersampling factor

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")


# ---------------------------------------------------------------- geometry
def rounded_rect_track(x0, y0, x1, y1, r, n):
    """n points evenly spaced along a rounded-rectangle path, clockwise."""
    w, h = x1 - x0, y1 - y0
    straight = [w - 2 * r, h - 2 * r, w - 2 * r, h - 2 * r]
    arc = math.pi * r / 2
    total = sum(straight) + 4 * arc
    # corner centres, clockwise from top-right, with start angles
    corners = [
        (x1 - r, y0 + r, -90), (x1 - r, y1 - r, 0),
        (x0 + r, y1 - r, 90), (x0 + r, y0 + r, 180),
    ]
    starts = [(x0 + r, y0, 1, 0), (x1, y0 + r, 0, 1),
              (x1 - r, y1, -1, 0), (x0, y1 - r, 0, -1)]
    pts = []
    for i in range(n):
        # start at top-centre so an even count is mirror-symmetric
        d = (i * total / n + straight[0] / 2) % total
        for side in range(4):
            if d <= straight[side]:
                sx, sy, dx, dy = starts[side]
                pts.append((sx + dx * d, sy + dy * d))
                break
            d -= straight[side]
            if d <= arc:
                cx, cy, a0 = corners[side]
                a = math.radians(a0 + 90 * d / arc)
                pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
                break
            d -= arc
    return pts


def draw_letter(d, ch, x, y, h, fill):
    """Draw a geometric block letter with its top-left at (x, y).

    Returns the letter's advance width. Stroke weight is 0.22 * h.
    """
    s = 0.22 * h
    if ch == "R":
        w = 0.74 * h
        bowl_h = 0.56 * h               # top bar to bottom of bowl
        br = bowl_h / 2                  # bowl outer radius
        bx = x + w - br                  # bowl centre x
        by = y + br
        d.rectangle([x, y, x + s, y + h], fill=fill)                 # stem
        d.rectangle([x, y, bx, y + s], fill=fill)                    # top bar
        d.rectangle([x, y + bowl_h - s, bx, y + bowl_h], fill=fill)  # mid bar
        d.pieslice([bx - br, y, bx + br, y + bowl_h], -90, 90, fill=fill)
        ir = br - s
        d.pieslice([bx - ir, by - ir, bx + ir, by + ir], -90, 90, fill=0)
        if ir > 0:
            d.rectangle([x + s, y + s, bx, y + bowl_h - s], fill=0)
        # diagonal leg
        lx = x + 0.30 * w
        d.polygon([(lx, y + bowl_h - s), (lx + 1.15 * s, y + bowl_h - s),
                   (x + w, y + h), (x + w - 1.25 * s, y + h)], fill=fill)
        return w
    if ch == "O":
        w = 0.80 * h
        r = 0.36 * w
        d.rounded_rectangle([x, y, x + w, y + h], radius=r, fill=fill)
        d.rounded_rectangle([x + s, y + s, x + w - s, y + h - s],
                            radius=max(r - s, 1), fill=0)
        return w
    if ch == "X":
        w = 0.80 * h
        t = 0.62 * s  # half the horizontal thickness of each stroke
        d.polygon([(x, y), (x + 2 * t, y), (x + w, y + h), (x + w - 2 * t, y + h)],
                  fill=fill)
        d.polygon([(x + w - 2 * t, y), (x + w, y), (x + 2 * t, y + h), (x, y + h)],
                  fill=fill)
        return w
    if ch == "Y":
        w = 0.80 * h
        t = 0.62 * s
        cx = x + w / 2
        my = y + 0.52 * h
        d.polygon([(x, y), (x + 2 * t, y), (cx + s / 2, my), (cx - s / 2, my)],
                  fill=fill)
        d.polygon([(x + w - 2 * t, y), (x + w, y), (cx + s / 2, my), (cx - s / 2, my)],
                  fill=fill)
        d.rectangle([cx - s / 2, my - 1, cx + s / 2, y + h], fill=fill)
        return w
    raise ValueError(ch)


def word_mask(size, word, h, gap):
    """An 'L' mask with `word` centred in an image of `size`."""
    tmp = Image.new("L", size, 0)
    widths = []
    probe = ImageDraw.Draw(Image.new("L", (1, 1)))
    for ch in word:
        widths.append(draw_letter(probe, ch, 0, 0, h, 0))
    total = sum(widths) + gap * (len(word) - 1)
    x = (size[0] - total) / 2
    y = (size[1] - h) / 2
    for ch, w in zip(word, widths):
        m = Image.new("L", size, 0)
        draw_letter(ImageDraw.Draw(m), ch, x, y, h, 255)
        tmp = Image.composite(Image.new("L", size, 255), tmp, m)
        x += w + gap
    return tmp


def draw_sign(img, box, radius, border, bulb_r, bulb_count, word, letter_h, gap):
    """Paint a marquee sign into `img` (RGBA) inside `box`."""
    d = ImageDraw.Draw(img)
    x0, y0, x1, y1 = box
    d.rounded_rectangle(box, radius=radius, fill=GOLD)
    d.rounded_rectangle([x0 + border, y0 + border, x1 - border, y1 - border],
                        radius=max(radius - border, 1), fill=BURGUNDY)
    # bulb track sits just inside the gold border
    inset = border + bulb_r * 1.9
    track = rounded_rect_track(x0 + inset, y0 + inset, x1 - inset, y1 - inset,
                               max(radius - inset, bulb_r), bulb_count)
    for (bx, by) in track:
        d.ellipse([bx - bulb_r, by - bulb_r, bx + bulb_r, by + bulb_r], fill=BULB_RIM)
        cr = bulb_r * 0.72
        d.ellipse([bx - cr, by - cr, bx + cr, by + cr], fill=CREAM)
    mask = word_mask(img.size, word, letter_h, gap)
    # centre the word on the sign, not the canvas
    ox = int((x0 + x1) / 2 - img.size[0] / 2)
    oy = int((y0 + y1) / 2 - img.size[1] / 2)
    shifted = Image.new("L", img.size, 0)
    shifted.paste(mask, (ox, oy))
    img.paste(Image.new("RGBA", img.size, CREAM + (255,)), (0, 0), shifted)


# ---------------------------------------------------------------- artwork
def icon_foreground(px):
    """Adaptive-icon foreground (108dp canvas), transparent outside the sign.

    The sign stays inside a circle of radius ~0.70 of the half-size, so it
    survives the 10dp inset of ic_launcher_foreground_inset.xml, the
    launcher's circular mask, and the Android 12 splash-screen crop.
    """
    S = px * SS
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    half = S / 2
    hw = 0.58 * half
    box = [half - hw, half - hw, half + hw, half + hw]
    draw_sign(img, box, radius=0.30 * half, border=0.05 * half,
              bulb_r=0.032 * half, bulb_count=20, word="R",
              letter_h=0.54 * half, gap=0)
    return img.resize((px, px), Image.LANCZOS)


def icon_legacy(px):
    """Square pre-Oreo icon: same sign, scaled up, on the near-black field."""
    S = px * SS
    img = Image.new("RGBA", (S, S), NEAR_BLACK + (255,))
    half = S / 2
    hw = 0.86 * half
    box = [half - hw, half - hw, half + hw, half + hw]
    draw_sign(img, box, radius=0.40 * half, border=0.07 * half,
              bulb_r=0.048 * half, bulb_count=20, word="R",
              letter_h=0.80 * half, gap=0)
    return img.resize((px, px), Image.LANCZOS).convert("RGB")


def tv_banner(w=320, h=180):
    """Leanback banner: the full-width ROXY marquee."""
    W, H = w * SS, h * SS
    img = Image.new("RGBA", (W, H), NEAR_BLACK + (255,))
    m = 0.07 * H
    box = [m, m, W - m, H - m]
    draw_sign(img, box, radius=0.16 * H, border=0.035 * H,
              bulb_r=0.026 * H, bulb_count=38, word="ROXY",
              letter_h=0.36 * H, gap=0.065 * H)
    return img.resize((w, h), Image.LANCZOS).convert("RGB")


def wordmark(w=1179, h=266):
    """In-app wordmark (sign-in, startup, about, screensaver): the ROXY
    marquee on a transparent canvas, same size as upstream logo_and_text.png."""
    W, H = w * SS, h * SS
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    m = 0.04 * H
    sw = min(W - 2 * m, (H - 2 * m) * 2.6)
    x0 = (W - sw) / 2
    box = [x0, m, x0 + sw, H - m]
    draw_sign(img, box, radius=0.16 * H, border=0.035 * H,
              bulb_r=0.026 * H, bulb_count=40, word="ROXY",
              letter_h=0.40 * H, gap=0.07 * H)
    return img.resize((w, h), Image.LANCZOS)


def monochrome(px):
    """Themed-icon layer: sign silhouette with the letter knocked out."""
    fg = icon_foreground(px)
    r, g, b, alpha = fg.split()
    lum = Image.merge("RGB", (r, g, b)).convert("L")
    # keep the panel, knock out the bright letter and bulbs
    bright = lum.point(lambda v: 255 if v > 200 else 0)
    alpha = Image.composite(Image.new("L", fg.size, 0), alpha, bright)
    return Image.merge("LA", (Image.new("L", fg.size, 255), alpha))


DENSITIES = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}


def write_android():
    for name, scale in DENSITIES.items():
        folder = os.path.join(RES, f"mipmap-{name}")
        icon_legacy(int(48 * scale)).save(os.path.join(folder, "ic_launcher.png"),
                                          optimize=True)
        icon_foreground(int(108 * scale)).save(
            os.path.join(folder, "ic_launcher_foreground.png"), optimize=True)
    monochrome(432).save(os.path.join(RES, "mipmap-xxxhdpi",
                                      "ic_launcher_monochrome.png"), optimize=True)
    tv_banner().save(os.path.join(RES, "drawable-nodpi", "moonfin_tv_banner.png"),
                     optimize=True)
    wordmark().save(os.path.join(ROOT, "assets", "images", "logo_and_text.png"),
                    optimize=True)
    print("wrote Android launcher icons, TV banner and in-app wordmark under", ROOT)


def write_previews(out):
    os.makedirs(out, exist_ok=True)
    # What a launcher shows: the foreground, inset 10dp by
    # ic_launcher_foreground_inset.xml, on the adaptive background, cropped
    # to the visible 72dp of the 108dp canvas and given a squircle mask.
    S = 512
    full = int(S * 108 / 72)
    inner = int(full * 88 / 108)
    canvas = Image.new("RGBA", (full, full), NEAR_BLACK + (255,))
    canvas.alpha_composite(icon_foreground(inner), ((full - inner) // 2,) * 2)
    off = (full - S) // 2
    bg = canvas.crop((off, off, off + S, off + S))
    mask = Image.new("L", (S * SS, S * SS), 0)
    ImageDraw.Draw(mask).rounded_rectangle([0, 0, S * SS, S * SS], radius=S * SS * 0.22,
                                           fill=255)
    out_icon = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out_icon.paste(bg, (0, 0), mask.resize((S, S), Image.LANCZOS))
    out_icon.save(os.path.join(out, "icon-preview.png"))
    tv_banner().resize((1280, 720), Image.NEAREST).save(
        os.path.join(out, "tv-banner-preview.png"))
    icon_legacy(512).save(os.path.join(out, "icon-legacy-preview.png"))
    wordmark().save(os.path.join(out, "wordmark-preview.png"))
    print("wrote previews to", out)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", metavar="DIR",
                    help="write preview PNGs to DIR instead of Android res")
    args = ap.parse_args()
    if args.preview:
        write_previews(args.preview)
    else:
        write_android()
