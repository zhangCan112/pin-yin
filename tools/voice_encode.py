# -*- coding: utf-8 -*-
"""拼音坦克大战 · 语音编码器选择（TECH_SPEC_B §6.5 语音阶段）。

按优先级探测可用的 OGG Vorbis 编码方式：
  1. PyAV + libvorbis（质量与码率俱佳；部分 wheel 不带此编码器）
  2. ffmpeg 可执行文件（PATH 或 imageio-ffmpeg 包自带）+ libvorbis：
     quality 非 None 时走 VBR（-q:a），否则 ABR（-b:a）。实测 q=0 的 VBR
     比同质量水平的 ABR 短句更小、长句更稳。
  3. soundfile（libsndfile 的 libvorbis，固定默认质量、文件偏大）
  4. 以上全部不可用：PyAV libmp3lame 重编码 64kbps mono（manifest 指向 .mp3）

（FFmpeg 原生 experimental vorbis 编码器在 PyAV 17 下无法以 mono/受控码率打开，
不予采用。）统一入口 encode(x, sr, path, bit_rate, quality=None)；
不支持 quality 的编码器忽略该参数、按 bit_rate 工作。
"""
from __future__ import annotations

import os
import shutil
import subprocess

import numpy as np
import soundfile as sf

_CH = 1024  # av 逐帧喂样的块大小


# ---------------------------------------------------------------- PyAV
def _make_av_fn(codec: str, options: dict | None = None):
    """PyAV 编码函数（mono/fltp 逐块喂样；quality 仅 libvorbis 支持时有效）。"""

    def fn(x: np.ndarray, sr: int, path: str, bit_rate: int,
           quality: float | None = None) -> None:
        import av
        container = av.open(path, "w")
        try:
            stream = container.add_stream(codec, rate=sr, options=options or {})
            stream.layout = av.AudioLayout("mono")
            if quality is not None:
                stream.codec_context.options = {"qscale": str(quality)}
            else:
                stream.bit_rate = bit_rate
            n = 0
            for i in range(0, len(x), _CH):
                chunk = np.ascontiguousarray(x[i:i + _CH], dtype=np.float32)
                frame = av.AudioFrame.from_ndarray(chunk.reshape(1, -1), format="fltp", layout="mono")
                frame.sample_rate = sr
                frame.pts = n
                n += len(chunk)
                for packet in stream.encode(frame):
                    container.mux(packet)
            for packet in stream.encode(None):
                container.mux(packet)
        finally:
            container.close()

    return fn


def _has_av_codec(codec: str) -> bool:
    try:
        import av
        av.codec.Codec(codec, "w")
        return True
    except Exception:
        return False


# ---------------------------------------------------------------- ffmpeg 可执行文件
def _ffmpeg_exe() -> str | None:
    exe = shutil.which("ffmpeg")
    if exe:
        return exe
    try:
        import imageio_ffmpeg
        exe = imageio_ffmpeg.get_ffmpeg_exe()
        return exe if exe and os.path.exists(exe) else None
    except Exception:
        return None


def _ffmpeg_has_vorbis(exe: str) -> bool:
    try:
        out = subprocess.run([exe, "-hide_banner", "-encoders"], capture_output=True,
                             text=True, timeout=30)
        return "libvorbis" in (out.stdout or "")
    except Exception:
        return False


def _make_ffmpeg_fn(exe: str):
    """生成绑定 ffmpeg 可执行文件路径的编码函数。"""

    def fn(x: np.ndarray, sr: int, path: str, bit_rate: int,
           quality: float | None = None) -> None:
        # 原始 f32le 单声道从 stdin 灌入，避免落盘临时 WAV
        if quality is not None:
            rate_args = ["-q:a", str(quality)]  # VBR
        else:
            rate_args = ["-b:a", f"{bit_rate}"]  # ABR
        cmd = [exe, "-hide_banner", "-loglevel", "error", "-y",
               "-f", "f32le", "-ar", str(sr), "-ac", "1", "-i", "pipe:0",
               "-c:a", "libvorbis"] + rate_args + [path]
        raw = x.astype("<f4").tobytes()
        proc = subprocess.run(cmd, input=raw, capture_output=True, timeout=120)
        if proc.returncode != 0 or not os.path.isfile(path) or os.path.getsize(path) < 200:
            err = (proc.stderr or b"").decode("utf-8", "replace")[-300:]
            raise RuntimeError(f"ffmpeg libvorbis 编码失败: {err}")

    return fn


# ---------------------------------------------------------------- soundfile
def _sf_encode(x: np.ndarray, sr: int, path: str, _bit_rate: int,
               _quality: float | None = None) -> None:
    # libsndfile 的 vorbis 编码器一次性写大块会栈溢出，必须分块写
    with sf.SoundFile(path, "w", samplerate=sr, channels=1, format="OGG", subtype="VORBIS") as f:
        for i in range(0, len(x), 4096):
            f.write(x[i:i + 4096].astype(np.float32))


# ---------------------------------------------------------------- mp3 兜底
def _make_mp3_fn():
    def fn(x: np.ndarray, sr: int, path: str, _bit_rate: int,
           _quality: float | None = None) -> None:
        if not _has_av_codec("libmp3lame"):
            raise RuntimeError("libmp3lame 也不可用")
        _make_av_fn("libmp3lame")(x, sr, path, 64000)
    return fn


# ---------------------------------------------------------------- 探测与编码
class Encoder:
    """选中的编码器：name 用于汇报/增量判断，fn(x, sr, path, bit_rate, quality)，ext 决定扩展名。"""

    def __init__(self, name: str, fn, ext: str) -> None:
        self.name = name
        self.fn = fn
        self.ext = ext


def pick_encoder() -> Encoder:
    """按优先级探测；打印选择结果。"""
    if _has_av_codec("libvorbis"):
        enc = Encoder("av:libvorbis", _make_av_fn("libvorbis"), ".ogg")
        print("  编码器: PyAV libvorbis（OGG Vorbis）")
        return enc
    exe = _ffmpeg_exe()
    if exe and _ffmpeg_has_vorbis(exe):
        enc = Encoder("ffmpeg-bin:libvorbis", _make_ffmpeg_fn(exe), ".ogg")
        print(f"  编码器: ffmpeg 可执行文件 libvorbis（{os.path.basename(exe)}）")
        return enc
    try:
        # 探测 soundfile 能否真的写 ogg
        probe_path = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "build", "_enc_probe.ogg")
        os.makedirs(os.path.dirname(probe_path), exist_ok=True)
        _sf_encode(np.zeros(2400, np.float32), 24000, probe_path, 0)
        os.remove(probe_path)
        enc = Encoder("soundfile:libvorbis", _sf_encode, ".ogg")
        print("  编码器: soundfile OGG VORBIS（默认质量，文件偏大）")
        return enc
    except Exception:
        pass
    if _has_av_codec("libmp3lame"):
        enc = Encoder("av:libmp3lame", _make_mp3_fn(), ".mp3")
        print("  编码器: PyAV libmp3lame 兜底（OGG 全部不可用）")
        return enc
    raise SystemExit("没有任何可用的音频编码器（av / ffmpeg / soundfile 均不可用）")


def encode(enc: Encoder, x: np.ndarray, sr: int, path: str, bit_rate: int,
           quality: float | None = None) -> None:
    """编码并自检：产物存在且可被 soundfile 解码，否则抛错。"""
    os.makedirs(os.path.dirname(path), exist_ok=True)
    try:
        if os.path.isfile(path):
            os.remove(path)
    except OSError:
        pass
    enc.fn(x, sr, path, bit_rate, quality)
    data, _sr = sf.read(path, dtype="float32")
    if data.size == 0 or not np.isfinite(data).all():
        raise RuntimeError(f"编码产物异常: {path}")
