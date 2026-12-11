# -*- coding: utf-8 -*-
"""拼音坦克大战 · 贴图流水线（TECH_SPEC_B §6.2）。全部程序生成、可无缝平铺。"""
from __future__ import annotations

import os

import numpy as np
from PIL import Image, ImageDraw

from _common import (REVIEW_DIR, ROOT, TEXTURES_DIR, ensure_dirs, hex_rgb, print_products,
                     review_sheet, save_png)

DIRT_BASE = hex_rgb("#8a5a2b")
DIRT_DARK = hex_rgb("#6b4423")
DIRT_MID = hex_rgb("#9b6b3c")
DIRT_LIGHT = hex_rgb("#a8774a")
GRASS = hex_rgb("#6fbf44")
GRASS_DARK = hex_rgb("#4f9a2e")


def rng_pix(size: int, palette: list[tuple[tuple, float]], seed: int) -> Image.Image:
    """按权重给每个像素上色（天然无缝）。"""
    rng = np.random.default_rng(seed)
    colors = np.array([c for c, _ in palette])
    weights = np.array([w for _, w in palette])
    weights = weights / weights.sum()
    idx = rng.choice(len(colors), size=(size, size), p=weights)
    img = np.zeros((size, size, 4), np.uint8)
    img[..., :3] = colors[idx]
    img[..., 3] = 255
    return Image.fromarray(img, "RGBA")


def gen_dirt() -> Image.Image:
    img = rng_pix(32, [(DIRT_BASE, 0.52), (DIRT_DARK, 0.17), (DIRT_MID, 0.19), (DIRT_LIGHT, 0.12)], 11)
    # 几个小石块/结块，增强 Minecraft 颗粒感
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(12)
    for _ in range(6):
        x, y = rng.integers(0, 32), rng.integers(0, 32)
        c = (DIRT_DARK if rng.random() < 0.5 else DIRT_LIGHT)
        d.rectangle([x % 32, y % 32, (x + rng.integers(1, 3)) % 32, (y + rng.integers(1, 3)) % 32], fill=c)
    return img


def gen_grass_side() -> Image.Image:
    img = gen_dirt()
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(13)
    # 顶部 6px 草皮 + 锯齿（每列草深度 5..8）
    for x in range(32):
        depth = int(rng.integers(5, 9))
        for y in range(depth):
            c = GRASS if y < depth - 2 else GRASS_DARK
            d.rectangle([x, y, x, y], fill=c)
        # 随机亮草颗粒
        if rng.random() < 0.4:
            yy = int(rng.integers(0, 3))
            d.rectangle([x, yy, x, yy], fill=GRASS)
    return img


def gen_leaf() -> Image.Image:
    img = rng_pix(32, [(GRASS_DARK, 0.55), (GRASS, 0.28), (hex_rgb("#3b7a22"), 0.12),
                       (hex_rgb("#2f6318"), 0.05)], 21)
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(22)
    for _ in range(5):  # 叶洞
        x, y = rng.integers(0, 32), rng.integers(0, 32)
        d.rectangle([x % 32, y % 32, (x + 1) % 32, (y + 1) % 32], fill=hex_rgb("#2a5a14"))
    return img


def gen_log() -> Image.Image:
    img = Image.new("RGBA", (32, 32))
    d = ImageDraw.Draw(img)
    base = hex_rgb("#8a5a2b")
    dark = hex_rgb("#5f3d1c")
    mid = hex_rgb("#6b4423")
    light = hex_rgb("#9b6b3c")
    # 竖条纹树皮（列周期固定 → 横向无缝；行均匀 → 纵向无缝）
    stripes = [dark, mid, base, light, mid, dark, base, mid, light, dark, base, mid, dark, light, base, mid]
    for x in range(32):
        c = stripes[(x * 2) % len(stripes)]
        d.rectangle([x, 0, x, 31], fill=c)
    rng = np.random.default_rng(31)
    for _ in range(14):  # 竖向裂纹
        x = int(rng.integers(0, 32))
        y = int(rng.integers(0, 24))
        ln = int(rng.integers(3, 9))
        d.rectangle([x, y, x, min(31, y + ln)], fill=dark)
    # 树结
    d.rectangle([7, 12, 9, 18], fill=dark)
    d.rectangle([8, 13, 8, 17], fill=hex_rgb("#4a2e14"))
    d.rectangle([22, 4, 24, 10], fill=dark)
    d.rectangle([23, 5, 23, 9], fill=hex_rgb("#4a2e14"))
    return img


def pixel_cloud(w: int, h: int, seed: int) -> Image.Image:
    """白色像素云 + 浅蓝阴影（底部），透明底。用 3px 像素块画阶梯轮廓。"""
    unit = 3
    gw = -(-w // unit)
    gh = -(-h // unit)
    g = np.zeros((gh, gw), bool)
    rng = np.random.default_rng(seed)
    # 3-4 个椭圆鼓包
    for _ in range(rng.integers(3, 5)):
        cx = rng.integers(gw // 5, gw * 4 // 5)
        cy = int(gh * 0.55)
        rx = int(rng.integers(gw // 6, gw // 3))
        ry = int(rng.integers(gh // 3, int(gh * 0.62)))
        yy, xx = np.mgrid[0:gh, 0:gw]
        g |= ((xx - cx) ** 2) / max(rx * rx, 1) + ((yy - cy) ** 2) / max(ry * ry, 1) <= 1.0
    # 底部拉平
    g[int(gh * 0.72):, :] &= False
    img = np.zeros((gh, gw, 4), np.uint8)
    white = (255, 255, 255, 255)
    shade = (203, 228, 248, 255)
    shadow_row = int(gh * 0.52)
    img[g & (np.arange(gh)[:, None] < shadow_row)] = white
    img[g & (np.arange(gh)[:, None] >= shadow_row)] = shade
    out = Image.fromarray(img, "RGBA").resize((gw * unit, gh * unit), Image.NEAREST)
    return out.crop((0, 0, w, h))


def gen_city() -> Image.Image:
    """512×96 蓝灰远城剪影，横向无缝（建筑坐标取模平铺）。"""
    W, H = 512, 96
    img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(41)
    far = hex_rgb("#86b3e2")   # 远层（浅）
    near = hex_rgb("#6f9fd8")  # 近层
    darker = hex_rgb("#5d8fc4")
    horizon = H

    def draw_building(x, bw, bh, color):
        x = x % W
        d.rectangle([x, horizon - bh, x + bw - 1, horizon - 1], fill=color)
        # 越过右边界时补画左侧（保证平铺无缝）
        if x + bw > W:
            d.rectangle([x - W, horizon - bh, x + bw - 1 - W, horizon - 1], fill=color)
        # 屋顶装饰
        if rng.random() < 0.35:
            ax = x + int(bw * 0.3)
            ah = int(rng.integers(6, 16))
            d.rectangle([ax, horizon - bh - ah, ax + 2, horizon - bh - 1], fill=color)
            if ax + 3 > W:
                d.rectangle([ax - W, horizon - bh - ah, ax - W + 2, horizon - bh - 1], fill=color)

    # 远层一排
    x = 0
    while x < W + 80:
        bw = int(rng.integers(28, 56))
        bh = int(rng.integers(18, 44))
        draw_building(x, bw, bh, far)
        x += bw + int(rng.integers(4, 14))
    # 近层一排
    x = int(rng.integers(0, 40))
    while x < W + 80:
        bw = int(rng.integers(36, 72))
        bh = int(rng.integers(30, 78))
        draw_building(x, bw, bh, near)
        if rng.random() < 0.4:  # 同楼双色檐
            d.rectangle([x % W, horizon - bh, (x + bw - 1) % W, horizon - bh + 3], fill=darker)
        x += bw + int(rng.integers(6, 18))
    return img


def gen_tuft(seed: int) -> Image.Image:
    img = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    rng = np.random.default_rng(seed)
    n = int(rng.integers(4, 7))
    for i in range(n):
        x = 2 + int(rng.integers(0, 12))
        hgt = int(rng.integers(4, 9))
        lean = int(rng.integers(-1, 2))
        col = GRASS if rng.random() < 0.6 else GRASS_DARK
        for k in range(hgt):
            xx = min(15, max(0, x + (lean if k > hgt // 2 else 0)))
            d.rectangle([xx, 15 - k, xx, 15 - k], fill=col)
    return img


def gen_flower(kind: str) -> Image.Image:
    img = Image.new("RGBA", (16, 16), (0, 0, 0, 0))
    d = ImageDraw.Draw(img)
    stem = GRASS_DARK
    d.rectangle([7, 8, 7, 14], fill=stem)
    d.rectangle([4, 10, 5, 10], fill=stem)   # 叶
    d.rectangle([9, 11, 10, 11], fill=stem)
    if kind == "red":
        petal, center = hex_rgb("#d9453b"), hex_rgb("#ffc107")
    else:
        petal, center = hex_rgb("#ffc107"), hex_rgb("#e8890c")
    # 3×3 花瓣 + 中心
    d.rectangle([6, 3, 8, 5], fill=petal)
    d.rectangle([6, 3, 6, 3], fill=hex_rgb("#ffffff") if kind == "red" else petal)
    d.rectangle([7, 4, 7, 4], fill=center)
    return img


def run() -> None:
    ensure_dirs()
    products: list[str] = []
    tex = {
        "dirt": gen_dirt(),
        "grass_side": gen_grass_side(),
        "leaf": gen_leaf(),
        "log": gen_log(),
        "cloud_1": pixel_cloud(96, 40, 51),
        "cloud_2": pixel_cloud(128, 44, 52),
        "city": gen_city(),
        "tuft_1": gen_tuft(61),
        "tuft_2": gen_tuft(62),
        "flower_red": gen_flower("red"),
        "flower_yellow": gen_flower("yellow"),
    }
    for name, img in tex.items():
        p = os.path.join(TEXTURES_DIR, f"{name}.png")
        save_png(img, p)
        products.append(p)
        print(f"  {name:14s} {img.width}x{img.height}")

    # 目检拼版：dirt / grass_side 各平铺 8×3（4 倍），其余 4 倍；city 画两联检查横向无缝
    cell_scale = 4
    pad = 26
    dirt_t = tex["dirt"].resize((32 * cell_scale, 32 * cell_scale), Image.NEAREST)
    grass_t = tex["grass_side"].resize((32 * cell_scale, 32 * cell_scale), Image.NEAREST)

    def tile_row(tile: Image.Image, cols: int, rows: int) -> Image.Image:
        w, h = tile.size
        out = Image.new("RGBA", (w * cols, h * rows))
        for yy in range(rows):
            for xx in range(cols):
                out.paste(tile, (xx * w, yy * h))
        return out

    W = 8 * dirt_t.width
    parts: list[tuple[str, Image.Image]] = [
        ("dirt 8x3", tile_row(dirt_t, 8, 3)),
        ("grass_side 8x3", tile_row(grass_t, 8, 3)),
    ]
    for name in ["leaf", "log", "cloud_1", "cloud_2", "tuft_1", "tuft_2", "flower_red", "flower_yellow"]:
        im = tex[name]
        im2 = im.resize((im.width * cell_scale, im.height * cell_scale), Image.NEAREST)
        parts.append((name, im2))
    city2 = Image.new("RGBA", (512 * 2, 96), (0, 0, 0, 0))
    city2.paste(tex["city"], (0, 0))
    city2.paste(tex["city"], (512, 0))  # 两联：接缝应在 x=512 处无痕
    parts.append(("city x2 (512|512)", city2))

    H = sum(p.height + pad + 12 for _, p in parts) + 12
    sheet = Image.new("RGB", (W + 24, H), (46, 52, 44))
    d = ImageDraw.Draw(sheet)
    y = 12
    for name, im in parts:
        sheet.paste(im.convert("RGB"), (12, y))
        d.text((14, y + im.height + 2), name, fill=(240, 240, 180))
        y += im.height + pad + 12
    out_path = os.path.join(REVIEW_DIR, "textures.png")
    sheet.save(out_path)
    print(f"  目检拼版 -> {os.path.relpath(out_path, ROOT)}")
    print_products("贴图 assets/textures/", products)


if __name__ == "__main__":
    run()
