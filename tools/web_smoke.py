#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Web 冒烟测试（TECH_SPEC_B §7.3）· 可重复执行的工具。

用法:
    python tools/web_smoke.py [--port 8765] [--timeout 180] [--headed] [--skip-export]

流程:
  1. 除非 --skip-export，先跑 `powershell tools\\godot.ps1 export`（失败 → 退出码 2）。
  2. 用 http.server 在后台线程服务 build/web/。
  3. Playwright(Chromium) 无头 + SwiftShader 软渲染，视口 1280×720 打开页面。
  4. 收集 console 全部消息 / pageerror / requestfailed。
  5. 等控制台出现 `Godot Engine v`（引擎启动，上限 --timeout 秒），再等 20s 让标题页稳定。
  6. 截图 web_title.png + 像素探针（橙色开始按钮 / 天空蓝）。
  7. 真实点击 (640,313) 开始战斗，约 10s 后截图 web_battle.png + 探针（深棕反馈条 / 奶油瓦片）。
  8. 回归探针（敌人反击碎屑，防 CPUParticles2D 颜色在 WebGL 下错乱回归）：
     逐列真实点击第一个选项瓦片（列1 (91,536) → 列2 (437,536) → 列3 (742,536)，激活列按像素
     亮度自动检测，兼容三拼"列 2 要点两次"与整体认读跳过静态卡列）；每次 +0.6s 截
     web_tap_stepN.png 并区域投票判色。一旦出现红色（答错）即停：
       - 再等 0.6s（投掷物飞行 0.3s 命中、碎屑生命 0.9s）截 web_after_tap.png；
       - 统计舞台区 (y<390) 的纯色像素（每通道 ≤8 或 ≥247 且三通道不全相等）：
         修复前总量 ~2600（其中饱和纯色碎屑 ~2000，精灵近黑描边为静态基线 ~619，
         见攻击前帧 web_battle.png 同样含 619）；判 pass/fail 看**饱和纯色**子项 < 40，
         总量与明细一并写入报告供对照；
       - 裁坦克附近 (100,150)-(520,330) 放大 2 倍存 web_burst_crop.png 供人工复核。
     若三列全绿（未出现红）→ tap_verdict="all_green"，跳过碎屑探针（如实说明）。
  9. 视口改 1024×768 截 web_battle_4x3.png。
 10. 写 build/smoke/web_report.json，打印 `WEB SMOKE OK` 或 `WEB SMOKE FAIL: <原因>`。

退出码: 0 = 通过; 1 = 冒烟失败; 2 = 导出/环境失败或 WebGL2 不可用。

坐标依据（TECH_SPEC_B §5.1/§5.2，1280×720 设计分辨率）:
  - 开始按钮 400×92 居中 y=270 → 面中心 (640,313)；该点可能落在文字描边上，
    因此额外在按钮矩形内取邻域采样（任意 ≥5 点为橙即算按钮在位）。
  - 反馈条 (24, 390+8, 1232, 50) → 深棕探针 (640,423)。
  - 四列 y=456+36 起，瓦片 142×70 → 第一个瓦片中心 (91,536)。
"""
from __future__ import annotations

import argparse
import functools
import json
import os
import re
import subprocess
import sys
import threading
import time
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from http import HTTPStatus

from PIL import Image

PROJECT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
WEB_DIR = os.path.join(PROJECT, "build", "web")
SMOKE_DIR = os.path.join(PROJECT, "build", "smoke")
REPORT_JSON = os.path.join(SMOKE_DIR, "web_report.json")

# —— 设计分辨率下的探针点与参考色 ——
PT_TITLE_BTN = (640, 313)          # 开始战斗按钮面中心（可能命中文字描边，见邻域采样）
TITLE_BTN_NEIGHBORS = [           # 按钮矩形 (440..840, 273..358) 内的采样点
    (640, 285), (640, 345), (560, 285), (720, 285),
    (560, 345), (720, 345), (460, 313), (820, 313),
    (500, 290), (780, 340),
]
PT_SKY = (640, 6)                 # 标题页顶部天空
PT_BANNER = (640, 423)            # 战斗页反馈条
BANNER_SAMPLES = [(640, 423), (600, 423), (680, 423), (640, 410), (640, 436)]

# 选项瓦片列（实测 interiors：col1 x20..154 / col2 x336..470 / col3 x652..786，row1 y495..565）。
# 点击用任务给定的瓦片中心（均落在瓦片内部），投票框取对应瓦片内部。
TAP_COLUMNS = [
    {"name": "col1", "click": (91, 536), "box": (24, 498, 150, 562)},
    {"name": "col2", "click": (437, 536), "box": (340, 498, 466, 562)},
    {"name": "col3", "click": (742, 536), "box": (656, 498, 782, 562)},
]
DIM_CREAM = (171, 140, 101)       # 未激活列瓦片实测色（cream 经列透明度衰减后与泥土混色）
STAGE_Y_MAX = 390                 # 舞台 / 答题面板分界（碎屑探针只统计 y<390）
PURE_PIX_LIMIT = 40               # 纯色碎屑像素上限（修复前 ~2000，修复后应 <40）
BURST_CROP = (100, 150, 520, 330)  # 坦克附近裁剪区（碎屑人工复核，放大 2 倍）

ORANGE = (245, 166, 35)           # #f5a623
CREAM = (247, 233, 200)           # #f7e9c8（B=200，判奶油用 ±25 容差而非 >200）
COLOR_TOL = 25

ENGINE_BANNER = "Godot Engine v"
MAX_CONSOLE_KEEP = 600            # 报告里最多保留多少条 console 消息
MAX_TEXT_LEN = 400                # 单条文本截断长度


def log(msg: str) -> None:
    print(f"[web-smoke {time.strftime('%H:%M:%S')}] {msg}", flush=True)


def clamp_text(s: str, n: int = MAX_TEXT_LEN) -> str:
    s = str(s).replace("\n", " ⏎ ")
    return s if len(s) <= n else s[: n - 1] + "…"


# ---------------------------------------------------------------------------
# 步骤 1：导出
# ---------------------------------------------------------------------------

def run_export() -> bool:
    cmd = [
        "powershell", "-NoProfile", "-ExecutionPolicy", "Bypass",
        "-File", os.path.join(PROJECT, "tools", "godot.ps1"), "export",
    ]
    log("开始导出: " + " ".join(cmd))
    t0 = time.time()
    proc = subprocess.run(cmd, cwd=PROJECT, capture_output=True, text=True,
                          encoding="utf-8", errors="replace")
    out = ((proc.stdout or "") + (proc.stderr or "")).strip()
    lines = out.splitlines() if out else []
    for ln in lines[-30:]:
        print("  export| " + ln, flush=True)
    log(f"导出结束 退出码={proc.returncode} 用时={time.time() - t0:.0f}s")
    return proc.returncode == 0


# ---------------------------------------------------------------------------
# 步骤 2：HTTP 服务
# ---------------------------------------------------------------------------

class _QuietHandler(SimpleHTTPRequestHandler):
    def log_message(self, fmt, *args):  # 静默访问日志
        pass

    def do_POST(self):
        # 网页 shell 的诊断日志回传（POST /client-log）：冒烟只关心页面行为，收到即丢弃
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        if length > 0:
            self.rfile.read(length)
        self.send_response(HTTPStatus.NO_CONTENT)
        self.end_headers()


def start_server(port: int):
    handler = functools.partial(_QuietHandler, directory=WEB_DIR)
    try:
        srv = ThreadingHTTPServer(("127.0.0.1", port), handler)
    except OSError as exc:
        log(f"端口 {port} 被占用（{exc}），改用随机空闲端口")
        srv = ThreadingHTTPServer(("127.0.0.1", 0), handler)
    thread = threading.Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.2}, daemon=True)
    thread.start()
    return srv, srv.server_address[1]


# ---------------------------------------------------------------------------
# 像素探针
# ---------------------------------------------------------------------------

def load_rgb(path: str) -> Image.Image:
    with Image.open(path) as im:
        return im.convert("RGB")


def near(c, ref, tol: int = COLOR_TOL) -> bool:
    return all(abs(a - b) <= tol for a, b in zip(c, ref))


def probe_title(im: Image.Image, rec: dict) -> bool:
    rgb0 = im.getpixel(PT_TITLE_BTN)
    ok0 = near(rgb0, ORANGE)
    hits = [(x, y) for x, y in TITLE_BTN_NEIGHBORS if near(im.getpixel((x, y)), ORANGE)]
    ok = ok0 or len(hits) >= 5
    why = "按钮面应为橙色 #f5a623±25"
    rec["title_button_orange"] = {
        "x": PT_TITLE_BTN[0], "y": PT_TITLE_BTN[1], "rgb": list(rgb0),
        "ok": ok, "why": why,
        "center_hit": ok0,
        "neighbor_hits": [f"({x},{y})" for x, y in hits],
        "note": "中心点可能落在『开始战斗』文字描边上，故在按钮矩形内取 10 点邻域采样，≥5 点橙色即通过",
    }
    log(f"探针 title_button_orange 中心rgb={rgb0} 邻域橙点={len(hits)}/10 {'✓' if ok else '✗'}")

    sky = im.getpixel(PT_SKY)
    ok_sky = sky[2] >= 200 and sky[2] - sky[0] >= 60 and sky[1] >= 120
    rec["title_sky"] = {"x": PT_SKY[0], "y": PT_SKY[1], "rgb": list(sky), "ok": bool(ok_sky),
                        "why": "顶部应为天空蓝(#4aa3f0 系：B 高且 B≫R)"}
    log(f"探针 title_sky rgb={sky} {'✓' if ok_sky else '✗'}")
    return ok and ok_sky


def probe_battle(im: Image.Image, rec: dict) -> bool:
    # 反馈条：5 点中位数（避开可能的提示文字，取代表色）
    pts = [im.getpixel(p) for p in BANNER_SAMPLES]
    med = tuple(sorted(ch[i] for ch in pts)[2] for i in range(3))
    ok_ban = all(v < 110 for v in med)
    rec["battle_banner_dark"] = {"samples": [list(p) for p in pts], "median_rgb": list(med),
                                 "ok": bool(ok_ban), "why": "反馈条应为深棕（中位数各通道 <110）"}
    log(f"探针 battle_banner_dark median={med} {'✓' if ok_ban else '✗ ' + str(pts)}")

    # 第一个瓦片：区域投票（避开单像素命中字母描边的误判）
    votes = region_votes(im, TAP_COLUMNS[0]["box"])
    total = sum(votes.values())
    ok_tile = votes["cream"] >= total * 0.6
    rec["battle_tile_cream"] = {"region": list(TAP_COLUMNS[0]["box"]), "votes": votes,
                                "ok": bool(ok_tile),
                                "why": "第一个瓦片应为奶油色 #f7e9c8±25（区域 ≥60% 命中）"}
    log(f"探针 battle_tile_cream 奶油 {votes['cream']}/{total} {'✓' if ok_tile else '✗'}")
    return ok_ban and ok_tile


def classify_tap_pixel(rgb) -> str:
    """单像素归类。阈值依据（见 option_group.gd set_mark：cream.lerp(red/green, 0.38)）：
      奶油 (247,233,200)；答错 ≈(236,171,146)（R-G=65, R-B=90）；
      答对 ≈(182,211,154)（G-B=57）；答对后列变暗(modulate a=0.70)再与泥土混色
      ≈(165,175,120)（G-B 仍 ≈53，但 R-G 被棕土抬高）。因此绿色用 G-B 判，红色用 R-G/R-B 判。"""
    r, g, b = rgb
    if near(rgb, CREAM):
        return "cream"
    if g - b >= 40 and g >= r - 5:
        return "green"
    if r - g >= 40 and r - b >= 60:
        return "red"
    return "other"


def region_votes(im: Image.Image, box: tuple) -> dict:
    """对区域逐像素归类投票，避开单像素命中字母描边/图标的误判。"""
    votes = {"green": 0, "red": 0, "cream": 0, "other": 0}
    x0, y0, x1, y1 = box
    for y in range(y0 + 5, y1 - 3, 6):
        for x in range(x0 + 8, x1 - 4, 8):
            votes[classify_tap_pixel(im.getpixel((x, y)))] += 1
    return votes


def decide_votes(votes: dict) -> str:
    total = sum(votes.values())
    if votes["green"] >= 10 and votes["green"] > votes["red"]:
        return "green"          # 答对（可能伴随当前列 modulate 0.70 的混色变暗）
    if votes["red"] >= 10 and votes["red"] > votes["green"]:
        return "red"            # 答错
    if votes["cream"] >= total * 0.6:
        return "unchanged"      # 点击未生效（禁用/静态卡/未激活列）
    return "other"


def detect_active_column(im: Image.Image):
    """返回当前激活列下标（0..2 = 列1..列3），找不到返回 None。

    激活列瓦片为全亮奶油 (247,233,200)；未激活列因列透明度衰减呈 (171,140,101)（实测）。
    已标绿/红的瓦片区不算激活（避免重复点击已答过的瓦片）。"""
    for idx, col in enumerate(TAP_COLUMNS):
        votes = {"active": 0, "dim": 0, "mark": 0}
        n = 0
        x0, y0, x1, y1 = col["box"]
        for y in range(y0, y1, 6):
            for x in range(x0, x1, 8):
                c = im.getpixel((x, y))
                n += 1
                if near(c, CREAM, 20):
                    votes["active"] += 1
                elif near(c, DIM_CREAM, 16):
                    votes["dim"] += 1
                if classify_tap_pixel(c) in ("green", "red"):
                    votes["mark"] += 1
        if votes["active"] >= n * 0.35 and votes["mark"] <= n * 0.15:
            return idx
    return None


def count_pure_pixels(im: Image.Image):
    """统计舞台区 (y<390) 的纯色像素：每通道 ≤8 或 ≥247 且三通道不全相等
    （排除纯白/纯黑/纯灰）。返回 (总数, 明细, 前 20 个坐标样本)。"""
    stage = im.crop((0, 0, im.width, STAGE_Y_MAX))
    w, h = stage.size
    px = stage.load()
    total = dark = bright = saturated = 0
    samples = []

    def extreme(v: int) -> bool:
        return v <= 8 or v >= 247

    for y in range(h):
        for x in range(w):
            r, g, b = px[x, y]
            if extreme(r) and extreme(g) and extreme(b) and not (r == g == b):
                total += 1
                if r <= 8 and g <= 8 and b <= 8:
                    dark += 1
                elif r >= 247 and g >= 247 and b >= 247:
                    bright += 1
                else:
                    saturated += 1
                if len(samples) < 20:
                    samples.append([x, y, [r, g, b]])
    return total, {"dark": dark, "bright": bright, "saturated": saturated}, samples


def save_burst_crop(shot: str, out_path: str) -> None:
    im = load_rgb(shot)
    crop = im.crop(BURST_CROP)
    crop = crop.resize((crop.width * 2, crop.height * 2), Image.NEAREST)
    crop.save(out_path)


# ---------------------------------------------------------------------------
# 主流程
# ---------------------------------------------------------------------------

def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")

    ap = argparse.ArgumentParser(description="拼音坦克大战 Web 冒烟测试")
    ap.add_argument("--port", type=int, default=8765)
    ap.add_argument("--timeout", type=int, default=180, help="等待引擎启动的上限（秒）")
    ap.add_argument("--headed", action="store_true", help="有头模式（人工观察用）")
    ap.add_argument("--skip-export", action="store_true", help="跳过导出，直接用现有 build/web")
    args = ap.parse_args()

    os.makedirs(SMOKE_DIR, exist_ok=True)
    report = {
        "ok": False, "engine_started": False, "battle_reached": False, "tap_works": False,
        "tap_verdict": None, "pure_color_pixels": None, "burst_probe": None,
        "webgl2": None, "exported": not args.skip_export,
        "probes": {}, "console": [], "errors": [], "screenshots": [],
        "fail_reason": None, "elapsed_s": 0,
    }

    # —— 导出 ——
    if not args.skip_export:
        if not run_export():
            reason = "godot.ps1 export 失败（见上方 export| 日志）"
            report["fail_reason"] = reason
            _finish(report, "WEB SMOKE FAIL: " + reason)
            return 2
        report["exported"] = True
    index_html = os.path.join(WEB_DIR, "index.html")
    if not os.path.isfile(index_html):
        reason = "build/web/index.html 不存在（先执行导出）"
        report["fail_reason"] = reason
        _finish(report, "WEB SMOKE FAIL: " + reason)
        return 2

    # —— HTTP 服务 ——
    srv, port = start_server(args.port)
    url = f"http://127.0.0.1:{port}/index.html"
    log(f"HTTP 服务: {url}  →  {WEB_DIR}")

    exit_code = 1
    reason = None
    browser = None
    try:
        from playwright.sync_api import sync_playwright

        with sync_playwright() as p:
            launch_args = ["--autoplay-policy=no-user-gesture-required"]
            headless = not args.headed
            if headless:
                # 无头 + WebGL 软渲染（SwiftShader）必需参数
                launch_args += [
                    "--use-angle=swiftshader",
                    "--enable-unsafe-swiftshader",
                    "--ignore-gpu-blocklist",
                ]
            browser = p.chromium.launch(headless=headless, args=launch_args)
            page = browser.new_context(
                viewport={"width": 1280, "height": 720}, device_scale_factor=1
            ).new_page()

            console_msgs: list[dict] = []
            errors: list[dict] = []

            def on_console(m):
                entry = {"type": m.type, "text": clamp_text(m.text)}
                console_msgs.append(entry)
                if m.type == "error":
                    errors.append({"kind": "console.error", "text": entry["text"]})

            def on_pageerror(e):
                errors.append({"kind": "pageerror", "text": clamp_text(e)})

            def on_requestfailed(req):
                errors.append({"kind": "requestfailed",
                               "text": clamp_text(f"{req.method} {req.url} :: {req.failure}")})

            page.on("console", on_console)
            page.on("pageerror", on_pageerror)
            page.on("requestfailed", on_requestfailed)

            # —— 打开页面 ——
            log("打开页面…")
            try:
                page.goto(url, wait_until="load", timeout=60000)
            except Exception as exc:  # noqa: BLE001
                reason = f"页面加载失败: {exc}"
                _finish(report, "WEB SMOKE FAIL: " + reason, console_msgs, errors)
                return 1
            try:
                page.wait_for_selector("canvas", timeout=30000)
                log("canvas 已出现")
            except Exception:  # noqa: BLE001
                reason = "30s 内未出现 canvas 元素"
                _finish(report, "WEB SMOKE FAIL: " + reason, console_msgs, errors)
                return 1

            # —— 等引擎启动（控制台出现 Godot Engine v） ——
            def engine_up() -> bool:
                return any(ENGINE_BANNER in m["text"] for m in console_msgs)

            deadline = time.time() + args.timeout
            while time.time() < deadline and not engine_up():
                page.wait_for_timeout(500)
            report["engine_started"] = engine_up()
            if not engine_up():
                report["webgl2"] = _check_webgl2(page)
                if report["webgl2"] is not True:
                    reason = (f"{args.timeout}s 内未见引擎启动横幅『{ENGINE_BANNER}』，"
                              f"且 canvas.getContext('webgl2')={report['webgl2']} —— WebGL2 不可用")
                    exit_code = 2
                else:
                    reason = f"{args.timeout}s 内控制台未出现『{ENGINE_BANNER}』（引擎未启动）"
                    exit_code = 1
                _finish(report, "WEB SMOKE FAIL: " + reason, console_msgs, errors)
                return exit_code
            log("引擎已启动（控制台出现 Godot Engine v…）")

            # WebGL2 实况：引擎已建上下文后 getContext('webgl2') 返回既有上下文
            report["webgl2"] = _check_webgl2(page)

            # —— 标题页稳定（软渲染较慢） ——
            page.wait_for_timeout(20000)
            shot_title = os.path.join(SMOKE_DIR, "web_title.png")
            page.screenshot(path=shot_title)
            report["screenshots"].append(shot_title)
            log(f"截图 {shot_title}")

            title_ok = probe_title(load_rgb(shot_title), report["probes"])
            if not title_ok:
                reason = "标题页像素探针未通过（见 probes.title_*）"
            else:
                # —— 真实点击 开始战斗 ——
                log("点击 (640,313) 开始战斗…")
                page.mouse.click(*PT_TITLE_BTN)
                time.sleep(10.0)  # 敌人入场动画 + 首题就绪
                shot_battle = os.path.join(SMOKE_DIR, "web_battle.png")
                battle_ok = False
                deadline_b = time.time() + 20  # 兜底：最多再多等 20s
                while True:
                    page.screenshot(path=shot_battle)
                    battle_im = load_rgb(shot_battle)
                    battle_ok = probe_battle(battle_im, report["probes"])
                    if battle_ok or time.time() >= deadline_b:
                        break
                    page.wait_for_timeout(2000)
                report["screenshots"].append(shot_battle)
                log(f"截图 {shot_battle}")
                report["battle_reached"] = battle_ok
                if not battle_ok:
                    reason = "战斗画面未就绪或像素探针未通过（见 probes.battle_*）"
                else:
                    # —— 回归探针：逐列真实点击第一个瓦片，直到出现答错（红）——
                    attempts = []
                    cur_shot = shot_battle
                    all_green = True
                    red_col = None
                    for i in range(5):
                        col_idx = detect_active_column(load_rgb(cur_shot))
                        if col_idx is None:
                            log("没有检测到激活列（已推进到标调卡或无可点列），停止点击")
                            break
                        col = TAP_COLUMNS[col_idx]
                        log(f"点击 {col['name']} 第一个瓦片 {col['click']}…")
                        page.mouse.click(*col["click"])
                        page.wait_for_timeout(600)
                        step_shot = os.path.join(SMOKE_DIR, f"web_tap_step{i + 1}.png")
                        page.screenshot(path=step_shot)
                        report["screenshots"].append(step_shot)
                        cur_shot = step_shot
                        votes = region_votes(load_rgb(step_shot), col["box"])
                        verdict = decide_votes(votes)
                        attempts.append({"step": i + 1, "column": col["name"],
                                         "click": list(col["click"]), "votes": votes,
                                         "verdict": verdict, "shot": os.path.basename(step_shot)})
                        log(f"  {col['name']} votes={votes} 判定={verdict}")
                        if verdict == "red":
                            red_col = col["name"]
                            break
                        if verdict != "green":
                            # 同一列连续两次同样无效果就不再重试
                            if any(a["column"] == col["name"] and a["verdict"] == verdict
                                   for a in attempts[:-1]):
                                log("  同一列重复点击仍无效果，停止")
                                break
                            all_green = False

                    report["tap_works"] = any(
                        a["verdict"] in ("green", "red") for a in attempts)
                    report["probes"]["after_tap_attempts"] = attempts
                    if red_col:
                        report["tap_verdict"] = f"red_{red_col}"
                        # —— 纯色碎屑探针（答错 → 敌人反击，投掷物命中坦克）——
                        page.wait_for_timeout(600)  # 红判定后再等 0.6s（飞行 0.3s + 碎屑生命 0.9s）
                        shot_tap = os.path.join(SMOKE_DIR, "web_after_tap.png")
                        page.screenshot(path=shot_tap)
                        report["screenshots"].append(shot_tap)
                        log(f"截图 {shot_tap}（碎屑窗口）")
                        pure, breakdown, samples = count_pure_pixels(load_rgb(shot_tap))
                        crop_path = os.path.join(SMOKE_DIR, "web_burst_crop.png")
                        save_burst_crop(shot_tap, crop_path)
                        report["screenshots"].append(crop_path)
                        # 判定看"饱和纯色"子项：绿/青/黄碎屑是混合极值通道
                        # （如 (0,255,0)/(2,255,255)/(255,255,0)）；精灵近黑描边
                        # （各通道全 ≤8，如 (4,0,0)）是静态内容基线（~619，攻击前帧
                        # web_battle.png 同样存在），不计入回归判定。
                        sat = breakdown["saturated"]
                        report["burst_probe"] = "pass" if sat < PURE_PIX_LIMIT else "fail"
                        report["pure_color_pixels"] = pure
                        report["pure_color_saturated"] = sat
                        report["pure_color_breakdown"] = breakdown
                        report["pure_color_samples"] = samples
                        log(f"碎屑探针：纯色总量 {pure}（饱和 {sat} / 暗 {breakdown['dark']} / "
                            f"亮 {breakdown['bright']}，判定上限 {PURE_PIX_LIMIT}）"
                            f" → {report['burst_probe']}")
                        if report["burst_probe"] == "fail":
                            reason = (f"舞台区饱和纯色像素 {sat} 个 ≥ {PURE_PIX_LIMIT}"
                                      f"（绿/青/黄碎屑回归？样本坐标见 pure_color_samples）")
                    else:
                        report["tap_verdict"] = "all_green" if (attempts and all_green) else "no_red"
                        report["burst_probe"] = "skipped"
                        log(f"未出现答错（tap_verdict={report['tap_verdict']}），"
                            f"无敌人反击，碎屑探针跳过（如实说明）")
                    if not report["tap_works"]:
                        reason = "逐列点击均未生效（无绿/红判定，见 probes.after_tap_attempts）"
                    else:
                        # —— 4:3 视口 ——
                        page.set_viewport_size({"width": 1024, "height": 768})
                        page.wait_for_timeout(2000)
                        shot_43 = os.path.join(SMOKE_DIR, "web_battle_4x3.png")
                        page.screenshot(path=shot_43)
                        report["screenshots"].append(shot_43)
                        log(f"截图 {shot_43}（1024×768）")

            # —— 判定 ——
            webgl_console_err = [
                m for m in console_msgs
                if re.search(r"webgl", m["text"], re.I) and m["type"] == "error"
            ]
            report["webgl_console_errors"] = webgl_console_err
            if report["webgl2"] is not True:
                reason = ("canvas.getContext('webgl2') 为 null —— WebGL2 不可用"
                          f"（另有 {len(webgl_console_err)} 条 WebGL 相关 console.error）")
                exit_code = 2
            elif errors:
                kinds = [e["kind"] for e in errors]
                reason = f"页面产生 {len(errors)} 条错误（{', '.join(sorted(set(kinds)))}，见 errors 字段）"
                exit_code = 1
            elif reason:
                exit_code = 1
            else:
                report["ok"] = True
                exit_code = 0

            _finish(report,
                    "WEB SMOKE OK" if exit_code == 0 else "WEB SMOKE FAIL: " + (reason or ""),
                    console_msgs, errors)
    finally:
        try:
            if browser is not None:
                browser.close()
        except Exception:  # noqa: BLE001
            pass
        srv.shutdown()
        log("浏览器与 HTTP 服务已关闭")

    return exit_code


def _check_webgl2(page) -> bool | None:
    try:
        return bool(page.evaluate(
            "() => { const c = document.querySelector('canvas');"
            " return c ? (c.getContext('webgl2') !== null) : null; }"))
    except Exception:  # noqa: BLE001
        return None


def _finish(report: dict, line: str, console_msgs=None, errors=None) -> None:
    if console_msgs is not None:
        report["console"] = console_msgs[:MAX_CONSOLE_KEEP]
        if len(console_msgs) > MAX_CONSOLE_KEEP:
            report["console_truncated"] = len(console_msgs) - MAX_CONSOLE_KEEP
    if errors is not None:
        report["errors"] = errors
    report["elapsed_s"] = int(time.time() - _T0)
    with open(REPORT_JSON, "w", encoding="utf-8") as f:
        json.dump(report, f, ensure_ascii=False, indent=2)
    log(f"报告已写入 {REPORT_JSON}")
    print(line, flush=True)


_T0 = time.time()

if __name__ == "__main__":
    sys.exit(main())
