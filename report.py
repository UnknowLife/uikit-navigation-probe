"""Summarize synthetic captures; optional public log previews, no stored artifacts."""
import base64
import io
import json
import os
import re
import runpy
import sys
from pathlib import Path

from PIL import Image

check = runpy.run_path(str(Path(__file__).with_name("check-anchored-color.py")))
frame_from_log = check["frame_from_log"]
sample_luminance = check["sample_luminance"]
check_pairs = check["check_pairs"]
MODES = ("reference", "anchored", "diagnostic-paint")
MAX_PREVIEW = 25_000


def preview(path, frame, window):
    with Image.open(path) as image:
        scale = image.height / window[3]
        top = round((frame[1] - window[1] - 25) * scale)
        crop = image.crop((0, max(0, top), image.width, image.height)).convert("RGB")
    crop.thumbnail((540, 180), Image.Resampling.LANCZOS)
    buf = io.BytesIO()
    crop.save(buf, format="PNG", optimize=True)
    data = buf.getvalue()
    if len(data) > MAX_PREVIEW:
        buf = io.BytesIO()
        crop.quantize(colors=96).save(buf, format="PNG", optimize=True)
        data = buf.getvalue()
    if len(data) > MAX_PREVIEW:
        raise ValueError(f"Preview exceeds log limit: {path.name}")
    print(f"UIKIT_PREVIEW {path.name} {base64.b64encode(data).decode('ascii')}")


def verify_mode_image(path, mode):
    # A mode-specific colored stripe is in the app scene, not in the navigation.
    palette = {"reference": (31, 143, 219), "anchored": (173, 38, 209),
               "diagnostic-paint": (219, 56, 31), "diagnostic-scene": (31, 194, 92)}
    target = palette[mode]
    with Image.open(path) as image:
        pixels = image.convert("RGB")
        pixels.thumbnail((210, 460))
        count = sum(all(abs(a - b) <= 25 for a, b in zip(pixel, target))
                    for pixel in pixels.getdata())
    print(f"CAPTURE_MARKER {mode} matching_pixels={count}")
    if count < 30:
        raise ValueError(f"{mode}: expected visible mode marker missing")


def main(directory, profile, verify_markers=False):
    if profile not in ("diagnosis", "matrix"):
        raise ValueError(f"Invalid profile: {profile}")
    stems = ("medium-light",) if profile == "diagnosis" else tuple(
        f"{size}-{theme}" for size in ("small", "medium", "large") for theme in ("light", "dark")
    )
    diagnosis, missing = {}, []
    for stem in stems:
        diagnosis[stem] = {}
        for mode in MODES:
            prefix = f"{stem}-{mode}"
            log, png = (directory / f"{prefix}.{ext}" for ext in ("log", "png"))
            try:
                frame, window, _ = frame_from_log(log, mode)
                if verify_markers:
                    verify_mode_image(png, mode)
                lines = log.read_text().splitlines()
                settled = "UIKIT_CAPTURE_READY" in lines
                trace = next((line for line in reversed(lines) if line.startswith("UIKIT_DIAGNOSTIC ")), None)
                diagnosis[stem][mode] = dict(
                    settled=settled, trace=trace, **sample_luminance(png, frame, window)
                )
                if not settled or (mode != "reference" and trace is None):
                    missing.append(f"{prefix}: unsettled capture or absent trace")
                # Only three neutral crops per run. Full images stay on the runner.
                if stem == "medium-light" and os.environ.get("UIKIT_LOG_PREVIEWS") == "1":
                    preview(png, frame, window)
            except (OSError, ValueError) as error:
                missing.append(f"{prefix}: {error}")
    normal = {}
    if not missing:
        normal = check_pairs(directory)
        if set(normal) != set(stems):
            missing.append("Unexpected or incomplete acceptance cases")
    # Optional test-only control. Sample the identical tint layer off the system bar.
    scene_control = {}
    scene_log = directory / "medium-light-diagnostic-scene.log"
    if verify_markers and not scene_log.exists():
        missing.append("Required diagnostic-scene log is missing")
    if scene_log.exists():
        try:
            _, window, _ = frame_from_log(scene_log, "diagnostic-scene")
            lines = scene_log.read_text().splitlines()
            trace = next((line for line in reversed(lines) if line.startswith("UIKIT_DIAGNOSTIC ")), "")
            m = re.search(r"frame=\(([-.\d]+), ([-.\d]+), ([-.\d]+), ([-.\d]+)\)", trace)
            if "UIKIT_CAPTURE_READY" not in lines or not m or "attached=true hidden=false" not in trace:
                raise ValueError("Scene control did not reach stable visible state")
            frame = tuple(map(float, m.groups()))
            if verify_markers:
                verify_mode_image(directory / "medium-light-diagnostic-scene.png", "diagnostic-scene")
            scene_control = dict(trace=trace, frame=frame, **sample_luminance(
                directory / "medium-light-diagnostic-scene.png", frame, window))
            scene_control["reference_at_same_position"] = sample_luminance(
                directory / "medium-light-reference.png", frame, window)
        except (OSError, ValueError) as error:
            missing.append(f"diagnostic-scene: {error}")
    print(json.dumps({"profile": profile, "cases": diagnosis, "normal_checks": normal,
                      "scene_control": scene_control,
                      "incomplete": missing}, indent=2))
    if missing:
        return 2
    # Diagnosis alone never certifies the candidate; matrix verifies only pixels and synthetic hits.
    return int(profile == "matrix" and any(case["failures"] for case in normal.values()))


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), sys.argv[2], "--verify-capture-markers" in sys.argv[3:]))
