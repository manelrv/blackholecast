import contextlib
import io
import json
import os
import tempfile
import unittest
from datetime import datetime, timezone

import check

OURS = ["104.21.91.186", "172.67.177.212"]
T1 = datetime(2026, 12, 5, 20, 0, tzinfo=timezone.utc)
T2 = datetime(2026, 12, 5, 20, 10, tzinfo=timezone.utc)


def make_fetch(lists):
    def fetch(url):
        key = url.rsplit("blocked-", 1)[1][: -len(".txt")]
        if key not in lists:
            raise OSError("unreachable " + url)
        return "\n".join(lists[key]) + "\n"
    return fetch


def resolve(host):
    assert host == "api.blackholecast.com"
    return OURS


class BuildStatusTest(unittest.TestCase):
    def build(self, lists, previous=None, now=T1):
        return check.build_status(previous, now, resolve, make_fetch(lists))

    def test_not_blocked(self):
        status = self.build({"any": ["1.1.1.1"]})
        self.assertEqual(status, {
            "schema": 1, "blocked": False, "isps": [], "ips": [], "since": None,
            "checkedAt": "2026-12-05T20:00:00Z", "source": "https://hayahora.futbol",
        })

    def test_blocked_with_isp_names(self):
        status = self.build({
            "any": [OURS[0]], "movistar": [OURS[0]], "digi": [OURS[0], "9.9.9.9"],
            "vodafone": [], "orange": ["8.8.8.8"], "masmovil": [OURS[0]],
        })
        self.assertTrue(status["blocked"])
        self.assertEqual(status["isps"], ["Movistar", "DIGI", "MásMóvil"])
        self.assertEqual(status["ips"], [OURS[0]])
        self.assertEqual(status["since"], "2026-12-05T20:00:00Z")

    def test_only_our_ips_count(self):
        lists = {"any": ["104.21.91.187", "172.67.177.211"]}  # neighbours
        status = self.build(lists)
        self.assertFalse(status["blocked"])
        self.assertEqual(status["ips"], [])

    def test_since_kept_while_blocked(self):
        lists = {"any": [OURS[1]], "movistar": [OURS[1]], "digi": [], "vodafone": [],
                 "orange": [], "masmovil": []}
        first = self.build(lists, now=T1)
        second = self.build(lists, previous=first, now=T2)
        self.assertEqual(second["since"], "2026-12-05T20:00:00Z")
        self.assertEqual(second["checkedAt"], "2026-12-05T20:10:00Z")

    def test_since_reset_after_unblocking(self):
        lists = {"any": [OURS[1]], "movistar": [OURS[1]], "digi": [], "vodafone": [],
                 "orange": [], "masmovil": []}
        blocked = self.build(lists, now=T1)
        free = self.build({"any": []}, previous=blocked, now=T2)
        self.assertIsNone(free["since"])
        again = self.build(lists, previous=free, now=datetime(2026, 12, 6, tzinfo=timezone.utc))
        self.assertEqual(again["since"], "2026-12-06T00:00:00Z")


class RunTest(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.TemporaryDirectory()
        self.addCleanup(self.dir.cleanup)
        self.path = os.path.join(self.dir.name, "status.json")

    def write(self, data):
        with open(self.path, "w", encoding="utf-8") as handle:
            handle.write(data)

    def read(self):
        with open(self.path, encoding="utf-8") as handle:
            return handle.read()

    def test_changed_flag(self):
        free = make_fetch({"any": []})
        changed, _ = check.run(self.path, self.path, T1, resolve, free)
        self.assertTrue(changed)  # no previous file
        changed, _ = check.run(self.path, self.path, T2, resolve, free)
        self.assertFalse(changed)  # only checkedAt moved
        self.assertEqual(json.loads(self.read())["checkedAt"], "2026-12-05T20:10:00Z")
        blocked = make_fetch({"any": [OURS[0]], "movistar": [OURS[0]], "digi": [],
                              "vodafone": [], "orange": [], "masmovil": []})
        changed, _ = check.run(self.path, self.path, T2, resolve, blocked)
        self.assertTrue(changed)

    def test_hayahora_failure_exits_non_zero_and_leaves_file(self):
        self.write('{"schema": 1, "blocked": false}\n')
        before = self.read()
        code = check.main([self.path], resolve, make_fetch({}))
        self.assertEqual(code, 1)
        self.assertEqual(self.read(), before)

    def test_failure_without_previous_creates_nothing(self):
        code = check.main([self.path], resolve, make_fetch({}))
        self.assertEqual(code, 1)
        self.assertFalse(os.path.exists(self.path))

    def test_isp_list_failure_is_not_fatal(self):
        # movistar missing (error), digi malformed, vodafone fine.
        def fetch(url):
            if url.endswith("blocked-any.txt"):
                return OURS[0] + "\n"
            if url.endswith("blocked-movistar.txt"):
                raise OSError("404")
            if url.endswith("blocked-digi.txt"):
                return "<html>oops</html>\n"
            if url.endswith("blocked-vodafone.txt"):
                return OURS[0] + "\n"
            return "\n"
        status = check.build_status(None, T1, resolve, fetch)
        self.assertTrue(status["blocked"])
        self.assertEqual(status["isps"], ["Vodafone"])

    def test_all_isp_lists_failing_still_publishes_blocked(self):
        def fetch(url):
            if url.endswith("blocked-any.txt"):
                return OURS[0] + "\n"
            raise OSError("down")
        status = check.build_status(None, T1, resolve, fetch)
        self.assertTrue(status["blocked"])
        self.assertEqual(status["isps"], [])

    def test_malformed_any_list_fails_closed(self):
        self.write("{}")
        for body in ("<html>error</html>", OURS[0] + "\nnot-an-ip"):
            code = check.main([self.path], resolve, lambda url, b=body: b)
            self.assertEqual(code, 1)
            self.assertEqual(self.read(), "{}")

    def test_comments_blank_lines_and_ipv6_are_accepted(self):
        text = "# header\n\n2606:4700::1\n" + OURS[0] + "\n"
        self.assertEqual(check.parse_ips(text), {"2606:4700::1", OURS[0]})

    def run_main(self, fetch):
        out = io.StringIO()
        with contextlib.redirect_stdout(out):
            code = check.main([self.path], resolve, fetch)
        self.assertEqual(code, 0)
        return out.getvalue().splitlines()[-1]

    def test_publish_rule(self):
        free = make_fetch({"any": []})
        blocked = make_fetch({"any": [OURS[0]], "movistar": [OURS[0]], "digi": [],
                              "vodafone": [], "orange": [], "masmovil": []})
        # First run: state "changed" (no previous file).
        self.assertEqual(self.run_main(free), "publish=true")
        # Unblocked and unchanged: nothing to publish.
        self.assertEqual(self.run_main(free), "publish=false")
        # Becomes blocked: changed.
        self.assertEqual(self.run_main(blocked), "publish=true")
        # Still blocked, same state: republished to refresh checkedAt.
        self.assertEqual(self.run_main(blocked), "publish=true")
        # Unblocked again: changed.
        self.assertEqual(self.run_main(free), "publish=true")
        self.assertEqual(self.run_main(free), "publish=false")

    def test_out_leaves_previous_untouched(self):
        self.write('{"schema": 1}')
        out = os.path.join(self.dir.name, "out.json")
        code = check.main([self.path, "--out", out], resolve, make_fetch({"any": []}))
        self.assertEqual(code, 0)
        self.assertEqual(self.read(), '{"schema": 1}')
        with open(out, encoding="utf-8") as handle:
            self.assertFalse(json.load(handle)["blocked"])


if __name__ == "__main__":
    unittest.main()
