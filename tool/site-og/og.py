"""Generates the share-preview images site/assets/og/{en,es,ca}.jpg (1200x630).

Each image: void background with the soft glow, the orbit ring mark,
"BlackholeCast", the landing's headline in that language and the real iPhone player
screenshot (site/assets/screens/<lang>/player.webp, from store/app-store/screenshots) in a
phone frame. Content
stays inside the central 1000x530 so cropped previews keep it. Run from the
repo root:  python3 tool/site-og/og.py  (needs a Chromium-based browser and
ImageMagick).

Everything is rendered into a temporary directory first; only when all three
images succeeded are they copied beside their destinations and renamed over
them (each rename is atomic, so no image is ever left half written). A failure
while rendering or copying leaves the existing images untouched; the exit
status is non-zero on any failure. The images are committed, so git restores
them if a rename ever fails midway.

Browser: the BHC_CHROME or CHROME environment variable (a path), else the
first of google-chrome, google-chrome-stable, chromium, chromium-browser or
chrome on PATH, else the macOS Google Chrome app.
"""
import html, os, shutil, subprocess, sys, tempfile

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
SITE = os.path.join(ROOT, "site")
OUT = os.path.join(SITE, "assets", "og")
MACOS_CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"
CHROME_NAMES = ("google-chrome", "google-chrome-stable", "chromium", "chromium-browser", "chrome")
# The hero h1 of each landing page.
HEADLINES = {
    "en": "Listen to podcasts without anyone listening to you.",
    "es": "Escucha podcasts sin que nadie te escuche a ti.",
    "ca": "Escolta podcasts sense que ningú t'escolti a tu.",
}


class OgError(Exception):
    """A generation step failed; nothing was replaced."""


def find_chrome():
    for var in ("BHC_CHROME", "CHROME"):
        path = os.environ.get(var)
        if path:
            if not os.path.isfile(path):
                raise OgError(f"{var}={path} is not a file")
            return path
    for name in CHROME_NAMES:
        found = shutil.which(name)
        if found:
            return found
    if os.path.isfile(MACOS_CHROME):
        return MACOS_CHROME
    raise OgError("no headless browser found: set BHC_CHROME to a Chrome/Chromium executable "
                  "or put google-chrome or chromium on PATH")


def page(lang):
    def url(*parts):
        p = os.path.join(SITE, *parts)
        if not os.path.isfile(p):
            raise OgError(f"missing input file {p}")
        return "file://" + p
    bold = url("assets", "fonts", "SpaceGrotesk-Bold.ttf")
    mark = url("assets", "mark.svg")
    shot = url("assets", "screens", lang, "player.webp")
    return f"""<!doctype html><html><head><meta charset="utf-8"><style>
@font-face{{font-family:"SG";font-weight:700;src:url("{bold}")}}
html,body{{margin:0;width:1200px;height:630px;overflow:hidden}}
body{{position:relative;background:#05060A;font-family:"SG",sans-serif;color:#EEF0F6}}
.glow{{position:absolute;left:660px;top:-60px;width:760px;height:760px;
background:radial-gradient(closest-side,rgba(255,180,84,.30),rgba(255,180,84,0))}}
.base{{position:absolute;inset:0;background:radial-gradient(70% 90% at 70% 46%,rgba(19,23,36,.9),rgba(5,6,10,0))}}
svg.ring{{position:absolute;left:740px;top:35px;width:560px;height:560px;overflow:visible}}
.brand{{position:absolute;left:100px;top:84px;display:flex;align-items:center;gap:20px;font-size:38px;line-height:44px}}
.brand img{{width:72px;height:72px;border-radius:18px}}
h1{{position:absolute;left:100px;top:190px;width:600px;margin:0;font-weight:700;font-size:58px;line-height:64px;letter-spacing:-.01em}}
.url{{position:absolute;left:100px;bottom:80px;font-size:26px;line-height:32px;color:#A3ABC0}}
.phone{{position:absolute;left:828px;top:52px;width:230px;padding:10px;border-radius:44px;background:#05060A;
border:3px solid #2A3043;box-shadow:0 30px 60px rgba(0,0,0,.6)}}
.phone img{{display:block;width:230px;height:500px;border-radius:34px}}
</style></head><body>
<div class="base"></div><div class="glow"></div>
<svg class="ring" viewBox="0 0 600 600"><circle cx="300" cy="300" r="270" fill="none" stroke="#A3ABC0" stroke-opacity=".4" stroke-width="3"/>
<circle cx="300" cy="300" r="270" pathLength="100" transform="rotate(-90 300 300)" fill="none" stroke="#FFB454" stroke-width="5" stroke-linecap="round" stroke-dasharray="100 100" stroke-dashoffset="34"/>
<circle cx="300" cy="30" r="12" fill="#FFB454"/></svg>
<div class="brand"><img src="{mark}" alt=""><span>BlackholeCast</span></div>
<h1>{html.escape(HEADLINES[lang])}</h1>
<div class="url">blackholecast.com</div>
<div class="phone"><img src="{shot}" alt=""></div>
</body></html>"""


def render(lang, out, tmp):
    src = os.path.join(tmp, f"{lang}.html")
    shot = os.path.join(tmp, f"{lang}-shot.png")
    with open(src, "w") as f:
        f.write(page(lang))
    try:
        subprocess.run([find_chrome(), "--headless=new", "--disable-gpu", "--hide-scrollbars",
                        "--allow-file-access-from-files", "--force-device-scale-factor=1",
                        "--virtual-time-budget=3000", "--window-size=1200,700",
                        f"--screenshot={shot}", "file://" + src], check=True, capture_output=True)
    except subprocess.CalledProcessError as e:
        raise OgError(f"browser failed: {e.stderr.decode(errors='replace').strip()}")
    if not os.path.isfile(shot):
        raise OgError(f"browser wrote no screenshot for {lang}")
    try:
        # Opaque RGB 1200x630, no metadata (reproducible bytes). JPEG: the PNG
        # of these gradients is over 300 KB.
        subprocess.run(["magick", shot, "-crop", "1200x630+0+0", "+repage", "-background", "#05060A",
                        "-alpha", "remove", "-alpha", "off", "-strip", "-sampling-factor", "4:4:4",
                        "-quality", "90", "-interlace", "none", "JPEG:" + out], check=True, capture_output=True)
    except FileNotFoundError:
        raise OgError("ImageMagick (magick) not found on PATH")
    except subprocess.CalledProcessError as e:
        raise OgError(f"magick failed: {e.stderr.decode(errors='replace').strip()}")


def main():
    with tempfile.TemporaryDirectory() as tmp:
        outs = {}
        for lang in HEADLINES:
            outs[lang] = os.path.join(tmp, f"{lang}.jpg")
            render(lang, outs[lang], tmp)
        os.makedirs(OUT, exist_ok=True)
        staged = {}
        try:
            for lang, path in outs.items():
                staged[lang] = os.path.join(OUT, f".{lang}.jpg.new")
                shutil.copyfile(path, staged[lang])
        except OSError as e:
            for p in staged.values():
                if os.path.exists(p):
                    os.remove(p)
            raise OgError(f"could not stage the images: {e}")
        for lang, path in staged.items():
            os.replace(path, os.path.join(OUT, f"{lang}.jpg"))
            print(f"wrote site/assets/og/{lang}.jpg")


if __name__ == "__main__":
    try:
        main()
    except OgError as e:
        print(f"og.py: {e}", file=sys.stderr)
        sys.exit(1)
