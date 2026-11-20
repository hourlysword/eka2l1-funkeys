#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
# The emulator's threads in a device run (threads.txt, written every 5 s by devrun.sh), as rates over a window:
# how often each slept (voluntary context switches) and was preempted (the others), its minor page faults, and its
# share of the CPU in user space and in the kernel (stat's 10 ms ticks).
#
# usage: threads.py <threads.txt> [from seconds] [to seconds]
import re
import sys

LINE = re.compile(r"^([\d.]+) s: (\d+) (.*?) voluntary (\d+) nonvoluntary (\d+)"
                  r"(?: minflt (\d+) utime (\d+) stime (\d+))?\s*$")
TICKS_PER_SECOND = 100


def main():
    if len(sys.argv) < 2:
        sys.exit("usage: threads.py <threads.txt> [from seconds] [to seconds]")

    start = float(sys.argv[2]) if len(sys.argv) > 2 else 0.0
    end = float(sys.argv[3]) if len(sys.argv) > 3 else float("inf")

    samples = {}
    names = {}
    with open(sys.argv[1], errors="replace") as f:
        for line in f:
            m = LINE.match(line)
            if not m:
                continue
            t = float(m.group(1))
            if t < start or t > end:
                continue
            tid = int(m.group(2))
            names[tid] = m.group(3)
            values = [int(m.group(i)) if m.group(i) is not None else None for i in range(4, 9)]
            samples.setdefault(tid, []).append((t, values))

    rows = []
    for tid, s in samples.items():
        if len(s) < 2:
            continue
        (t0, v0), (t1, v1) = s[0], s[-1]
        seconds = t1 - t0
        if seconds <= 0:
            continue

        def rate(i):
            if v0[i] is None or v1[i] is None:
                return None
            return (v1[i] - v0[i]) / seconds

        sleeps, preempted, faults, user, kernel = (rate(i) for i in range(5))
        busy = (user or 0) + (kernel or 0)
        rows.append((busy, tid, names[tid], seconds, sleeps, preempted, faults, user, kernel))

    if not rows:
        sys.exit("no thread samples in that window")

    rows.sort(reverse=True)
    print(f"Threads over {rows[0][3]:.1f} s ({start:g} s to {end:g} s):")
    print(f"  {'thread':<24} {'sleeps/s':>9} {'preempted/s':>12} {'faults/s':>9} {'user %':>7} {'kernel %':>9}")

    def fmt(value, scale=1.0, digits=0):
        return "-" if value is None else f"{value * scale:.{digits}f}"

    for busy, tid, name, seconds, sleeps, preempted, faults, user, kernel in rows:
        label = f"{name} ({tid})"
        print(f"  {label:<24} {fmt(sleeps):>9} {fmt(preempted):>12} {fmt(faults):>9} "
              f"{fmt(user, 100.0 / TICKS_PER_SECOND, 1):>7} {fmt(kernel, 100.0 / TICKS_PER_SECOND, 1):>9}")


if __name__ == "__main__":
    main()
