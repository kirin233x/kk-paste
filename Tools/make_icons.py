#!/usr/bin/env python3
"""生成 kkpaste 的 App 图标与菜单栏图标（原创设计）。

用法：python3 Tools/make_icons.py   （需要 Pillow）
输出到 Resources/Assets.xcassets。
"""
import json
import math
import os
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ASSETS = os.path.join(ROOT, "Resources", "Assets.xcassets")
S = 2048  # 超采样画布


def lerp(a, b, t):
    return tuple(int(round(a[i] + (b[i] - a[i]) * t)) for i in range(len(a)))


def gradient(size, c1, c2, angle_deg=45):
    """对角线性渐变。"""
    w, h = size
    g = Image.new("RGBA", size)
    px = g.load()
    a = math.radians(angle_deg)
    dx, dy = math.cos(a), math.sin(a)
    proj = [x * dx + y * dy for x, y in ((0, 0), (w, 0), (0, h), (w, h))]
    lo, hi = min(proj), max(proj)
    # 逐行计算再拉伸，速度足够
    for y in range(h):
        for x in range(0, w, 4):
            t = ((x * dx + y * dy) - lo) / (hi - lo)
            c = lerp(c1, c2, t)
            for k in range(4):
                if x + k < w:
                    px[x + k, y] = c
    return g


def squircle_mask(size, rect, n=5.0):
    """超椭圆（macOS 风格圆角方形）蒙版。"""
    mask = Image.new("L", size, 0)
    x0, y0, x1, y1 = rect
    cx, cy = (x0 + x1) / 2, (y0 + y1) / 2
    a, b = (x1 - x0) / 2, (y1 - y0) / 2
    pts = []
    for i in range(720):
        t = 2 * math.pi * i / 720
        ct, st = math.cos(t), math.sin(t)
        x = cx + a * math.copysign(abs(ct) ** (2 / n), ct)
        y = cy + b * math.copysign(abs(st) ** (2 / n), st)
        pts.append((x, y))
    ImageDraw.Draw(mask).polygon(pts, fill=255)
    return mask


def rounded_rect_mask(size, rect, radius):
    m = Image.new("L", size, 0)
    ImageDraw.Draw(m).rounded_rectangle(rect, radius=radius, fill=255)
    return m


def draw_brackets(d, rect, length, width, color):
    x0, y0, x1, y1 = rect
    r = width / 2
    segs = [
        ((x0, y0 + length), (x0, y0), (x0 + length, y0)),
        ((x1 - length, y0), (x1, y0), (x1, y0 + length)),
        ((x1, y1 - length), (x1, y1), (x1 - length, y1)),
        ((x0 + length, y1), (x0, y1), (x0, y1 - length)),
    ]
    for a, corner, b in segs:
        d.line([a, corner, b], fill=color, width=int(width), joint="curve")
        for p in (a, corner, b):
            d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=color)


def pin(canvas, center, radius):
    """红色圆头图钉（带高光与投影）。"""
    cx, cy = center
    shadow = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(shadow).ellipse([cx - radius * 0.95, cy - radius * 0.6, cx + radius * 1.1, cy + radius * 1.35],
                                   fill=(20, 10, 60, 110))
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(radius * 0.35)))
    head = gradient((int(radius * 2), int(radius * 2)), (255, 120, 110), (214, 28, 62), 60)
    m = Image.new("L", head.size, 0)
    ImageDraw.Draw(m).ellipse([0, 0, head.size[0] - 1, head.size[1] - 1], fill=255)
    canvas.paste(head, (int(cx - radius), int(cy - radius)), m)
    hl = Image.new("RGBA", canvas.size, (0, 0, 0, 0))
    ImageDraw.Draw(hl).ellipse([cx - radius * 0.55, cy - radius * 0.65, cx - radius * 0.05, cy - radius * 0.2],
                               fill=(255, 255, 255, 170))
    canvas.alpha_composite(hl.filter(ImageFilter.GaussianBlur(radius * 0.08)))


def make_card(w, h):
    """截图卡片：日落渐变 + 山形剪影 + 太阳。"""
    card = Image.new("RGBA", (w, h), (0, 0, 0, 0))
    inner_pad = int(w * 0.06)
    base = Image.new("RGBA", (w, h), (255, 255, 255, 255))
    sky = gradient((w - inner_pad * 2, h - inner_pad * 2), (255, 196, 87), (255, 94, 120), 90)
    sd = ImageDraw.Draw(sky)
    sw, sh = sky.size
    sd.ellipse([sw * 0.58, sh * 0.16, sw * 0.82, sh * 0.16 + sw * 0.24], fill=(255, 245, 200, 255))
    sd.polygon([(0, sh), (0, sh * 0.72), (sw * 0.28, sh * 0.42), (sw * 0.5, sh * 0.66), (sw * 0.66, sh * 0.52),
                (sw, sh * 0.8), (sw, sh)], fill=(98, 52, 170, 255))
    sd.polygon([(0, sh), (0, sh * 0.86), (sw * 0.35, sh * 0.68), (sw * 0.7, sh * 0.9), (sw, sh * 0.82), (sw, sh)],
               fill=(60, 34, 120, 255))
    sky_mask = rounded_rect_mask(sky.size, [0, 0, sw - 1, sh - 1], int(w * 0.05))
    base.paste(sky, (inner_pad, inner_pad), sky_mask)
    card.paste(base, (0, 0), rounded_rect_mask((w, h), [0, 0, w - 1, h - 1], int(w * 0.09)))
    return card


def app_icon():
    canvas = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    # macOS 图标网格：内容区约 824/1024，四周留白，带柔和投影
    margin = S * 100 / 1024
    rect = (margin, margin * 0.92, S - margin, S - margin * 1.08)
    shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    sm = squircle_mask((S, S), (rect[0], rect[1] + S * 0.012, rect[2], rect[3] + S * 0.012))
    shadow.paste((0, 0, 0, 120), (0, 0), sm)
    canvas.alpha_composite(shadow.filter(ImageFilter.GaussianBlur(S * 0.012)))

    bg = gradient((S, S), (38, 214, 230), (96, 66, 245), 50)
    # 顶部高光
    glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    ImageDraw.Draw(glow).ellipse([-S * 0.2, -S * 0.75, S * 1.2, S * 0.45], fill=(255, 255, 255, 46))
    bg.alpha_composite(glow.filter(ImageFilter.GaussianBlur(S * 0.05)))
    canvas.paste(bg, (0, 0), squircle_mask((S, S), rect))

    # 截图卡片（略微倾斜）
    cw, ch = int(S * 0.5), int(S * 0.38)
    card = make_card(cw, ch)
    card_shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    big = Image.new("RGBA", (cw, ch), (20, 10, 70, 140))
    big_rot = big.rotate(-7, expand=True, resample=Image.BICUBIC)
    rc = card.rotate(-7, expand=True, resample=Image.BICUBIC)
    cx, cy = S * 0.5, S * 0.545
    pos = (int(cx - rc.size[0] / 2), int(cy - rc.size[1] / 2))
    card_shadow.paste(big_rot, (pos[0] + int(S * 0.012), pos[1] + int(S * 0.028)), big_rot)
    canvas.alpha_composite(card_shadow.filter(ImageFilter.GaussianBlur(S * 0.02)))
    canvas.alpha_composite(rc, pos)

    # 选区角标
    d = ImageDraw.Draw(canvas)
    br = (S * 0.215, S * 0.255, S * 0.785, S * 0.835)
    draw_brackets(d, br, S * 0.12, S * 0.05, (255, 255, 255, 255))

    # 图钉
    pin(canvas, (S * 0.49, S * 0.365), S * 0.066)
    return canvas


def status_icon(px):
    """菜单栏图标：渐变小方块 + 白色角标 + 红色图钉，px 为输出边长。"""
    N = 512
    c = Image.new("RGBA", (N, N), (0, 0, 0, 0))
    rect = (N * 0.04, N * 0.04, N * 0.96, N * 0.96)
    bg = gradient((N, N), (38, 214, 230), (96, 66, 245), 50)
    c.paste(bg, (0, 0), squircle_mask((N, N), rect, n=4.2))
    d = ImageDraw.Draw(c)
    draw_brackets(d, (N * 0.22, N * 0.22, N * 0.78, N * 0.78), N * 0.2, N * 0.095, (255, 255, 255, 255))
    d.ellipse([N * 0.38, N * 0.38, N * 0.62, N * 0.62], fill=(255, 82, 92, 255))
    return c.resize((px, px), Image.LANCZOS)


def save_json(path, obj):
    with open(path, "w") as f:
        json.dump(obj, f, indent=2)
        f.write("\n")


def main():
    os.makedirs(ASSETS, exist_ok=True)
    save_json(os.path.join(ASSETS, "Contents.json"), {"info": {"author": "xcode", "version": 1}})

    icon_dir = os.path.join(ASSETS, "AppIcon.appiconset")
    os.makedirs(icon_dir, exist_ok=True)
    master = app_icon()
    images = []
    for pt in (16, 32, 128, 256, 512):
        for scale in (1, 2):
            px = pt * scale
            name = f"icon_{pt}x{pt}{'@2x' if scale == 2 else ''}.png"
            img = master.resize((px, px), Image.LANCZOS)
            if px <= 32:
                img = img.filter(ImageFilter.UnsharpMask(radius=0.6, percent=60, threshold=0))
            img.save(os.path.join(icon_dir, name))
            images.append({"idiom": "mac", "size": f"{pt}x{pt}", "scale": f"{scale}x", "filename": name})
    save_json(os.path.join(icon_dir, "Contents.json"), {"images": images, "info": {"author": "xcode", "version": 1}})
    master.resize((512, 512), Image.LANCZOS).save(os.path.join(ROOT, "Tools", "icon-preview.png"))

    st_dir = os.path.join(ASSETS, "StatusIcon.imageset")
    os.makedirs(st_dir, exist_ok=True)
    status_icon(18).save(os.path.join(st_dir, "status.png"))
    status_icon(36).save(os.path.join(st_dir, "status@2x.png"))
    save_json(os.path.join(st_dir, "Contents.json"), {
        "images": [
            {"idiom": "mac", "scale": "1x", "filename": "status.png"},
            {"idiom": "mac", "scale": "2x", "filename": "status@2x.png"},
        ],
        "info": {"author": "xcode", "version": 1},
    })
    print("done")


if __name__ == "__main__":
    main()
