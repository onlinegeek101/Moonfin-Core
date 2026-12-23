#!/usr/bin/env python3
"""Generate Roxy launcher icons and the Android TV banner.

Original artwork, drawn from geometry only (no fonts, no third-party art).

Launcher icon (v2): one flat, full-bleed layer -- a burgundy field with a
single bold cream "R" centred in the adaptive-icon safe zone. No frame, no
badge, no rounded rectangle in the art: the launcher's own mask gives the
shape. Three variants are kept for comparison (see VARIANTS); CHOSEN is the
one written to Android res.

TV banner: the wide ROXY marquee, flat and full-bleed -- cream lettering on
burgundy with a row of gold bulbs along the top and bottom edges.

Usage (from the repo root):
    python3 tools/branding/generate_roxy_icons.py               # write Android res
    python3 tools/branding/generate_roxy_icons.py --preview DIR # previews only
    python3 tools/branding/generate_roxy_icons.py --web         # web PWA icons

Requires Pillow (pip install pillow). The Android files keep their upstream
names (ic_launcher*.png, moonfin_tv_banner.png) so the manifest needs no
changes; the adaptive-icon XML points at the generated background and
foreground mipmaps.
"""
import argparse
import os

from PIL import Image, ImageDraw

# Palette
NEAR_BLACK = (18, 5, 9)        # #120509
BURGUNDY = (92, 14, 32)        # #5C0E20
BURGUNDY_LIGHT = (116, 22, 43)  # top of the gradient
BURGUNDY_DEEP = (58, 7, 20)     # bottom of the gradient
GOLD = (212, 162, 76)          # #D4A24C
CREAM = (248, 233, 196)        # #F8E9C4

SS = 4  # supersampling factor

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RES = os.path.join(ROOT, "android", "app", "src", "main", "res")
WEB = os.path.join(ROOT, "web")

# All icon geometry is in dp on the 108dp adaptive-icon canvas. The launcher
# shows the central 72dp; anything inside the 66dp circle is never cropped.
CANVAS_DP = 108.0


# ---------------------------------------------------------------- glyphs
def r_masks(size, cx, cy, h, weight=0.235):
    """Masks (body, leg) for a bold geometric 'R' of height h centred on cx, cy.

    body = stem + bowl, leg = the diagonal leg, so a variant can colour the
    leg separately. Returns two 'L' images of `size`.
    """
    s = weight * h                    # stroke
    w = 0.76 * h                      # advance width
    x = cx - w / 2
    y = cy - h / 2
    bowl_h = 0.60 * h
    br = bowl_h / 2
    bx = x + w - br                   # bowl centre x

    body = Image.new("L", size, 0)
    d = ImageDraw.Draw(body)
    d.rectangle([x, y, x + s, y + h], fill=255)                       # stem
    d.rectangle([x, y, bx, y + bowl_h], fill=255)                     # bowl box
    d.pieslice([bx - br, y, bx + br, y + bowl_h], -90, 90, fill=255)  # bowl round
    ir = br - s
    d.rectangle([x + s, y + s, bx, y + bowl_h - s], fill=0)           # counter
    if ir > 0:
        d.pieslice([bx - ir, y + s, bx + ir, y + bowl_h - s], -90, 90, fill=0)

    leg = Image.new("L", size, 0)
    dl = ImageDraw.Draw(leg)
    lx = x + 0.34 * w
    top = y + bowl_h - s
    dl.polygon([(lx, top), (lx + 1.12 * s, top),
                (x + w + 0.02 * h, y + h), (x + w + 0.02 * h - 1.2 * s, y + h)],
               fill=255)
    # keep the leg from poking into the counter
    dl.rectangle([x + s, y + s, bx, top], fill=0)
    return body, leg


def draw_letter(d, ch, x, y, h, fill):
    """Draw a geometric block letter with its top-left at (x, y) (banner).

    Returns the letter's advance width. Stroke weight is 0.22 * h.
    """
    s = 0.22 * h
    if ch == "R":
        w = 0.74 * h
        bowl_h = 0.56 * h
        br = bowl_h / 2
        bx = x + w - br
        by = y + br
        d.rectangle([x, y, x + s, y + h], fill=fill)
        d.rectangle([x, y, bx, y + s], fill=fill)
        d.rectangle([x, y + bowl_h - s, bx, y + bowl_h], fill=fill)
        d.pieslice([bx - br, y, bx + br, y + bowl_h], -90, 90, fill=fill)
        ir = br - s
        d.pieslice([bx - ir, by - ir, bx + ir, by + ir], -90, 90, fill=0)
        if ir > 0:
            d.rectangle([x + s, y + s, bx, y + bowl_h - s], fill=0)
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
        t = 0.62 * s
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


def word_mask(size, word, h, gap, cx=None, cy=None):
    """An 'L' mask with `word` centred on (cx, cy) (default: image centre)."""
    cx = size[0] / 2 if cx is None else cx
    cy = size[1] / 2 if cy is None else cy
    tmp = Image.new("L", size, 0)
    probe = ImageDraw.Draw(Image.new("L", (1, 1)))
    widths = [draw_letter(probe, ch, 0, 0, h, 0) for ch in word]
    total = sum(widths) + gap * (len(word) - 1)
    x = cx - total / 2
    y = cy - h / 2
    for ch, w in zip(word, widths):
        m = Image.new("L", size, 0)
        draw_letter(ImageDraw.Draw(m), ch, x, y, h, 255)
        tmp = Image.composite(Image.new("L", size, 255), tmp, m)
        x += w + gap
    return tmp


def vertical_gradient(size, top, bottom):
    w, h = size
    col = Image.new("RGB", (1, h))
    for yy in range(h):
        t = yy / max(h - 1, 1)
        col.putpixel((0, yy), tuple(round(a + (b - a) * t) for a, b in zip(top, bottom)))
    return col.resize((w, h), Image.BILINEAR)


# ---------------------------------------------------------------- variants
# Each variant: background style, letter height (dp), letter centre (dp),
# and the gold accent ("none", "bulbs" -- a row of marquee dots under the
# letter -- or "leg" -- the R's leg in gold).
VARIANTS = {
    "a": dict(name="flat", bg="flat", h=42.0, cy=54.0, accent="none"),
    "b": dict(name="bulbs", bg="gradient", h=36.0, cy=50.0, accent="bulbs"),
    "c": dict(name="gold-leg", bg="gradient", h=42.0, cy=54.0, accent="leg"),
}
CHOSEN = "c"


def icon_background(px, v):
    """Full-bleed background layer (108dp canvas)."""
    if VARIANTS[v]["bg"] == "flat":
        return Image.new("RGB", (px, px), BURGUNDY)
    return vertical_gradient((px, px), BURGUNDY_LIGHT, BURGUNDY_DEEP)


def _fg_masks(S, v):
    """(cream mask, gold mask) at supersampled canvas size S."""
    spec = VARIANTS[v]
    u = S / CANVAS_DP
    cx = 54.0 * u + 0.03 * spec["h"] * u   # nudge right: optical centre of R
    body, leg = r_masks((S, S), cx, spec["cy"] * u, spec["h"] * u)
    gold = Image.new("L", (S, S), 0)
    if spec["accent"] == "leg":
        cream = body
        gold = leg
    else:
        cream = Image.composite(Image.new("L", (S, S), 255), body, leg)
    if spec["accent"] == "bulbs":
        d = ImageDraw.Draw(gold)
        n, pitch, r = 5, 6.6 * u, 1.55 * u
        y = (spec["cy"] + spec["h"] / 2 + 7.0) * u
        x0 = 54.0 * u - pitch * (n - 1) / 2
        for i in range(n):
            x = x0 + i * pitch
            d.ellipse([x - r, y - r, x + r, y + r], fill=255)
    return cream, gold


def icon_foreground(px, v):
    """Adaptive-icon foreground (108dp canvas), transparent apart from the mark."""
    S = px * SS
    cream, gold = _fg_masks(S, v)
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    img.paste(Image.new("RGBA", (S, S), GOLD + (255,)), (0, 0), gold)
    img.paste(Image.new("RGBA", (S, S), CREAM + (255,)), (0, 0), cream)
    return img.resize((px, px), Image.LANCZOS)


def monochrome(px, v):
    """Themed-icon layer: the same mark as a single-colour silhouette."""
    S = px * SS
    cream, gold = _fg_masks(S, v)
    alpha = Image.composite(Image.new("L", (S, S), 255), cream, gold)
    alpha = alpha.resize((px, px), Image.LANCZOS)
    return Image.merge("LA", (Image.new("L", (px, px), 255), alpha))


def icon_composite(px, v):
    """Background + foreground, full 108dp canvas, as one RGBA image."""
    img = icon_background(px, v).convert("RGBA")
    img.alpha_composite(icon_foreground(px, v))
    return img


def icon_legacy(px, v):
    """Square pre-Oreo icon: the visible 72dp of the adaptive icon, unmasked."""
    full = round(px * CANVAS_DP / 72)
    img = icon_composite(full, v)
    off = (full - px) // 2
    return img.crop((off, off, off + px, off + px)).convert("RGB")


def tv_banner(w=320, h=180):
    """Leanback banner: flat full-bleed ROXY marquee with gold bulb rows."""
    W, H = w * SS, h * SS
    img = vertical_gradient((W, H), BURGUNDY_LIGHT, BURGUNDY_DEEP).convert("RGBA")
    d = ImageDraw.Draw(img)
    r = 0.028 * H
    pitch = 0.105 * H
    n = int((W - 2 * pitch) // pitch) + 1
    x0 = (W - pitch * (n - 1)) / 2
    for y in (0.13 * H, 0.87 * H):
        for i in range(n):
            x = x0 + i * pitch
            d.ellipse([x - r, y - r, x + r, y + r], fill=GOLD)
    mask = word_mask((W, H), "ROXY", 0.40 * H, 0.07 * H)
    img.paste(Image.new("RGBA", (W, H), CREAM + (255,)), (0, 0), mask)
    return img.resize((w, h), Image.LANCZOS).convert("RGB")


DENSITIES = {"mdpi": 1.0, "hdpi": 1.5, "xhdpi": 2.0, "xxhdpi": 3.0, "xxxhdpi": 4.0}


def write_android(v=CHOSEN):
    for name, scale in DENSITIES.items():
        folder = os.path.join(RES, f"mipmap-{name}")
        icon_legacy(int(48 * scale), v).save(os.path.join(folder, "ic_launcher.png"),
                                             optimize=True)
        fg = int(108 * scale)
        icon_foreground(fg, v).save(os.path.join(folder, "ic_launcher_foreground.png"),
                                    optimize=True)
        icon_background(fg, v).save(os.path.join(folder, "ic_launcher_background.png"),
                                    optimize=True)
    monochrome(432, v).save(os.path.join(RES, "mipmap-xxxhdpi",
                                         "ic_launcher_monochrome.png"), optimize=True)
    tv_banner().save(os.path.join(RES, "drawable-nodpi", "moonfin_tv_banner.png"),
                     optimize=True)
    print(f"wrote Android launcher icons (variant {v}) and TV banner under", RES)


# ---------------------------------------------------------------- previews
def write_web(v=CHOSEN):
    """The PWA's icons: the launcher's visible square for "any", the full
    adaptive canvas for "maskable" (its R sits well inside the 80% safe
    zone), and the favicon."""
    icons = os.path.join(WEB, "icons")
    for px in (192, 512):
        icon_legacy(px, v).save(os.path.join(icons, f"Icon-{px}.png"))
        icon_composite(px, v).convert("RGB").save(
            os.path.join(icons, f"Icon-maskable-{px}.png"))
    icon_legacy(64, v).save(os.path.join(WEB, "favicon.png"))
    print("wrote web icons to", WEB)


def _masked(v, S, shape):
    """What a launcher shows at S px: the central 72dp, given a mask."""
    full = round(S * CANVAS_DP / 72)
    img = icon_composite(full * 2, v).resize((full, full), Image.LANCZOS)
    off = (full - S) // 2
    vis = img.crop((off, off, off + S, off + S))
    m = Image.new("L", (S * SS, S * SS), 0)
    md = ImageDraw.Draw(m)
    if shape == "circle":
        md.ellipse([0, 0, S * SS - 1, S * SS - 1], fill=255)
    else:  # squircle approximation
        md.rounded_rectangle([0, 0, S * SS - 1, S * SS - 1], radius=S * SS * 0.30,
                             fill=255)
    out = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    out.paste(vis, (0, 0), m.resize((S, S), Image.LANCZOS))
    return out


def _wallpaper(size, dark):
    if dark:
        return vertical_gradient(size, (34, 40, 58), (12, 14, 22)).convert("RGBA")
    return vertical_gradient(size, (232, 226, 214), (196, 210, 222)).convert("RGBA")


def _small_strip(v, dark):
    """48px icons (squircle and circle) on a wallpaper, shown 1:1 and at 4x."""
    W, H = 200, 80
    wp = _wallpaper((W, H), dark)
    for i, shape in enumerate(("squircle", "circle")):
        wp.alpha_composite(_masked(v, 48, shape), (36 + i * 80, 16))
    big = wp.resize((W * 4, H * 4), Image.NEAREST)
    sheet = Image.new("RGBA", (W * 4, H * 5 + 8), (0, 0, 0, 255))
    sheet.paste(wp, (0, 0))
    sheet.paste(big, (0, H + 8))
    return sheet


def write_previews(out):
    os.makedirs(out, exist_ok=True)
    files = []
    for v, spec in VARIANTS.items():
        tag = f"variant-{v}-{spec['name']}"
        for shape in ("squircle", "circle"):
            p = os.path.join(out, f"{tag}-{shape}.png")
            _masked(v, 512, shape).save(p)
            files.append(p)
        for dark in (True, False):
            p = os.path.join(out, f"{tag}-48px-{'dark' if dark else 'light'}.png")
            _small_strip(v, dark).save(p)
            files.append(p)
        p = os.path.join(out, f"{tag}-monochrome.png")
        mono = monochrome(512, v)
        bg = Image.new("RGBA", mono.size, (40, 52, 70, 255))
        bg.paste(Image.new("RGBA", mono.size, (200, 220, 255, 255)), (0, 0),
                 mono.getchannel("A"))
        bg.save(p)
        files.append(p)
    # side-by-side comparison of all variants
    S, pad = 256, 24
    cmp_ = Image.new("RGBA", (pad + len(VARIANTS) * (S + pad), 2 * S + 3 * pad + 96),
                     (24, 26, 34, 255))
    for i, v in enumerate(VARIANTS):
        x = pad + i * (S + pad)
        cmp_.alpha_composite(_masked(v, S, "squircle"), (x, pad))
        cmp_.alpha_composite(_masked(v, S, "circle"), (x, S + 2 * pad))
        for j, dark in enumerate((True, False)):
            wp = _wallpaper((S // 2 - 4, 80), dark)
            wp.alpha_composite(_masked(v, 48, "squircle"), ((S // 2 - 4 - 48) // 2, 16))
            cmp_.alpha_composite(wp, (x + j * (S // 2 + 4), 2 * S + 3 * pad))
    p = os.path.join(out, "compare-all-variants.png")
    cmp_.save(p)
    files.append(p)
    p = os.path.join(out, "tv-banner.png")
    tv_banner().save(p)
    tv_banner(1280, 720).save(os.path.join(out, "tv-banner-1280.png"))
    files += [p, os.path.join(out, "tv-banner-1280.png")]
    print("wrote previews:\n  " + "\n  ".join(files))


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--preview", metavar="DIR",
                    help="write preview PNGs to DIR instead of Android res")
    ap.add_argument("--web", action="store_true",
                    help="write the web PWA icons and favicon instead")
    ap.add_argument("--variant", default=CHOSEN, choices=sorted(VARIANTS),
                    help="icon variant to write to Android res")
    args = ap.parse_args()
    if args.preview:
        write_previews(args.preview)
    elif args.web:
        write_web(args.variant)
    else:
        write_android(args.variant)
