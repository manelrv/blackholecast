"""Generates the launcher icon (design/app-icon/01-orbit-ring.html, D30).

Writes the master SVGs, renders the iOS PNGs with headless Chrome, writes
the Android adaptive icon as vector drawables and the macOS icon set (the
artwork on a rounded rectangle with the standard margins and a soft shadow,
transparent corners), and the iOS launch screen mark (the ring alone, light
and dark, with its background colour). Run from the repo root:
python3 tool/app-icon/icon.py [ios|android|macos|launch ...]  (needs a Chromium-based browser and ImageMagick).

Generation is atomic: everything is rendered into a temporary directory and
only when every output succeeded are the files moved into place. On any
failure the existing icons stay untouched and the exit status is non-zero.

Browser: the BHC_CHROME or CHROME environment variable (a path), else the
first of google-chrome, google-chrome-stable, chromium, chromium-browser or
chrome on PATH, else the macOS Google Chrome app.
"""
import json, os, shutil, subprocess, sys, tempfile

VOID, RAISED, TEXT, MUTED, CORONA = "#05060A", "#131724", "#EEF0F6", "#A3ABC0", "#FFB454"
# Light theme variant (design/system.md): paper, muted ink and the darker amber.
PAPER, MUTED_LIGHT, CORONA_LIGHT = "#F6F1E7", "#5A5345", "#985000"
MACOS_CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CHROME_NAMES = ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome")
ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
IOS = "app/ios/Runner/Assets.xcassets/AppIcon.appiconset"
RES = "app/android/app/src/main/res"
MACOS = "app/macos/Runner/Assets.xcassets/AppIcon.appiconset"
LAUNCH = "app/ios/Runner/Assets.xcassets/LaunchImage.imageset"
LAUNCH_BACKGROUND = "app/ios/Runner/Assets.xcassets/LaunchBackground.colorset"


class IconError(Exception):
    """A generation step failed; nothing was replaced."""


def find_chrome():
    for var in ("BHC_CHROME", "CHROME"):
        path = os.environ.get(var)
        if path:
            if not os.path.isfile(path):
                raise IconError(f"{var}={path} is not a file")
            return path
    for name in CHROME_NAMES:
        found = shutil.which(name)
        if found:
            return found
    if os.path.isfile(MACOS_CHROME):
        return MACOS_CHROME
    raise IconError("no headless browser found: set BHC_CHROME to a Chrome/Chromium executable "
                    "or put google-chrome or chromium on PATH")


def magick(*args):
    out = args[-1].split(":", 1)[-1]
    os.makedirs(os.path.dirname(out), exist_ok=True)
    try:
        subprocess.run(["magick", *args], check=True, capture_output=True)
    except FileNotFoundError:
        raise IconError("ImageMagick (magick) not found on PATH")
    except subprocess.CalledProcessError as e:
        raise IconError(f"magick failed: {e.stderr.decode(errors='replace').strip()}")


# Geometry in a 100-unit square, one definition for every output: the track
# and the arc have radius 24, the satellite sits where the arc ends (about 300
# degrees from the top), the hole has radius 15, the glow radius 34.
C = 50
R_TRACK, R_HOLE, R_GLOW, R_SAT = 24, 15, 34, 4.2
SAT_X, SAT_Y = 29.2, 38
TRACK_W, ARC_W = 2.2, 5
# Opacities derived from one base per layer. The tinted (monochrome) track is
# a little stronger than the coloured one.
ALPHA_TRACK, ALPHA_TRACK_MONO, ALPHA_GLOW = .35, .45, .28
GLOW_STOPS = (.55, .72, 1)


def num(v):
    return f"{round(v, 3):g}"


def hex_alpha(a):
    return f"{round(a * 255):02X}"


ARC = f"M{C} {C - R_TRACK} A{R_TRACK} {R_TRACK} 0 1 1 {num(SAT_X)} {SAT_Y}"
ARC_XML = f"M{C},{C - R_TRACK} A{R_TRACK},{R_TRACK} 0 1,1 {num(SAT_X)},{SAT_Y}"
TRACK = f"M{C},{C - R_TRACK} a{R_TRACK},{R_TRACK} 0 1,1 0,{2 * R_TRACK} a{R_TRACK},{R_TRACK} 0 1,1 0,{-2 * R_TRACK}"
SATELLITE = (f"M{num(SAT_X)},{num(SAT_Y - R_SAT)} a{num(R_SAT)},{num(R_SAT)} 0 1,1 0,{num(2 * R_SAT)} "
             f"a{num(R_SAT)},{num(R_SAT)} 0 1,1 0,{num(-2 * R_SAT)}")
DISC = lambda r: f"M{C},{C - r} a{r},{r} 0 1,1 0,{2 * r} a{r},{r} 0 1,1 0,{-2 * r}"

# iOS 18 appearances. The dark icon deliberately uses the same coloured
# artwork as the default one (it is already dark); tinted is monochrome.
IOS_VARIANTS = (("light", "colour"), ("dark", "colour"), ("tinted", "mono"))


def master_svg(variant):
    """variant: one of the names in IOS_VARIANTS."""
    artwork = dict(IOS_VARIANTS)[variant]
    if artwork == "mono":
        return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">
<rect width="100" height="100" fill="#000"/>
<circle cx="{C}" cy="{C}" r="{R_TRACK}" fill="none" stroke="#fff" stroke-opacity="{num(ALPHA_TRACK_MONO)}" stroke-width="{TRACK_W}"/>
<path d="{ARC}" fill="none" stroke="#fff" stroke-width="{ARC_W}" stroke-linecap="round"/>
<circle cx="{num(SAT_X)}" cy="{SAT_Y}" r="{num(R_SAT)}" fill="#fff"/></svg>"""
    o1, o2, o3 = (num(o) for o in GLOW_STOPS)
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100"><defs>
<radialGradient id="bg" cx="50%" cy="46%" r="70%"><stop offset="0" stop-color="{RAISED}"/><stop offset="1" stop-color="{VOID}"/></radialGradient>
<radialGradient id="gl" cx="50%" cy="50%" r="50%"><stop offset="{o1}" stop-color="{CORONA}" stop-opacity="0"/><stop offset="{o2}" stop-color="{CORONA}" stop-opacity="{num(ALPHA_GLOW)}"/><stop offset="{o3}" stop-color="{CORONA}" stop-opacity="0"/></radialGradient></defs>
<rect width="100" height="100" fill="url(#bg)"/>
<circle cx="{C}" cy="{C}" r="{R_GLOW}" fill="url(#gl)"/>
<circle cx="{C}" cy="{C}" r="{R_TRACK}" fill="none" stroke="{MUTED}" stroke-opacity="{num(ALPHA_TRACK)}" stroke-width="{TRACK_W}"/>
<path d="{ARC}" fill="none" stroke="{CORONA}" stroke-width="{ARC_W}" stroke-linecap="round"/>
<circle cx="{C}" cy="{C}" r="{R_HOLE}" fill="{VOID}"/>
<circle cx="{num(SAT_X)}" cy="{SAT_Y}" r="{num(R_SAT)}" fill="{CORONA}"/></svg>"""


def chrome_shot(html_body, shot, size, extra=()):
    """Screenshots html_body (size x size px) with the headless browser."""
    with tempfile.TemporaryDirectory() as d:
        html = os.path.join(d, "i.html")
        with open(html, "w") as f:
            f.write(html_body)
        try:
            subprocess.run([find_chrome(), "--headless=new", "--disable-gpu", "--hide-scrollbars", *extra,
                            "--force-device-scale-factor=1", f"--window-size={size},{size}",
                            f"--screenshot={shot}", "file://" + html], check=True, capture_output=True)
        except subprocess.CalledProcessError as e:
            raise IconError(f"browser failed: {e.stderr.decode(errors='replace').strip()}")


def render(svg, out, size):
    with tempfile.TemporaryDirectory() as d:
        shot = os.path.join(d, "s.png")
        chrome_shot(f'<html><body style="margin:0"><div style="width:{size}px;height:{size}px">'
                    + svg.replace("<svg ", f'<svg width="{size}" height="{size}" ', 1) + "</div></body></html>",
                    shot, size)
        # Opaque RGB, exactly size x size (the App Store refuses alpha).
        magick(shot, "-crop", f"{size}x{size}+0+0", "+repage",
               "-background", VOID, "-alpha", "remove", "-alpha", "off", "PNG24:" + out)


def resize(src, out, px, fmt="PNG24"):
    args = [src, "-filter", "Lanczos", "-resize", f"{px}x{px}"]
    if fmt == "PNG24":
        args += ["-background", VOID, "-alpha", "remove", "-alpha", "off"]
    magick(*args, fmt + ":" + out)


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w") as f:
        f.write(text)


def write_json(path, data):
    write(path, json.dumps(data, indent=2) + "\n")


# Every platform step renders into `stage`, a directory laid out like the
# repository (paths relative to the root), never into the repository itself.
IOS_SIZES = [("20x20", "iphone", 2), ("20x20", "iphone", 3), ("29x29", "iphone", 1), ("29x29", "iphone", 2),
             ("29x29", "iphone", 3), ("40x40", "iphone", 2), ("40x40", "iphone", 3), ("60x60", "iphone", 2),
             ("60x60", "iphone", 3), ("20x20", "ipad", 1), ("20x20", "ipad", 2), ("29x29", "ipad", 1),
             ("29x29", "ipad", 2), ("40x40", "ipad", 1), ("40x40", "ipad", 2), ("76x76", "ipad", 1),
             ("76x76", "ipad", 2), ("83.5x83.5", "ipad", 2)]
IOS_MASTER = "Icon-App-1024x1024@1x.png"


def ios(stage, root):
    out = os.path.join(stage, IOS)
    images = []
    master = os.path.join(out, IOS_MASTER)
    render(master_svg("light"), master, 1024)
    for variant, _ in IOS_VARIANTS[1:]:
        render(master_svg(variant), os.path.join(out, f"Icon-App-1024x1024-{variant}.png"), 1024)
    done = set()
    for size, idiom, scale in IOS_SIZES:
        px = round(float(size.split("x")[0]) * scale)
        name = f"Icon-App-{size}@{scale}x.png"
        if name not in done:
            resize(master, os.path.join(out, name), px)
            done.add(name)
        images.append({"size": size, "idiom": idiom, "filename": name, "scale": f"{scale}x"})
    images.append({"size": "1024x1024", "idiom": "ios-marketing", "filename": IOS_MASTER, "scale": "1x"})
    # iOS 18 dark and tinted appearances (single-size universal entries).
    images.append({"size": "1024x1024", "idiom": "universal", "platform": "ios", "filename": IOS_MASTER})
    for variant, _ in IOS_VARIANTS[1:]:
        images.append({"appearances": [{"appearance": "luminosity", "value": variant}], "size": "1024x1024",
                       "idiom": "universal", "platform": "ios", "filename": f"Icon-App-1024x1024-{variant}.png"})
    write_json(os.path.join(out, "Contents.json"), {"images": images, "info": {"version": 1, "author": "xcode"}})


VECTOR = '<?xml version="1.0" encoding="utf-8"?>\n<!-- Launcher icon (design/app-icon/01-orbit-ring.html, D30); generated by tool/app-icon/icon.py. -->\n'


def argb(alpha, colour):
    return f"#{hex_alpha(alpha)}{colour.lstrip('#')}"


def android(stage, root):
    res = os.path.join(stage, RES)
    dr = os.path.join(res, "drawable")
    write(os.path.join(dr, "ic_launcher_background.xml"), VECTOR + f"""<vector xmlns:android="http://schemas.android.com/apk/res/android"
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
    o1, o2, o3 = (f"{o:g}" for o in GLOW_STOPS)
    glow = argb(ALPHA_GLOW, CORONA)
    clear = argb(0, CORONA)
    write(os.path.join(dr, "ic_launcher_foreground.xml"), VECTOR + f"""<vector xmlns:android="http://schemas.android.com/apk/res/android"
    xmlns:aapt="http://schemas.android.com/aapt"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    {group}
        <path android:pathData="{DISC(R_GLOW)}">
            <aapt:attr name="android:fillColor">
                <gradient android:type="radial" android:centerX="{C}" android:centerY="{C}" android:gradientRadius="{R_GLOW}">
                    <item android:offset="{o1}" android:color="{clear}"/>
                    <item android:offset="{o2}" android:color="{glow}"/>
                    <item android:offset="{o3}" android:color="{clear}"/>
                </gradient>
            </aapt:attr>
        </path>
        <path android:pathData="{TRACK}" android:strokeColor="{argb(ALPHA_TRACK, MUTED)}" android:strokeWidth="{TRACK_W}"/>
        <path android:pathData="{ARC_XML}" android:strokeColor="{CORONA}"
            android:strokeWidth="{ARC_W}" android:strokeLineCap="round"/>
        <path android:pathData="{DISC(R_HOLE)}" android:fillColor="{VOID}"/>
        <path android:pathData="{SATELLITE}" android:fillColor="{CORONA}"/>
    </group>
</vector>
""")
    write(os.path.join(dr, "ic_launcher_monochrome.xml"), VECTOR + f"""<vector xmlns:android="http://schemas.android.com/apk/res/android"
    android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
    {group}
        <path android:pathData="{TRACK}" android:strokeColor="{argb(ALPHA_TRACK_MONO, "#FFFFFF")}" android:strokeWidth="{TRACK_W}"/>
        <path android:pathData="{ARC_XML}" android:strokeColor="#FFFFFFFF"
            android:strokeWidth="{ARC_W}" android:strokeLineCap="round"/>
        <path android:pathData="{SATELLITE}" android:fillColor="#FFFFFFFF"/>
    </group>
</vector>
""")
    write(os.path.join(res, "mipmap-anydpi-v26", "ic_launcher.xml"), VECTOR + """<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/ic_launcher_background"/>
    <foreground android:drawable="@drawable/ic_launcher_foreground"/>
    <monochrome android:drawable="@drawable/ic_launcher_monochrome"/>
</adaptive-icon>
""")
    # Bitmap fallbacks (minSdk 26 always uses the adaptive icon; kept in sync).
    # From the master rendered in this run, else the committed one.
    master = os.path.join(stage, IOS, IOS_MASTER)
    if not os.path.exists(master):
        master = os.path.join(root, IOS, IOS_MASTER)
    for name, px in [("mdpi", 48), ("hdpi", 72), ("xhdpi", 96), ("xxhdpi", 144), ("xxxhdpi", 192)]:
        resize(master, os.path.join(res, f"mipmap-{name}", "ic_launcher.png"), px)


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


def macos(stage, root):
    out = os.path.join(stage, MACOS)
    with tempfile.TemporaryDirectory() as d:
        shot = os.path.join(d, "s.png")
        chrome_shot('<html><body style="margin:0;background:transparent"><div style="width:1024px;height:1024px">'
                    + macos_svg().replace("<svg ", '<svg width="1024" height="1024" ', 1) + "</div></body></html>",
                    shot, 1024, ("--default-background-color=00000000",))
        master = os.path.join(d, "m.png")
        magick(shot, "-crop", "1024x1024+0+0", "+repage", "PNG32:" + master)
        images = []
        for size, scale in MACOS_SIZES:
            px = size * scale
            name = f"app_icon_{px}.png"
            resize(master, os.path.join(out, name), px, "PNG32")
            images.append({"size": f"{size}x{size}", "idiom": "mac", "filename": name, "scale": f"{scale}x"})
    write_json(os.path.join(out, "Contents.json"), {"images": images, "info": {"version": 1, "author": "xcode"}})


# iOS launch screen (LaunchScreen.storyboard): the ring, arc and satellite on
# the theme background, no glow, cropped to the ring (viewBox 22..78), centred
# at 96 pt. Light and dark appearances, like the app's ThemeMode.system.
LAUNCH_PT = 96
LAUNCH_THEMES = {"light": (PAPER, MUTED_LIGHT, CORONA_LIGHT), "dark": (VOID, MUTED, CORONA)}


def launch_svg(theme):
    bg, track, accent = LAUNCH_THEMES[theme]
    return f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="22 22 56 56">
<rect x="22" y="22" width="56" height="56" fill="{bg}"/>
<circle cx="{C}" cy="{C}" r="{R_TRACK}" fill="none" stroke="{track}" stroke-opacity="{num(ALPHA_TRACK)}" stroke-width="{TRACK_W}"/>
<path d="{ARC}" fill="none" stroke="{accent}" stroke-width="{ARC_W}" stroke-linecap="round"/>
<circle cx="{num(SAT_X)}" cy="{SAT_Y}" r="{num(R_SAT)}" fill="{accent}"/></svg>"""


def colour_components(hex_colour):
    h = hex_colour.lstrip("#")
    return {"alpha": "1.000", "red": f"0x{h[0:2]}", "green": f"0x{h[2:4]}", "blue": f"0x{h[4:6]}"}


def launch(stage, root):
    out = os.path.join(stage, LAUNCH)
    images = []
    for theme, suffix in (("light", ""), ("dark", "Dark")):
        for scale in (1, 2, 3):
            name = f"LaunchImage{suffix}{'' if scale == 1 else f'@{scale}x'}.png"
            render(launch_svg(theme), os.path.join(out, name), LAUNCH_PT * scale)
            entry = {"idiom": "universal", "filename": name, "scale": f"{scale}x"}
            if theme == "dark":
                entry = {"appearances": [{"appearance": "luminosity", "value": "dark"}], **entry}
            images.append(entry)
    write_json(os.path.join(out, "Contents.json"), {"images": images, "info": {"version": 1, "author": "xcode"}})
    colours = [{"idiom": "universal", "color": {"color-space": "srgb", "components": colour_components(PAPER)}},
               {"idiom": "universal", "appearances": [{"appearance": "luminosity", "value": "dark"}],
                "color": {"color-space": "srgb", "components": colour_components(VOID)}}]
    write_json(os.path.join(stage, LAUNCH_BACKGROUND, "Contents.json"),
               {"colors": colours, "info": {"version": 1, "author": "xcode"}})


PLATFORMS = {"ios": (ios, IOS), "android": (android, None), "macos": (macos, MACOS), "launch": (launch, LAUNCH)}


def _unique_temp(dest, tag):
    """Exclusively creates an empty file beside dest with a unique name."""
    fd, path = tempfile.mkstemp(dir=os.path.dirname(dest), prefix="." + os.path.basename(dest) + ".", suffix="." + tag)
    os.close(fd)
    return path


def _remove_quietly(paths):
    for p in paths:
        try:
            os.remove(p)
        except OSError:
            pass


def commit(stage, root, targets):
    """Moves the staged files into the repository, all or nothing as far as
    the file system allows. Every destination is first copied beside its
    final place under a unique temporary name and every file it will replace
    is backed up; only then is each copy renamed over its destination. A
    failure before the renames removes every temporary file and touches no
    original; a failing rename restores the files already replaced. PNGs of
    an icon set that this run no longer produces are removed last."""
    pairs = []
    for dirpath, _, files in os.walk(stage):
        for name in files:
            src = os.path.join(dirpath, name)
            pairs.append((src, os.path.join(root, os.path.relpath(src, stage))))
    temps, backups = {}, {}
    try:
        for src, dest in pairs:
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            temps[dest] = _unique_temp(dest, "new")
            shutil.copyfile(src, temps[dest])
            shutil.copymode(src, temps[dest])
            if os.path.exists(dest):
                backups[dest] = _unique_temp(dest, "bak")
                shutil.copy2(dest, backups[dest])
    except BaseException:
        _remove_quietly(list(temps.values()) + list(backups.values()))
        raise
    replaced = []
    try:
        for _, dest in pairs:
            os.replace(temps[dest], dest)
            replaced.append(dest)
    except BaseException:
        for dest in replaced:
            try:
                if dest in backups:
                    os.replace(backups[dest], dest)
                else:
                    os.remove(dest)
            except OSError:
                pass
        _remove_quietly(list(temps.values()) + list(backups.values()))
        raise
    _remove_quietly(backups.values())
    for t in targets:
        rel = PLATFORMS[t][1]
        if rel is None:
            continue
        for f in os.listdir(os.path.join(root, rel)):
            if f.endswith(".png") and not os.path.exists(os.path.join(stage, rel, f)):
                os.remove(os.path.join(root, rel, f))


def generate(targets=None, root=ROOT):
    """Renders `targets` (default: every platform) into a temporary
    directory and, only if all of them succeeded, replaces the outputs under
    `root`. Raises IconError (existing icons untouched) on any failure."""
    targets = list(targets or PLATFORMS)
    for t in targets:
        if t not in PLATFORMS:
            raise IconError(f"unknown target {t!r} (use {', '.join(PLATFORMS)})")
    with tempfile.TemporaryDirectory(prefix="bhc-icon-") as stage:
        for t in targets:
            PLATFORMS[t][0](stage, root)
        commit(stage, root, targets)


def main(argv):
    # No argument: every platform. Otherwise only the named ones, e.g.
    # `icon.py macos` (the PNG output depends on the installed Chrome, so a
    # run for one platform should not rewrite the others).
    try:
        generate(argv)
    except (IconError, OSError) as e:
        print(f"icon generation failed: {e}", file=sys.stderr)
        return 1
    print("icon generated")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
