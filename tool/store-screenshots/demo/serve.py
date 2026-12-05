#!/usr/bin/env python3
"""Serves ./out over HTTP with Range support (the player seeks), on all interfaces.

    python3 tool/store-screenshots/demo/serve.py [port]
"""
import functools
import http.server
import pathlib
import re
import sys

OUT = pathlib.Path(__file__).resolve().parent / "out"


class Handler(http.server.SimpleHTTPRequestHandler):
    _remaining = None

    def send_head(self):
        rng = self.headers.get("Range")
        path = pathlib.Path(self.translate_path(self.path))
        m = re.match(r"bytes=(\d*)-(\d*)$", rng or "")
        if not m or not path.is_file():
            return super().send_head()
        size = path.stat().st_size
        if m[1]:
            start = int(m[1])
            end = int(m[2]) if m[2] else size - 1
        else:
            start, end = max(0, size - int(m[2])), size - 1
        end = min(end, size - 1)
        if start > end:
            self.send_error(416)
            return None
        f = path.open("rb")
        f.seek(start)
        self.send_response(206)
        self.send_header("Content-Type", self.guess_type(str(path)))
        self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Content-Length", str(end - start + 1))
        self.end_headers()
        self._remaining = end - start + 1
        return f

    def copyfile(self, source, outputfile):
        remaining = self._remaining
        if remaining is None:
            return super().copyfile(source, outputfile)
        while remaining > 0:
            chunk = source.read(min(65536, remaining))
            if not chunk:
                break
            outputfile.write(chunk)
            remaining -= len(chunk)
        self._remaining = None

    def end_headers(self):
        self.send_header("Accept-Ranges", "bytes")
        super().end_headers()


if __name__ == "__main__":
    port = int(sys.argv[1]) if len(sys.argv) > 1 else 8765
    handler = functools.partial(Handler, directory=str(OUT))
    http.server.ThreadingHTTPServer(("0.0.0.0", port), handler).serve_forever()
