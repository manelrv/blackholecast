"""Generates the launcher icon (design/app-icon/01-orbit-ring.html, D30).

Writes the master SVGs, renders the iOS PNGs with headless Chrome, writes
the Android adaptive icon as vector drawables and the macOS icon set (the
artwork on a rounded rectangle with the standard margins and a soft shadow,
transparent corners). Run from the repo root:
python3 tool/app-icon/icon.py [ios|android|macos ...]  (needs Google Chrome and ImageMagick).
"""
import os, subprocess, tempfile

VOID, RAISED, TEXT, MUTED, CORONA = "#05060A", "#131724", "#EEF0F6", "#A3ABC0", "#FFB454"
CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
IOS = os.path.join(ROOT, "app/ios/Runner/Assets.xcassets/AppIcon.appiconset")
RES = os.path.join(ROOT, "app/android/app/src/main/res")
MACOS = os.path.join(ROOT, "app/macos/Runner/Assets.xcassets/AppIcon.appiconset")

# Geometry in a 100-unit square: track and arc radius 24, satellite where the
# arc ends (about 300 degrees from the top), hole radius 15.
ARC = "M50 26 A24 24 0 1 1 29.2 38"


def master_svg(variant):
    """variant: 'light' (default icon), 'dark' or 'tinted' (iOS 18)."""
    if variant == "tinted":
        return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
<rect width="100" height="100" fill="#000"/>
<circle cx="50" cy="50" r="24" fill="none" stroke="#fff" stroke-opacity=".45" stroke-width="2.2"/>
<path d="{ARC}" fill="none" stroke="#fff" stroke-width="5" stroke-linecap="round"/>
<circle cx="29.2" cy="38" r="4.2" fill="#fff"/></svg>"""
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs>
<radialGradient id="bg" cx="50%" cy="46%" r="70%"><stop offset="0" stop-color="{RAISED}"/><stop offset="1" stop-color="{VOID}"/></radialGradient>
<radialGradient id="gl" cx="50%" cy="50%" r="50%"><stop offset=".55" stop-color="{CORONA}" stop-opacity="0"/><stop offset=".72" stop-color="{CORONA}" stop-opacity=".28"/><stop offset="1" stop-color="{CORONA}" stop-opacity="0"/></radialGradient></defs>
<rect width="100" height="100" fill="url(#bg)"/>
<circle cx="50" cy="50" r="34" fill="url(#gl)"/>
<circle cx="50" cy="50" r="24" fill="none" stroke="{MUTED}" stroke-opacity=".35" stroke-width="2.2"/>
<path d="{ARC}" fill="none" stroke="{CORONA}" stroke-width="5" stroke-linecap="round"/>
<circle cx="50" cy="50" r="15" fill="{VOID}"/>
<circle cx="29.2" cy="38" r="4.2" fill="{CORONA}"/></svg>"""


def render(svg, out, size):
    with tempfile.TemporaryDirectory() as d:
        html = os.path.join(d, "i.html")
        with open(html, "w") as f:
            f.write(f'<html><body style="margin:0"><div style="width:{size}px;height:{size}px">'
                    + svg.replace("<svg ", f'<svg width="{size}" height="{size}" ', 1) + "</div></body></html>")
        shot = os.path.join(d, "s.png")
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                        "--force-device-scale-factor=1", f"--window-size={size},{size}",
                        f"--screenshot={shot}", "file://" + html], check=True, capture_output=True)
        # Opaque RGB, exactly size x size (the App Store refuses alpha).
        subprocess.run(["magick", shot, "-crop", f"{size}x{size}+0+0", "+repage",
                        "-background", VOID, "-alpha", "remove", "-alpha", "off", "PNG24:" + out], check=True)


IOS_SIZES = [("20x20", "iphone", 2), ("20x20", "iphone", 3), ("29x29", "iphone", 1), ("29x29", "iphone", 2),
             ("29x29", "iphone", 3), ("40x40", "iphone", 2), ("40x40", "iphone", 3), ("60x60", "iphone", 2),
             ("60x60", "iphone", 3), ("20x20", "ipad", 1), ("20x20", "ipad", 2), ("29x29", "ipad", 1),
             ("29x29", "ipad", 2), ("40x40", "ipad", 1), ("40x40", "ipad", 2), ("76x76", "ipad", 1),
             ("76x76", "ipad", 2), ("83.5x83.5", "ipad", 2)]


def ios():
    import json
    for f in os.listdir(IOS):
        if f.endswith(".png"):
            os.remove(os.path.join(IOS, f))
    images = []
    master = os.path.join(IOS, "Icon-App-1024x1024@1x.png")
    render(master_svg("light"), master, 1024)
    for variant in ("dark", "tinted"):
        render(master_svg(variant), os.path.join(IOS, f"Icon-App-1024x1024-{variant}.png"), 1024)
    done = set()
    for size, idiom, scale in IOS_SIZES:
        px = round(float(size.split("x")[0]) * scale)
        name = f"Icon-App-{size}@{scale}x.png"
        if name not in done:
            subprocess.run(["magick", master, "-filter", "Lanczos", "-resize", f"{px}x{px}",
                            "-background", VOID, "-alpha", "remove", "-alpha", "off",
                            "PNG24:" + os.path.join(IOS, name)], check=True)
            done.add(name)
        images.append({"size": size, "idiom": idiom, "filename": name, "scale": f"{scale}x"})
    images.append({"size": "1024x1024", "idiom": "ios-marketing", "filename": "Icon-App-1024x1024@1x.png", "scale": "1x"})
    # iOS 18 dark and tinted appearances (single-size universal entries).
    images.append({"size": "1024x1024", "idiom": "universal", "platform": "ios", "filename": "Icon-App-1024x1024@1x.png"})
    for variant in ("dark", "tinted"):
        images.append({"appearances": [{"appearance": "luminosity", "value": variant}], "size": "1024x1024",
                       "idiom": "universal", "platform": "ios", "filename": f"Icon-App-1024x1024-{variant}.png"})
    with open(os.path.join(IOS, "Contents.json"), "w") as f:
        json.dump({"images": images, "info": {"version": 1, "author": "xcode"}}, f, indent=2)
        f.write("\n")


VECTOR = '<?xml version="1.0" encoding="utf-8"?>\n<!-- Launcher icon (design/app-icon/01-orbit-ring.html, D30); generated by tool/app-icon/icon.py. -->\n'
TRACK = "M50,26 a24,24 0 1,1 0,48 a24,24 0 1,1 0,-48"
SATELLITE = "M29.2,33.8 a4.2,4.2 0 1,1 0,8.4 a4.2,4.2 0 1,1 0,-8.4"
DISC = lambda r: f"M50,{50 - r} a{r},{r} 0 1,1 0,{2 * r} a{r},{r} 0 1,1 0,{-2 * r}"


def android():
    dr = os.path.join(RES, "drawable")
    os.makedirs(dr, exist_ok=True)
    with open(os.path.join(dr, "ic_launcher_background.xml"), "w") as f:
        f.write(VECTOR + f"""<vector xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:aapt="http://schemas.android.com/aapt"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    <path android:pathData="M0,0h108v108h-108z">
        <aapt:attr name="android:fillColor">
            <gradient android:type="radial" android:centerX="54" android:centerY="50"
                android:gradientRadius="76" android:startColor="{RAISED}" android:endColor="{VOID}"/>
        </aapt:attr>
    </path>
</vector>
""")
    # Foreground: the 100-unit design in the 108 dp canvas (4 units of margin
    # each side); the ring (radius 26.5) sits inside the 33 dp safe zone.
    group = '<group android:translateX="4" android:translateY="4">'
    with open(os.path.join(dr, "ic_launcher_foreground.xml"), "w") as f:
        f.write(VECTOR + f"""<vector xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:aapt="http://schemas.android.com/aapt"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    {group}
        <path android:pathData="{DISC(34)}">
            <aapt:attr name="android:fillColor">
                <gradient android:type="radial" android:centerX="50" android:centerY="50" android:gradientRadius="34">
                    <item android:offset="0.55" android:color="#00FFB454"/>
                    <item android:offset="0.72" android:color="#47FFB454"/>
                    <item android:offset="1" android:color="#00FFB454"/>
                </gradient>
            </aapt:attr>
        </path>
        <path android:pathData="{TRACK}" android:strokeColor="#59A3ABC0" android:strokeWidth="2.2"/>
        <path android:pathData="M50,26 A24,24 0 1,1 29.2,38" android:strokeColor="{CORONA}"
            android:strokeWidth="5" android:strokeLineCap="round"/>
        <path android:pathData="{DISC(15)}" android:fillColor="{VOID}"/>
        <path android:pathData="{SATELLITE}" android:fillColor="{CORONA}"/>
    </group>
</vector>
""")
    with open(os.path.join(dr, "ic_launcher_monochrome.xml"), "w") as f:
        f.write(VECTOR + f"""<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    {group}
        <path android:pathData="{TRACK}" android:strokeColor="#73FFFFFF" android:strokeWidth="2.2"/>
        <path android:pathData="M50,26 A24,24 0 1,1 29.2,38" android:strokeColor="#FFFFFFFF"
            android:strokeWidth="5" android:strokeLineCap="round"/>
        <path android:pathData="{SATELLITE}" android:fillColor="#FFFFFFFF"/>
    </group>
</vector>
""")
    any_dir = os.path.join(RES, "mipmap-anydpi-v26")
    os.makedirs(any_dir, exist_ok=True)
    with open(os.path.join(any_dir, "ic_launcher.xml"), "w") as f:
        f.write(VECTOR + """<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
    <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>
</adaptive-icon>
""")
    # Bitmap fallbacks (minSdk 26 always uses the adaptive icon; kept in sync).
    master = os.path.join(IOS, "Icon-App-1024x1024@1x.png")
    for name, px in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
        subprocess.run(["magick", master, "-filter", "Lanczos", "-resize", f"{px}x{px}",
                        "-background", VOID, "-alpha", "remove", "-alpha", "off",
                        "PNG24:" + os.path.join(RES, f"mipmap-{name}", "ic_launcher.png")], check=True)


def macos_svg():
    """macOS Big Sur style: an 824 px rounded rectangle (radius 185) centred
    in the 1024 px canvas, which leaves the standard 100 px margin for the
    soft drop shadow. Same artwork as the iOS master."""
    art = master_svg("light").replace("<svg ", '<svg x="100" y="100" width="824" height="824" ', 1)
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024"><defs>
<filter id="sh" x="-10%" y="-10%" width="120%" height="125%"><feDropShadow dx="0" dy="10" stdDeviation="11" flood-color="#000" flood-opacity=".5"/></filter>
<clipPath id="c"><rect x="100" y="100" width="824" height="824" rx="185"/></clipPath></defs>
<rect x="100" y="100" width="824" height="824" rx="185" fill="{VOID}" filter="url(#sh)"/>
<g clip-path="url(#c)">{art}</g></svg>"""


MACOS_SIZES = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]


def macos():
    import json
    os.makedirs(MACOS, exist_ok=True)
    for f in os.listdir(MACOS):
        if f.endswith(".png"):
            os.remove(os.path.join(MACOS, f))
    with tempfile.TemporaryDirectory() as d:
        html = os.path.join(d, "i.html")
        with open(html, "w") as f:
            f.write('<html><body style="margin:0;background:transparent"><div style="width:1024px;height:1024px">'
                    + macos_svg().replace("<svg ", '<svg width="1024" height="1024" ', 1) + "</div></body></html>")
        shot = os.path.join(d, "s.png")
        subprocess.run([CHROME, "--headless=new", "--disable-gpu", "--hide-scrollbars",
                        "--default-background-color=00000000", "--force-device-scale-factor=1",
                        "--window-size=1024,1024", f"--screenshot={shot}", "file://" + html],
                       check=True, capture_output=True)
        master = os.path.join(d, "m.png")
        subprocess.run(["magick", shot, "-crop", "1024x1024+0+0", "+repage", "PNG32:" + master], check=True)
        images = []
        for size, scale in MACOS_SIZES:
            px = size * scale
            name = f"app_icon_{px}.png"
            subprocess.run(["magick", master, "-filter", "Lanczos", "-resize", f"{px}x{px}",
                            "PNG32:" + os.path.join(MACOS, name)], check=True)
            images.append({"size": f"{size}x{size}", "idiom": "mac", "filename": name, "scale": f"{scale}x"})
    with open(os.path.join(MACOS, "Contents.json"), "w") as f:
        json.dump({"images": images, "info": {"version": 1, "author": "xcode"}}, f, indent=2)
        f.write("\n")


if __name__ == "__main__":
    import sys
    # No argument: every platform. Otherwise only the named ones, e.g.
    # `icon.py macos` (the PNG output depends on the installed Chrome, so a
    # run for one platform should not rewrite the others).
    targets = sys.argv[1:] or ["ios", "android", "macos"]
    for t in targets:
        {"ios": ios, "android": android, "macos": macos}[t]()
    print("icon generated")
