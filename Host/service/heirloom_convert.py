"""Turns films the Mac cannot play (RMVB, AVI, MKV with odd codecs) into MP4 copies.

One film at a time, with the Mac's own hardware encoder. The original is only read. A copy is
written as `name.mp4.part` and renamed when ffmpeg finishes, so a half-made copy never looks
finished; a film whose copy would not fit is refused (507) before anything is written.
"""

from __future__ import annotations

import json
import os
import subprocess
import threading
from collections import deque
from pathlib import Path
from typing import Callable, Literal, Optional

Plan = Literal["remux", "h264", "hevc", "unreadable"]

# What AVFoundation plays inside an MP4.
PLAYABLE_VIDEO = {"h264", "hevc"}
PLAYABLE_AUDIO = {"aac", "mp3", "ac3", "eac3", "alac"}

# Video bitrates for the hardware encoder, by output height.
BITRATES = [(2160, 16_000_000), (1440, 12_000_000), (1080, 8_000_000), (720, 5_000_000), (0, 3_000_000)]
AUDIO_BITRATE = 192_000
# Room left on the disk beyond the copy's estimate.
MARGIN = 2 * 1024**3


def _streams(probe: dict, kind: str) -> list[dict]:
    return [s for s in (probe or {}).get("streams", []) if s.get("codec_type") == kind]


def plan(probe: dict) -> Plan:
    """What a film needs: a new container only, a new picture (H.264 up to 1080p, HEVC above),
    or nothing can be done."""
    video = _streams(probe, "video")
    if not video or not video[0].get("codec_name"):
        return "unreadable"
    v = video[0]
    if v["codec_name"] in PLAYABLE_VIDEO:
        return "remux"
    big = (v.get("width") or 0) > 1920 or (v.get("height") or 0) > 1080
    return "hevc" if big else "h264"


def _duration(probe: dict) -> float:
    try:
        return float((probe or {}).get("format", {}).get("duration") or 0)
    except ValueError:
        return 0.0


def _video_bitrate(probe: dict) -> int:
    height = (_streams(probe, "video") or [{}])[0].get("height") or 0
    return next(rate for floor, rate in BITRATES if height >= floor)


def estimate(kind: Plan, source_size: int, probe: dict) -> int:
    """Bytes the copy will take, with 10% to spare."""
    if kind == "remux":
        return int(source_size * 1.1)
    seconds = _duration(probe) or 3 * 3600
    return int((_video_bitrate(probe) + AUDIO_BITRATE) * seconds / 8 * 1.1)


def command(ffmpeg: str, kind: Plan, src: str, dst: str, probe: dict) -> list[str]:
    """The ffmpeg command line; `dst` is the `.part` file, written as MP4."""
    args = [ffmpeg, "-hide_banner", "-nostdin", "-y", "-i", src, "-map", "0:v:0", "-map", "0:a:0?", "-sn", "-dn"]
    vcodec = (_streams(probe, "video") or [{}])[0].get("codec_name")
    if kind == "remux":
        args += ["-c:v", "copy"]
        if vcodec == "hevc":
            args += ["-tag:v", "hvc1"]
    elif kind == "hevc":
        args += ["-c:v", "hevc_videotoolbox", "-b:v", str(_video_bitrate(probe)), "-tag:v", "hvc1"]
    else:
        args += ["-c:v", "h264_videotoolbox", "-b:v", str(_video_bitrate(probe)), "-pix_fmt", "yuv420p"]
    audio = _streams(probe, "audio")
    if kind == "remux" and audio and audio[0].get("codec_name") in PLAYABLE_AUDIO:
        args += ["-c:a", "copy"]
    else:
        args += ["-c:a", "aac", "-b:a", str(AUDIO_BITRATE)]
    args += ["-movflags", "+faststart", "-progress", "pipe:1", "-nostats", "-f", "mp4", dst]
    return args


def can_prepare(convert_dir: Optional[str], ffmpeg: str) -> bool:
    """Copies can be made: the owner confirmed the folder (it exists) and ffmpeg is there."""
    return bool(convert_dir) and os.path.isdir(convert_dir) and os.access(ffmpeg, os.X_OK)


def run_ffmpeg(args: list[str], on_line: Callable[[str], None]) -> int:
    """The real runner: ffmpeg with its progress lines on stdout."""
    proc = subprocess.Popen(args, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    assert proc.stdout is not None
    for line in proc.stdout:
        on_line(line.strip())
    return proc.wait()


def free_bytes(path: str) -> int:
    """Free space on the disk a folder is (or will be) on: the nearest folder that exists."""
    p = Path(path)
    while not p.exists() and p != p.parent:
        p = p.parent
    st = os.statvfs(p)
    return st.f_bavail * st.f_frsize


# The copies this converter made, listed in their folder, so the count and the clean-up never
# touch a file the owner put there.
COPIES = ".heirloom-copies.json"


def _own_copies(folder: Path) -> list[Path]:
    try:
        names = json.loads((folder / COPIES).read_text())
    except (OSError, ValueError):
        return []
    root = folder.resolve()
    out = []
    for name in names if isinstance(names, list) else []:
        path = (folder / str(name)).resolve()
        if path.parent == root and path.is_file():
            out.append(path)
    return out


def _remember_copy(folder: Path, copy: Path) -> None:
    names = [p.name for p in _own_copies(folder)]
    if copy.name not in names:
        names.append(copy.name)
    tmp = folder / (COPIES + ".tmp")
    tmp.write_text(json.dumps(names, ensure_ascii=False))
    os.replace(tmp, folder / COPIES)


def converted(convert_dir: str) -> dict:
    """How many copies Heirloom made that still exist, and their size."""
    copies = _own_copies(Path(convert_dir))
    return {"count": len(copies), "bytes": sum(p.stat().st_size for p in copies)}


def clear_converted(convert_dir: str) -> dict:
    """Removes Heirloom's own copies (permanently; the originals are not touched and can be
    converted again). Returns what was removed."""
    folder = Path(convert_dir)
    removed = {"count": 0, "bytes": 0}
    for path in _own_copies(folder):
        size = path.stat().st_size
        path.unlink()
        removed["count"] += 1
        removed["bytes"] += size
    (folder / COPIES).unlink(missing_ok=True)
    return removed


def _free_name(folder: Path, stem: str) -> Path:
    candidate = folder / f"{stem}.mp4"
    n = 2
    while candidate.exists() or candidate.with_name(candidate.name + ".part").exists():
        candidate = folder / f"{stem} ({n}).mp4"
        n += 1
    return candidate


class Converter:
    """Makes copies one at a time.

    `resolve(item_id)` returns `(source path, ffprobe dict)` or None; `runner(args, on_line)`
    runs ffmpeg and returns its exit code; `free(path)` is the free space under a folder.
    """

    def __init__(self, runner, out_dir: str, free: Callable[[str], int], resolve, ffmpeg: str = "ffmpeg"):
        self.runner = runner
        self.out_dir = Path(out_dir)
        self.free = free
        self.resolve = resolve
        self.ffmpeg = ffmpeg
        self._lock = threading.Lock()
        self._states: dict[str, dict] = {}
        self._queue: deque[str] = deque()
        self._busy = False

    def state(self, item_id: str) -> dict:
        with self._lock:
            return dict(self._states.get(item_id, {"state": "none", "progress": 0.0}))

    def start(self, item_id: str) -> tuple[int, dict]:
        found = self.resolve(item_id)
        if not found:
            return 404, {"error": "unknown item"}
        src, probe = found
        kind = plan(probe)
        if kind == "unreadable":
            return 422, {"error": "unreadable"}
        need = estimate(kind, os.path.getsize(src), probe) + MARGIN
        have = self.free(str(self.out_dir))
        if have < need:
            return 507, {"error": "not enough space", "needed": need, "free": have}
        with self._lock:
            current = self._states.get(item_id, {}).get("state")
            if current in ("waiting", "preparing", "ready"):
                return 202, dict(self._states[item_id])
            self._states[item_id] = {"state": "waiting", "progress": 0.0}
            self._queue.append(item_id)
            if not self._busy:
                self._busy = True
                threading.Thread(target=self._work, daemon=True).start()
            return 202, dict(self._states[item_id])

    def _work(self) -> None:
        while True:
            with self._lock:
                if not self._queue:
                    self._busy = False
                    return
                item_id = self._queue.popleft()
                self._states[item_id] = {"state": "preparing", "progress": 0.0}
            self._convert(item_id)

    def _set(self, item_id: str, **values) -> None:
        with self._lock:
            self._states[item_id].update(values)

    def _convert(self, item_id: str) -> None:
        found = self.resolve(item_id)
        if not found:
            self._set(item_id, state="failed", error="gone")
            return
        src, probe = found
        kind = plan(probe)
        self.out_dir.mkdir(parents=True, exist_ok=True)
        final = _free_name(self.out_dir, Path(src).stem)
        part = final.with_name(final.name + ".part")
        total_us = _duration(probe) * 1_000_000

        def on_line(line: str) -> None:
            if line.startswith("out_time_us=") and total_us > 0:
                try:
                    self._set(item_id, progress=min(0.99, int(line.split("=", 1)[1]) / total_us))
                except ValueError:
                    pass

        try:
            code = self.runner(command(self.ffmpeg, kind, src, str(part), probe), on_line)
        except OSError:
            code = -1
        if code == 0 and part.exists():
            os.replace(part, final)
            _remember_copy(self.out_dir, final)
            self._set(item_id, state="ready", progress=1.0, path=str(final))
        else:
            part.unlink(missing_ok=True)
            self._set(item_id, state="failed", error=f"ffmpeg exited {code}")
