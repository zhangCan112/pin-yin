# -*- coding: utf-8 -*-
"""拼音坦克大战 · 图标流水线（TECH_SPEC_B §6.3）。

15 个 64×64 透明 PNG：16×16 像素稿放大 4 倍。深棕描边 + 明快填充，与奶油/棕 UI 协调。
"""
from __future__ import annotations

import os

from PIL import Image, ImageDraw

from _common import ICONS_DIR, REVIEW_DIR, ROOT, ensure_dirs, hex_rgb, print_products, save_png

# 字符调色板
P = {
    ".": None,
    "o": hex_rgb("#4a2e14"),   # 深棕描边 ink
    "d": hex_rgb("#6b4423"),   # 棕
    "m": hex_rgb("#8a5a2b"),   # 中棕
    "c": hex_rgb("#f7e9c8"),   # 奶油
    "w": hex_rgb("#fffaf0"),   # 白
    "y": hex_rgb("#ffc107"),   # 金
    "Y": hex_rgb("#e8890c"),   # 深金
    "r": hex_rgb("#d9453b"),   # 红
    "R": hex_rgb("#a83228"),   # 深红
    "g": hex_rgb("#4caf50"),   # 绿
    "G": hex_rgb("#2e7d32"),   # 深绿
    "b": hex_rgb("#4aa3f0"),   # 蓝
    "e": hex_rgb("#b9b2a6"),   # 灰棕（星暗）
    "t": hex_rgb("#5a8f2e"),   # 坦克绿
    "T": hex_rgb("#3f6b1e"),   # 坦克绿深
    "s": hex_rgb("#9aa1a8"),   # 钢灰
}

ICONS: dict[str, list[str]] = {
    # 喇叭（开）：奶油画身 + 棕色声波
    "speaker_on": [
        "................",
        "..........oo....",
        ".........owo.o..",
        "....ooo..owo..o.",
        "...owwo.owo..o.o",
        "..owwwo.owo.o.o.",
        ".owwwwo.owo.o.o.",
        ".owwwwo.owo.o.o.",
        ".owwwwo.owo.o.o.",
        "..owwwo.owo.o.o.",
        "...owwo.owo..o.o",
        "....ooo..owo..o.",
        ".........owo.o..",
        "..........oo....",
        "................",
        "................",
    ],
    # 喇叭（关）：画身 + 红 X（盖住声波位置）
    "speaker_off": [
        "................",
        "..........oo....",
        ".........owo....",
        "....ooo..owo....",
        "...owwo.owo.r..r",
        "..owwwo.owo..rr.",
        ".owwwwo.owo.rr..",
        ".owwwwo.owo.rr..",
        ".owwwwo.owo..rr.",
        "..owwwo.owo.r..r",
        "...owwo.owo.....",
        "....ooo..owo....",
        ".........owo....",
        "..........oo....",
        "................",
        "................",
    ],
    # 家
    "home": [
        "................",
        ".......oo.......",
        "......oddo......",
        ".....oddddo.....",
        "....oddddddo....",
        "...oddddddddo...",
        "..oodddddddooo..",
        ".oddoddddoddoo..",
        ".oddoddddoddoo..",
        ".oddowccwwoddoo.",
        ".oddo.cc..oddoo.",
        ".oddo.cc..oddoo.",
        ".oooooooooooooo.",
        "................",
        "................",
        "................",
    ],
    # 家长：大人 + 小孩（两个头）
    "parent": [
        "................",
        "....oooo........",
        "...occcco...oo..",
        "...occcco..occo.",
        "...occcco..occo.",
        "....occoc...oo..",
        "...ooddooo.occo.",
        "..occccccc..oo..",
        "..occccccc.occc.",
        "..occccccc.occc.",
        "..occccccc.occc.",
        "..oooooooo.oooo.",
        "................",
        "................",
        "................",
        "................",
    ],
    # 对勾
    "check": [
        "................",
        "................",
        "..........oo....",
        ".........oggo...",
        "........oggoo...",
        ".......oggo.....",
        "......oggo......",
        ".oo..oggo.......",
        ".ogoooggo.......",
        "..ogggggo.......",
        "...ogggo........",
        "....ogo.........",
        ".....o..........",
        "................",
        "................",
        "................",
    ],
    # 叉
    "cross": [
        "................",
        "................",
        ".oo.........oo..",
        ".orro......orro.",
        "..orro....orro..",
        "...orro..orro...",
        "....orroorro....",
        ".....orroo......",
        ".....orroo......",
        "....orroorro....",
        "...orro..orro...",
        "..orro....orro..",
        ".orro......orro.",
        ".oo.........oo..",
        "................",
        "................",
    ],
    # 亮星
    "star_on": [
        "................",
        ".......oo.......",
        "......oyyo......",
        "......oyyo......",
        ".oooooyyyyyooo..",
        ".oyyyyyyyyyyyo..",
        "..oyyyyyyyyyyo..",
        "...oyyyyyyyyo...",
        "....oyyyyyyo....",
        "....oyyyyyyo....",
        "...oyyooyyyo....",
        "...oyo..oyyo....",
        "..oo.....oyo....",
        "........oyo.....",
        ".......oyo......",
        ".......oo.......",
    ],
    # 暗星
    "star_off": [
        "................",
        ".......oo.......",
        "......oeeo......",
        "......oeeo......",
        ".oooooeeeeoooo..",
        ".oeeeeeeeeeeeo..",
        "..oeeeeeeeeeeo..",
        "...oeeeeeeeeo...",
        "....oeeeeeeo....",
        "....oeeeeeeo....",
        "...oeeooeeeo....",
        "...oeo..oeeo....",
        "..oo.....oeo....",
        "........oeo.....",
        ".......oeo......",
        ".......oo.......",
    ],
    # 耳朵
    "ear": [
        "................",
        "....oooooo......",
        "...occccco......",
        "..occddccco.....",
        "..ocdddccco.....",
        ".occdddcccco....",
        ".occdddcccco....",
        ".occcddcccco....",
        ".occcdddccco....",
        ".occccdddccco...",
        "..occcccddcco...",
        "..occcccccco....",
        "...occcccco.....",
        "....occcco......",
        ".....oooo.......",
        "................",
    ],
    # 眼睛
    "eye": [
        "................",
        "................",
        "................",
        "....oooooooo....",
        "..oowwwwwwwwoo..",
        ".owwwwbbbbwwwwwo",
        "owwwwbbbbbbwwwwo",
        "owwwwbbppbbwwwwo",
        "owwwwbbbbbbwwwwo",
        ".owwwwbbbbwwwwwo",
        "..oowwwwwwwwoo..",
        "....oooooooo....",
        "................",
        "................",
        "................",
        "................",
    ],
    # 炮（斜炮管 + 轮子）：程序绘制 + 自动描边
    "cannon": None,  # 见 gen_cannon_grid()
    # 心
    "heart": [
        "................",
        "................",
        "...ooo..ooo.....",
        "..orwroorroo....",
        ".orrwrrrrrrro...",
        ".orrrrrrrrrrro..",
        ".orrrrrrrrrro...",
        ".orrrrrrrrrro...",
        "..orrrrrrrro....",
        "...orrrrrro.....",
        "....orrrro......",
        ".....orro.......",
        "......oo........",
        "................",
        "................",
        "................",
    ],
    # 重播（循环箭头）：金环 + 左下箭头（程序绘制 + 自动描边）
    "replay": None,  # 见 gen_replay()
    # 灯泡
    "bulb": [
        ".......o........",
        "..o...oyo...o...",
        "...oo.oyo.oo....",
        "....ooyyoo......",
        "....oyyyyyo.....",
        "...oyywwyyyo....",
        "...oywwwyyyo....",
        "...oywwwyyyo....",
        "...oyywwyyyo....",
        "....oyyyyyo.....",
        "....oooooo......",
        "....ommmmmo.....",
        "....ommmmmo.....",
        ".....oooooo.....",
        "................",
        "................",
    ],
    # 返回箭头
    "arrow_back": [
        "................",
        "................",
        "................",
        "....oo..........",
        "...occo.........",
        "..occco.........",
        ".occccooooooooo.",
        "occccccccccccco.",
        "occccccccccccco.",
        ".occccooooooooo.",
        "..occco.........",
        "...occo.........",
        "....oo..........",
        "................",
        "................",
        "................",
    ],
}


def gen_replay_grid() -> list[str]:
    """重播图标：细圆环 + 分离的大箭头（↻），64px 超采样后降采样。"""
    import numpy as np

    S = 64
    yy, xx = np.mgrid[0:S, 0:S].astype(float)
    cx = cy = S / 2
    d = np.sqrt((xx - cx) ** 2 + (yy - cy) ** 2)
    ang = np.degrees(np.arctan2(-(yy - cy), xx - cx))
    # 细环：半径 21、线宽 7，缺口在右上（-30°..40°）
    ring = (np.abs(d - 21) <= 3.5) & ((ang <= -30) | (ang >= 40))
    # 大箭头：放在缺口下端（-32°处），沿顺时针切线指向下，与环端留 5px 间隙
    th = np.radians(-32)
    bx0 = cx + 21 * np.cos(th)
    by0 = cy - 21 * np.sin(th)
    tx, ty = np.sin(th), np.cos(th)          # 切线（顺时针向下）
    nx, ny = np.cos(th), -np.sin(th)         # 外法向
    startx = bx0 + tx * 5 - nx * 0           # 稍微离开环端
    starty = by0 + ty * 5
    tip = (startx + tx * 18, starty + ty * 18)
    b1 = (startx + nx * 10, starty + ny * 10)
    b2 = (startx - nx * 10, starty - ny * 10)

    def in_tri(P, A, B, C):
        d1 = (P[0] - B[0]) * (A[1] - B[1]) - (A[0] - B[0]) * (P[1] - B[1])
        d2 = (P[0] - C[0]) * (B[1] - C[1]) - (B[0] - C[0]) * (P[1] - C[1])
        d3 = (P[0] - A[0]) * (C[1] - A[1]) - (C[0] - A[0]) * (P[1] - A[1])
        neg = (d1 < 0) | (d2 < 0) | (d3 < 0)
        pos = (d1 > 0) | (d2 > 0) | (d3 > 0)
        return ~(neg & pos)

    head = in_tri((xx, yy), tip, b1, b2)
    mask = ring | head
    m16 = mask.reshape(16, 4, 16, 4).mean(axis=(1, 3)) >= 0.30
    g = np.full((16, 16), ".", dtype="U1")
    g[m16] = "y"
    fg = g != "."
    grow = np.zeros_like(fg)
    for dy2 in (-1, 0, 1):
        for dx2 in (-1, 0, 1):
            if dy2 == 0 and dx2 == 0:
                continue
            grow |= np.roll(np.roll(fg, dy2, axis=0), dx2, axis=1)
    g[grow & ~fg] = "o"
    return ["".join(str(c) for c in row) for row in g]
    # 自动描边：前景的透明邻居涂 ink
    fg = g != "."
    grow = np.zeros_like(fg)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dy == 0 and dx == 0:
                continue
            sh = np.roll(np.roll(fg, dy, axis=0), dx, axis=1)
            grow |= sh
    border = grow & ~fg
    g[border] = "o"
    return ["".join(str(c) for c in row) for row in g]


def _outline_grid(g) -> None:
    """前景的透明邻居涂 ink（不回绕边界）。"""
    import numpy as np

    fg = g != "."
    h, w = fg.shape
    grow = np.zeros_like(fg)
    for dy in (-1, 0, 1):
        for dx in (-1, 0, 1):
            if dy == 0 and dx == 0:
                continue
            shifted = np.zeros_like(fg)
            ys0, ys1 = max(dy, 0), h + min(dy, 0)
            xs0, xs1 = max(dx, 0), w + min(dx, 0)
            shifted[ys0 - dy:ys1 - dy, xs0 - dx:xs1 - dx] = fg[ys0:ys1, xs0:xs1]
            grow |= shifted
    g[grow & ~fg] = "o"


def gen_cannon_grid() -> list[str]:
    """炮图标：右斜上炮管（管口有钢环）+ 左下轮子，自动描边。"""
    import numpy as np

    g = np.full((16, 16), ".", dtype="U1")
    yy, xx = np.mgrid[0:16, 0:16].astype(float)

    # 炮管：从 (4.5,12.5) 指向 (13.5,3.0) 的粗斜线
    ax, ay, bx, by = 4.0, 12.0, 13.5, 3.0
    vx, vy = bx - ax, by - ay
    L2 = vx * vx + vy * vy
    t = ((xx - ax) * vx + (yy - ay) * vy) / L2
    t = np.clip(t, 0, 1)
    px_, py_ = ax + t * vx, ay + t * vy
    dist = np.sqrt((xx - px_) ** 2 + (yy - py_) ** 2)
    barrel = dist <= 1.7
    g[barrel] = "t"
    g[barrel & (t > 0.55) & (t <= 0.72)] = "T"   # 管箍
    g[barrel & (t > 0.88)] = "s"                 # 管口钢环
    # 轮子：圆心 (5.0,11.5) 半径 3.4
    dw = np.sqrt((xx - 5.0) ** 2 + (yy - 11.0) ** 2)
    wheel = dw <= 3.4
    g[wheel & (dw > 1.6)] = "d"
    g[wheel & (dw <= 1.6)] = "m"
    g[barrel & wheel] = "o"                      # 交叠处描边分隔
    _outline_grid(g)
    return ["".join(str(c) for c in row) for row in g]


def render(art: list[str]) -> Image.Image:
    widths = {len(r) for r in art}
    assert widths == {16}, f"icon rows must be 16 wide, got {widths}"
    assert len(art) == 16, "icon must be 16 tall"
    px = Image.new("RGBA", (64, 64), (0, 0, 0, 0))
    d = ImageDraw.Draw(px)
    for y, row in enumerate(art):
        for x, ch in enumerate(row):
            col = P.get(ch)
            if col is not None:
                d.rectangle([x * 4, y * 4, x * 4 + 3, y * 4 + 3], fill=col)
    return px


def run() -> None:
    ensure_dirs()
    products = []
    items = []
    for name, art in ICONS.items():
        if art is None:
            rows = gen_replay_grid() if name == "replay" else gen_cannon_grid()
        else:
            rows = art
        img = render(rows)
        p = os.path.join(ICONS_DIR, f"{name}.png")
        save_png(img, p)
        products.append(p)
        items.append((name, img))
        print(f"  {name:12s} 64x64")
    # 目检：泥土棕底、4 倍（64→256 显示）
    from _common import review_sheet
    out = review_sheet(items, os.path.join(REVIEW_DIR, "icons.png"),
                       bg_hex="#8a5a2b", cell=256, cols=5, pad=36)
    print(f"  目检拼版 -> {os.path.relpath(out, ROOT)}")
    print_products("图标 assets/ui/icons/", products)


if __name__ == "__main__":
    run()
