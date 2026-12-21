import os
import tempfile
import threading
import time
import unittest
from pathlib import Path

import heirloom_convert as hc


def probe(vcodec, w, h, acodec="aac", fmt="matroska,webm", duration="600.0"):
    streams = [{"codec_type": "video", "codec_name": vcodec, "width": w, "height": h}]
    if acodec:
        streams.append({"codec_type": "audio", "codec_name": acodec})
    return {"streams": streams, "format": {"format_name": fmt, "duration": duration, "size": "1000000"}}


class PlanTests(unittest.TestCase):
    def test_plan_remux_when_codecs_play(self):
        self.assertEqual(hc.plan(probe("h264", 1920, 1080, "aac")), "remux")

    def test_plan_hevc_for_4k(self):
        self.assertEqual(hc.plan(probe("vp9", 3840, 2160, "opus")), "hevc")

    def test_plan_rmvb_h264(self):
        self.assertEqual(hc.plan(probe("rv40", 1280, 720, "cook", fmt="rm")), "h264")

    def test_plan_unreadable_without_video(self):
        self.assertEqual(hc.plan({"streams": [{"codec_type": "audio", "codec_name": "mp3"}], "format": {}}), "unreadable")
        self.assertEqual(hc.plan({}), "unreadable")


class FakeRunner:
    """Writes a small output file; can be held open to keep a job running."""

    def __init__(self, hold=False, code=0):
        self.release = threading.Event()
        if not hold:
            self.release.set()
        self.code = code
        self.calls = []

    def __call__(self, args, on_line):
        self.calls.append(args)
        out = args[-1]
        Path(out).write_bytes(b"converted")
        on_line("out_time_us=300000000")
        self.release.wait(5)
        return self.code


class FolderCase(unittest.TestCase):
    def setUp(self):
        self.dir = Path(tempfile.mkdtemp())
        self.out = self.dir / "out"
        self.out.mkdir()
        self.src = self.dir / "film.rmvb"
        self.src.write_bytes(b"x" * 1000)
        os.utime(self.src, (1_600_000_000, 1_600_000_000))
        self.items = {"a": (str(self.src), probe("rv40", 1280, 720, "cook", fmt="rm")),
                      "b": (str(self.src), probe("rv40", 1280, 720, "cook", fmt="rm"))}

    def converter(self, runner, free=10**12):
        return hc.Converter(runner, str(self.out), lambda path: free, self.items.get)

    def wait(self, conv, item, state):
        for _ in range(200):
            if conv.state(item)["state"] == state:
                return
            time.sleep(0.01)
        self.fail(f"{item} never became {state}: {conv.state(item)}")



class ConverterTests(FolderCase):
    def test_one_at_a_time(self):
        runner = FakeRunner(hold=True)
        conv = self.converter(runner)
        self.assertEqual(conv.start("a")[0], 202)
        self.wait(conv, "a", "preparing")
        self.assertEqual(conv.start("b")[0], 202)
        time.sleep(0.3)  # time enough for a second worker to pick "b" up, if there were one
        self.assertEqual(conv.state("b")["state"], "waiting")
        self.assertEqual(len(runner.calls), 1)
        runner.release.set()
        self.wait(conv, "a", "ready")
        self.wait(conv, "b", "ready")
        self.assertEqual(len(runner.calls), 2)

    def test_ready_file_renamed_from_part(self):
        conv = self.converter(FakeRunner())
        conv.start("a")
        self.wait(conv, "a", "ready")
        self.assertEqual(sorted(p.name for p in self.out.iterdir() if not p.name.startswith(".")), ["film.mp4"])
        self.assertTrue(conv.state("a")["path"].endswith("film.mp4"))
        self.assertEqual(conv.state("a")["progress"], 1.0)

    def test_failed_run_leaves_nothing(self):
        conv = self.converter(FakeRunner(code=1))
        conv.start("a")
        self.wait(conv, "a", "failed")
        self.assertEqual(list(self.out.iterdir()), [])

    def test_low_disk_507_no_partial(self):
        runner = FakeRunner()
        conv = self.converter(runner, free=1000)
        status, body = conv.start("a")
        self.assertEqual(status, 507)
        self.assertIn("needed", body)
        self.assertEqual(runner.calls, [])
        self.assertEqual(list(self.out.iterdir()), [])

    def test_existing_name_not_overwritten(self):
        (self.out / "film.mp4").write_bytes(b"older")
        conv = self.converter(FakeRunner())
        conv.start("a")
        self.wait(conv, "a", "ready")
        self.assertEqual((self.out / "film.mp4").read_bytes(), b"older")
        self.assertTrue((self.out / "film (2).mp4").exists())

    def test_originals_untouched(self):
        before = self.src.stat()
        conv = self.converter(FakeRunner())
        conv.start("a")
        self.wait(conv, "a", "ready")
        after = self.src.stat()
        self.assertEqual((before.st_size, before.st_mtime), (after.st_size, after.st_mtime))

    def test_unknown_item_404(self):
        self.assertEqual(self.converter(FakeRunner()).start("zzz")[0], 404)


class ConvertedCopiesTests(FolderCase):
    def make_copy(self):
        conv = self.converter(FakeRunner())
        conv.start("a")
        self.wait(conv, "a", "ready")
        return conv

    def test_converted_size(self):
        self.make_copy()
        (self.out / "mine.mov").write_bytes(b"y" * 50)   # the owner's own file in the same folder
        self.assertEqual(hc.converted(str(self.out)), {"count": 1, "bytes": len(b"converted")})

    def test_deleted_copy_not_counted(self):
        self.make_copy()
        (self.out / "film.mp4").unlink()
        self.assertEqual(hc.converted(str(self.out)), {"count": 0, "bytes": 0})

    def test_clear_removes_only_own_copies(self):
        self.make_copy()
        (self.out / "mine.mov").write_bytes(b"y" * 50)
        self.assertEqual(hc.clear_converted(str(self.out)), {"count": 1, "bytes": len(b"converted")})
        self.assertEqual(sorted(p.name for p in self.out.iterdir() if not p.name.startswith(".")), ["mine.mov"])
        self.assertTrue(self.src.exists())
        self.assertEqual(hc.converted(str(self.out)), {"count": 0, "bytes": 0})

    def test_clear_never_leaves_the_folder(self):
        # A copy list that names a file outside the folder (edited by hand) removes nothing there.
        outside = self.dir / "keep.mp4"
        outside.write_bytes(b"k")
        (self.out / hc.COPIES).write_text('["../keep.mp4", "/etc/hosts"]')
        hc.clear_converted(str(self.out))
        self.assertTrue(outside.exists())


class CommandTests(unittest.TestCase):
    def test_hardware_encoder_and_part_file(self):
        args = hc.command("ffmpeg", "h264", "/in/film.rmvb", "/out/film.mp4.part", probe("rv40", 1280, 720, "cook"))
        self.assertIn("h264_videotoolbox", args)
        self.assertEqual(args[-1], "/out/film.mp4.part")
        self.assertEqual(args[args.index("-f") + 1], "mp4")
        self.assertIn("pipe:1", args)

    def test_remux_copies_video(self):
        args = hc.command("ffmpeg", "remux", "/in/a.mkv", "/out/a.mp4.part", probe("hevc", 1920, 1080, "flac"))
        self.assertEqual(args[args.index("-c:v") + 1], "copy")
        self.assertIn("hvc1", args)
        self.assertEqual(args[args.index("-c:a") + 1], "aac")


class CanPrepareTests(unittest.TestCase):
    def test_can_prepare_false_without_folder(self):
        self.assertFalse(hc.can_prepare(None, "/bin/echo"))
        self.assertFalse(hc.can_prepare("/no/such/folder", "/bin/echo"))
        with tempfile.TemporaryDirectory() as d:
            self.assertTrue(hc.can_prepare(d, "/bin/echo"))
            self.assertFalse(hc.can_prepare(d, "/no/ffmpeg"))


if __name__ == "__main__":
    unittest.main()


FFMPEG = Path(__file__).resolve().parents[2] / "build/host-tools/out/bin/ffmpeg"


@unittest.skipUnless(FFMPEG.exists(), "bundled ffmpeg not built (scripts/fetch-host-tools.sh)")
class RealFfmpegTests(unittest.TestCase):
    def test_avi_becomes_hardware_h264_mp4(self):
        import json
        import subprocess
        d = Path(tempfile.mkdtemp())
        src = d / "clip.avi"
        subprocess.run([str(FFMPEG), "-hide_banner", "-loglevel", "error", "-f", "lavfi", "-i", "testsrc=size=1280x720:rate=25",
                        "-f", "lavfi", "-i", "sine", "-t", "3", "-c:v", "mpeg4", "-c:a", "mp2", str(src)], check=True)
        ffprobe = str(FFMPEG.with_name("ffprobe"))
        info = lambda f: json.loads(subprocess.run([ffprobe, "-v", "quiet", "-print_format", "json", "-show_streams", "-show_format", str(f)],
                                                   capture_output=True, text=True, check=True).stdout)
        conv = hc.Converter(hc.run_ffmpeg, str(d / "out"), hc.free_bytes, {"x": (str(src), info(src))}.get, ffmpeg=str(FFMPEG))
        self.assertEqual(conv.start("x")[0], 202)
        for _ in range(600):
            if conv.state("x")["state"] not in ("waiting", "preparing"):
                break
            time.sleep(0.1)
        self.assertEqual(conv.state("x")["state"], "ready")
        codecs = [s["codec_name"] for s in info(conv.state("x")["path"])["streams"]]
        self.assertEqual(codecs, ["h264", "aac"])
