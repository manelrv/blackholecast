"""Tests for icon.py: python3 -m unittest discover -s tool/app-icon (no browser or ImageMagick needed)."""
import contextlib, io, os, sys, tempfile, unittest
from unittest import mock

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import icon


def fake_render(svg, out, size):
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w") as f:
        f.write("new")


def fake_magick(*args):
    out = args[-1].split(":", 1)[-1]
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w") as f:
        f.write("new")


def fake_shot(body, shot, size, extra=()):
    fake_render(None, shot, size)


def snapshot(root):
    found = {}
    for dp, _, fs in os.walk(root):
        for f in fs:
            p = os.path.join(dp, f)
            with open(p) as fh:
                found[os.path.relpath(p, root)] = fh.read()
    return found


class AtomicGenerationTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.root = self.tmp.name
        for rel, name in [(icon.IOS, "Icon-App-1024x1024@1x.png"), (icon.IOS, "stale.png"),
                          (icon.IOS, "Contents.json"), (icon.MACOS, "app_icon_16.png"),
                          (icon.RES + "/mipmap-mdpi", "ic_launcher.png"),
                          (icon.RES + "/drawable", "ic_launcher_foreground.xml")]:
            os.makedirs(os.path.join(self.root, rel), exist_ok=True)
            with open(os.path.join(self.root, rel, name), "w") as f:
                f.write("old")
        for target, value in [("render", fake_render), ("magick", fake_magick), ("chrome_shot", fake_shot)]:
            p = mock.patch.object(icon, target, value)
            p.start()
            self.addCleanup(p.stop)

    def test_failure_leaves_existing_outputs_untouched(self):
        before = snapshot(self.root)

        def fail(body, shot, size, extra=()):
            raise icon.IconError("boom")

        with mock.patch.object(icon, "chrome_shot", fail):  # macOS renders after iOS and Android succeeded
            with self.assertRaisesRegex(icon.IconError, "boom"):
                icon.generate(root=self.root)
        self.assertEqual(snapshot(self.root), before)

    def test_main_exits_non_zero_with_message_on_failure(self):
        before = snapshot(self.root)

        def fail(*a, **k):
            raise icon.IconError("no headless browser found")

        err = io.StringIO()
        with mock.patch.object(icon, "chrome_shot", fail), mock.patch.object(icon, "ROOT", self.root), \
                mock.patch.object(icon, "generate", lambda t=None, root=self.root, _g=icon.generate: _g(t, root)), \
                contextlib.redirect_stderr(err):
            self.assertEqual(icon.main([]), 1)
        self.assertIn("icon generation failed: no headless browser found", err.getvalue())
        self.assertEqual(snapshot(self.root), before)

    def test_unknown_target_is_refused_before_rendering(self):
        before = snapshot(self.root)
        with self.assertRaisesRegex(icon.IconError, "unknown target"):
            icon.generate(["watch"], root=self.root)
        self.assertEqual(snapshot(self.root), before)

    def test_success_replaces_outputs_and_drops_stale_pngs(self):
        icon.generate(["ios", "android"], root=self.root)
        files = snapshot(self.root)
        self.assertEqual(files[f"{icon.IOS}/Icon-App-1024x1024@1x.png"], "new")
        self.assertNotIn(f"{icon.IOS}/stale.png", files)
        self.assertEqual(files[f"{icon.RES}/mipmap-mdpi/ic_launcher.png"], "new")
        self.assertIn("<vector", files[f"{icon.RES}/drawable/ic_launcher_foreground.xml"])
        self.assertEqual(files[f"{icon.MACOS}/app_icon_16.png"], "old")  # not a target
        self.assertFalse([f for f in files if f.endswith(".tmp")])


class ChromeLookupTest(unittest.TestCase):
    def test_env_var_wins(self):
        with tempfile.NamedTemporaryFile() as f, mock.patch.dict(os.environ, {"BHC_CHROME": f.name}):
            self.assertEqual(icon.find_chrome(), f.name)

    def test_missing_browser_is_a_clear_error(self):
        with mock.patch.dict(os.environ, {"BHC_CHROME": "", "CHROME": ""}), \
                mock.patch.object(icon.shutil, "which", return_value=None), \
                mock.patch.object(icon, "MACOS_CHROME", "/nonexistent"):
            with self.assertRaisesRegex(icon.IconError, "BHC_CHROME"):
                icon.find_chrome()


class MasterTest(unittest.TestCase):
    def test_dark_is_explicitly_the_light_artwork(self):
        self.assertEqual(icon.master_svg("dark"), icon.master_svg("light"))
        self.assertNotEqual(icon.master_svg("tinted"), icon.master_svg("light"))


if __name__ == "__main__":
    unittest.main()
