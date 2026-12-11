# -*- coding: utf-8 -*-
"""拼音坦克大战 · 字体流水线（TECH_SPEC_B §6.4）。

ui_bold.ttf ← msyhbd.ttc(0)；kai.ttf ← simkai.ttf；title.ttf ← STHUPO.TTF。
子集字符集：扫描 data/*.json + scripts/**/*.gd 的 CJK ∪ 题库汉字 ∪ 常用标点
∪ ASCII ∪ 拼音带调字母与调号 ∪ ①-⑤（若字体有）。可重复执行。
"""
from __future__ import annotations

import glob
import json
import os
import sys

from fontTools import subset
from fontTools.ttLib import TTFont
from PIL import Image, ImageDraw, ImageFont

from _common import (FONTS_DIR, REVIEW_DIR, ROOT, ensure_dirs, print_products)

PINYIN_LETTERS = "āáǎàēéěèīíǐìōóǒòūúǔùǖǘǚǜü"
TONE_MARKS = "ˉˊˇˋ"
PUNCT = "，。！？、：；「」（）《》…—·"
CIRCLED = "①②③④⑤"


def cjk_chars(s: str) -> set:
    out = set()
    for ch in s:
        cp = ord(ch)
        if 0x3400 <= cp <= 0x9FFF or 0xFF00 <= cp <= 0xFFEF or 0x3000 <= cp <= 0x303F:
            out.add(ch)
    return out


def visible_text_of_gd(text: str) -> str:
    """去掉 .gd 源码里的注释，返回"会显示"的文本。

    与 tests/test_assets.gd 的 `_strip_gd_comments` 保持一致：从第一个不在
    字符串字面量里的 # 起截断——该 # 之前出现的双引号数量为偶数才算字符串外；
    为奇数说明 # 在字符串里，尝试下一个 #；没有可用的 # 就保留整行。
    字符串字面量（如 hint_builder.gd 的语音替换表）不受影响，仍会被统计。
    """
    out = []
    for line in text.splitlines():
        cut = len(line)
        pos = 0
        while True:
            i = line.find("#", pos)
            if i < 0:
                break  # 没有可用的 #，保留整行
            if line[:i].count('"') % 2 == 0:
                cut = i  # # 在字符串外 → 注释起点
                break
            pos = i + 1  # # 在字符串里 → 尝试下一个
        out.append(line[:cut])
    return "\n".join(out)


def collect_text() -> str:
    chars: set = set()
    # 扫描工程数据与脚本（.gd 先去注释：注释里的字不会显示，不进字体子集）
    for pattern in ("data/*.json", "scripts/**/*.gd", "tests/**/*.gd", "scenes/*.tscn"):
        for p in glob.glob(os.path.join(ROOT, pattern), recursive=True):
            try:
                with open(p, encoding="utf-8") as f:
                    raw = f.read()
            except OSError:
                pass
            else:
                if p.endswith(".gd"):
                    raw = visible_text_of_gd(raw)
                chars |= cjk_chars(raw)
    # 题库全部汉字（char/word 等字段的原始文本已包含在上面，这里再显式加一遍保险）
    bank = os.path.join(ROOT, "data", "characters.json")
    if os.path.exists(bank):
        with open(bank, encoding="utf-8") as f:
            chars |= cjk_chars(f.read())
    chars |= set(PUNCT)
    chars |= set(PINYIN_LETTERS)
    chars |= set(TONE_MARKS)
    chars |= {chr(c) for c in range(0x20, 0x7F)}          # 可打印 ASCII
    chars.add(" ")
    return "".join(sorted(chars))


def subset_font(src: str, font_number: int, text: str, out_path: str) -> int:
    opts = subset.Options()
    opts.layout_features = ["*"]
    opts.name_IDs = ["*"]
    opts.notdef_outline = True
    opts.recommended_glyphs = True
    opts.hinting = True
    font = TTFont(src, fontNumber=font_number, lazy=True)
    ss = subset.Subsetter(options=opts)
    ss.populate(text=text)
    ss.subset(font)
    os.makedirs(os.path.dirname(out_path), exist_ok=True)
    font.save(out_path)
    return os.path.getsize(out_path)


def has_glyphs(path: str, chars: str) -> list:
    cmap = TTFont(path, lazy=True).getBestCmap()
    return [ch for ch in chars if ord(ch) not in cmap]


def run() -> None:
    ensure_dirs()
    text = collect_text()
    n_cjk = sum(1 for ch in text if ord(ch) > 0x2E7F)
    print(f"  子集字符总数 {len(text)}（其中 CJK/全角 {n_cjk}）")

    sources = [
        ("ui_bold.ttf", os.path.join(r"C:\Windows\Fonts", "msyhbd.ttc"), 0, "ui"),
        ("kai.ttf", os.path.join(r"C:\Windows\Fonts", "simkai.ttf"), 0, "kai"),
        ("title.ttf", os.path.join(r"C:\Windows\Fonts", "STHUPO.TTF"), 0, "title"),
    ]
    products = []
    sizes = {}
    for name, src, fno, _prefix in sources:
        out = os.path.join(FONTS_DIR, name)
        sizes[name] = subset_font(src, fno, text, out)
        products.append(out)
        print(f"  {name:12s} {sizes[name] / 1024:.0f} KB")

    # ---- coverage.json：界面/数据需要、但源字体本身就没有的字形清单（开发期测试用） ----
    coverage = {}
    for name, src, fno, prefix in sources:
        cmap = TTFont(src, fontNumber=fno, lazy=True).getBestCmap()
        missing = sorted((ch for ch in text if ord(ch) not in cmap), key=ord)
        coverage[f"{prefix}_missing"] = "".join(missing)
    with open(os.path.join(FONTS_DIR, "coverage.json"), "w", encoding="utf-8") as f:
        json.dump(coverage, f, ensure_ascii=False, indent=1)
    products.append(os.path.join(FONTS_DIR, "coverage.json"))
    for key, val in coverage.items():
        show = val if len(val) <= 20 else val[:20] + f"…（共 {len(val)}）"
        print(f"  {key}: {'（空）' if not val else show}")
    assert not coverage["ui_missing"] and not coverage["kai_missing"], \
        "ui/kai 源字体缺字：请更换源字体或改写文案"

    # ---- 自检 ----
    with open(os.path.join(ROOT, "data", "characters.json"), encoding="utf-8") as f:
        bank = json.load(f)
    hanzi = "".join(item["char"] for item in bank)
    assert len(hanzi) == 235, f"题库字数应为 235，实际 {len(hanzi)}"

    missing = {}
    missing["kai.ttf 题库汉字"] = has_glyphs(os.path.join(FONTS_DIR, "kai.ttf"), hanzi)
    missing["title.ttf 题库汉字"] = has_glyphs(os.path.join(FONTS_DIR, "title.ttf"), hanzi)
    ui_need = PINYIN_LETTERS + TONE_MARKS + "".join(chr(c) for c in range(0x20, 0x7F))
    missing["ui_bold.ttf 拼音/ASCII"] = has_glyphs(os.path.join(FONTS_DIR, "ui_bold.ttf"), ui_need)
    ok = True
    for k, v in missing.items():
        if v:
            ok = False
            print(f"  [缺字] {k}: {''.join(v)}")
    assert ok, "字体自检未通过：存在缺字"

    total = sum(sizes.values())
    print(f"  三套字体合计 {total / 1024:.0f} KB（目标 < 1536 KB）")
    assert total < 1536 * 1024, "字体合计超出 1.5MB"

    # ---- 样张 ----
    samples = [
        ("ui_bold.ttf", 44, "b d p q ǎ ā á à ǖ ǘ ǚ ǜ ü"),
        ("ui_bold.ttf", 44, "guā jiā shuǐ nǚ lǜ shī sī"),
        ("kai.ttf", 52, "马 诗 去 女 亮"),
        ("title.ttf", 56, "拼音坦克大战 开始战斗 攻击"),
        ("title.ttf", 44, "选声母 选韵母 选声调 标调 家长报告"),
        ("kai.ttf", 40, "胜利！再来一局，今日目标完成。"),
    ]
    # ①-⑤ 只在字体确实有字形时才放进样张/子集检查（规格：若字体有）
    for name in {s[0] for s in samples}:
        cmap = TTFont(os.path.join(FONTS_DIR, name), lazy=True).getBestCmap()
        circled = "".join(ch for ch in CIRCLED if ord(ch) in cmap)
        if circled:
            samples.append((name, 36, circled))
    sheet = Image.new("RGB", (1200, 120 * len(samples) + 40), "#f7e9c8")
    d = ImageDraw.Draw(sheet)
    y = 20
    for name, size, line in samples:
        fnt = ImageFont.truetype(os.path.join(FONTS_DIR, name), size)
        d.text((30, y), line, font=fnt, fill="#4a2e14")
        d.text((900, y + 10), name, fill="#8a5a2b")
        y += 120
    out_path = os.path.join(REVIEW_DIR, "fonts.png")
    sheet.save(out_path)
    print(f"  目检样张 -> {os.path.relpath(out_path, ROOT)}")
    print_products("字体 assets/fonts/", products)


if __name__ == "__main__":
    run()
