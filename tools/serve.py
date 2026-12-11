#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""拼音坦克大战 · 局域网 HTTP 服务（家长用平板访问）。

用法:
    python tools/serve.py [--port 8787] [--bind 0.0.0.0] [--open] [--no-gzip]
                          [--cert <PEM>] [--key <PEM>] [--log <文件>]

特性:
  - 服务目录固定为工程根下的 build/web（按脚本位置推算，与当前工作目录无关）。
  - 启动时为 index.html / index.js / index.wasm / *.worklet.js 生成 .gz 预压缩（级别 9，
    源文件比 .gz 新或 .gz 缺失才重压）；index.pck 也尝试压缩，只有节省 > 10% 才保留。
  - 请求头 Accept-Encoding 含 gzip 且存在"新鲜"的 .gz（mtime ≥ 源文件）→ 直接发 .gz
    （带 Content-Encoding: gzip、Vary: Accept-Encoding，Content-Type 按源文件扩展名）。
    .gz 缺失/过期（如服务运行中重新导出了游戏）→ 先发未压缩版本，同时后台守护线程
    自愈重建（同一文件同时只压一个；--no-gzip 时禁用自愈）。
  - 所有响应带 Cache-Control: no-cache：浏览器每次用 If-Modified-Since 重新验证，
    未变 → 304，重新导出后平板立刻拿到新文件。gzip 路径同样支持 304 与 HEAD。
  - GET /__ping 健康检查：{"server":"pinyin-game","port":<端口>}。
  - 可选 TLS（--cert/--key，证书由 tools\serve.ps1 自动生成：本地根 CA + 服务器证书）：
    同一端口同时讲 HTTP 与 HTTPS（按连接首字节 0x16 分流）。TLS 启用时，
    明文连接访问非白名单路径 → 301 跳到 https://<原Host><原路径>（回环地址除外，
    本机 http://127.0.0.1:8787/ 继续可用）。特殊路径永不跳转：/__ping、/ca.cer、
    /ca.crt、/setup。
  - 平板首次设置：GET /ca.cer（根证书 DER，iPad/Android 安装用）、/ca.crt（PEM）、
    /setup（内置设置引导页，教家长装证书）。Godot 4.7 要求安全上下文，
    平板装一次根证书后 https 即无任何警告。

退出码: 0 = 正常（含"服务已经在运行"）；1 = 环境错误；2 = 端口被其他程序占用。
"""
from __future__ import annotations

import argparse
import functools
import gzip
import json
import os
import re
import shutil
import socket
import ssl
import subprocess
import sys
import threading
import urllib.request
import webbrowser
from email.utils import parsedate_to_datetime
from http import HTTPStatus
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

# ---------------------------------------------------------------- 路径（不依赖当前目录）
TOOLS_DIR = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(TOOLS_DIR)
WEB_DIR = os.path.join(ROOT, "build", "web")

# ---------------------------------------------------------------- 常量
DEFAULT_PORT = 8787          # 全工程唯一的默认端口定义（文档引用这里）
SERVER_NAME = "pinyin-game"  # /__ping 自识别字段
BIND_DEFAULT = "0.0.0.0"     # 默认监听所有网卡，平板才能通过局域网 IP 访问

GZIP_NAMES = ("index.html", "index.js", "index.wasm")  # 必压清单
GZIP_SUFFIX = ".worklet.js"                            # 按后缀补充的清单
PCK_NAME = "index.pck"                                 # 内含已压缩的 webp/ogg，收益太小不保留
PCK_MIN_SAVE = 0.10                                    # pck 只在节省 > 10% 时保留 .gz

# HTTPS 跳转：回环主机不跳（本机 http 一直可用）；这些路径两种协议都直接服务
LOOPBACK_HOSTS = {"127.0.0.1", "localhost", "::1"}
ALWAYS_DIRECT_PATHS = ("/__ping", "/ca.cer", "/ca.crt", "/setup", "/client-log")

# 特殊文件（从 build\ 读取，不走 web 目录；HTTP 与 HTTPS 都可访问）
CA_FILES: dict[str, tuple[str, str, str]] = {
    # 路径: (build\ 下的文件名, Content-Type, 下载文件名)
    "/ca.cer": ("ca-cert.cer", "application/x-x509-ca-cert", "pinyin-game-ca.cer"),
    "/ca.crt": ("ca-cert.pem", "application/x-x509-ca-cert", "pinyin-game-ca.crt"),
}

# /setup 内置引导页（不依赖外部文件；__GAME_URL__ 在响应时按 Host 头替换）
SETUP_PAGE_HTML = """<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>拼音坦克大战 · 平板首次设置</title>
<style>
 html { -webkit-text-size-adjust: 100%; }
 body { font-family: -apple-system, "PingFang SC", "Microsoft YaHei", sans-serif;
        background: #9ad4fb; color: #4a2e14; margin: 0; padding: 1.2rem;
        font-size: 1.3rem; line-height: 1.7; }
 main { max-width: 42rem; margin: 0 auto; }
 h1 { font-size: 1.8rem; text-align: center; margin: .4rem 0 1rem; }
 .card { background: #fffaf0; border: 3px solid #6b4423; border-radius: 1rem;
         padding: 1rem 1.2rem; margin: 1rem 0; }
 .btn { display: block; background: #f5a623; color: #fff; font-size: 1.5rem; font-weight: bold;
        text-align: center; padding: .8em 1em; border-radius: 999px; text-decoration: none;
        border: 3px solid #c97f0c; }
 b { color: #6b4423; }
 ol, ul { padding-left: 1.4em; margin: .4em 0; }
 li { margin: .35em 0; }
 .fine { font-size: 1.05rem; color: #6b4423; }
 a { color: #c97f0c; word-break: break-all; }
</style>
</head>
<body>
<main>
  <h1>拼音坦克大战 · 平板首次设置</h1>
  <div class="card">
    <a class="btn" href="/ca.cer">第一步：点这里下载信任证书</a>
  </div>
  <div class="card">
    <p><b>iPad 安装方法：</b></p>
    <ol>
      <li>设置 → 通用 → <b>VPN 与设备管理</b> → 安装"拼音坦克大战"描述文件</li>
      <li>设置 → 通用 → 关于本机 → <b>证书信任设置</b> → 打开
          "Pinyin Tank Battle Local CA" 的<b>完全信任</b></li>
    </ol>
    <p><b>Android 安装方法：</b></p>
    <ol>
      <li>设置 → 安全 → <b>加密与凭据</b> → 安装证书 → <b>CA 证书</b> → 选择刚下载的文件</li>
    </ol>
  </div>
  <div class="card">
    <p>第二步：证书装好后，打开游戏开始玩：</p>
    <p><a href="__GAME_URL__">__GAME_URL__</a></p>
  </div>
  <div class="card fine">不想装证书也可以：打开游戏地址后，点 高级 / 显示详细信息 → 继续访问。</div>
</main>
</body>
</html>
"""

# 显式 MIME 表（不走 mimetypes / Windows 注册表；长后缀优先匹配，故 .worklet.js 在 .js 前）
EXT_TYPES: dict[str, str] = {
    ".worklet.js": "text/javascript; charset=utf-8",
    ".html": "text/html; charset=utf-8",
    ".htm": "text/html; charset=utf-8",
    ".js": "text/javascript; charset=utf-8",
    ".mjs": "text/javascript; charset=utf-8",
    ".wasm": "application/wasm",
    ".pck": "application/octet-stream",
    ".json": "application/json",
    ".png": "image/png",
    ".ogg": "audio/ogg",
    ".mp3": "audio/mpeg",
    ".svg": "image/svg+xml",
    ".ico": "image/x-icon",
    ".gz": "application/gzip",
    ".map": "application/json",
}


def _human(n: int) -> str:
    """字节数 → 人类可读（供压缩日志）。"""
    if n >= 1024 * 1024:
        return f"{n / 1024 / 1024:.2f} MB"
    if n >= 1024:
        return f"{n / 1024:.1f} KB"
    return f"{n} B"


# ---------------------------------------------------------------- gzip 预压缩
def _gzip_file(src: str, min_save_ratio: float = 0.0) -> None:
    """为单个文件生成同名 .gz（级别 9）；.gz 已存在且不比源文件旧则跳过。

    min_save_ratio > 0 时（用于 index.pck）：节省比例不达标就不保留 .gz，
    并顺手清掉历史遗留的 .gz。先写 .tmp 再原子替换，压缩中途被杀不会留半截文件。
    """
    if not os.path.isfile(src):
        return
    gz = src + ".gz"
    if os.path.isfile(gz) and os.path.getmtime(gz) >= os.path.getmtime(src):
        return
    tmp = gz + ".tmp"
    try:
        with open(src, "rb") as fin, gzip.open(tmp, "wb", compresslevel=9) as fout:
            shutil.copyfileobj(fin, fout, 1024 * 1024)
    except OSError as exc:
        print(f"  gzip 生成失败 {os.path.basename(src)}: {exc}")
        if os.path.isfile(tmp):
            os.remove(tmp)
        return
    raw, packed = os.path.getsize(src), os.path.getsize(tmp)
    saved = 1.0 - packed / raw if raw else 0.0
    if saved <= min_save_ratio:
        os.remove(tmp)
        if os.path.isfile(gz):  # 清理旧策略留下的 .gz
            os.remove(gz)
        print(f"  gzip 跳过 {os.path.basename(src)}（仅节省 {saved * 100:.1f}%，"
              f"阈值 {min_save_ratio * 100:.0f}%）")
        return
    os.replace(tmp, gz)
    print(f"  gzip {os.path.basename(src)}: {_human(raw)} → {_human(packed)}"
          f"（节省 {saved * 100:.1f}%）")


def build_gzip_files(web_dir: str, enabled: bool = True) -> None:
    """启动时补齐所有 .gz 预压缩文件（--no-gzip 时整体跳过）。"""
    if not enabled or not os.path.isdir(web_dir):
        return
    print("预压缩（gzip 级别 9，源文件未变则跳过）:")
    names = list(GZIP_NAMES) + sorted(
        fn for fn in os.listdir(web_dir) if fn.endswith(GZIP_SUFFIX))
    for name in names:
        _gzip_file(os.path.join(web_dir, name))
    _gzip_file(os.path.join(web_dir, PCK_NAME), min_save_ratio=PCK_MIN_SAVE)


def in_gzip_set(path: str) -> bool:
    """是否属于预压缩清单（index.html/js/wasm、*.worklet.js、index.pck）。

    自愈只服务这份清单，避免给任意被请求的资源（如 index.png、*.ogg）乱生 .gz。
    """
    name = os.path.basename(path)
    return (name in GZIP_NAMES or name == PCK_NAME
            or name.endswith(GZIP_SUFFIX))


class GzipMaintainer:
    """运行期 gzip 自愈：发现 .gz 缺失/过期就在后台守护线程重建。

    使用场景：服务运行中家长重新导出了游戏（godot.ps1 覆盖 build/web/index.*），
    下一个请求会先拿到未压缩的新文件，同时后台重压，压完自动恢复发 .gz。
    每个文件一把锁：同一文件同时只压一个；重复触发直接忽略。
    """

    def __init__(self, web_dir: str, enabled: bool) -> None:
        self.web_dir = web_dir
        self.enabled = enabled
        self._locks: dict[str, threading.Lock] = {}
        self._locks_guard = threading.Lock()

    def _lock_for(self, src: str) -> threading.Lock:
        with self._locks_guard:
            if src not in self._locks:
                self._locks[src] = threading.Lock()
            return self._locks[src]

    @staticmethod
    def _ratio_for(src: str) -> float:
        """index.pck 用 10% 节省阈值，其余 0。"""
        return PCK_MIN_SAVE if os.path.basename(src) == PCK_NAME else 0.0

    def needs_rebuild(self, src: str) -> bool:
        """.gz 缺失或比源文件旧 → 需要重建。"""
        if not os.path.isfile(src):
            return False
        gz = src + ".gz"
        return not os.path.isfile(gz) or os.path.getmtime(gz) < os.path.getmtime(src)

    def schedule(self, src: str) -> None:
        """需要重建时起一个守护线程压一遍；该文件已有线程在压则直接返回。"""
        if not self.enabled or not self.needs_rebuild(src):
            return
        lock = self._lock_for(src)
        if not lock.acquire(blocking=False):
            return  # 已有线程在压这个文件
        threading.Thread(target=self._rebuild, args=(src, lock),
                         daemon=True, name=f"gz-rebuild-{os.path.basename(src)}").start()

    def _rebuild(self, src: str, lock: threading.Lock) -> None:
        try:
            # 拿到锁后复查：排队的这段时间里可能已被前面的线程压完
            if self.needs_rebuild(src):
                _gzip_file(src, min_save_ratio=self._ratio_for(src))
        finally:
            lock.release()


# ---------------------------------------------------------------- HTTP 处理器
class GameRequestHandler(SimpleHTTPRequestHandler):
    """静态文件 + gzip 协商 + no-cache 协商 + HTTPS 跳转 + 平板首次设置页。"""

    server_version = "PinyinTankServe/1.0"
    protocol_version = "HTTP/1.1"       # 每个响应都带准确 Content-Length，可安全 keep-alive
    extensions_map = EXT_TYPES
    access_log: str | None = None       # --log 指定的访问日志文件；None = 静默
    maintainer: GzipMaintainer | None = None  # gzip 自愈器（--no-gzip 时为 None/禁用）

    # TLS 探测等待首字节的上限：浏览器/平板连上就发 ClientHello，10s 足够宽裕；
    # 静默连接（预连接/扫描）最多占用工作线程 10s，不会拖累 accept 主循环
    TLS_PEEK_TIMEOUT_S = 10.0

    def setup(self) -> None:
        """连接级初始化：在本连接的工作线程里做 TLS 窥探与包装（绝不在 accept 主线程）。

        注意用 self.request（BaseRequestHandler.__init__ 已设置）；self.connection
        是 StreamRequestHandler.setup() 里才创建的别名，此刻还不存在。
        """
        ctx = DualProtocolHTTPServer.ssl_ctx
        conn = self.request
        if ctx is not None and not isinstance(conn, ssl.SSLSocket):
            try:
                conn.settimeout(self.TLS_PEEK_TIMEOUT_S)
                if conn.recv(1, socket.MSG_PEEK) == b"\x16":  # TLS ClientHello 首字节
                    self.request = conn = ctx.wrap_socket(conn, server_side=True)
            except (OSError, ssl.SSLError):
                # 静默超时 / 握手失败（扫描器、半截连接）→ 保持原 socket 交给 HTTP 层
                pass
            finally:
                try:
                    conn.settimeout(None)  # 恢复阻塞模式，Handler 自己管理生命周期
                except OSError:
                    pass
        super().setup()  # StreamRequestHandler.setup()：self.connection = self.request

    def end_headers(self) -> None:
        """所有响应（含 301/304 与 4xx）统一附加 Cache-Control: no-cache。"""
        self.send_header("Cache-Control", "no-cache")
        super().end_headers()

    def guess_type(self, path: str) -> str:
        """只按显式扩展名表判断；长后缀（.worklet.js）优先。"""
        low = path.lower()
        for ext, ctype in sorted(self.extensions_map.items(), key=lambda kv: -len(kv[0])):
            if low.endswith(ext):
                return ctype
        return "application/octet-stream"

    def log_message(self, fmt: str, *args) -> None:
        """访问日志：默认静默（家庭使用不刷屏）；给了 --log 才追加写文件。"""
        if not self.access_log:
            return
        line = (f"{self.address_string()} [{self.log_date_time_string()}] "
                f"{fmt % args}\n")
        try:
            d = os.path.dirname(self.access_log)
            if d:
                os.makedirs(d, exist_ok=True)
            with open(self.access_log, "a", encoding="utf-8") as f:
                f.write(line)
        except OSError:
            pass

    def log_error(self, fmt: str, *args) -> None:
        """错误始终打到控制台 stderr，方便家长截图求助。"""
        sys.stderr.write(f"  [http] {fmt % args}\n")

    # —— 请求映射 ——
    def _resolve(self) -> tuple[str, str, bool] | None:
        """请求 → 要发送的文件。返回 (源文件路径, 实际发送路径, 是否gzip)，找不到 → None。

        只发"新鲜"的 .gz（mtime ≥ 源文件）；过期/缺失则先发源文件并触发后台自愈，
        避免服务运行中重新导出后平板拿到旧 wasm/pck 配新 html。
        """
        path = self.translate_path(self.path)
        if os.path.isdir(path):
            path = os.path.join(path, "index.html")  # / 直接回标题页
        if not os.path.isfile(path):
            return None
        gz = path + ".gz"
        accept = (self.headers.get("Accept-Encoding") or "").lower()
        if ("gzip" in accept and os.path.isfile(gz)
                and os.path.getmtime(gz) >= os.path.getmtime(path)):
            return path, gz, True
        if self.maintainer is not None and in_gzip_set(path):  # 缺失/过期 → 后台自愈
            self.maintainer.schedule(path)
        return path, path, False

    def _not_modified(self, mtime: float) -> bool:
        """If-Modified-Since 协商（HTTP 日期只有秒精度，按整秒比较）。"""
        ims = self.headers.get("If-Modified-Since")
        if not ims:
            return False
        try:
            ts = parsedate_to_datetime(ims).timestamp()
        except (TypeError, ValueError, OverflowError):
            return False
        return int(mtime) <= int(ts)

    def send_head(self):
        """GET/HEAD 共用：发送响应头，GET 时返回打开的文件对象。"""
        found = self._resolve()
        if found is None:
            self.send_error(HTTPStatus.NOT_FOUND, "File not found")
            return None
        src_path, send_path, is_gz = found
        try:
            st = os.stat(src_path)
            f = open(send_path, "rb")
        except OSError:
            self.send_error(HTTPStatus.NOT_FOUND, "File not found")
            return None
        try:
            # Last-Modified 取源文件（内容由它而来），gzip 与非 gzip 保持一致，
            # 这样 304 协商不受是否压缩影响。
            last_mod = self.date_time_string(st.st_mtime)
            if self._not_modified(st.st_mtime):
                f.close()
                self.send_response(HTTPStatus.NOT_MODIFIED)
                self.send_header("Last-Modified", last_mod)
                if is_gz:
                    self.send_header("Vary", "Accept-Encoding")
                self.end_headers()
                return None
            self.send_response(HTTPStatus.OK)
            self.send_header("Content-Type", self.guess_type(src_path))
            self.send_header("Content-Length", str(os.fstat(f.fileno()).st_size))
            self.send_header("Last-Modified", last_mod)
            if is_gz:
                self.send_header("Content-Encoding", "gzip")
                self.send_header("Vary", "Accept-Encoding")
            self.end_headers()
            return f
        except Exception:
            f.close()
            raise

    # —— 客户端日志回传（平板诊断用） ——
    CLIENT_LOG_LIMIT = 131072  # 单次请求正文上限（字节），防止误用塞爆磁盘

    def do_POST(self) -> None:
        """POST /client-log：网页 shell 把启动阶段的事件/报错回传到 build\client-log.log。

        正文是一行 JSON（单个事件或事件数组，由网页端拼好）；每条事件落一行，
        前缀时间与来源 IP。用 sendBeacon 发送（页面被杀前最后的日志也能送到），
        它的 Content-Type 不保证是 JSON，这里只按正文解析，不校验类型。
        """
        if self.path.split("?", 1)[0] != "/client-log":
            self.send_error(HTTPStatus.NOT_FOUND, "unknown POST target")
            return
        try:
            length = int(self.headers.get("Content-Length") or 0)
        except ValueError:
            length = 0
        body = self.rfile.read(min(length, self.CLIENT_LOG_LIMIT)) if length > 0 else b""
        self.send_response(HTTPStatus.NO_CONTENT)
        self.end_headers()
        if not body:
            return
        try:
            events = json.loads(body.decode("utf-8", "replace"))
        except (ValueError, UnicodeDecodeError):
            events = [{"raw": body[:2000].decode("utf-8", "replace")}]
        if isinstance(events, dict):
            events = [events]
        if not isinstance(events, list):
            return
        line_time = self.log_date_time_string()
        path = os.path.join(ROOT, "build", "client-log.log")
        try:
            with open(path, "a", encoding="utf-8") as f:
                for ev in events:
                    if not isinstance(ev, dict):
                        continue
                    f.write(f"{self.address_string()} [{line_time}] {json.dumps(ev, ensure_ascii=False)}\n")
        except OSError:
            pass

    # —— 特殊路径（两种协议都直接服务，不受 HTTPS 跳转影响） ——
    def _handle_ping(self) -> bool:
        """/__ping → 200 JSON 自识别正文；HEAD 同样只给头。"""
        if self.path.split("?", 1)[0] != "/__ping":
            return False
        payload = json.dumps(
            {"server": SERVER_NAME, "port": self.server.server_address[1]},
            separators=(",", ":")).encode("utf-8")
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(payload)
        return True

    def _handle_special(self) -> bool:
        """/ca.cer、/ca.crt（根证书下载）与 /setup（首次设置引导页）。"""
        path = self.path.split("?", 1)[0]
        if path in CA_FILES:
            return self._send_ca_file(*CA_FILES[path])
        if path == "/setup":
            return self._send_setup_page()
        return False

    def _send_ca_file(self, build_name: str, ctype: str, download: str) -> bool:
        """从 build\ 读根证书（不走 web 目录，重新导出不会动它）。"""
        path = os.path.join(ROOT, "build", build_name)
        try:
            with open(path, "rb") as f:
                payload = f.read()
        except OSError:
            self.send_error(HTTPStatus.NOT_FOUND,
                            "certificate not found (start via tools\\serve.ps1)")
            return True
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(payload)))
        self.send_header("Content-Disposition", f'attachment; filename="{download}"')
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(payload)
        return True

    def _send_setup_page(self) -> bool:
        """/setup：内置引导页；游戏链接按请求的 Host 生成（平板看到的地址就是它能用的）。"""
        host = (self.headers.get("Host") or "").strip()
        if not host:
            ips = [ip for ip in list_lan_ips() if ip.startswith("192.168.")]
            host = f"{ips[0] if ips else '127.0.0.1'}:{self.server.server_address[1]}"
        html = SETUP_PAGE_HTML.replace("__GAME_URL__", f"https://{host}/")
        payload = html.encode("utf-8")
        self.send_response(HTTPStatus.OK)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(payload)
        return True

    # —— HTTPS 跳转 ——
    def _is_tls(self) -> bool:
        """当前连接是否已经过 TLS 包装。"""
        return isinstance(self.connection, ssl.SSLSocket)

    def _redirect_to_https(self) -> bool:
        """TLS 已启用但连接是明文 → 非回环 Host 301 跳到 https://<原Host><原路径>。

        回环（127.0.0.1/localhost/::1）与白名单路径（/__ping、/ca.cer、/ca.crt、/setup）
        不跳：本机 http 直接可用，平板也能用 http 完成证书安装。
        """
        if DualProtocolHTTPServer.ssl_ctx is None or self._is_tls():
            return False
        path = self.path.split("?", 1)[0]
        if path in ALWAYS_DIRECT_PATHS:
            return False
        host = (self.headers.get("Host") or "").strip()
        if not host:
            return False
        if host.startswith("["):  # IPv6 字面量 [::1]:8787
            hostname = host[1:host.index("]")]
        else:
            hostname = host.rsplit(":", 1)[0]
        if hostname.lower() in LOOPBACK_HOSTS:
            return False
        self.send_response(HTTPStatus.MOVED_PERMANENTLY)
        self.send_header("Location", f"https://{host}{self.path}")
        self.send_header("Content-Length", "0")
        self.end_headers()
        return True

    # —— 方法入口 ——
    def do_GET(self) -> None:
        if self._handle_ping() or self._handle_special():
            return
        if self._redirect_to_https():
            return
        f = self.send_head()
        if f:
            try:
                self.copyfile(f, self.wfile)
            finally:
                f.close()

    def do_HEAD(self) -> None:
        if self._handle_ping() or self._handle_special():
            return
        if self._redirect_to_https():
            return
        f = self.send_head()
        if f:
            f.close()


class DualProtocolHTTPServer(ThreadingHTTPServer):
    """单端口同时支持 HTTP 与 HTTPS。

    TLS 判定不放在 accept 路径：GameRequestHandler.setup()（每个连接一个工作线程）
    里做 MSG_PEEK 窥探 + 包装。如果在 get_request（主 accept 线程）里做，
    一个"连上但不发数据"的连接（浏览器预连接/端口扫描）就会卡死整个接收循环，
    积压队列一满，后续所有连接被拒绝。ThreadingHTTPServer 每个连接一个线程，
    TLS 握手阻塞只影响该连接自己的线程。
    """

    ssl_ctx: ssl.SSLContext | None = None  # 类属性默认 None（无证书时纯 HTTP）


# ---------------------------------------------------------------- 端口占用处理
def probe_own_service(port: int) -> bool:
    """探测 127.0.0.1:<port> 上跑的是不是本服务（靠 /__ping 自识别字段）。

    先试 http 再试 https（自签名证书需关闭校验）。
    """
    ctx = ssl.create_default_context()
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    for scheme in ("http", "https"):
        try:
            with urllib.request.urlopen(
                    f"{scheme}://127.0.0.1:{port}/__ping", timeout=3, context=ctx) as resp:
                body = resp.read().decode("utf-8", "replace")
                if '"server"' in body and SERVER_NAME in body:
                    return True
        except Exception:
            continue
    return False


def check_port_ahead(port: int) -> int | None:
    """绑定前先探测端口。返回 None=空闲；0=已是本服务；2=被其他程序占用。

    之所以先探测：Windows 上 SO_REUSEADDR 语义宽松，直接对已监听端口 bind
    有时不报错，靠 OSError 判断占用不可靠。
    """
    try:
        with socket.create_connection(("127.0.0.1", port), timeout=1):
            pass
    except OSError:
        return None  # 连接被拒/超时 → 没有监听者
    return 0 if probe_own_service(port) else 2


# ---------------------------------------------------------------- 局域网 IP 枚举
def list_lan_ips() -> list[str]:
    """枚举本机 IPv4：优先解析 ipconfig，失败回退 getaddrinfo；
    排除回环 127.* 与链路本地 169.254.*。"""
    ips: list[str] = []
    try:
        raw = subprocess.run(["ipconfig"], capture_output=True, timeout=10).stdout
    except Exception:
        raw = b""
    text = ""
    for enc in ("utf-8", "gbk"):  # 中文 Windows 的 ipconfig 是 GBK
        try:
            cand = raw.decode(enc)
        except UnicodeDecodeError:
            continue
        text = text or cand
        if "IPv4" in cand:  # 标签里的 ASCII 能对上，说明解码正确
            text = cand
            break
    for m in re.finditer(r"IPv4[^\r\n:]*:\s*(\d{1,3}(?:\.\d{1,3}){3})", text):
        if m.group(1) not in ips:
            ips.append(m.group(1))
    if not ips:  # 回退：主机名解析
        try:
            for info in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET):
                ip = info[4][0]
                if ip not in ips:
                    ips.append(ip)
        except socket.gaierror:
            pass
    return [ip for ip in ips
            if not ip.startswith("127.") and not ip.startswith("169.254.")]


# ---------------------------------------------------------------- 访问链接与横幅
def access_links(port: int, tls: bool) -> dict:
    """生成各地址的访问链接（TLS 时局域网必须走 https，Godot 需要安全上下文）。"""
    ips = list_lan_ips()
    lan = [ip for ip in ips if ip.startswith("192.168.")]
    others = [ip for ip in ips if not ip.startswith("192.168.")]
    scheme = "https" if tls else "http"
    return {
        "lan": f"{scheme}://{lan[0]}:{port}/" if lan else None,
        "setup": f"http://{lan[0]}:{port}/setup" if lan else None,
        "others": [f"{scheme}://{ip}:{port}/" for ip in others],
        "local": f"http://127.0.0.1:{port}/",
    }


def print_already_running(port: int, tls: bool = False) -> None:
    """端口上已是本服务：提示并给出访问地址（不重复启动）。"""
    links = access_links(port, tls)
    print()
    print("服务已经在运行，无需重复启动。")
    if links["lan"]:
        print(f"平板上打开：  {links['lan']}" +
              ("（首次会提示不安全，点 高级 → 继续访问）" if tls else ""))
    print(f"本机打开：    {links['local']}")
    print()


def print_port_occupied(port: int) -> None:
    """端口被别的程序占了：给排查建议。"""
    print()
    print(f"端口 {port} 被其他程序占用，无法启动。")
    print("排查建议：")
    print(f"  1. 管理员 PowerShell 运行：  netstat -ano | findstr :{port}   "
          f"（最后一列是占用进程的 PID，再用 tasklist | findstr <PID> 看名字）")
    print(f"  2. 结束占用程序：            taskkill /PID <PID> /F")
    print(f"  3. 或换端口启动：            python tools\\serve.py --port 8788")
    print()


def print_banner(port: int, web_dir: str, tls: bool) -> None:
    """启动横幅：局域网地址醒目输出，192.168.* 放第一行并标注平板。"""
    links = access_links(port, tls)
    print()
    print("=" * 60)
    print("     拼音坦克大战 · 局域网服务已启动")
    print("=" * 60)
    if links["lan"]:
        print()
        print(f"  ★ 平板上打开游戏：      {links['lan']}")
        if tls:
            if links["setup"]:
                print(f"  平板首次使用（一次性）：  在平板浏览器打开 {links['setup']} 安装信任证书")
            print("  （不装证书也能玩：打开游戏地址后点 高级 → 继续访问）")
        else:
            print("     注意：没有 TLS 证书，Godot 要求安全上下文，平板可能无法启动游戏。")
            print("     用 tools\\serve.ps1 启动会自动生成证书。")
    if links["others"]:
        print()
        print("  其他地址（一般不用）：")
        for url in links["others"]:
            print(f"      {url}")
    print()
    print(f"  本机测试：  {links['local']}")
    print(f"  服务目录：  {web_dir}")
    print()
    print("  保持本窗口开着；按 Ctrl+C 停止服务")
    print("=" * 60)
    print()


# ---------------------------------------------------------------- 入口
def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8", errors="replace")
        sys.stderr.reconfigure(encoding="utf-8", errors="replace")

    ap = argparse.ArgumentParser(description="拼音坦克大战 局域网 HTTP 服务")
    ap.add_argument("--port", type=int, default=DEFAULT_PORT,
                    help=f"监听端口（默认 {DEFAULT_PORT}）")
    ap.add_argument("--bind", default=BIND_DEFAULT, help="监听地址（默认 0.0.0.0）")
    ap.add_argument("--open", action="store_true", help="启动后用默认浏览器打开本机页面")
    ap.add_argument("--no-gzip", action="store_true", help="跳过 .gz 预压缩与后台自愈")
    ap.add_argument("--cert", default=None, metavar="PEM",
                    help="TLS 证书（PEM）。提供后同一端口也支持 HTTPS——平板必须走 HTTPS"
                         "（Godot 要求安全上下文）；证书由 tools\\serve.ps1 自动生成")
    ap.add_argument("--key", default=None, metavar="PEM", help="TLS 私钥（PEM）")
    ap.add_argument("--log", default=None, metavar="文件",
                    help="访问日志写入该文件（相对路径按工程根解析）；不指定则不记录访问日志")
    args = ap.parse_args()

    index_html = os.path.join(WEB_DIR, "index.html")
    if not os.path.isfile(index_html):
        print(f"找不到 {index_html}")
        print("请先导出 Web 包：  powershell -File tools\\godot.ps1 export")
        return 1

    # 端口预检（放在压缩之前：端口被占时立刻给出结论，不做无用功）
    ahead = check_port_ahead(args.port)
    if ahead == 0:
        print_already_running(args.port, tls=bool(args.cert))
        return 0
    if ahead == 2:
        print_port_occupied(args.port)
        return 2

    build_gzip_files(WEB_DIR, enabled=not args.no_gzip)

    # TLS：证书与私钥都存在才启用（相对路径按工程根解析）
    tls = False
    if args.cert and args.key:
        cert = args.cert if os.path.isabs(args.cert) else os.path.join(ROOT, args.cert)
        key = args.key if os.path.isabs(args.key) else os.path.join(ROOT, args.key)
        if os.path.isfile(cert) and os.path.isfile(key):
            DualProtocolHTTPServer.ssl_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
            DualProtocolHTTPServer.ssl_ctx.load_cert_chain(cert, key)
            tls = True
            print(f"HTTPS 已启用（本地根 CA 签发的服务器证书 {cert}）：平板走 https://，"
                  f"本机仍可用 http://127.0.0.1")
        else:
            print("警告：找不到 TLS 证书/私钥，将只提供 HTTP（平板可能无法启动游戏）：")
            print(f"  cert={cert or args.cert}  key={key or args.key}")

    # gzip 自愈器：服务运行中重新导出后，下一个请求触发后台重压
    GameRequestHandler.maintainer = GzipMaintainer(WEB_DIR, enabled=not args.no_gzip)

    handler = functools.partial(GameRequestHandler, directory=WEB_DIR)
    try:
        srv = DualProtocolHTTPServer((args.bind, args.port), handler)
    except OSError as exc:
        if probe_own_service(args.port):  # 双保险：预检与绑定之间有人启动了本服务
            print_already_running(args.port, tls=bool(args.cert))
            return 0
        print(f"绑定 {args.bind}:{args.port} 失败：{exc}")
        print_port_occupied(args.port)
        return 2

    if args.log:
        # 相对路径按工程根解析，保证任何工作目录下启动都写到 build/ 下
        GameRequestHandler.access_log = (args.log if os.path.isabs(args.log)
                                         else os.path.join(ROOT, args.log))
        print(f"访问日志: {GameRequestHandler.access_log}")

    print_banner(args.port, WEB_DIR, tls)
    if args.open:
        webbrowser.open(f"http://127.0.0.1:{args.port}/")

    try:
        srv.serve_forever(poll_interval=0.2)
    except KeyboardInterrupt:
        print()
        print("已停止服务，再见！")
    finally:
        # ThreadingHTTPServer.daemon_threads=True，残留连接线程不会阻塞退出
        srv.server_close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
