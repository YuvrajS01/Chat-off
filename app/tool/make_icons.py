#!/usr/bin/env python3
"""Draws the app icon everywhere it is needed. Requires rsvg-convert.

Two speech bubbles, one from each side. What they share is left open: the part
that is understood without being said."""
import json, pathlib, re, subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent

def bubble(x, y, d, tail, r=3.8):
    """A circle of diameter d with one corner nearly square, like a tail."""
    tl, tr, br, bl = (r if c == tail else d / 2 for c in ("tl", "tr", "br", "bl"))
    n = lambda v: f"{v:g}"
    return (f"M{n(x + tl)},{n(y)}H{n(x + d - tr)}A{n(tr)},{n(tr)} 0 0 1 {n(x + d)},{n(y + tr)}V{n(y + d - br)}A{n(br)},{n(br)} 0 0 1 {n(x + d - br)},{n(y + d)}"
            f"H{n(x + bl)}A{n(bl)},{n(bl)} 0 0 1 {n(x)},{n(y + d - bl)}V{n(y + tl)}A{n(tl)},{n(tl)} 0 0 1 {n(x + tl)},{n(y)}Z")

# On a 100 unit canvas. Keep in step with Mark in lib/ui/widgets.dart and the
# loading picture in web/index.html.
MARK = bubble(19, 22, 42, "bl") + bubble(39, 36, 42, "tr")

def png(dest, px, scale=1.0, radius=0):
    t = 50 * (1 - scale)
    edge = "" if not radius else f'<rect x=".6" y=".6" width="98.8" height="98.8" rx="{radius - .5}" fill="none" stroke="#fff" stroke-opacity=".13" stroke-width="1.2"/>'
    svg = f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs>
<linearGradient id="b" x2="0" y2="1"><stop stop-color="#2B2C31"/><stop offset="1" stop-color="#0E0F11"/></linearGradient>
<linearGradient id="w" x2="0" y2="1"><stop stop-color="#fff"/><stop offset="1" stop-color="#D9DBE1"/></linearGradient></defs>
<rect width="100" height="100" rx="{radius}" fill="url(#b)"/>{edge}<g transform="translate({t:g} {t:g}) scale({scale:g})"><path d="{MARK}" fill="url(#w)" fill-rule="evenodd"/></g></svg>"""
    dest.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["rsvg-convert", "-w", str(px), "-h", str(px), "-o", str(dest)], input=svg.encode(), check=True)

def vector(dest, size, scale):
    t = 50 * (1 - scale)
    dest.write_text(f'''<!-- Drawn by tool/make_icons.py -->
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="{size}dp" android:height="{size}dp" android:viewportWidth="100" android:viewportHeight="100">
    <group android:translateX="{t:g}" android:translateY="{t:g}" android:scaleX="{scale:g}" android:scaleY="{scale:g}">
        <path android:fillColor="#FFFFFFFF" android:fillType="evenOdd" android:pathData="{MARK}"/>
    </group>
</vector>
''')

web = ROOT / "web"
png(web / "favicon.png", 64, 1.14, 23)
for px in (192, 512):
    png(web / f"icons/Icon-{px}.png", px, 1, 23)
    png(web / f"icons/Icon-maskable-{px}.png", px, .86)

res = ROOT / "android/app/src/main/res"
for name, px in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
    png(res / f"mipmap-{name}/ic_launcher.png", px, 1, 23)
vector(res / "drawable/ic_launcher_fg.xml", 108, .62)
vector(res / "drawable/ic_launcher_mono.xml", 108, .62)
vector(res / "drawable/ic_stat_tacitly.xml", 24, 1.5)
(res / "drawable/ic_launcher_bg.xml").write_text("""<!-- Drawn by tool/make_icons.py -->
<shape xmlns:android="http://schemas.android.com/apk/res/android">
    <gradient android:angle="270" android:startColor="#2B2C31" android:endColor="#0E0F11"/>
</shape>
""")

ios = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for i in json.loads((ios / "Contents.json").read_text())["images"]:
    if "filename" in i:
        png(ios / i["filename"], round(float(i["size"].split("x")[0]) * int(i["scale"][0])))

# The picture shown while the web app loads, in the same shape.
page = web / "index.html"
page.write_text(re.sub(r'(<svg id="loading").*?</svg>', lambda m: f'{m[1]} viewBox="19 19 62 62" role="img" aria-label="Tacitly is loading"><path fill-rule="evenodd" d="{MARK}"/></svg>', page.read_text()))
