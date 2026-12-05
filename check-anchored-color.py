"""Verify what the simulator actually drew at UIKit's public anchor.

Developer-side screenshot checker (Python 3 + Pillow), not linked into the app.
A layout log saying painted=true is insufficient.
"""
import json
import re
import statistics
import sys
from pathlib import Path

from PIL import Image

FRAME = re.compile(r"source=Optional\(\(([-.\d]+), ([-.\d]+), ([-.\d]+), ([-.\d]+)\)\)")
WINDOW = re.compile(r"window=\(([-.\d]+), ([-.\d]+), ([-.\d]+), ([-.\d]+)\)")


def frame_from_log(log_path, mode):
    marker = f"UIKIT_PROBE mode={mode} window="
    for line in reversed(log_path.read_text().splitlines()):
        if marker in line:
            frame, window = FRAME.search(line), WINDOW.search(line)
            if frame and window:
                return tuple(map(float, frame.groups())), tuple(map(float, window.groups())), line
    raise ValueError(f"No valid native anchor in {log_path.name}")


def sample_luminance(path, frame, window):
    with Image.open(path) as image:
        gray = image.convert("L")
    sx, sy = gray.width / window[2], gray.height / window[3]
    x, y, w, h = frame
    if not (w > 0 and h > 0 and window[0] <= x and window[1] <= y and
            x + w <= window[0] + window[2] and y + h <= window[1] + window[3]):
        raise ValueError(f"Native source outside captured window: {path.name}")
    bounds = (
        round((x - window[0]) * sx), round((y - window[1]) * sy),
        round((x + w - window[0]) * sx), round((y + h - window[1]) * sy),
    )
    crop = gray.crop(bounds)
    if min(crop.size) < 20:
        raise ValueError(f"Source is too small: {path.name}")
    ring, middle = [], []
    for py in range(crop.height):
        for px in range(crop.width):
            r2 = ((px / crop.width) - 0.5) ** 2 + ((py / crop.height) - 0.5) ** 2
            level = crop.getpixel((px, py))
            if 0.21 ** 2 < r2 < 0.38 ** 2:
                ring.append(level)
            elif r2 < 0.15 ** 2:
                middle.append(level)
    return {
        "ring_median": round(statistics.median(ring)),
        "central_white_fraction": round(sum(x >= 195 for x in middle) / len(middle), 3),
        "central_black_fraction": round(sum(x <= 60 for x in middle) / len(middle), 3),
    }


def check_pairs(directory):
    results = {}
    for anchored_log in sorted(directory.glob("*-anchored.log")):
        stem = anchored_log.name.removesuffix("-anchored.log")
        frame, window, trace = frame_from_log(anchored_log, "anchored")
        original, original_window, _ = frame_from_log(directory / f"{stem}-reference.log", "reference")
        if window != original_window:
            raise ValueError(f"Window frames differ: {stem}")
        before = sample_luminance(directory / f"{stem}-reference.png", original, window)
        after = sample_luminance(directory / f"{stem}-anchored.png", frame, window)
        failures = []
        if any(abs(a - b) > 1 for a, b in zip(original, frame)):
            failures.append("sourceGeometry")
        if "hitPreserved=true" not in trace:
            failures.append("nativeHit")
        if stem.endswith("-dark"):
            if after["ring_median"] < 219:
                failures.append("whiteActuallyRendered")
            if after["central_black_fraction"] < 0.015:
                failures.append("blackSymbolPixels")
        else:
            if after["ring_median"] > 85 or before["ring_median"] - after["ring_median"] < 6:
                failures.append("blackActuallyRendered")
            if after["central_white_fraction"] < 0.015:
                failures.append("whiteSymbolPixels")
        results[stem] = {"reference": before, "anchored": after, "failures": failures}
    if not results:
        raise ValueError("No matching screenshot pairs")
    return results


if __name__ == "__main__":
    try:
        cases = check_pairs(Path(sys.argv[1]))
        print(json.dumps(cases, indent=2))
        sys.exit(1 if any(x["failures"] for x in cases.values()) else 0)
    except (IndexError, OSError, ValueError) as error:
        print(str(error), file=sys.stderr)
        sys.exit(2)
