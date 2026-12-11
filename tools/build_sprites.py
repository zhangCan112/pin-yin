# -*- coding: utf-8 -*-
"""拼音坦克大战 · 精灵流水线（TECH_SPEC_B §6.1）。

- 白底 JPG：泛洪去背景 + 去脚底阴影 + 白色口袋清理
- 真透明 PNG：清左上角水印
- 清理远离主体的小碎片；alpha 收缩 1px 防白边
- tank_idle / tank_fire 同源同姿势：idle 擦掉炮口右侧全部像素（去火焰），fire 只删星星
- 程序生成 shell / tnt_block / fireball / rock / particle_square
- 输出 assets/sprites/sprites.json（尺寸 + 归一化锚点 muzzle/hand/body）
"""
from __future__ import annotations

import json
import os

import numpy as np
from PIL import Image, ImageDraw

from _common import (ROOT, REVIEW_DIR, SPRITES_DIR, as_array, centroid_of, clear_watermark,
                     cutout_white_bg, ensure_dirs, erode_alpha, from_array, hex_rgb,
                     keep_body_components, label_components, print_products, remove_connected_shadow,
                     resize_cap, review_sheet, save_png, save_json, src, trim_bbox)

# --------------------------------------------------------------- 源表（输出 ← 源文件）
# kind: "jpg" = 白底抠图；"png" = 真透明（清水印）
# flip: 水平镜像；anchor: hand / body / tank
CUT_TABLE = [
    # 尺寸上限按"最大显示尺寸 + 余量"定：战斗里敌人最高显示 310px、坦克最宽 280px。
    # iPad 已锁定 1× DPR，PC 多为 1×；上限 360/340 可把 GPU 纹理内存降到 ~1/3
    # （WebGL context lost 的主要载荷之一），PNG/pck 体积同步缩小。
    ("tank_idle",          r"受击动画\图片(3).png", dict(kind="png", anchor="tank",  mode="largest", max_w=340)),
    ("tank_fire",          r"受击动画\图片(3).png", dict(kind="png", anchor="tank",  mode="largest", max_w=340)),
    ("tank_dead",          r"受击动画\图片(4).png", dict(kind="png", anchor="body",  mode="bbox",    max_w=340)),
    ("zombie_king_idle",   "图片(41).jpg",          dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
    ("zombie_king_attack", r"受击动画\图片(8).jpg", dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
    ("zombie_king_hurt",   r"受击动画\图片(9).jpg", dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
    ("zombie_king_dead",   "图片(48).jpg",          dict(kind="jpg", anchor="body",  mode="bbox",    max_h=360)),
    ("tnt_golem_idle",     "图片(39).jpg",          dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
    ("tnt_golem_attack",   r"受击动画\图片(12).jpg", dict(kind="jpg", anchor="hand",  mode="bbox",   max_h=360)),
    ("tnt_golem_hurt",     r"受击动画\图片(11).jpg", dict(kind="jpg", anchor="hand",  mode="bbox",   max_h=360)),
    ("tnt_golem_dead",     "图片(8).jpg",           dict(kind="jpg", anchor="body",  mode="bbox",    max_h=360)),
    ("blaze_idle",         "图片(21).jpg",          dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
    ("blaze_attack",       r"受击动画\图片(7).jpg", dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
    ("blaze_hurt",         "图片(46).jpg",          dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
    ("blaze_dead",         r"受击动画\图片(10).jpg", dict(kind="jpg", anchor="body",  mode="bbox",   max_h=360)),
    ("blaze_power",        "图片(14).jpg",          dict(kind="jpg", anchor="body",  mode="bbox",    max_h=360, keep_shadow=True)),  # 悬浮烟团是登场特效底座，非阴影
    ("hero_idle",          "图片(16).jpg",          dict(kind="jpg", anchor="body",  mode="bbox",    max_h=360, flip=True)),
    ("hero_hurt",          r"受击动画\图片(6).jpg", dict(kind="jpg", anchor="body",  mode="bbox",    max_h=360, flip=True)),
    ("zombie_kid_cheer",   r"受击动画\图片.png",    dict(kind="png", anchor="body",  mode="bbox",    max_h=360)),
    ("zombie_kid_hurt",    r"受击动画\图片.jpg",    dict(kind="jpg", anchor="hand",  mode="bbox",    max_h=360)),
]

GENERATED = ["shell", "tnt_block", "fireball", "rock", "particle_square"]


# --------------------------------------------------------------- 抠图
def cutout_source(rel: str, kind: str) -> Image.Image:
    img = Image.open(src(*rel.split("\\")))
    if kind == "jpg":
        return cutout_white_bg(img.convert("RGB"))
    return clear_watermark(img.convert("RGBA"))


def tank_green_masks(a: np.ndarray) -> tuple[np.ndarray, np.ndarray]:
    """strict: 炮口绿块判定（火焰橙黄不满足）；loose: 含暗部坦克绿（锚点用）。"""
    r = a[..., 0].astype(np.int32)
    g = a[..., 1].astype(np.int32)
    b = a[..., 2].astype(np.int32)
    op = a[..., 3] > 10
    strict = (g > r + 25) & (g > b + 25) & op
    loose = (g >= r + 10) & (g >= b + 30) & op
    return strict, loose


def find_muzzle_tip(a: np.ndarray) -> int:
    """上半部里坦克绿（严格）像素的最右列 = 炮口绿方块右缘。"""
    h = a.shape[0]
    strict, _ = tank_green_masks(a)
    cols = np.flatnonzero(strict[: h // 2].any(axis=0))
    return int(cols.max())


def build_tank(kind: str) -> tuple[Image.Image, tuple[float, float]]:
    """返回 (图, 炮口锚点像素坐标)。两帧共用同一个裁剪窗口，保证同姿势同尺度。"""
    img = clear_watermark(Image.open(src(r"受击动画", "图片(3).png")).convert("RGBA"))
    a = as_array(img)
    h, w = a.shape[:2]
    x_tip = find_muzzle_tip(a)
    r = a[..., 0].astype(np.int32)
    g = a[..., 1].astype(np.int32)
    b = a[..., 2].astype(np.int32)

    # 炮口锚点 = 炮口绿色方块区域的中心（在原图坐标系，两帧相同）
    loose, _ = tank_green_masks(a)
    gm = loose[: h // 2].copy()
    gm[:, : max(0, x_tip - 90)] = False
    mx, my = centroid_of(gm)

    alpha = a[..., 3].astype(np.uint8, copy=True)
    if kind == "idle":
        # 擦掉炮口右侧全部像素（火焰 + 星星），再补掉贴着炮口的亮火色残丝
        alpha[:, x_tip - 2:] = 0
        fire_like = (r > 180) & (r - b > 50)
        zone = np.zeros((h, w), bool)
        zone[:, max(0, x_tip - 16): x_tip - 2] = True
        alpha[fire_like & zone] = 0

    a2 = a.copy()
    a2[..., 3] = alpha
    img2 = from_array(a2)

    # 连通域清理：车体（最大成分）必留；fire 额外保留紧邻炮口的火焰碎块，星星/烟尘/脚底灰影删除
    opaque = a2[..., 3] > 10
    lab = label_components(opaque)
    sizes = np.bincount(lab.ravel())
    sizes[0] = 0
    body_id = int(np.argmax(sizes))
    keep = lab == body_id
    if kind == "fire":
        for lid in range(1, len(sizes)):
            m = lab == lid
            xs = np.flatnonzero(m.any(axis=0))
            if len(xs) and int(xs.min()) >= x_tip - 40 and int(sizes[lid]) >= 2000:
                keep |= m
    a3 = a2.copy()
    a3[..., 3] = np.where(keep, a3[..., 3], 0)
    img3 = erode_alpha(from_array(a3), 1)
    # 源图尺度：泛洪清除烘焙阴影主体（浅色段 + 相邻中灰渐变段）
    img3 = remove_connected_shadow(img3)
    return img3, (float(mx), float(my))


def build_tank_pair() -> tuple[Image.Image, Image.Image, tuple[float, float]]:
    """idle / fire 共裁剪窗口、共缩放：游戏里两帧切换不会跳变。"""
    idle, (mx, my) = build_tank("idle")
    fire, _ = build_tank("fire")
    # 合并内容包围盒（源坐标系，含 4px 边距）
    ai = as_array(idle)[..., 3]
    af = as_array(fire)[..., 3]
    ys0, xs0 = np.nonzero(ai > 10)
    ys1, xs1 = np.nonzero(af > 10)
    x0 = max(0, int(min(xs0.min(), xs1.min())) - 4)
    y0 = max(0, int(min(ys0.min(), ys1.min())) - 4)
    x1 = min(idle.width, int(max(xs0.max(), xs1.max())) + 1 + 4)
    y1 = min(idle.height, int(max(ys0.max(), ys1.max())) + 1 + 4)
    idle_c = idle.crop((x0, y0, x1, y1))
    fire_c = fire.crop((x0, y0, x1, y1))
    scale = min(1.0, 340 / max(idle_c.width, 1))
    if scale < 1.0:
        idle_c = idle_c.resize((round(idle_c.width * scale), round(idle_c.height * scale)), Image.LANCZOS)
        fire_c = fire_c.resize((round(fire_c.width * scale), round(fire_c.height * scale)), Image.LANCZOS)
    # 终图尺度：补扫被描边包住的中灰孤岛残端（履带末端缺口里的浅灰弯钩），
    # 阈值按 720px 终图标定；两帧同一处理，共用裁剪窗口不受影响
    idle_c = remove_connected_shadow(idle_c, flood_stages=False, sweep_islands=True)
    fire_c = remove_connected_shadow(fire_c, flood_stages=False, sweep_islands=True)
    ax = (mx - x0) * scale
    ay = (my - y0) * scale
    return idle_c, fire_c, (ax, ay)


def cut_generic(name: str, rel: str, opt: dict) -> tuple[Image.Image, dict]:
    img = cutout_source(rel, opt["kind"])
    if opt.get("flip"):
        img = img.transpose(Image.FLIP_LEFT_RIGHT)
    img, _ = keep_body_components(img, mode=opt.get("mode", "bbox"))
    img = erode_alpha(img, 1)
    if not opt.get("keep_shadow"):
        img = remove_connected_shadow(img)
    full_bbox = img.getbbox()
    img = trim_bbox(img, margin=4)
    img = resize_cap(img, max_w=opt.get("max_w", 0), max_h=opt.get("max_h", 0))
    anchors: dict[str, list[float]] = {}
    # body = 外接矩形中心（归一化）
    anchors["body"] = [round(v, 4) for v in (0.5, 0.5)]
    if opt.get("anchor") == "hand":
        a = as_array(img)
        op = a[..., 3] > 10
        ys, xs = np.nonzero(op)
        x0 = int(xs.min())
        band_w = max(8, int((xs.max() - x0) * 0.12))
        band = np.zeros(op.shape, bool)
        band[:, x0: x0 + band_w] = True
        hx, hy = centroid_of(op & band)
        anchors["hand"] = [round(hx / img.width, 4), round(hy / img.height, 4)]
    return img, anchors


# --------------------------------------------------------------- 程序生成的小精灵
def px_canvas(w: int, h: int, scale: int = 2) -> Image.Image:
    return Image.new("RGBA", (w * scale, h * scale), (0, 0, 0, 0))


def put(px: Image.Image, art: list[str], colors: dict[str, tuple], scale: int = 2) -> Image.Image:
    widths = {len(r) for r in art}
    assert len(widths) == 1, f"art rows must share one width, got {widths}"
    d = ImageDraw.Draw(px)
    for y, row in enumerate(art):
        for x, ch in enumerate(row):
            if ch != ".":
                d.rectangle([x * scale, y * scale, (x + 1) * scale - 1, (y + 1) * scale - 1],
                            fill=colors[ch])
    return px


def grid_art(w: int, h: int) -> np.ndarray:
    """字符画网格，用 rect() 在上面作画，避免手写定宽字符串出错。"""
    return np.full((h, w), ".", dtype="U1")


def grect(g: np.ndarray, x0: int, y0: int, x1: int, y1: int, ch: str) -> None:
    g[y0:y1 + 1, x0:x1 + 1] = ch


def gput(g: np.ndarray, colors: dict[str, tuple], scale: int) -> Image.Image:
    h, w = g.shape
    px = Image.new("RGBA", (w * scale, h * scale))
    d = ImageDraw.Draw(px)
    for y in range(h):
        for x in range(w):
            ch = str(g[y, x])
            if ch != ".":
                d.rectangle([x * scale, y * scale, (x + 1) * scale - 1, (y + 1) * scale - 1],
                            fill=colors[ch])
    return px


INK = hex_rgb("#4a2e14")


def gen_shell() -> Image.Image:
    """炮弹（朝右），24×12 稿放大 2 倍 → 48×24。"""
    c = {
        "o": INK,                       # 描边
        "s": hex_rgb("#9aa1a8"),        # 钢灰
        "l": hex_rgb("#c9d1d9"),        # 高光
        "d": hex_rgb("#6b7178"),        # 暗部
        "p": hex_rgb("#d97a2a"),        # 铜带
        "y": hex_rgb("#f5c518"),        # 弹尖
        "w": hex_rgb("#fff4d6"),        # 尖端高光
    }
    g = grid_art(24, 12)
    grect(g, 2, 3, 21, 8, "o")          # 弹体轮廓
    grect(g, 3, 4, 20, 7, "s")
    grect(g, 3, 4, 20, 4, "l")          # 上高光
    grect(g, 3, 7, 20, 7, "d")          # 下暗部
    grect(g, 5, 5, 7, 7, "l")           # 侧高光条
    grect(g, 13, 4, 14, 7, "p")         # 铜带
    grect(g, 17, 4, 20, 7, "y")         # 黄弹尖
    grect(g, 19, 5, 20, 6, "w")         # 尖端高光
    grect(g, 22, 5, 22, 6, "w")         # 出膛的弹头亮点
    return gput(g, c, 2)


def gen_tnt_block() -> Image.Image:
    """TNT 方块 64×64：红白条纹 + TNT 字样 + 像素杂色。"""
    rng = np.random.default_rng(7)
    scale = 2
    px = Image.new("RGBA", (32 * scale, 32 * scale))
    d = ImageDraw.Draw(px)
    red, red_d, red_l = hex_rgb("#d9453b"), hex_rgb("#a83228"), hex_rgb("#e8604f")
    white, white_d = hex_rgb("#fffaf0"), hex_rgb("#e4d7bd")
    for y in range(32):
        for x in range(32):
            base = white if 11 <= y <= 20 else red
            r = rng.random()
            if base is red:
                col = red_l if r < 0.14 else (red_d if r < 0.34 else red)
            else:
                col = white_d if r < 0.2 else white
            d.rectangle([x * scale, y * scale, (x + 1) * scale - 1, (y + 1) * scale - 1], fill=col)
    # TNT 字样（深红，3×5 像素字）
    tnt = hex_rgb("#8f241c")
    letters = {
        "T": [(0, 0), (1, 0), (2, 0), (1, 1), (1, 2), (1, 3), (1, 4)],
        "N": [(0, 0), (0, 1), (0, 2), (0, 3), (0, 4), (2, 0), (2, 1), (2, 2), (2, 3), (2, 4), (1, 1), (1, 2)],
    }
    x = 3
    for ch in "TNT":
        for (lx, ly) in letters[ch]:
            d.rectangle([(x + lx) * scale, (12 + ly) * scale,
                         (x + lx) * scale + scale - 1, (12 + ly) * scale + scale - 1], fill=tnt)
        x += 4
    # 引信（顶部）
    d.rectangle([15 * scale, 0, 16 * scale + 1, 2 * scale - 1], fill=hex_rgb("#5f3d1c"))
    # 深色描边
    e = ImageDraw.Draw(px)
    e.rectangle([0, 0, 64 - 1, 64 - 1], outline=INK, width=2)
    return px


def gen_fireball() -> Image.Image:
    """橙黄像素火球 48×48。"""
    scale = 3  # 16×16 稿 ×3
    c = {
        "o": hex_rgb("#8f241c"), "r": hex_rgb("#e8531f"), "n": hex_rgb("#f5a623"),
        "y": hex_rgb("#ffd24a"), "w": hex_rgb("#fff4d6"),
    }
    art = [
        "................",
        ".....oooooo.....",
        "...oonnnnnnoo...",
        "..onnnyyyynnno..",
        ".onnyyyyyyyynno.",
        ".onyyywwwyyyyno.",
        "onyywwwwwwwyyyno",
        "onywwwwwwwwwyyro",
        "onywwwwwwwwwyyro",
        "onyywwwwwwwyyyro",
        ".onyywwwwwyyyro.",
        ".onnyyyyyyyyrro.",
        "..onnryyyyrrno..",
        "...oonrrrrnoo...",
        ".....oorrno.....",
        "................",
    ]
    return put(px_canvas(16, 16, scale), art, c, scale)


def gen_rock() -> Image.Image:
    """灰色像素石块 48×48。"""
    scale = 3
    c = {
        "o": hex_rgb("#3f4144"), "g": hex_rgb("#9aa1a8"), "l": hex_rgb("#c2c9cf"),
        "d": hex_rgb("#6b7178"), "k": hex_rgb("#53585d"),
    }
    art = [
        "................",
        "................",
        "....ooooooo.....",
        "..oogglggggoo...",
        ".oglllgggggdko..",
        ".ogllgggdddkddo.",
        "ogllggddddddkdko",
        "oglggddddddkkddo",
        "oggggddddkkdddo.",
        "oggggddddkkddddo",
        ".oggddddkkddddo.",
        ".ogddddddkkddo..",
        "..oddddddddoo...",
        "...ooooooo......",
        "................",
        "................",
    ]
    return put(px_canvas(16, 16, scale), art, c, scale)


def gen_particle() -> Image.Image:
    """8×8 纯白不透明方块（运行时染色）。"""
    return Image.new("RGBA", (8, 8), (255, 255, 255, 255))


# --------------------------------------------------------------- 主流程
def run() -> None:
    ensure_dirs()
    products: list[str] = []
    report: dict[str, dict] = {}

    for name, rel, opt in CUT_TABLE:
        if name in ("tank_idle", "tank_fire"):
            idle_img, fire_img, (mx, my) = build_tank_pair()
            img = idle_img if name == "tank_idle" else fire_img
            w, h = img.size
            anchors = {
                "muzzle": [round(mx / w, 4), round(my / h, 4)],
                "body": [0.5, 0.5],
            }
        else:
            img, anchors = cut_generic(name, rel, opt)
            w, h = img.size
        path = os.path.join(SPRITES_DIR, f"{name}.png")
        n = save_png(img, path)
        products.append(path)
        report[name] = {"w": w, "h": h, "anchors": anchors}
        a = as_array(img)[..., 3]
        transparent = round(float((a <= 10).mean()), 3)
        print(f"  {name:22s} {w}x{h}  透明占比 {transparent:.2f}  锚点 {anchors}")

    # 程序生成
    gen = {
        "shell": gen_shell(),
        "tnt_block": gen_tnt_block(),
        "fireball": gen_fireball(),
        "rock": gen_rock(),
        "particle_square": gen_particle(),
    }
    for name, img in gen.items():
        path = os.path.join(SPRITES_DIR, f"{name}.png")
        n = save_png(img, path)
        products.append(path)
        report[name] = {"w": img.width, "h": img.height, "anchors": {"body": [0.5, 0.5]}}
        print(f"  {name:22s} {img.width}x{img.height}  (程序生成)")

    save_json(report, os.path.join(SPRITES_DIR, "sprites.json"))
    products.append(os.path.join(SPRITES_DIR, "sprites.json"))

    # 目检拼版：草地绿背景
    items = []
    for name in [c[0] for c in CUT_TABLE] + GENERATED:
        im = Image.open(os.path.join(SPRITES_DIR, f"{name}.png"))
        items.append((name, im))
    out = review_sheet(items, os.path.join(REVIEW_DIR, "sprites.png"),
                       bg_hex="#6fbf44", cell=260, cols=5)
    print(f"  目检拼版 -> {os.path.relpath(out, ROOT)}")

    # 底部放大检查图：裁每个抠图精灵底部 ~22%，约 2 倍放大，草绿底，标注文件名
    feet = []
    for name in [c[0] for c in CUT_TABLE]:
        im = Image.open(os.path.join(SPRITES_DIR, f"{name}.png")).convert("RGBA")
        fh = max(24, int(im.height * 0.22))
        c = im.crop((0, im.height - fh, im.width, im.height))
        scale = min(2.0, 600.0 / c.width)
        c = c.resize((max(1, int(c.width * scale)), max(1, int(c.height * scale))), Image.NEAREST)
        feet.append((name, c))
    cols, cell_w, cell_h, pad = 3, 640, 300, 30
    rows = -(-len(feet) // cols)
    sheet = Image.new("RGB", (cols * cell_w + 20, rows * (cell_h + pad) + 20), hex_rgb("#6fbf44"))
    d = ImageDraw.Draw(sheet)
    for i, (name, c) in enumerate(feet):
        cx = 10 + (i % cols) * cell_w
        cy = 10 + (i // cols) * (cell_h + pad)
        sheet.paste(c, (cx + (cell_w - 20 - c.width) // 2, cy + (cell_h - 10 - c.height)), c)
        d.text((cx + 4, cy + cell_h - 12), name, fill=(25, 25, 25))
    out_feet = os.path.join(REVIEW_DIR, "sprite_feet.png")
    sheet.save(out_feet)
    print(f"  底部放大检查图 -> {os.path.relpath(out_feet, ROOT)}")

    # 深色底局部放大核对图：坦克右下（履带末端/原阴影区），浅灰残影在深色底上最显眼
    # （裁剪区按比例取，兼容不同终图宽度）
    dark = Image.new("RGB", (2 * 640 + 30, 470), (51, 51, 51))
    dsel = ImageDraw.Draw(dark)
    for i, name in enumerate(("tank_idle", "tank_fire")):
        im = Image.open(os.path.join(SPRITES_DIR, f"{name}.png")).convert("RGBA")
        c = im.crop((int(im.width * 0.55), int(im.height * 0.60),
                     int(im.width * 0.85), int(im.height * 0.92)))
        c = c.resize((c.width * 3, c.height * 3), Image.NEAREST)
        layer = Image.new("RGBA", c.size, (51, 51, 51, 255))
        layer.alpha_composite(c)
        dark.paste(layer.convert("RGB"), (10 + i * 650, 10))
        dsel.text((14 + i * 650, 4), f"{name} 右下 3x（深色底）", fill=(220, 220, 220))
    out_dark = os.path.join(REVIEW_DIR, "sprite_feet_dark.png")
    dark.save(out_dark)
    print(f"  深色底局部放大图 -> {os.path.relpath(out_dark, ROOT)}")
    print_products("精灵 assets/sprites/", products)


if __name__ == "__main__":
    run()
