"""Measure registered UIKit regions in actual PNGs, not in layout logs alone."""
import re
import sys
from pathlib import Path
from statistics import median

from PIL import Image

prefix, mode = sys.argv[1:3]
verify = "--verify" in sys.argv[3:]
dark = prefix.endswith("-dark-anchored")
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
expected = {"render-compare": (31, 194, 92),
            "anchored": (173, 38, 209),
            "diagnostic-paint": (219, 56, 31)}[mode]

def inspect(path):
    frame = Image.open(path).convert("RGB")
    # simctl records native panel pixels, not necessarily UIKit's backing scale.
    # A 13 mini, for example, renders at 3x but captures at 1080 x 2340.
    sx, sy = frame.width / ww, frame.height / wh
    if (min(sx, sy) < 1 or frame.width > round(ww * scale) + 2
            or frame.height > round(wh * scale) + 2
            or abs(frame.height - wh * sx) > 2):
        raise ValueError(f"{path}: incompatible display dimensions: {frame.size} for {ww}x{wh} pt")
    def crop(key, fractions):
        x, y, w, h = regions[key]
        if w <= 0 or h <= 0 or x < wx or y < wy or x+w > wx+ww or y+h > wy+wh:
            raise ValueError(f"{key}: rectangle not inside the screen")
        u, v, r, s = fractions
        return frame.crop((
            round((x - wx + u*w) * sx), round((y - wy + v*h) * sy),
            round((x - wx + r*w) * sx), round((y - wy + s*h) * sy),
        ))
    marker = list(crop("marker", (.7, .2, .95, .8)).get_flattened_data())
    result = tuple(round(median(rgb[i] for rgb in marker)) for i in range(3))
    if max(abs(x-y) for x,y in zip(result, expected)) > 25:
        raise ValueError(f"{path}: wrong marker pixels {result} expected {expected}")
    print(f"{Path(path).name} {frame.size}, pixel/point {sx:.3f}x{sy:.3f}, calibrated marker RGB {result}")
    values = {}
    for key in targets:
        # Sample four interior strips away from the contrasting symbol.
        strips = ([(.65, .25, .92, .75)] if key == "A" else
            [(.19,.42,.29,.58), (.71,.42,.81,.58), (.42,.19,.58,.29), (.42,.71,.58,.81)])
        ring = [rgb for strip in strips for rgb in crop(key, strip).get_flattened_data()]
        center = list(crop(key, (.32, .32, .68, .68)).get_flattened_data())
        fill = (lambda rgb: min(rgb) >= 235) if dark else (lambda rgb: max(rgb) <= 23)
        glyph = (lambda rgb: max(rgb) <= 23) if dark else (lambda rgb: min(rgb) >= 235)
        fill_share = sum(map(fill, ring)) / len(ring)
        glyph_share = sum(map(glyph, center)) / len(center)
        colors = "white fill, black glyph" if dark else "black fill, white glyph"
        print(f"  {key} {regions[key]} ({colors}): fill={fill_share:.3%}; glyph={glyph_share:.3%}")
        values[key] = (fill_share, glyph_share)
    return values

values = inspect(prefix + ".png")
hierarchy = Path(prefix + "-hierarchy.png")
if hierarchy.is_file():
    try:
        inspect(hierarchy)
    except ValueError as exc:
        # UIKit hierarchy snapshots are a diagnostic counterpart, not display proof.
        print(f"Hierarchy snapshot not calibrated: {exc}")
else:
    print("No hierarchy snapshot was produced")

if verify:
    import runpy
    checker = runpy.run_path(str(Path(__file__).with_name("check-anchored-color.py")))
    get_frame = checker["frame_from_log"]
    reference_prefix = prefix.removesuffix("-anchored") + "-reference"
    frame, window, result = get_frame(Path(prefix + ".log"), "anchored")
    ref_frame, ref_window, reference = get_frame(Path(reference_prefix + ".log"), "reference")
    if window != ref_window or frame != ref_frame:
        raise SystemExit(f"Native source moved: {ref_frame} -> {frame}")
    # Exact same content scene and safe area as the untinted reference.
    middle = lambda line: line.split(" scene=", 1)[1].split(" source=", 1)[0]
    if middle(result) != middle(reference):
        raise SystemExit("Scene, safe area or tab bar frame changed")
    if "painted=true hitPreserved=true" not in result:
        raise SystemExit("Normal lifecycle and synthetic native hit guard did not pass")
    fill_share, glyph_share = values["legacy"]
    if fill_share < 0.99 or not 0.02 <= glyph_share <= 0.5:
        raise SystemExit("Expected theme fill or contrasting symbol did not render")
    color = (31, 143, 219)
    with Image.open(reference_prefix + ".png") as image:
        pixels = image.convert("RGB")
        pixels.thumbnail((210, 460))
        matched = sum(all(abs(a-b) <= 23 for a,b in zip(p, color))
                      for p in pixels.get_flattened_data())
        if matched < 30:
            raise SystemExit("Wrong reference screenshot")
    if "--verify-selection" in sys.argv[3:]:
        def selection_frame(contents):
            matches = re.findall(rf"^UIKIT_SELECTED_FRAME Optional\({rect_regex}\)$", contents, re.M)
            if not matches:
                raise ValueError("Selected native tab frame is missing")
            return tuple(map(float, matches[-1]))

        selected = selection_frame(log)
        original = selection_frame(Path(reference_prefix + ".log").read_text())
        if any(abs(a - b) > 0.1 for a, b in zip(selected, original)):
            raise SystemExit(f"Native selected-tab frame changed: {original} -> {selected}")
        ax, ay, aw, ah = selected
        if not (aw > 0 and ah > 0 and wx <= ax and wy <= ay and ax+aw <= wx+ww and ay+ah <= wy+wh):
            raise SystemExit("Selected item frame lies outside the captured window")
        # Square SF Symbol in the fixture's second tab; measure its center, not the capsule.
        with Image.open(prefix + ".png") as image:
            pixels = image.convert("RGB")
            sx, sy = pixels.width / ww, pixels.height / wh
            cx, cy = round((ax-wx+aw*0.5)*sx), round((ay-wy+ah*0.35)*sy)
            patch = [pixels.getpixel((cx+dx, cy+dy)) for dx in (-2, 0, 2) for dy in (-2, 0, 2)]
            good = sum(min(rgb) >= 210 if dark else max(rgb) <= 40 for rgb in patch)
            if good < 8:
                raise SystemExit(f"Selected SF Symbol is not monochrome theme contrast: {patch}")
        print(f"SELECTION VERIFIED: Apple's frame {selected}; lower screen gap {wh-frame[1]-frame[3]:.2f} pt")
    print("VERIFIED: same native geometry, correct theme contrast, and synthetic hit guard")
