#!/usr/bin/env python3
"""Draws the app icon everywhere it is needed. Requires rsvg-convert.

A T whose stem is cut like the tail of a speech bubble."""
import json, pathlib, subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
# On a 100 unit canvas, centred by eye.
T = "M24,27H76V41H58V73L42,61V41H24Z"

def png(dest, px, scale=1.0, radius=0):
    t = 50 * (1 - scale)
    edge = "" if not radius else f'<rect x=".6" y=".6" width="98.8" height="98.8" rx="{radius - .5}" fill="none" stroke="#fff" stroke-opacity=".13" stroke-width="1.2"/>'
    svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs>
<linearGradient id="b" x2="0" y2="1"><stop stop-color="#2B2C31"/><stop offset="1" stop-color="#0E0F11"/></linearGradient>
<linearGradient id="w" x2="0" y2="1"><stop stop-color="#fff"/><stop offset="1" stop-color="#CDCFD6"/></linearGradient></defs>
<rect width="100" height="100" rx="{radius}" fill="url(#b)"/>{edge}<g transform="translate({t:g} {t:g}) scale({scale:g})"><path d="{T}" fill="url(#w)"/></g></svg>"""
    dest.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["rsvg-convert", "-w", str(px), "-h", str(px), "-o", str(dest)], input=svg.encode(), check=True)

def vector(dest, size, scale):
    t = 50 * (1 - scale)
    dest.write_text(f'''<!-- Drawn by tool/make_icons.py -->
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="{size}dp" android:height="{size}dp" android:viewportWidth="100" android:viewportHeight="100">
    <group android:translateX="{t:g}" android:translateY="{t:g}" android:scaleX="{scale:g}" android:scaleY="{scale:g}">
        <path android:fillColor="#FFFFFFFF" android:pathData="{T}"/>
    </group>
</vector>
''')

web = ROOT / "web"
png(web / "favicon.png", 64, 1.18, 23)
for px in (192, 512):
    png(web / f"icons/Icon-{px}.png", px, 1, 23)
    png(web / f"icons/Icon-maskable-{px}.png", px, .86)

res = ROOT / "android/app/src/main/res"
for name, px in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
    png(res / f"mipmap-{name}/ic_launcher.png", px, 1, 23)
vector(res / "drawable/ic_launcher_fg.xml", 108, .62)
vector(res / "drawable/ic_launcher_mono.xml", 108, .62)
vector(res / "drawable/ic_stat_tacitly.xml", 24, 1.45)
(res / "drawable/ic_launcher_bg.xml").write_text("""<!-- Drawn by tool/make_icons.py -->
<shape xmlns:android="http://schemas.android.com/apk/res/android">
    <gradient android:angle="270" android:startColor="#2B2C31" android:endColor="#0E0F11"/>
</shape>
""")

ios = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for i in json.loads((ios / "Contents.json").read_text())["images"]:
    if "filename" in i:
        png(ios / i["filename"], round(float(i["size"].split("x")[0]) * int(i["scale"][0])))
