#!/usr/bin/env python3
"""Draws the app icon everywhere it is needed. Requires rsvg-convert.

Two speech bubbles, yours and theirs. The part they share is lit."""
import json, pathlib, subprocess

ROOT = pathlib.Path(__file__).resolve().parent.parent
GREEN, MINT, CORAL, WHITE = "#14503F", "#BFEBD8", "#FF9A76", "#FFFFFF"

def leaf(x, y, s, square, tip=3):
    r = {k: tip if k == square else s / 2 for k in ("tl", "tr", "br", "bl")}
    a = lambda k, X, Y: f"A{r[k]:g},{r[k]:g} 0 0 1 {X:g},{Y:g}"
    return (f"M{x+r['tl']:g},{y:g}H{x+s-r['tr']:g}{a('tr', x+s, y+r['tr'])}V{y+s-r['br']:g}{a('br', x+s-r['br'], y+s)}"
            f"H{x+r['bl']:g}{a('bl', x, y+s-r['bl'])}V{y+r['tl']:g}{a('tl', x+r['tl'], y)}Z")

# On a 100 unit canvas. The shared part is where the two circles cross:
# centres (36,42) and (64,58), radius 21.
A, B = leaf(15, 21, 42, "bl"), leaf(43, 37, 42, "br")
import math
d = math.hypot(28, 16); h = math.sqrt(21**2 - (d / 2) ** 2)
nx, ny = -16 / d * h, 28 / d * h
P, Q = (50 + nx, 50 + ny), (50 - nx, 50 - ny)
LENS = f"M{P[0]:.3f},{P[1]:.3f}A21,21 0 0 1 {Q[0]:.3f},{Q[1]:.3f}A21,21 0 0 1 {P[0]:.3f},{P[1]:.3f}Z"

def art(scale=1.0):
    t = 50 * (1 - scale)
    return (f'<g transform="translate({t:g} {t:g}) scale({scale:g})"><path d="{A}" fill="{MINT}"/>'
            f'<path d="{B}" fill="{CORAL}"/><path d="{LENS}" fill="{WHITE}"/></g>')

def png(dest, px, scale=1.0, radius=0):
    svg = (f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><rect width="100" height="100" rx="{radius}" fill="{GREEN}"/>{art(scale)}</svg>')
    dest.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["rsvg-convert", "-w", str(px), "-h", str(px), "-o", str(dest)], input=svg.encode(), check=True)

def vector(dest, size, paths, scale):
    t = 50 * (1 - scale)
    body = "".join(f'        <path android:fillColor="{c}" {extra}android:pathData="{p}"/>\n' for c, p, extra in paths)
    dest.write_text(f'''<!-- Drawn by tool/make_icons.py -->
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="{size}dp" android:height="{size}dp" android:viewportWidth="100" android:viewportHeight="100">
    <group android:translateX="{t:g}" android:translateY="{t:g}" android:scaleX="{scale:g}" android:scaleY="{scale:g}">
{body}    </group>
</vector>
''')

web = ROOT / "web"
png(web / "favicon.png", 64, 1.12, 24)
for px in (192, 512):
    png(web / f"icons/Icon-{px}.png", px, 1, 24)
    png(web / f"icons/Icon-maskable-{px}.png", px, .86)

res = ROOT / "android/app/src/main/res"
for name, px in dict(mdpi=48, hdpi=72, xhdpi=96, xxhdpi=144, xxxhdpi=192).items():
    png(res / f"mipmap-{name}/ic_launcher.png", px, 1, 24)
full = [(MINT, A, ""), (CORAL, B, ""), (WHITE, LENS, "")]
# One colour: the shared part is cut out, so the two bubbles still read as two.
cut = [("#FFFFFFFF", A + B, 'android:fillType="evenOdd" ')]
vector(res / "drawable/ic_launcher_fg.xml", 108, full, .68)
vector(res / "drawable/ic_launcher_mono.xml", 108, cut, .68)
vector(res / "drawable/ic_stat_tacitly.xml", 24, cut, 1.3)

ios = ROOT / "ios/Runner/Assets.xcassets/AppIcon.appiconset"
for i in json.loads((ios / "Contents.json").read_text())["images"]:
    if "filename" in i:
        png(ios / i["filename"], round(float(i["size"].split("x")[0]) * int(i["scale"][0])))
