#!/usr/bin/env python3
"""Generates the demo podcasts of the store screenshots into ./out.

    python3 tool/store-screenshots/demo/generate.py [--base URL] [--out DIR]

Needs macOS `say`, `ffmpeg` and Python Playwright with Chromium (for the
covers, like store/google-play/src/render.py). Writes:

  out/base.txt                  the --base of the feeds (run.sh regenerates when it differs)
  out/feeds/<slug>.xml          RSS 2.0 with Podcasting 2.0 tags, URLs under --base
  out/covers/<slug>.png         1400 x 1400, rendered from covers/<slug>.svg
  out/audio/<slug>/<n>.m4a      spoken by `say`, padded with room tone to the length in the feed
  out/transcripts/<slug>-<n>.vtt and out/chapters/<slug>-<n>.json
                                of the first episode of each podcast, cut from the real timing of the speech

Every text is invented (content.py). Publication dates are relative to the day
the script runs, so the newest episodes always look new.
"""
import argparse
import asyncio
import datetime as dt
import email.utils
import json
import pathlib
import subprocess
import tempfile
import wave
from xml.sax.saxutils import escape

from content import PODCASTS

HERE = pathlib.Path(__file__).resolve().parent
RATE = 24000
GAP = 0.45  # seconds between sentences
CHAPTER_GAP = 0.9  # seconds before a new chapter
LEAD = 0.6  # silence at the start


def run(*cmd):
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def speak(voice, text, dest):
    """Speaks `text` with the macOS voice into the mono 24 kHz wav `dest`."""
    with tempfile.TemporaryDirectory() as tmp:
        aiff = pathlib.Path(tmp) / "s.aiff"
        run("say", "-v", voice, "-o", str(aiff), "--", text)
        run("ffmpeg", "-y", "-i", str(aiff), "-ac", "1", "-ar", str(RATE), str(dest))


def read_frames(path):
    with wave.open(str(path), "rb") as w:
        return w.readframes(w.getnframes())


def build_audio(voice, script, out_m4a, minutes):
    """Returns (cues, chapters, seconds): cues = [(start, end, text)], chapters
    = [(start, title)] (times in seconds)."""
    cues, chapters, frames = [], [], bytearray()
    with tempfile.TemporaryDirectory() as tmp:
        for ci, (title, sentences) in enumerate(script):
            frames += b"\0\0" * int(RATE * (LEAD if ci == 0 else CHAPTER_GAP))
            if title:
                chapters.append((len(frames) / 2 / RATE if ci else 0.0, title))
            for si, text in enumerate(sentences):
                if si:
                    frames += b"\0\0" * int(RATE * GAP)
                wav = pathlib.Path(tmp) / f"{ci}-{si}.wav"
                speak(voice, text, wav)
                start = len(frames) / 2 / RATE
                frames += read_frames(wav)
                cues.append((start, len(frames) / 2 / RATE, text))
        speech = pathlib.Path(tmp) / "speech.wav"
        with wave.open(str(speech), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(RATE)
            w.writeframes(bytes(frames))
        total = max(minutes * 60, len(frames) / 2 / RATE + 5)
        # Speech, then room tone (quiet low-passed brown noise) for the whole length.
        run(
            "ffmpeg", "-y", "-i", str(speech),
            "-f", "lavfi", "-i", f"anoisesrc=color=brown:amplitude=0.04:sample_rate={RATE}:duration={total}",
            "-filter_complex",
            f"[0:a]apad=whole_dur={total}[s];[1:a]lowpass=f=900,volume=0.35[n];[s][n]amix=inputs=2:normalize=0",
            "-c:a", "aac", "-b:a", "32k", "-movflags", "+faststart", str(out_m4a),
        )
    return cues, chapters, total


def vtt_time(s):
    ms = round(s * 1000)
    return f"{ms // 3600000:02d}:{ms // 60000 % 60:02d}:{ms // 1000 % 60:02d}.{ms % 1000:03d}"


def clock(seconds):
    s = round(seconds)
    return f"{s // 3600:02d}:{s // 60 % 60:02d}:{s % 60:02d}"


async def render_covers(out):
    from playwright.async_api import async_playwright

    async with async_playwright() as p:
        browser = await p.chromium.launch()
        page = await browser.new_page(viewport={"width": 1400, "height": 1400})
        # Every cover: the demo podcasts and the Discover-only shows of the
        # screenshot test (covers without a feed).
        for cover in sorted((HERE / "covers").glob("*.svg")):
            svg = cover.read_text()
            await page.set_content(
                "<style>html,body{margin:0}svg{display:block;width:1400px;height:1400px}</style>" + svg
            )
            await page.screenshot(path=str(out / "covers" / f"{cover.stem}.png"))
        await browser.close()


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--base", default="http://10.0.2.2:8765", help="URL the app reaches out/ at")
    ap.add_argument("--out", default=str(HERE / "out"))
    args = ap.parse_args()
    base = args.base.rstrip("/")
    out = pathlib.Path(args.out)
    for d in ("feeds", "covers", "audio", "transcripts", "chapters"):
        (out / d).mkdir(parents=True, exist_ok=True)
    now = dt.datetime.now(dt.timezone.utc)
    (out / "base.txt").write_text(base)

    asyncio.run(render_covers(out))

    for pod in PODCASTS:
        slug = pod["slug"]
        (out / "audio" / slug).mkdir(exist_ok=True)
        items = []
        total_eps = len(pod["episodes"])
        for n, ep in enumerate(pod["episodes"], 1):
            m4a = out / "audio" / slug / f"{n}.m4a"
            cues, chapters, seconds = build_audio(pod["voice"], ep["script"], m4a, ep["minutes"])
            extras = ""
            if n == 1:
                vtt = ["WEBVTT", ""] + [
                    f"{vtt_time(a)} --> {vtt_time(b)}\n{t}\n" for a, b, t in cues
                ]
                (out / "transcripts" / f"{slug}-{n}.vtt").write_text("\n".join(vtt), encoding="utf-8")
                doc = {
                    "version": "1.2.0",
                    "chapters": [{"startTime": round(s, 1), "title": t} for s, t in chapters],
                }
                (out / "chapters" / f"{slug}-{n}.json").write_text(
                    json.dumps(doc, ensure_ascii=False, indent=2), encoding="utf-8"
                )
                extras = (
                    f'      <podcast:transcript url="{base}/transcripts/{slug}-{n}.vtt" '
                    f'type="text/vtt" language="{pod["lang"]}"/>\n'
                    f'      <podcast:chapters url="{base}/chapters/{slug}-{n}.json" '
                    f'type="application/json+chapters"/>\n'
                )
            published = now - dt.timedelta(days=ep["days_ago"], hours=3)
            items.append(
                f"""    <item>
      <title>{escape(ep["title"])}</title>
      <description>{escape(ep["summary"])}</description>
      <guid isPermaLink="false">bhc-demo-{slug}-{n}</guid>
      <pubDate>{email.utils.format_datetime(published)}</pubDate>
      <enclosure url="{base}/audio/{slug}/{n}.m4a" length="{m4a.stat().st_size}" type="audio/mp4"/>
      <itunes:duration>{clock(seconds)}</itunes:duration>
      <itunes:episode>{total_eps - n + 1}</itunes:episode>
      <itunes:episodeType>full</itunes:episodeType>
      <itunes:explicit>false</itunes:explicit>
{extras}    </item>"""
            )
        feed = f"""<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:itunes="http://www.itunes.com/dtds/podcast-1.0.dtd" xmlns:podcast="https://podcastindex.org/namespace/1.0" xmlns:content="http://purl.org/rss/1.0/modules/content/">
  <channel>
    <title>{escape(pod["title"])}</title>
    <link>{base}/</link>
    <description>{escape(pod["description"])}</description>
    <language>{pod["lang"]}</language>
    <itunes:author>{escape(pod["author"])}</itunes:author>
    <itunes:explicit>false</itunes:explicit>
    <itunes:type>episodic</itunes:type>
    <itunes:image href="{base}/covers/{slug}.png"/>
    <itunes:category text="{pod["category"]}"/>
    <podcast:person role="host">{escape(pod["author"])}</podcast:person>
{chr(10).join(items)}
  </channel>
</rss>
"""
        (out / "feeds" / f"{slug}.xml").write_text(feed, encoding="utf-8")
        print("wrote", slug)


if __name__ == "__main__":
    main()
