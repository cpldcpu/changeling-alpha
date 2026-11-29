#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host CLI for Changeling-alpha example 04_eth_webserver (Python 3 stdlib only)."""

import argparse
import json
import time
import urllib.parse
import urllib.request


def fetch_json(base_url, params=None):
    url = base_url.rstrip("/") + "/api"
    if params:
        url += "?" + urllib.parse.urlencode(params)
    with urllib.request.urlopen(url, timeout=3.0) as resp:
        return json.loads(resp.read().decode("utf-8"))


def format_status(d):
    t = f"{d['temp_c10'] / 10.0:.1f} C" if d.get("i2c") and d.get("temp_c10") is not None else "N/A"
    return (
        f"temp={t}  pwm={d.get('pwm')}  gpio=0b{d.get('gpio', 0):02b}  "
        f"in=0b{d.get('in', 0):03b}  reqs={d.get('req')}"
    )


def cmd_status(args):
    print(format_status(fetch_json(args.url)))


def cmd_set(args):
    params = {}
    if args.p0 is not None:
        params["p0"] = args.p0
    if args.p1 is not None:
        params["p1"] = args.p1
    if args.p2 is not None:
        params["p2"] = args.p2
    if args.gpio is not None:
        params["g"] = args.gpio
    print(format_status(fetch_json(args.url, params)))


def cmd_watch(args):
    while True:
        print(format_status(fetch_json(args.url)))
        time.sleep(args.interval)


def main():
    p = argparse.ArgumentParser(description="HTTP JSON CLI for Changeling-alpha 04_eth_webserver")
    p.add_argument("--url", default="http://192.168.4.2", help="Base URL (default: http://192.168.4.2)")
    sub = p.add_subparsers(dest="cmd", required=True)

    sp = sub.add_parser("status", help="Read live temperature, PWM, GPIO, and inputs")
    sp.set_defaults(func=cmd_status)

    sp = sub.add_parser("set", help="Update PWM0..2 (0..255) and/or GPIO (0..3)")
    sp.add_argument("--p0", type=int)
    sp.add_argument("--p1", type=int)
    sp.add_argument("--p2", type=int)
    sp.add_argument("--gpio", type=int)
    sp.set_defaults(func=cmd_set)

    sp = sub.add_parser("watch", help="Poll /api periodically")
    sp.add_argument("--interval", type=float, default=1.0)
    sp.set_defaults(func=cmd_watch)

    args = p.parse_args()
    try:
        args.func(args)
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
