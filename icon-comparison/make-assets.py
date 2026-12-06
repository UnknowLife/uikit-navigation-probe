"""Generate neutral, original icon art, with no external assets or dependencies."""
import json
import struct
import sys
import zlib
from pathlib import Path

target, variant = Path(sys.argv[1]), sys.argv[2]
assert variant in ("composer", "catalog")
size = 1024
black = "srgb:0.00000,0.00000,0.00000,1.00000"
white = "srgb:1.00000,1.00000,1.00000,1.00000"

def dump(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, indent=2) + "\n")

def chunk(kind, data):
    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

def png(path, alternate, fg, bg=None):
    path.parent.mkdir(parents=True, exist_ok=True)
    rows = bytearray()
    for y in range(size):
        rows.append(0)
        for x in range(size):
            inside = ((x-512)**2+(y-512)**2 < 248**2 if alternate else abs(x-512)+abs(y-512)<335)
            color = fg if inside else bg
            rows.extend((color, color, color, 255) if color is not None else (0,0,0,0))
    path.write_bytes(b"\x89PNG\r\n\x1a\n" +
        chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 6, 0, 0, 0)) +
        chunk(b"IDAT", zlib.compress(rows, 9)) + chunk(b"IEND", b""))

for name, alternate in (("ProbePrimary", False), ("ProbeAlternate", True)):
    if variant == "composer":
        icon = target / (name + ".icon")
        png(icon / "Assets" / "Shape.png", alternate, 0 if alternate else 255)
        variations = lambda normal, dark, mono: [
            {"value": {"solid": normal}},
            {"appearance": "dark", "value": {"solid": dark}},
            {"appearance": "tinted", "value": {"solid": mono}},
        ]
        dump(icon / "icon.json", {
            "fill-specializations": variations(white if alternate else black, black, black),
            "groups": [{"layers": [{"image-name": "Shape.png", "name": "Shape", "glass": False,
                                     "fill-specializations": variations(black if alternate else white, white, white)}],
                        "specular": False, "translucency": {"enabled": False, "value": 0.5}}],
            "supported-platforms": {"circles": ["watchOS"], "squares": "shared"},
        })
    else:
        catalog = target / "Assets.xcassets"
        dump(catalog / "Contents.json", {"info": {"author": "xcode", "version": 1}})
        icon = catalog / (name + ".appiconset")
        entries = []
        for appearance in ("default", "dark", "tinted"):
            filename = appearance + ".png"
            png(icon / filename, alternate, 0 if alternate and appearance=="default" else 255,
                255 if alternate and appearance=="default" else 0)
            entry = {"filename": filename, "idiom": "universal", "platform": "ios", "size": "1024x1024"}
            if appearance != "default":
                entry["appearances"] = [{"appearance": "luminosity", "value": appearance}]
            entries.append(entry)
        dump(icon / "Contents.json", {"images": entries, "info": {"author": "xcode", "version": 1}})
