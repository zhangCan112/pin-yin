# -*- coding: utf-8 -*-
"""拼音坦克大战 · 资源流水线共享工具。

所有路径相对工程根目录（本文件的上一级），任何机器上 `python tools/build_all.py`
都能一键重建。只依赖 Pillow + numpy（+ 可选 soundfile 写 OGG）。
"""
from __future__ import annotations

import json
import os
import sys

import numpy as np
from PIL import Image, ImageDraw

if sys.stdout.encoding and sys.stdout.encoding.lower() not in ("utf-8", "utf8"):
    try:
        sys.stdout.reconfigure(encoding="utf-8")
    except Exception:
        pass

# ---------------------------------------------------------------- 路径
TOOLS_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TOOLS_DIR)
ASSETS = os.path.join(ROOT, "assets")
SPRITES_DIR = os.path.join(ASSETS, "sprites")
TEXTURES_DIR = os.path.join(ASSETS, "textures")
ICONS_DIR = os.path.join(ASSETS, "ui", "icons")
FONTS_DIR = os.path.join(ASSETS, "fonts")
AUDIO_DIR = os.path.join(ASSETS, "audio")
SFX_DIR = os.path.join(AUDIO_DIR, "sfx")
MUSIC_DIR = os.path.join(AUDIO_DIR, "music")
REVIEW_DIR = os.path.join(ROOT, "build", "asset_review")
SRC_DIR = os.path.join(ROOT, "docs", "UI素材")
WINDOWS_FONTS = r"C:\Windows\Fonts"


def ensure_dirs() -> None:
    for d in (ASSETS, SPRITES_DIR, TEXTURES_DIR, ICONS_DIR, FONTS_DIR,
              SFX_DIR, MUSIC_DIR, REVIEW_DIR):
        os.makedirs(d, exist_ok=True)


def src(*parts: str) -> str:
    return os.path.join(SRC_DIR, *parts)


# ---------------------------------------------------------------- 色板（TECH_SPEC_B §2）
PALETTE = {
    "sky_top": "#4aa3f0",
    "sky_bottom": "#9ad4fb",
    "grass": "#6fbf44",
    "grass_dark": "#4f9a2e",
    "dirt": "#8a5a2b",
    "dirt_dark": "#5f3d1c",
    "cream": "#f7e9c8",
    "cream_pressed": "#e9d6ac",
    "brown": "#6b4423",
    "ink": "#4a2e14",
    "orange": "#f5a623",
    "orange_dark": "#c97f0c",
    "red": "#d9453b",
    "green": "#4caf50",
    "gold": "#ffc107",
    "white": "#fffaf0",
    "blue_hp": "#5ec13a",
    "yellow_hp": "#f5c518",
    "red_hp": "#e53935",
}


def hex_rgb(s: str) -> tuple:
    s = s.lstrip("#")
    return tuple(int(s[i:i + 2], 16) for i in (0, 2, 4))


# ---------------------------------------------------------------- 基础图像工具
def load_rgba(path: str) -> Image.Image:
    return Image.open(path).convert("RGBA")


def save_png(img: Image.Image, path: str) -> int:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save(path, optimize=True)
    return os.path.getsize(path)


def as_array(img: Image.Image) -> np.ndarray:
    return np.array(img)


def from_array(a: np.ndarray) -> Image.Image:
    return Image.fromarray(a, "RGBA")


def trim_bbox(img: Image.Image, margin: int = 4, alpha_thresh: int = 10) -> Image.Image:
    """裁掉多余透明边，保留 margin 像素边距。"""
    a = np.array(img)[..., 3]
    ys, xs = np.nonzero(a > alpha_thresh)
    if len(xs) == 0:
        return img
    x0 = max(0, int(xs.min()) - margin)
    y0 = max(0, int(ys.min()) - margin)
    x1 = min(img.width, int(xs.max()) + 1 + margin)
    y1 = min(img.height, int(ys.max()) + 1 + margin)
    return img.crop((x0, y0, x1, y1))


def resize_cap(img: Image.Image, max_w: int = 0, max_h: int = 0) -> Image.Image:
    """按上限等比缩小（LANCZOS），只缩不放。"""
    w, h = img.size
    scale = 1.0
    if max_w and w > max_w:
        scale = min(scale, max_w / w)
    if max_h and h > max_h:
        scale = min(scale, max_h / h)
    if scale >= 1.0:
        return img
    return img.resize((max(1, round(w * scale)), max(1, round(h * scale))), Image.LANCZOS)


def erode_alpha(img: Image.Image, px: int = 1) -> Image.Image:
    """alpha 收缩 px 像素，防白边/黑边。"""
    if px <= 0:
        return img
    a = img.getchannel("A")
    for _ in range(px):
        a = a.filter(__import__("PIL.ImageFilter", fromlist=["MinFilter"]).MinFilter(3))
    out = img.copy()
    out.putalpha(a)
    return out


# ---------------------------------------------------------------- 连通域（纯 numpy，8 邻接）
class _DSU:
    def __init__(self) -> None:
        self.p: list[int] = []

    def find(self, x: int) -> int:
        p = self.p
        while p[x] != x:
            p[x] = p[p[x]]
            x = p[x]
        return x

    def union(self, a: int, b: int) -> None:
        ra, rb = self.find(a), self.find(b)
        if ra != rb:
            self.p[max(ra, rb)] = min(ra, rb)

    def make(self) -> int:
        self.p.append(len(self.p))
        return len(self.p) - 1


def label_components(mask: np.ndarray) -> np.ndarray:
    """8 邻接连通域标记，返回从 1 开始的标签图（0 = 背景）。"""
    h, w = mask.shape
    lab = np.zeros((h, w), np.int32)
    dsu = _DSU()
    prev_runs: list[tuple[int, int, int]] = []
    for y in range(h):
        idx = np.flatnonzero(mask[y])
        runs: list[tuple[int, int, int]] = []
        if idx.size:
            breaks = np.flatnonzero(np.diff(idx) > 1)
            starts = np.concatenate(([idx[0]], idx[breaks + 1]))
            ends = np.concatenate((idx[breaks], idx[-1:]))
            for s, e in zip(starts, ends):
                l = dsu.make()
                s, e = int(s), int(e)
                runs.append((s, e, l))
                for ps, pe, pl in prev_runs:
                    if ps <= e + 1 and pe >= s - 1:
                        dsu.union(l, pl)
        for s, e, l in runs:
            lab[y, s:e + 1] = l + 1
        prev_runs = runs
    flat = lab.ravel()
    present = np.flatnonzero(flat)
    if present.size == 0:
        return lab
    all_ids = np.arange(1, len(dsu.p) + 1)
    roots_all = np.array([dsu.find(int(i) - 1) for i in all_ids])
    uniq_roots, inv = np.unique(roots_all, return_inverse=True)
    remap = np.zeros(len(dsu.p) + 1, np.int32)
    remap[all_ids] = inv + 1
    return remap[flat].reshape(h, w)


def component_slices(lab: np.ndarray) -> dict[int, tuple[int, int, int, int]]:
    """每个标签的外接矩形 (x0, y0, x1, y1)（含端点）。"""
    out: dict[int, tuple[int, int, int, int]] = {}
    for lid in np.unique(lab):
        if lid == 0:
            continue
        ys, xs = np.nonzero(lab == lid)
        out[int(lid)] = (int(xs.min()), int(ys.min()), int(xs.max()), int(ys.max()))
    return out


def dilate1(mask: np.ndarray) -> np.ndarray:
    """3×3 膨胀一步。"""
    m = mask
    out = m.copy()
    out[1:, :] |= m[:-1, :]
    out[:-1, :] |= m[1:, :]
    out[:, 1:] |= m[:, :-1]
    out[:, :-1] |= m[:, 1:]
    out[1:, 1:] |= m[:-1, :-1]
    out[1:, :-1] |= m[:-1, 1:]
    out[:-1, 1:] |= m[1:, :-1]
    out[:-1, :-1] |= m[1:, 1:]
    return out


# ---------------------------------------------------------------- 抠图规则（TECH_SPEC_B §6.1）
def border_flood(mask: np.ndarray) -> np.ndarray:
    """从四边泛洪 mask（4 邻接），返回可达像素。"""
    h, w = mask.shape
    seen = np.zeros_like(mask, bool)
    frontier = np.zeros_like(mask, bool)
    frontier[0, :] = mask[0, :]
    frontier[-1, :] |= mask[-1, :]
    frontier[:, 0] |= mask[:, 0]
    frontier[:, -1] |= mask[:, -1]
    seen |= frontier
    while frontier.any():
        grow = dilate1(frontier) & mask & ~seen
        seen |= grow
        frontier = grow
    return seen


def cutout_white_bg(img: Image.Image) -> Image.Image:
    """白底 JPG → 透明 PNG。

    1) 接近纯白（min(RGB)≥225）从四边泛洪置透明；
    2) 与背景连通、位于下部 35% 的浅灰阴影（sat<0.10 且 170≤v<225）置透明；
    3) 迭代清除被阴影/腿围住的白色口袋与残余阴影（字内白色被描边包住不受影响）。
    """
    a = np.array(img.convert("RGB")).astype(np.int32)
    h, w = a.shape[:2]
    r, g, b = a[..., 0], a[..., 1], a[..., 2]
    mn = a.min(axis=2)
    mx = a.max(axis=2)
    v = mx
    sat = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1), 0.0)
    whiteish = mn >= 225
    lower = np.zeros((h, w), bool)
    lower[int(h * 0.65):, :] = True
    # 浅灰/粉白脚底阴影（含烈焰人的粉色地光）：低饱和、较亮、位于下部 35%
    greyish = (sat < 0.18) & (v >= 170) & (v < 240) & lower
    # 粉色地光：r>g>b 且 g≈b（玫瑰色调），与橙色身体（g-b 大）区分开
    pinkish = (sat >= 0.06) & (sat < 0.42) & (v >= 185) & ((g - b) < 30) & ((r - g) >= 15) & ((r - b) < 90) & lower
    greyish = greyish | pinkish

    bg = whiteish | greyish
    reach = border_flood(bg)
    alpha = np.where(reach, 0, 255).astype(np.uint8)

    # 口袋清理：与透明区相邻的白/灰候选逐步吃掉（最多 24 轮）
    trans = alpha == 0
    for _ in range(24):
        eat = dilate1(trans) & (whiteish | greyish) & ~trans
        if not eat.any():
            break
        trans |= eat
    alpha[trans] = 0

    # 封闭白口袋：被腿/手臂围住的背景（大面积且接近纯白）——字内白、TNT 白条、眼睛等小块不受影响
    inner_white = whiteish & ~trans
    lab_w = label_components(inner_white)
    if lab_w.max() > 0:
        sizes_w = np.bincount(lab_w.ravel())
        ys_w, xs_w = np.nonzero(inner_white)
        for lid in range(1, len(sizes_w)):
            if sizes_w[lid] < 4000:
                continue
            m = lab_w == lid
            if float(mn[m].mean()) >= 245:
                alpha[m] = 0

    out = np.dstack([a.astype(np.uint8), alpha[..., None]])
    return from_array(out)


def clear_watermark(img: Image.Image, frac: float = 0.07) -> Image.Image:
    """真透明 PNG 左上角的 `AI生成` 水印：清除 x<frac*w 且 y<frac*h 的区域。"""
    a = np.array(img)
    w_frac = max(1, int(img.width * frac))
    h_frac = max(1, int(img.height * frac))
    a[:h_frac, :w_frac, 3] = 0
    return from_array(a)


def keep_body_components(img: Image.Image, mode: str = "bbox") -> Image.Image:
    """清理远离主体的小碎片。

    mode="bbox"：保留与主体（最大连通域）外接矩形有重叠的成分（保留王冠、碎块、星星等）。
    mode="largest"：只保留主体连通域本身。
    返回 (处理后的图, 主体标签图)。
    """
    a = np.array(img)
    opaque = a[..., 3] > 10
    lab = label_components(opaque)
    if lab.max() == 0:
        return img, lab
    sizes = np.bincount(lab.ravel())
    sizes[0] = 0
    body_id = int(np.argmax(sizes))
    body_mask = lab == body_id
    if mode == "largest":
        keep = body_mask
    else:
        ys, xs = np.nonzero(body_mask)
        bx0, bx1 = int(xs.min()), int(xs.max())
        by0, by1 = int(ys.min()), int(ys.max())
        keep = np.zeros_like(body_mask)
        slices = component_slices(lab)
        for lid, (x0, y0, x1, y1) in slices.items():
            if lid == body_id:
                keep |= lab == lid
            elif x0 <= bx1 and x1 >= bx0 and y0 <= by1 and y1 >= by0:
                keep |= lab == lid
    a = a.copy()
    a[..., 3] = np.where(keep, a[..., 3], 0)
    return from_array(a), (lab == body_id)


def remove_connected_shadow(img, lower_frac: float = 0.45, v_min: float = 0.62,
                            v_shadow_dark: float = 0.40, sat_max: float = 0.14,
                            alpha_min: int = 200, halo: bool = True,
                            feather: bool = True, sweep_islands: bool = False,
                            flood_stages: bool = True, island_max_area: int = 600,
                            island_max_fill: float = 0.62, island_alpha_min: int = 120,
                            island_touch_px: int = 3) -> Image.Image:
    """清除与透明区域相连的地面阴影（透明 PNG 烘焙阴影 / JPG 残留）。

    AI 阴影是空气刷灰度渐变：贴本体处深（v≈0.4）、远端浅（v≥0.9），单阈值清不干净。
    两段式泛洪（都从透明像素出发、只在图像下部 lower_frac 范围内扩散）：
      1) 浅色段：v >= v_min（覆盖近纯白 v>=0.9 与浅灰 0.62..0.9），饱和度 <= sat_max；
      2) 中灰段：v_shadow_dark <= v < v_min 且与第 1 段清除区相邻——
         只沿渐变往本体方向吃；本体深色描边（v < v_shadow_dark）构成屏障，
         履带浅灰轮缘、白色贴花因不与阴影直接连通（隔着描边）而保留。
    alpha >= alpha_min 才可进入（半透明烟尘特效 alpha 更低，不受影响）。
    清除后贴着清除区的半透明浅色光晕一并清掉，并对清除边界保留像素做 1px 羽化。

    第 3 段（sweep_islands=True 时）：小片中灰孤岛补扫——被深色描边整圈包住、
    泛洪进不去的阴影残端（如履带末端缺口里的浅灰弯钩）。孤岛掩码用较低的
    alpha >= island_alpha_min（软边气刷阴影实心部分的 alpha 起伏大，取 200 会切碎连通块）。
    条件（全部满足才清）：
      连通块落在 v_shadow_dark-0.05 <= v < v_min、sat <= sat_max；
      面积 < island_max_area；bbox 填充率 < island_max_fill；
      2px~3px 内贴着透明区或已清除区（island_touch_px）；块内无亮像素（v >= 0.70，有亮面=美术不是阴影）。
    通过后沿软边（任意 alpha、sat 放宽到 +0.06）生长，把气刷雾芯一并清掉；
    生长超过 2*island_max_area 视为连到本体，放弃该块。
    履带轮盘（面积 >= 600）、轮缘高光（含亮面/填充率高/不贴清除区）、白色贴花
    均不满足条件，不会被波及。
    注意：所有 island_* 阈值按“传入图像的像素尺度”标定。坦克管线在源图尺度
    只跑第 1/2 段（flood_stages=True，无补扫），缩放到终图后再跑一次
    flood_stages=False + sweep_islands=True 的补扫，阈值即按 720px 终图标定。
    与 cutout_white_bg 的近纯白泛洪是“并集”关系（都只删不补），阈值不会互相打架。
    """
    a = np.array(img)
    alpha = a[..., 3]
    h, w = alpha.shape
    trans = alpha <= 10
    if not trans.any():
        return img
    lower = np.zeros((h, w), bool)
    lower[int(h * (1.0 - lower_frac)):, :] = True
    r, g, b = a[..., 0].astype(int), a[..., 1].astype(int), a[..., 2].astype(int)
    mx = np.maximum(np.maximum(r, g), b)
    mn = np.minimum(np.minimum(r, g), b)
    v = mx / 255.0
    sat = np.where(mx > 0, (mx - mn) / np.maximum(mx, 1), 0.0)
    solid = alpha >= alpha_min
    light = solid & (v >= v_min) & (sat <= sat_max) & lower
    mid = solid & (v >= v_shadow_dark) & (v < v_min) & (sat <= sat_max) & lower
    reach = trans.copy()
    removed_light = np.zeros_like(reach)
    if flood_stages:
        while True:  # 第 1 段：浅色
            grow = dilate1(reach) & light & ~reach
            if not grow.any():
                break
            reach |= grow
        removed_light = reach & ~trans
        if removed_light.any():
            while True:  # 第 2 段：仅沿已清除区相邻的中灰渐变
                grow = dilate1(reach) & mid & ~reach
                if not grow.any():
                    break
                reach |= grow
    removed = reach & ~trans
    if sweep_islands and (removed.any() or not flood_stages):
        # 第 3 段：小片中灰孤岛补扫（详见 docstring）。
        # 通过筛选的孤岛再沿软边（任意 alpha、略宽的 v/sat 阈值）生长，
        # 把气刷过渡的雾芯一并清掉；生长超过 2*island_max_area 视为连到了本体，放弃该块。
        island = (alpha >= island_alpha_min) & (v >= v_shadow_dark - 0.05) & (v < v_min) & (sat <= sat_max) & lower
        soft = (alpha > 10) & (v >= v_shadow_dark - 0.05) & (sat <= sat_max + 0.06) & lower
        lab = label_components(island)
        sizes = np.bincount(lab.ravel())
        grow_cap = island_max_area * 2
        for lid in range(1, len(sizes)):
            n = int(sizes[lid])
            if n == 0 or n >= island_max_area:
                continue
            m = lab == lid
            ys, xs = np.nonzero(m)
            bw = int(xs.max() - xs.min() + 1)
            bh = int(ys.max() - ys.min() + 1)
            if n / max(1, bw * bh) >= island_max_fill:
                continue
            if v[m].max() >= 0.70:
                continue
            t = m
            for _ in range(island_touch_px):
                t = dilate1(t)
            if not (t & reach).any():
                continue
            grown = m.copy()
            for _ in range(64):
                gr = dilate1(grown) & soft & ~grown
                if not gr.any():
                    break
                grown |= gr
                if int(grown.sum()) > grow_cap:
                    grown = m  # 连到本体了，放弃
                    break
            reach |= grown
        removed = reach & ~trans
    if not removed.any():
        return img
    alpha = alpha.copy()
    alpha[removed] = 0
    if halo:
        near = dilate1(dilate1(reach))
        loose = ((alpha > 10) & (alpha < alpha_min) & (v >= v_shadow_dark - 0.07)
                 & (sat <= sat_max + 0.06) & near)
        alpha[loose] = 0
    if feather:
        bnd = dilate1(removed) & ~removed & (alpha > 0)
        alpha[bnd] = np.round(alpha[bnd] * 0.5).astype(np.uint8)
    a[..., 3] = alpha
    return from_array(a)


def centroid_of(mask: np.ndarray) -> tuple[float, float]:
    ys, xs = np.nonzero(mask)
    if len(xs) == 0:
        return (0.0, 0.0)
    return (float(xs.mean()), float(ys.mean()))


# ---------------------------------------------------------------- 目检拼版
def review_sheet(items: list[tuple[str, Image.Image]], out_path: str,
                 bg_hex: str = "#6fbf44", cell: int = 300, cols: int = 6,
                 label: bool = True, pad: int = 34, transparent_checker: bool = False) -> str:
    """把精灵排成网格、下方标注文件名，供目检。"""
    rows = max(1, -(-len(items) // cols))
    W = cols * (cell + 10) + 10
    H = rows * (cell + pad + 10) + 10
    bg = Image.new("RGB", (W, H), hex_rgb(bg_hex))
    draw = ImageDraw.Draw(bg)
    for i, (name, im) in enumerate(items):
        cx = 10 + (i % cols) * (cell + 10)
        cy = 10 + (i // cols) * (cell + pad + 10)
        if transparent_checker:
            chk = Image.new("RGBA", (cell, cell), (255, 255, 255, 255))
            d2 = ImageDraw.Draw(chk)
            for yy in range(0, cell, 12):
                for xx in range(0, cell, 12):
                    if (xx // 12 + yy // 12) % 2 == 0:
                        d2.rectangle([xx, yy, xx + 11, yy + 11], fill=(205, 205, 205, 255))
            bg.paste(chk.convert("RGB"), (cx, cy))
        im2 = im.copy()
        if max(im2.size) < 100:  # 小精灵放大便于目检（保持像素感）
            f = max(1, 140 // max(im2.size))
            im2 = im2.resize((im2.width * f, im2.height * f), Image.NEAREST)
        im2.thumbnail((cell, cell), Image.NEAREST if im2.width <= 70 else Image.LANCZOS)
        bg.paste(im2, (cx + (cell - im2.width) // 2, cy + (cell - im2.height) // 2), im2)
        if label:
            draw.text((cx + 2, cy + cell + 4), name, fill=(30, 30, 30))
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    bg.save(out_path)
    return out_path


# ---------------------------------------------------------------- 汇报
def human(n: int) -> str:
    if n >= 1024 * 1024:
        return f"{n / 1024 / 1024:.2f} MB"
    if n >= 1024:
        return f"{n / 1024:.1f} KB"
    return f"{n} B"


def print_products(title: str, paths: list[str]) -> None:
    total = 0
    print(f"\n== {title} ==")
    for p in paths:
        n = os.path.getsize(p)
        total += n
        print(f"  {os.path.relpath(p, ROOT):48s} {human(n):>10s}")
    print(f"  小计: {len(paths)} 个文件, {human(total)}")


def save_json(obj, path: str) -> None:
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        json.dump(obj, f, ensure_ascii=False, indent=2)
