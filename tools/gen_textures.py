"""ProLoot Bench: процедурные текстуры для наклеек, частиц и окон.

Всё рисуется кодом (шум, формы листьев, обрывки бумаги), поэтому текстуры свои и лицензионно чистые.
Запуск: python tools/gen_textures.py  → assets/decals/*.png, assets/fx/*.png
"""
import os
import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
DEC = os.path.join(ROOT, "assets", "decals")
FX = os.path.join(ROOT, "assets", "fx")
rng = np.random.default_rng(7)


def value_noise(size, cells, seed):
    r = np.random.default_rng(seed)
    g = r.random((cells + 1, cells + 1))
    g[-1, :] = g[0, :]
    g[:, -1] = g[:, 0]
    y, x = np.mgrid[0:size, 0:size] / size * cells
    x0, y0 = x.astype(int), y.astype(int)
    fx, fy = x - x0, y - y0
    fx, fy = fx * fx * (3 - 2 * fx), fy * fy * (3 - 2 * fy)
    a = g[y0, x0] * (1 - fx) + g[y0, x0 + 1] * fx
    b = g[y0 + 1, x0] * (1 - fx) + g[y0 + 1, x0 + 1] * fx
    return a * (1 - fy) + b * fy


def fbm(size, base, octaves, seed):
    v = np.zeros((size, size))
    amp, tot = 1.0, 0.0
    for o in range(octaves):
        v += value_noise(size, base * 2 ** o, seed + o) * amp
        tot += amp
        amp *= 0.5
    return v / tot


def save(img, path):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, optimize=True)
    print(path, img.size)


def rgba(color, alpha):
    h, w = alpha.shape
    out = np.zeros((h, w, 4), np.uint8)
    for i in range(3):
        c = color[i] if np.isscalar(color[i]) else color[i]
        out[..., i] = np.clip(c * 255, 0, 255)
    out[..., 3] = np.clip(alpha * 255, 0, 255)
    return Image.fromarray(out, "RGBA")


def radial(size, power=1.0):
    y, x = np.mgrid[0:size, 0:size] / (size - 1) * 2 - 1
    return np.clip(1 - np.sqrt(x * x + y * y), 0, 1) ** power


S = 512


def blob(seed, edge=0.35, soft=0.12):
    n = fbm(S, 4, 5, seed)
    r = radial(S, 0.8)
    m = r * 0.9 + (n - 0.5) * 0.9
    return np.clip((m - edge) / soft, 0, 1)


def ground_decals():
    # Грязь: бурая, с разводами
    a = blob(1) * (0.55 + 0.45 * fbm(S, 16, 4, 11))
    tone = fbm(S, 8, 4, 12)
    col = [0.17 + tone * 0.08, 0.13 + tone * 0.06, 0.08 + tone * 0.04]
    save(rgba(col, a * 0.92), os.path.join(DEC, "mud.png"))
    # Масляное пятно: тёмное с радужным краем
    a = blob(2, 0.3, 0.06)
    edge = np.clip(1 - np.abs(blob(2, 0.3, 0.3) - 0.5) * 2, 0, 1)
    hue = fbm(S, 6, 3, 21) * 6.28
    col = [0.02 + edge * (0.05 + 0.025 * np.sin(hue)), 0.02 + edge * (0.05 + 0.025 * np.sin(hue + 2.1)),
           0.025 + edge * (0.05 + 0.025 * np.sin(hue + 4.2))]
    save(rgba(col, a * 0.85), os.path.join(DEC, "oil.png"))
    # Ржавые потёки на стене: вертикальные полосы, сверху гуще
    y = np.linspace(0, 1, S)[:, None] * np.ones((1, S))
    x = np.linspace(-1, 1, S)[None, :] * np.ones((S, 1))
    streak = fbm(S, 4, 3, 31)
    cols = np.clip(1 - np.abs(x) * (1.6 + streak), 0, 1)
    lines = fbm(S, 32, 3, 32)[0:1, :].repeat(S, 0)
    a = cols * np.clip(1 - y * 1.1, 0, 1) ** 1.3 * (0.4 + 0.8 * lines)
    save(rgba([0.32, 0.14, 0.05], np.clip(a, 0, 0.85)), os.path.join(DEC, "rust.png"))
    # Потёки грязи от подоконников и водостоков
    a = cols * np.clip(1 - y, 0, 1) ** 0.8 * (0.3 + 0.9 * lines) * (0.6 + 0.4 * fbm(S, 8, 3, 33))
    save(rgba([0.05, 0.045, 0.04], np.clip(a, 0, 0.7)), os.path.join(DEC, "streak.png"))
    # Копоть под карнизом: сверху тёмная полоса, вниз рваными языками
    n = fbm(S, 6, 5, 41)
    a = np.clip((1 - y) * 1.4 - 0.25 + (n - 0.5) * 0.9, 0, 1) ** 1.5
    a *= np.clip(1 - np.abs(x) ** 6, 0, 1)
    save(rgba([0.03, 0.028, 0.026], a * 0.85), os.path.join(DEC, "soot.png"))
    # Сырость и мох у цоколя: снизу зеленовато-тёмная, вверх неровный край
    n = fbm(S, 6, 5, 51)
    g = fbm(S, 24, 3, 52)
    a = np.clip(y * 1.5 - 0.35 + (n - 0.5) * 0.8, 0, 1) ** 1.2
    a *= np.clip(1 - np.abs(x) ** 6, 0, 1)
    col = [0.05 + g * 0.05, 0.07 + g * 0.08, 0.035 + g * 0.03]
    save(rgba(col, a * 0.8), os.path.join(DEC, "damp.png"))


def leaf_shape(draw, cx, cy, size, angle, color, kind):
    ca, sa = np.cos(angle), np.sin(angle)

    def tr(x, y):
        return cx + x * ca - y * sa, cy + x * sa + y * ca

    if kind == 1:   # клён: пять лопастей
        pts = [tr(size * (0.55 + 0.45 * abs(np.cos(2.5 * t))) * np.cos(t),
                  size * (0.55 + 0.45 * abs(np.cos(2.5 * t))) * np.sin(t)) for t in np.linspace(0, 2 * np.pi, 60)]
    else:           # заострённый лист: шире у черешка, к кончику сужается
        width = 0.5 if kind == 0 else 0.28
        top, bot = [], []
        for x in np.linspace(-1, 1, 30):
            hw = width * (1 - x * x) ** 0.75 * (1 - 0.35 * x)
            hw *= 1 + 0.06 * np.sin(x * 40)
            top.append(tr(x * size, -hw * size))
            bot.append(tr(x * size, hw * size))
        pts = top + bot[::-1]
    draw.polygon(pts, fill=color)
    dark = tuple(int(c * 0.6) for c in color[:3]) + (255,)
    draw.line([tr(-size * 1.25, 0), tr(size * 0.95, 0)], fill=dark, width=max(1, int(size / 12)))
    if kind != 1:
        for x in np.linspace(-0.6, 0.6, 5):
            draw.line([tr(x * size, 0), tr((x + 0.25) * size, -0.25 * size)], fill=dark, width=1)
            draw.line([tr(x * size, 0), tr((x + 0.25) * size, 0.25 * size)], fill=dark, width=1)


LEAF_COLORS = [(150, 92, 30), (176, 120, 38), (120, 60, 22), (95, 70, 30), (160, 140, 50), (110, 45, 25)]


def leaves_decal():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    mask = blob(61, 0.2, 0.3)
    for _ in range(420):
        x, y = rng.uniform(0, S, 2)
        if rng.random() > mask[int(y), int(x)]:
            continue
        c = LEAF_COLORS[rng.integers(len(LEAF_COLORS))]
        c = tuple(int(v * rng.uniform(0.55, 0.9)) for v in c) + (255,)
        leaf_shape(d, x, y, rng.uniform(9, 18), rng.uniform(0, 6.28), c, int(rng.integers(3)))
    save(img.filter(ImageFilter.GaussianBlur(0.6)), os.path.join(DEC, "leaves.png"))


def litter_decal():
    img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for _ in range(14):
        cx, cy = rng.uniform(60, S - 60, 2)
        w, h = rng.uniform(20, 60), rng.uniform(14, 44)
        a = rng.uniform(0, 6.28)
        pts = []
        for px, py in ((-w, -h), (w, -h), (w, h), (-w, h)):
            px += rng.uniform(-8, 8)
            py += rng.uniform(-8, 8)
            pts.append((cx + px * np.cos(a) - py * np.sin(a), cy + px * np.sin(a) + py * np.cos(a)))
        g = int(rng.uniform(150, 215))
        d.polygon(pts, fill=(g, int(g * 0.97), int(g * 0.9), 235))
        for k in range(4):
            yk = -h * 0.6 + k * h * 0.35
            x0, y0 = -w * 0.7, yk
            x1, y1 = w * 0.6, yk
            d.line([(cx + x0 * np.cos(a) - y0 * np.sin(a), cy + x0 * np.sin(a) + y0 * np.cos(a)),
                    (cx + x1 * np.cos(a) - y1 * np.sin(a), cy + x1 * np.sin(a) + y1 * np.cos(a))],
                   fill=(70, 70, 70, 180), width=2)
    for _ in range(25):   # окурки
        cx, cy = rng.uniform(20, S - 20, 2)
        a = rng.uniform(0, 6.28)
        d.line([(cx, cy), (cx + 14 * np.cos(a), cy + 14 * np.sin(a))], fill=(220, 215, 200, 255), width=4)
        d.line([(cx, cy), (cx + 5 * np.cos(a), cy + 5 * np.sin(a))], fill=(190, 120, 60, 255), width=4)
    save(img, os.path.join(DEC, "litter.png"))


def debris_atlas():
    """Атлас 4 × 4 для частиц: 10 листьев, 4 обрывка газеты/бумаги, 2 фантика."""
    cell = 128
    img = Image.new("RGBA", (cell * 4, cell * 4), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    for i in range(16):
        cx, cy = (i % 4) * cell + cell / 2, (i // 4) * cell + cell / 2
        if i < 10:
            c = LEAF_COLORS[i % len(LEAF_COLORS)] + (255,)
            leaf_shape(d, cx, cy, cell * 0.33, 0.0, c, i % 3)
        elif i < 14:
            w, h = cell * 0.42, cell * 0.32
            pts = [(cx - w + rng.uniform(-6, 6), cy - h + rng.uniform(-6, 6)),
                   (cx + w + rng.uniform(-6, 6), cy - h + rng.uniform(-6, 6)),
                   (cx + w + rng.uniform(-6, 6), cy + h + rng.uniform(-6, 6)),
                   (cx - w + rng.uniform(-6, 6), cy + h + rng.uniform(-6, 6))]
            g = int(rng.uniform(170, 225))
            d.polygon(pts, fill=(g, g, int(g * 0.92), 255))
            for k in range(6):
                y = cy - h * 0.7 + k * h * 0.28
                d.line([(cx - w * 0.75, y), (cx + w * (0.2 if k == 5 else 0.75), y)], fill=(80, 80, 80, 255), width=2)
        else:
            c = [(200, 40, 40), (40, 90, 190)][i - 14]
            d.rectangle([cx - 30, cy - 18, cx + 30, cy + 18], fill=c + (255,))
            d.rectangle([cx - 30, cy - 4, cx + 30, cy + 4], fill=(230, 230, 230, 255))
    save(img, os.path.join(FX, "debris_atlas.png"))


def smoke():
    a = radial(256, 1.6) * (0.5 + 0.8 * fbm(256, 4, 5, 71))
    save(rgba([1.0, 1.0, 1.0], np.clip(a, 0, 1)), os.path.join(FX, "smoke.png"))


def dust():
    a = radial(64, 2.0)
    save(rgba([1.0, 1.0, 1.0], a), os.path.join(FX, "dust.png"))


def window_interior():
    """Свет в окне: тёплое пятно лампы, тени от стеллажей и переплёта, у краёв темнее."""
    w = h = 256
    y, x = np.mgrid[0:h, 0:w] / np.array([h, w])[:, None, None][0]
    y = np.mgrid[0:h, 0:w][0] / h
    x = np.mgrid[0:h, 0:w][1] / w
    lamp = np.exp(-((x - 0.5) ** 2 / 0.12 + (y - 0.15) ** 2 / 0.08))
    base = 0.35 + 0.65 * lamp
    n = fbm(256, 4, 3, 81)
    shelves = np.where((y > 0.55) & (((x * 5) % 1) < 0.85), 0.45 + 0.2 * n, 1.0)
    vign = np.clip(1 - ((x - 0.5) ** 2 + (y - 0.45) ** 2) * 1.6, 0.2, 1)
    v = np.clip(base * shelves * vign, 0, 1)
    out = (np.stack([v, v, v], -1) * 255).astype(np.uint8)
    save(Image.fromarray(out, "RGB"), os.path.join(FX, "window_interior.png"))


if __name__ == "__main__":
    ground_decals()
    leaves_decal()
    litter_decal()
    debris_atlas()
    smoke()
    dust()
    window_interior()
