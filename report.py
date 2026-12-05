"""Summarize synthetic captures; optional public log previews, no stored artifacts."""
import base64
import io
import json
import os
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


def main(directory, profile):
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
    print(json.dumps({"profile": profile, "cases": diagnosis, "normal_checks": normal,
                      "incomplete": missing}, indent=2))
    if missing:
        return 2
    # Diagnosis alone never certifies the candidate; matrix verifies only pixels and synthetic hits.
    return int(profile == "matrix" and any(case["failures"] for case in normal.values()))


if __name__ == "__main__":
    sys.exit(main(Path(sys.argv[1]), sys.argv[2]))
