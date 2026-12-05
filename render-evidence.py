"""Measure registered UIKit regions in actual PNGs, not in layout logs alone."""
import re
import sys
from pathlib import Path
from statistics import median

from PIL import Image

prefix, mode = sys.argv[1:]
log = Path(prefix + ".log").read_text()
num = r"([-+]?\d+(?:\.\d+)?)"
rect_regex = rf"\({num}, {num}, {num}, {num}\)"
window_matches = re.findall(rf"^UIKIT_SAMPLE_WINDOW settled {rect_regex} scale={num}$", log, re.M)
if len(window_matches) != 1:
    raise SystemExit("Missing or ambiguous settled window dimensions")
wx, wy, ww, wh, scale = map(float, window_matches[0])
regions = {
    key: tuple(map(float, rect))
    for key, *rect in re.findall(rf"^UIKIT_SAMPLE settled (\S+) {rect_regex}$", log, re.M)
}
targets = ("A", "B", "C", "D") if mode == "render-compare" else ("legacy",)
expected = (31, 194, 92) if mode == "render-compare" else (219, 56, 31)

def inspect(path):
    frame = Image.open(path).convert("RGB")
    if frame.size != (round(ww * scale), round(wh * scale)):
        raise ValueError(f"{path}: scale or orientation mismatch: {frame.size}")
    def crop(key, fractions):
        x, y, w, h = regions[key]
        if w <= 0 or h <= 0 or x < wx or y < wy or x+w > wx+ww or y+h > wy+wh:
            raise ValueError(f"{key}: rectangle not inside the screen")
        u, v, r, s = fractions
        return frame.crop(tuple(round(a * scale) for a in
            (x-wx+u*w, y-wy+v*h, x-wx+r*w, y-wy+s*h)))
    marker = list(crop("marker", (.7, .2, .95, .8)).get_flattened_data())
    result = tuple(round(median(rgb[i] for rgb in marker)) for i in range(3))
    if max(abs(x-y) for x,y in zip(result, expected)) > 25:
        raise ValueError(f"{path}: wrong marker pixels {result} expected {expected}")
    print(f"{Path(path).name} {frame.size}, calibrated marker RGB {result}")
    for key in targets:
        # Sample four interior strips away from the white symbol.
        strips = ([(.65, .25, .92, .75)] if key == "A" else
            [(.19,.42,.29,.58), (.71,.42,.81,.58), (.42,.19,.58,.29), (.42,.71,.58,.81)])
        ring = [rgb for strip in strips for rgb in crop(key, strip).get_flattened_data()]
        black = sum(max(rgb) <= 23 for rgb in ring) / len(ring)
        light = list(crop(key, (.32, .32, .68, .68)).get_flattened_data())
        white = sum(min(rgb) >= 235 for rgb in light) / len(light)
        print(f"  {key} {regions[key]}: black={black:.3%}; central white={white:.3%}")

inspect(prefix + ".png")
hierarchy = Path(prefix + "-hierarchy.png")
if hierarchy.is_file():
    try:
        inspect(hierarchy)
    except ValueError as exc:
        # UIKit hierarchy snapshots are a diagnostic counterpart, not display proof.
        print(f"Hierarchy snapshot not calibrated: {exc}")
else:
    print("No hierarchy snapshot was produced")
