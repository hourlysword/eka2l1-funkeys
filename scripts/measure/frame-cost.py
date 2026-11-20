#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""ARM instructions per frame presented, from the armprof plugin's markers (qemu-armprof.sh with EKA2L1_FRAME_MARKS).

usage: frame-cost.py PROFILE.marks [--window 25] [--from S] [--to S] [--rate 490,770]

Prints the instructions per frame over windows of --window frames, with the time each window starts (seconds since
the emulator started, from the markers' ms= field) and the frame rate that cost would give at each --rate (millions
of instructions a second). Then a summary over the frames from --from to --to seconds (default: the last third of
the run), which is meant for a stretch of one scene: line it up with timed screenshots (--shots).

A menu presents a frame only when something on it changes, so its windows mix idle time in; a 3D view presents
steadily, and its instructions per frame are its cost.

The rates: 490 M/s is what my other FunKey S projects measured on the console with its CPU really at about 780 MHz
(the clock code of the time set 1296 MHz wrongly); at a real 1296 MHz the same work ran about 1.57 times as fast,
about 770 M/s.
"""
import argparse
import re


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("marks")
    ap.add_argument("--window", type=int, default=25)
    ap.add_argument("--from", dest="start", type=float, default=None, help="seconds")
    ap.add_argument("--to", dest="end", type=float, default=None, help="seconds")
    ap.add_argument("--rate", default="490,770")
    args = ap.parse_args()
    rates = [float(r) * 1e6 for r in args.rate.split(",")]

    marks = []  # (frame, instructions so far, seconds since start or None)
    for line in open(args.marks):
        count, rest = line.split(" ", 1)
        frame = re.search(r"frame=(\d+)", rest)
        if not frame or "tag=frame" not in rest:
            continue
        ms = re.search(r"ms=(\d+)", rest)
        marks.append((int(frame.group(1)), int(count), int(ms.group(1)) / 1000 if ms else None))
    if len(marks) < 2:
        raise SystemExit(f"{args.marks}: fewer than two frame markers")
    marks.sort()
    timed = all(m[2] is not None for m in marks)

    head = "  ".join(f"fps@{r / 1e6:.0f}M" for r in rates)
    print(f"{'from s' if timed else '':>7} {'frames':>13} {'M instr':>9} {'M/frame':>8}  {head}")
    i = 0
    while i + 1 < len(marks):
        j = min(i + args.window, len(marks) - 1)
        (f0, c0, t0), (f1, c1, _) = marks[i], marks[j]
        per = (c1 - c0) / max(f1 - f0, 1)
        fps = "  ".join(f"{r / per:9.2f}" for r in rates)
        when = f"{t0:7.1f}" if timed else " " * 7
        print(f"{when} {f0:>6}-{f1:<6} {(c1 - c0) / 1e6:9.1f} {per / 1e6:8.2f}  {fps}")
        i = j

    if timed and (args.start is not None or args.end is not None):
        lo = args.start if args.start is not None else marks[0][2]
        hi = args.end if args.end is not None else marks[-1][2]
        part = [m for m in marks if lo <= m[2] <= hi]
        what = f"{lo:.0f}-{hi:.0f} s"
    else:
        part = marks[max(0, (2 * len(marks)) // 3 - 1):]
        what = "the last third"
    if len(part) < 2:
        raise SystemExit(f"fewer than two frames in {what}")
    (f0, c0, t0), (f1, c1, t1) = part[0], part[-1]
    per = (c1 - c0) / (f1 - f0)
    fps = ", ".join(f"{r / per:.2f} fps at {r / 1e6:.0f} M/s" for r in rates)
    shown = f", {(f1 - f0) / (t1 - t0):.2f} frames/s under QEMU" if timed and t1 > t0 else ""
    print(f"\n{what}: frames {f0}-{f1}{shown}: {per / 1e6:.2f} M instructions per frame: {fps}")


main()
