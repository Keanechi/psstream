"""Draws the PSSTream app icon, "Whoosh": a trail of small glass frames rushing into one big frame.

A stream arriving, quiet to loud. Monochrome frost glass on near-black, no saturated colour.
No PlayStation shapes, fonts or colours (CLAUDE.md): the frames are filled, offset and different
sizes, never a lone outlined square. Source of truth: docs/design/brand/icon-whoosh.svg.
Run: python3 scripts/make_icon.py
"""
import json
import os
from PIL import Image, ImageDraw, ImageFilter

OUT = "Apps/Shared/Assets.xcassets/AppIcon.appiconset"
BG_TOP = (36, 38, 44)  # #24262C
BG_BOTTOM = (5, 6, 8)  # #050608
S = 4  # supersample

# (x, y, size, opacity, front) on the 1024 grid, back to front. Matches icon-whoosh.svg.
FRAMES = [
    (145, 660, 90, 0.30, False),
    (215, 540, 150, 0.50, False),
    (315, 390, 230, 0.75, False),
    (455, 270, 420, 1.00, True),
]
# Glass fills: (top-left rgb, alpha) -> (bottom-right rgb, alpha)
FRONT = ((255, 255, 255), 0.92, (185, 189, 200), 0.75)
BACK = ((255, 255, 255), 0.55, (141, 147, 163), 0.40)


def lerp(a, b, t):
    return a + (b - a) * t


def gradient(size, top, bottom):
    """Vertical background gradient, lighter at the top."""
    img = Image.new("RGB", (size, size))
    d = ImageDraw.Draw(img)
    for y in range(size):
        t = y / (size - 1)
        d.line([(0, y), (size, y)], fill=tuple(round(lerp(a, b, t)) for a, b in zip(top, bottom)))
    return img


def diagonal_fill(w, h, spec):
    """A w x h RGBA tile with a top-left to bottom-right colour and alpha gradient."""
    c0, a0, c1, a1 = spec
    small = Image.new("RGBA", (64, 64))
    p = small.load()
    for y in range(64):
        for x in range(64):
            t = (x + y) / 126
            p[x, y] = tuple(round(lerp(c0[i], c1[i], t)) for i in range(3)) + (round(255 * lerp(a0, a1, t)),)
    return small.resize((w, h), Image.BILINEAR)


def frames_layer(size):
    """All frames with shadows and a light rim, on a transparent layer drawn at `size`."""
    u = size / 1024
    layer = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    for x, y, s, op, front in FRAMES:
        box = [round(x * u), round(y * u), round((x + s) * u), round((y + s) * u)]
        w, h = box[2] - box[0], box[3] - box[1]
        r = round(s * 0.25 * u)
        mask = Image.new("L", (size, size), 0)
        ImageDraw.Draw(mask).rounded_rectangle(box, radius=r, fill=255)
        # Soft drop shadow, 20 down.
        sh = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        sh.putalpha(mask.filter(ImageFilter.GaussianBlur(30 * u)).point(lambda a: int(a * 0.35 * op)))
        layer = Image.alpha_composite(layer, sh.transform(sh.size, Image.AFFINE, (1, 0, 0, 0, 1, -20 * u)))
        # Glass body.
        body = Image.new("RGBA", (size, size), (0, 0, 0, 0))
        body.paste(diagonal_fill(w, h, FRONT if front else BACK), (box[0], box[1]))
        body.putalpha(Image.composite(body.split()[3], Image.new("L", (size, size), 0), mask).point(lambda a: int(a * op)))
        layer = Image.alpha_composite(layer, body)
        # Rim light: brighter on top, fading through the middle.
        rim = Image.new("L", (size, size), 0)
        ImageDraw.Draw(rim).rounded_rectangle(box, radius=r, outline=255, width=max(1, round(6 * u)))
        fade = Image.new("L", (1, 3))
        fade.putdata([255, 30, 150])
        fade = fade.resize((size, h), Image.BILINEAR)
        ramp = Image.new("L", (size, size), 0)
        ramp.paste(fade, (0, box[1]))
        rim = Image.composite(rim, Image.new("L", (size, size), 0), ramp).point(lambda a: int(a * op))
        white = Image.new("RGBA", (size, size), (255, 255, 255, 0))
        white.putalpha(rim)
        layer = Image.alpha_composite(layer, white)
    return layer


def ios_icon():
    size = 1024 * S
    img = gradient(size, BG_TOP, BG_BOTTOM).convert("RGBA")
    img = Image.alpha_composite(img, frames_layer(size))
    return img.resize((1024, 1024), Image.LANCZOS).convert("RGB")  # iOS icons must be opaque


def mac_icon():
    """macOS draws no mask for us: squircle-ish plate on the 824 pt grid with a soft shadow."""
    size = 1024 * S
    u = S
    canvas = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    plate_box = [100 * u, 100 * u, 924 * u, 924 * u]
    mask = Image.new("L", (size, size), 0)
    ImageDraw.Draw(mask).rounded_rectangle(plate_box, radius=185 * u, fill=255)

    shadow = Image.new("RGBA", (size, size), (0, 0, 0, 0))
    shadow.putalpha(mask.filter(ImageFilter.GaussianBlur(14 * u)).point(lambda a: int(a * 0.45)))
    canvas = Image.alpha_composite(canvas, shadow.transform(shadow.size, Image.AFFINE, (1, 0, 0, 0, 1, -10 * u)))

    plate = gradient(size, BG_TOP, BG_BOTTOM).convert("RGBA")
    plate.alpha_composite(frames_layer(824 * u), (100 * u, 100 * u))
    plate.putalpha(mask)
    canvas = Image.alpha_composite(canvas, plate)
    return canvas.resize((1024, 1024), Image.LANCZOS)


def main():
    os.makedirs(OUT, exist_ok=True)
    ios_icon().save(f"{OUT}/icon-ios-1024.png")
    mac = mac_icon()
    images = [{"filename": "icon-ios-1024.png", "idiom": "universal", "platform": "ios", "size": "1024x1024"}]
    for pt in [16, 32, 128, 256, 512]:
        for scale in [1, 2]:
            px = pt * scale
            name = f"icon-mac-{px}.png"
            mac.resize((px, px), Image.LANCZOS).save(f"{OUT}/{name}")
            images.append({"filename": name, "idiom": "mac", "scale": f"{scale}x", "size": f"{pt}x{pt}"})
    with open(f"{OUT}/Contents.json", "w") as f:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, f, indent=2)
    with open("Apps/Shared/Assets.xcassets/Contents.json", "w") as f:
        json.dump({"info": {"author": "xcode", "version": 1}}, f, indent=2)


if __name__ == "__main__":
    main()
