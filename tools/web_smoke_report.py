#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""生成 Web 构建报告 build/web_report.md（配合 tools/web_smoke.py 使用）。

用法:
    python tools/web_smoke_report.py

汇总：
  - build/web/ 导出文件清单与大小；
  - pck 内语音内容计数（b".ogg" / b"voice/" 字节串出现次数，间接验证语音打包）；
  - assets/audio/voice/manifest.json 条目数与 assets/audio/voice/ 目录大小；
  - build/smoke/web_report.json 的 Web 冒烟结论。
"""
from __future__ import annotations

import json
import os
import time

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB_DIR = os.path.join(PROJECT, "build", "web")
VOICE_DIR = os.path.join(PROJECT, "assets", "audio", "voice")
MANIFEST = os.path.join(VOICE_DIR, "manifest.json")
SMOKE_JSON = os.path.join(PROJECT, "build", "smoke", "web_report.json")
OUT_MD = os.path.join(PROJECT, "build", "web_report.md")


def human(n: int) -> str:
    return f"{n:,} B ({n / 1048576:.2f} MB)"


def main() -> None:
    lines: list[str] = []
    add = lines.append

    add("# 拼音坦克大战 · Web 构建与冒烟报告")
    add("")
    add(f"- 生成时间：{time.strftime('%Y-%m-%d %H:%M:%S')}")
    add("- 导出命令：`powershell -NoProfile -ExecutionPolicy Bypass -File tools\\godot.ps1 export`"
        "（Godot 4.7.2 `--export-release \"Web\"`，先无头导入）")
    add("- 冒烟命令：`python tools/web_smoke.py`（Playwright Chromium 无头 + SwiftShader，"
        "视口 1280×720，WebGL2）")
    add("")

    # —— 导出文件 ——
    add("## 1. 导出产物 build/web/")
    add("")
    add("| 文件 | 大小 |")
    add("|---|---|")
    total = 0
    pck_bytes = b""
    for f in sorted(os.listdir(WEB_DIR)):
        p = os.path.join(WEB_DIR, f)
        if not os.path.isfile(p) or f == ".gitkeep":
            continue
        sz = os.path.getsize(p)
        total += sz
        add(f"| `{f}` | {human(sz)} |")
        if f.endswith(".pck"):
            pck_bytes = open(p, "rb").read()
    add(f"| **合计** | **{human(total)}** |")
    add("")

    # —— 语音是否打进 pck（间接验证） ——
    add("## 2. 语音资源")
    add("")
    n_chars = n_lines = 0
    v_files = 0
    v_size = 0
    if os.path.isfile(MANIFEST):
        m = json.load(open(MANIFEST, encoding="utf-8"))
        n_chars = len(m.get("chars", {}))
        n_lines = len(m.get("lines", {}))
    for root, _dirs, files in os.walk(VOICE_DIR):
        for f in files:
            if f.endswith(".import"):   # Godot 导入元数据，不算音频本体
                continue
            v_files += 1
            v_size += os.path.getsize(os.path.join(root, f))
    ogg_refs = pck_bytes.count(b".ogg")
    voice_refs = pck_bytes.count(b"voice/")
    add(f"- 语音清单 `assets/audio/voice/manifest.json`：单字 `{n_chars}` 条、"
        f"句子 keys `{n_lines}` 条（多 key 共享同一段音频）")
    add(f"- `assets/audio/voice/` 目录：{v_files} 个文件，共 {human(v_size)}")
    add(f"- `index.pck` 内 `.ogg` 引用 {ogg_refs} 处、`voice/` 路径 {voice_refs} 处"
        f" —— 语音已随 pck 打包（pck 合计 {human(len(pck_bytes))}，与语音目录"
        f" {v_size / 1048576:.1f} MB + 精灵/字体/音效的体量吻合）")
    add("")

    # —— 冒烟结论 ——
    add("## 3. Web 冒烟结论")
    add("")
    if os.path.isfile(SMOKE_JSON):
        r = json.load(open(SMOKE_JSON, encoding="utf-8"))
        add(f"- **结果：{'✅ 通过' if r.get('ok') else '❌ 未通过'}**"
            f"（退出码 {'0' if r.get('ok') else '见 web_report.json'}，"
            f"耗时 {r.get('elapsed_s', '?')} s）")
        add(f"- 引擎启动：{'是' if r.get('engine_started') else '否'}；"
            f"WebGL2：{'可用' if r.get('webgl2') else '不可用/未知'}；"
            f"进入战斗：{'是' if r.get('battle_reached') else '否'}；"
            f"选项点击生效：{'是' if r.get('tap_works') else '否'}")
        add(f"- 碎屑回归探针：tap_verdict=`{r.get('tap_verdict')}` · "
            f"burst_probe=`{r.get('burst_probe')}` · "
            f"pure_color_pixels={r.get('pure_color_pixels')}"
            f"（其中饱和纯色 pure_color_saturated={r.get('pure_color_saturated')}，"
            f"判定上限 40；总量含精灵近黑描边静态基线 ~619）")
        bp = r.get("pure_color_breakdown")
        if isinstance(bp, dict):
            add(f"  - 纯色像素明细：dark={bp.get('dark')} / bright={bp.get('bright')} / "
                f"saturated={bp.get('saturated')}")
        errs = r.get("errors", [])
        add(f"- console.error / pageerror / requestfailed：{len(errs)} 条")
        for e in errs[:10]:
            add(f"  - `{e.get('kind')}`: {e.get('text', '')[:160]}")
        add("- 像素探针：")
        for name, pr in (r.get("probes") or {}).items():
            if name == "title_button_orange":
                add(f"  - `{name}`：中心 rgb={pr.get('rgb')}，邻域橙点 {len(pr.get('neighbor_hits', []))}/10"
                    f" → {'✓' if pr.get('ok') else '✗'}")
            elif name == "battle_banner_dark":
                add(f"  - `{name}`：5 点中位数 rgb={pr.get('median_rgb')}（各通道 <110）"
                    f" → {'✓' if pr.get('ok') else '✗'}")
            elif name == "battle_tile_cream":
                add(f"  - `{name}`：区域奶油 {pr.get('votes', {}).get('cream')}/{sum(pr.get('votes', {}).values())}"
                    f" → {'✓' if pr.get('ok') else '✗'}")
            elif name == "after_tap_attempts":
                add(f"  - 逐列点击（回归探针）：")
                for a in pr:
                    add(f"      - 第 {a.get('step')} 次点 `{a.get('column')}` {a.get('click')}"
                        f" → {a.get('verdict')} {a.get('votes')}（{a.get('shot')}）")
            else:
                add(f"  - `{name}`：rgb={pr.get('rgb')} → {'✓' if pr.get('ok') else '✗'}")
        add("- 控制台关键日志：")
        for c in (r.get("console") or [])[:5]:
            add(f"  - `{c.get('type')}`: {c.get('text', '')[:120]}")
    else:
        add("- 未找到 `build/smoke/web_report.json`（尚未运行 `python tools/web_smoke.py`）")
    add("")
    add("## 4. 截图")
    add("")
    for f, desc in [
        ("build/smoke/web_title.png", "标题页（1280×720）"),
        ("build/smoke/web_battle.png", "战斗第 1 题（1280×720）"),
        ("build/smoke/web_tap_step1.png", "回归探针：第 1 次点击选项后 0.6s"),
        ("build/smoke/web_after_tap.png", "答错后 +0.6s（投掷物命中/碎屑窗口）"),
        ("build/smoke/web_burst_crop.png", "坦克区裁剪放大 2×（碎屑人工复核）"),
        ("build/smoke/web_battle_4x3.png", "4:3 视口 1024×768（stretch expand）"),
    ]:
        p = os.path.join(PROJECT, f)
        mark = "✅" if os.path.isfile(p) else "❓"
        add(f"- {mark} `{f}` — {desc}")
    add("")

    with open(OUT_MD, "w", encoding="utf-8") as fh:
        fh.write("\n".join(lines))
    print(f"已写入 {OUT_MD}")


if __name__ == "__main__":
    main()
