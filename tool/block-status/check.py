#!/usr/bin/env python3
"""Publishes whether Spanish ISPs currently block the IPs of api.blackholecast.com.

Resolves the current IPv4 addresses of the API host, crosses them with the
public lists of hayahora.futbol (IPs blocked right now, overall and per ISP)
and writes status.json.

Contract of status.json (the app reads it, only when it cannot reach the
server, from
https://raw.githubusercontent.com/manelrv/blackholecast/block-status/status.json):

    {"schema": 1, "blocked": true, "isps": ["Movistar", "DIGI"],
     "ips": ["104.21.91.186"], "since": "2026-12-05T19:55:00Z",
     "checkedAt": "2026-12-05T20:10:00Z", "source": "https://hayahora.futbol"}

- schema is 1; the app ignores other values and unknown fields.
- ips: our IPs that are blocked now; isps: display names of the ISPs blocking
  them (Movistar, DIGI, Vodafone, Orange, MásMóvil); since: when the block was
  first seen (null when not blocked); checkedAt: UTC time of this check.
- The app trusts the file only when blocked is true and checkedAt is at most
  30 minutes old, so a blocked status is republished on every run.

Usage: check.py PREVIOUS_STATUS_JSON [--out PATH]

PREVIOUS_STATUS_JSON is read to keep `since` across runs (a missing or invalid
file counts as "no previous status"). The result is written to --out, or over
PREVIOUS_STATUS_JSON when --out is not given. The last line printed is
`publish=true` or `publish=false`: publish when blocked, isps or ips differ
from the previous status, or when the new status is blocked. If the host cannot
be resolved or the blocked-any list cannot be read or is malformed, nothing is
written and the exit code is 1 (the previous status is kept). Per-ISP lists
are display detail: one that fails is skipped.
"""

import argparse
import ipaddress
import json
import socket
import sys
import urllib.request
from datetime import datetime, timezone

HOST = "api.blackholecast.com"
SOURCE = "https://hayahora.futbol"
LIST_URL = SOURCE + "/estado/blocked-{}.txt"
# Display name -> hayahora list name, in output order.
ISPS = (
    ("Movistar", "movistar"),
    ("DIGI", "digi"),
    ("Vodafone", "vodafone"),
    ("Orange", "orange"),
    ("MásMóvil", "masmovil"),
)
TIMEOUT = 20
USER_AGENT = "BlackholeCast-block-status (+https://github.com/manelrv/blackholecast)"


def resolve(host):
    """IPv4 addresses of host, sorted."""
    infos = socket.getaddrinfo(host, 443, socket.AF_INET, socket.SOCK_STREAM)
    return sorted({info[4][0] for info in infos})


def fetch(url):
    """Body of url as text."""
    request = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    with urllib.request.urlopen(request, timeout=TIMEOUT) as response:
        return response.read().decode("utf-8")


def parse_ips(text):
    """Set of addresses in a list; ValueError when a line is not an IP."""
    ips = set()
    for line in text.splitlines():
        line = line.strip()
        if line and not line.startswith("#"):
            ips.add(str(ipaddress.ip_address(line)))
    return ips


def iso(moment):
    return moment.strftime("%Y-%m-%dT%H:%M:%SZ")


def build_status(previous, now, resolve_fn=resolve, fetch_fn=fetch):
    """New status dict. Raises when the host or hayahora cannot be read."""
    ours = set(resolve_fn(HOST))
    blocked_ips = sorted(ours & parse_ips(fetch_fn(LIST_URL.format("any"))))
    isps = []
    if blocked_ips:
        for name, key in ISPS:
            try:
                listed = parse_ips(fetch_fn(LIST_URL.format(key)))
            except Exception as error:  # display detail only: skip this ISP
                print("block-status: skipping %s: %s" % (name, error), file=sys.stderr)
                continue
            if set(blocked_ips) & listed:
                isps.append(name)
    since = None
    if blocked_ips:
        since = iso(now)
        if previous and previous.get("blocked") is True and previous.get("since"):
            since = previous["since"]
    return {
        "schema": 1,
        "blocked": bool(blocked_ips),
        "isps": isps,
        "ips": blocked_ips,
        "since": since,
        "checkedAt": iso(now),
        "source": SOURCE,
    }


def meaningful(status):
    if not isinstance(status, dict):
        return None
    return (status.get("blocked"), status.get("isps"), status.get("ips"))


def load_previous(path):
    try:
        with open(path, encoding="utf-8") as handle:
            data = json.load(handle)
    except (OSError, ValueError):
        return None
    return data if isinstance(data, dict) and data.get("schema") == 1 else None


def run(previous_path, out_path, now=None, resolve_fn=resolve, fetch_fn=fetch):
    """Writes the status; returns (changed, status): changed is whether blocked,
    isps or ips differ from the previous status."""
    previous = load_previous(previous_path)
    now = now or datetime.now(timezone.utc)
    status = build_status(previous, now, resolve_fn, fetch_fn)
    with open(out_path, "w", encoding="utf-8") as handle:
        json.dump(status, handle, ensure_ascii=False, indent=2)
        handle.write("\n")
    return meaningful(previous) != meaningful(status), status


def main(argv=None, resolve_fn=resolve, fetch_fn=fetch):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    parser.add_argument("previous", help="previous status.json (may not exist)")
    parser.add_argument("--out", help="where to write (default: the previous path)")
    args = parser.parse_args(argv)
    try:
        changed, status = run(args.previous, args.out or args.previous,
                              resolve_fn=resolve_fn, fetch_fn=fetch_fn)
    except Exception as error:  # nothing is written: the data is unknown
        print("block-status: cannot check: %s" % error, file=sys.stderr)
        return 1
    print(json.dumps(status, ensure_ascii=False))
    publish = changed or status["blocked"]
    print("publish=%s" % str(publish).lower())
    return 0


if __name__ == "__main__":
    sys.exit(main())
