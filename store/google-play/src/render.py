"""Renders feature-graphic.png (1024x500) from feature-graphic.html.

Run from the repository root: python3 store/google-play/src/render.py
Needs Python Playwright with Chromium (pip install playwright; playwright install chromium).
"""
import asyncio
import pathlib

from playwright.async_api import async_playwright

HERE = pathlib.Path(__file__).resolve().parent


async def main():
    async with async_playwright() as p:
        browser = await p.chromium.launch()
        page = await browser.new_page(viewport={"width": 1024, "height": 500})
        await page.goto((HERE / "feature-graphic.html").as_uri())
        await page.wait_for_timeout(300)
        await page.screenshot(path=str(HERE.parent / "feature-graphic.png"))
        await browser.close()


asyncio.run(main())
