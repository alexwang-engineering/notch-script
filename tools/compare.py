#!/usr/bin/env python3
"""Record NotchScript's self test and line its frames up with the CueNotch reference recording.

Writes cmp-open-N.jpg / cmp-close-N.jpg: each row pair is reference (top) and NotchScript (bottom)
at the same frame offset from the moment the ink leaves the notch (open) or the words start to go (close).
"""
import glob, os, subprocess, sys
from PIL import Image, ImageDraw

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
os.chdir(HERE)
CROP = "crop=1040:480:1190:0"


def sh(cmd):
    subprocess.run(cmd, shell=True, check=False)


def frames(video, start, dur, out):
    sh(f"rm -rf {out} && mkdir {out}")
    sh(f'ffmpeg -v error -ss {start} -t {dur} -i {video} -vsync 0 {out}/%03d.png')
    return sorted(glob.glob(f"{out}/*.png"))


def first_dark(paths, y=80, x=520):
    """Index of the first frame where the pixel just under the notch turns black."""
    for i, p in enumerate(paths):
        r, g, b = Image.open(p).convert("RGB").getpixel((x, y))
        if r + g + b < 45:
            return i
    return 0


def close_start(paths):
    """Index of the first frame where the text area starts to dim."""
    def bright(p):
        im = Image.open(p).convert("L").crop((120, 90, 920, 290))
        return sum(im.getdata()) / (800 * 200)
    base = bright(paths[0])
    for i, p in enumerate(paths):
        if bright(p) < base - 3:
            return i
    return 0


def record_mine():
    sh("rm -f mine.mp4")
    rec = subprocess.Popen(f'ffmpeg -v error -y -f avfoundation -capture_cursor 0 -framerate 60 -pixel_format nv12 '
                           f'-i "Capture screen 0:none" -t 16 -vf "{CROP}" -c:v libx264 -preset ultrafast -crf 8 mine.mp4',
                           shell=True)
    sh(f'sleep 1; rm -rf "{ROOT}/selftest"; "{ROOT}/build/NotchScript.app/Contents/MacOS/NotchScript" --selftest "{ROOT}/selftest" >/dev/null 2>&1')
    rec.wait()


def sheet(ref, mine, name, per=8, rows=3, step=1):
    n = min(len(ref), len(mine))
    idx = list(range(0, n, step))
    chunk = per * rows
    out = []
    for s in range(0, len(idx), chunk):
        part = idx[s:s + chunk]
        W, H = 260, 120
        img = Image.new("RGB", (per * W, rows * 2 * H + rows * 6), (200, 0, 0))
        d = ImageDraw.Draw(img)
        for k, i in enumerate(part):
            col, row = k % per, k // per
            y = row * (2 * H + 6)
            img.paste(Image.open(ref[i]).convert("RGB").resize((W, H)), (col * W, y))
            img.paste(Image.open(mine[i]).convert("RGB").resize((W, H)), (col * W, y + H))
            d.text((col * W + 4, y + 2), f"{i}", fill=(255, 255, 0))
        path = f"{name}-{s // chunk}.jpg"
        img.save(path, quality=88)
        out.append(path)
    return out


if __name__ == "__main__":
    if "--norecord" not in sys.argv:
        record_mine()
    ref_open = frames("cue.mp4", 8.40, 1.5, "ro")
    ref_close = frames("cue.mp4", 27.20, 0.9, "rc")
    mine_all = frames("mine.mp4", 0, 16, "ma")
    ro = first_dark(ref_open)
    mo = first_dark(mine_all)
    rc = close_start(ref_close)
    # the self test closes the prompter 11.4 s after it starts opening
    win = mine_all[mo + int(11.0 * 60): mo + int(12.4 * 60)]
    mc = close_start(win)
    print("ref open", ro, "mine open", mo, "ref close", rc, "mine close", mc)
    step = int(sys.argv[sys.argv.index("--step") + 1]) if "--step" in sys.argv else 2
    a = sheet(ref_open[ro:ro + 60], mine_all[mo:mo + 60], "cmp-open", step=step)
    b = sheet(ref_close[rc:rc + 36], win[mc:mc + 36], "cmp-close", step=step)
    print(" ".join(a + b))
