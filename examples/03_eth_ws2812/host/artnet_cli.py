#!/usr/bin/env python3
# SPDX-FileCopyrightText: (c) 2026 Tim S. B. (GitHub: cpldcpu)
# SPDX-License-Identifier: Apache-2.0
"""Host Art-Net CLI for Changeling-alpha example 03_eth_ws2812 (stdlib only)."""

import argparse
import colorsys
import socket
import struct
import time

ARTNET_PORT = 6454
ARTNET_ID = b"Art-Net\x00"
OP_POLL = 0x2000
OP_POLL_REPLY = 0x2100
OP_DMX = 0x5000


def pack_artdmx(universe, data, seq=0):
    if len(data) > 512:
        raise ValueError("DMX universe max 512 bytes (170 RGB LEDs)")
    if len(data) < 2:
        data = data + b"\x00" * (2 - len(data))
    elif len(data) % 2:
        data = data + b"\x00"
    hdr = (
        ARTNET_ID
        + struct.pack("<H", OP_DMX)
        + bytes([0, 14, seq & 0xFF, 0, universe & 0xFF, (universe >> 8) & 0x7F])
        + struct.pack(">H", len(data))
    )
    return hdr + data


def cmd_discover(args):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.settimeout(args.timeout)
    sock.bind(("", ARTNET_PORT))
    pkt = ARTNET_ID + struct.pack("<H", OP_POLL) + bytes([0, 14, 0, 0])
    sock.sendto(pkt, (args.target, ARTNET_PORT))

    found = 0
    deadline = time.monotonic() + args.timeout
    while True:
        rem = deadline - time.monotonic()
        if rem <= 0:
            break
        sock.settimeout(rem)
        try:
            data, addr = sock.recvfrom(1024)
        except socket.timeout:
            break
        if len(data) < 10 or data[:8] != ARTNET_ID:
            continue
        opcode = struct.unpack_from("<H", data, 8)[0]
        if opcode == OP_POLL_REPLY and len(data) >= 207:
            ip = ".".join(str(b) for b in data[10:14])
            sname = data[26:44].split(b"\x00", 1)[0].decode("ascii", "replace")
            lname = data[44:108].split(b"\x00", 1)[0].decode("ascii", "replace")
            mac = ":".join(f"{b:02X}" for b in data[201:207])
            print(f"{addr[0]} ({ip}) MAC={mac} Short='{sname}' Long='{lname}'")
            found += 1
    if not found:
        print("No ArtPollReply received.")


def send_dmx(target, universe, payload, seq=1):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    if target.endswith(".255") or target == "255.255.255.255":
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    sock.sendto(pack_artdmx(universe, payload, seq=seq), (target, ARTNET_PORT))
    sock.close()


def parse_color(text):
    text = text.strip().lstrip("#")
    if len(text) == 6:
        return bytes.fromhex(text)
    parts = [int(x) for x in text.split(",")]
    if len(parts) != 3:
        raise ValueError(f"Expected RRGGBB or R,G,B color, got '{text}'")
    return bytes(max(0, min(255, c)) for c in parts)


def cmd_solid(args):
    rgb = parse_color(args.color)
    send_dmx(args.target, args.universe, rgb * args.count)


def cmd_clear(args):
    send_dmx(args.target, args.universe, b"\x00" * (args.count * 3))


def cmd_pixels(args):
    buf = bytearray()
    for c in args.colors:
        buf.extend(parse_color(c))
    send_dmx(args.target, args.universe, bytes(buf))


def cmd_rainbow(args):
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    if args.target.endswith(".255") or args.target == "255.255.255.255":
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_BROADCAST, 1)
    seq = 1
    try:
        for frame in range(args.frames):
            buf = bytearray()
            for i in range(args.count):
                hue = ((i / max(1, args.count)) + frame * args.speed) % 1.0
                r, g, b = colorsys.hsv_to_rgb(hue, 1.0, args.brightness)
                buf.extend([int(r * 255), int(g * 255), int(b * 255)])
            sock.sendto(pack_artdmx(args.universe, bytes(buf), seq=seq), (args.target, ARTNET_PORT))
            seq = (seq + 1) & 0xFF
            time.sleep(1.0 / args.fps)
    finally:
        sock.close()


def main():
    p = argparse.ArgumentParser(description="Art-Net controller for Changeling-alpha 03_eth_ws2812")
    p.add_argument("--target", default="192.168.4.2", help="Target IPv4 (default: 192.168.4.2)")
    p.add_argument("--universe", type=int, default=0, help="Art-Net universe 0..32767 (default: 0)")
    sub = p.add_subparsers(dest="cmd", required=True)

    sp = sub.add_parser("discover", help="Send ArtPoll and print ArtPollReply nodes")
    sp.add_argument("--timeout", type=float, default=1.0)
    sp.set_defaults(func=cmd_discover)

    sp = sub.add_parser("solid", help="Fill N LEDs with a single color (#RRGGBB or R,G,B)")
    sp.add_argument("color")
    sp.add_argument("--count", type=int, default=16)
    sp.set_defaults(func=cmd_solid)

    sp = sub.add_parser("clear", help="Turn off N LEDs")
    sp.add_argument("--count", type=int, default=170)
    sp.set_defaults(func=cmd_clear)

    sp = sub.add_parser("pixels", help="Send explicit pixel list (#RRGGBB ...)")
    sp.add_argument("colors", nargs="+")
    sp.set_defaults(func=cmd_pixels)

    sp = sub.add_parser("rainbow", help="Stream animated rainbow over ArtDmx")
    sp.add_argument("--count", type=int, default=30)
    sp.add_argument("--frames", type=int, default=120)
    sp.add_argument("--fps", type=float, default=30.0)
    sp.add_argument("--speed", type=float, default=0.02)
    sp.add_argument("--brightness", type=float, default=0.5)
    sp.set_defaults(func=cmd_rainbow)

    args = p.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
