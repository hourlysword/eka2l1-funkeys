#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Report on a profile taken on the console by fkprof (scripts/device/run.sh, FK_PROFILE).

usage: scripts/device/fkreport.py <fkprof output> <symbol directory>

fkprof (scripts/device/fkprof.c) samples the whole console 1000 times a second
while the emulator runs and writes, for the emulator, the user-space addresses
it ran (16-byte buckets), its kernel functions and its memory map, and for the
whole console the processes and kernel functions that ran. This attributes
every address to the mapping it falls in: the emulator and the console's libc
get function names from the symbol directory (scripts/device/make-tools.sh
writes it: `nm -n -S -C` of the unstripped emulator, `nm -D` of the console's
own libc), and the executable anonymous mapping is 12L1R's code cache, that is
the game's own code as the recompiler emitted it.

Adapted from my other FunKey S projects.
"""
import bisect
import collections
import os
import re
import sys


def sections(path):
    head, secs, name = [], {}, None
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.rstrip("\n")
        m = re.match(r"^\[([^\]]+)\]", line)
        if m:
            name = m.group(1)
            secs[name] = []
        elif name is None:
            head.append(line)
        elif line.strip():
            secs[name].append(line)
    return head, secs


def load_syms(path):
    """nm -n -S output; with -C the names may hold spaces."""
    syms = []
    for line in open(path, encoding="utf-8", errors="replace"):
        line = line.rstrip("\n")
        p = line.split(None, 3)
        if len(p) == 4 and re.fullmatch(r"[0-9a-f]+", p[1]) and p[2] in ("t", "T", "w", "W", "i"):
            syms.append((int(p[0], 16), int(p[1], 16), p[3]))
            continue
        p = line.split(None, 2)
        if len(p) == 3 and p[1] in ("t", "T", "w", "W", "i"):
            syms.append((int(p[0], 16), 0, p[2]))
    syms.sort()
    return syms


class Mapping:
    def __init__(self, line):
        p = line.split(None, 5)
        start, end = (int(v, 16) for v in p[0].split("-"))
        self.start, self.end, self.perms, self.offset = start, end, p[1], int(p[2], 16)
        self.path = p[5].strip() if len(p) > 5 else ""


def short(name, width=90):
    return name if len(name) <= width else name[:width - 3] + "..."


class ProfileMap:
    """The emulator's EKA2L1_PROFILE_MAP file (patch 0023): guest modules, and 12L1R's blocks by host address.

    Lines: M <guest code> <size> <name> | D <host> <size> | B <host> <host size> <guest> <guest size> <insts> <a|t>
    | F (the code cache emptied: what follows reuses host addresses). A sample goes to the newest block generation
    that covers its address."""

    def __init__(self, path):
        modules, self.gens, self.dispatch = set(), [[]], [[]]
        for line in open(path, encoding="utf-8", errors="replace"):
            p = line.split()
            if not p:
                continue
            if p[0] == "M" and len(p) >= 4:
                modules.add((int(p[1], 16), int(p[2], 16), " ".join(p[3:])))
            elif p[0] == "D" and len(p) == 3:
                self.dispatch[-1].append((int(p[1], 16), int(p[2], 16)))
            elif p[0] == "B" and len(p) == 7:
                self.gens[-1].append((int(p[1], 16), int(p[2], 16), int(p[3], 16), int(p[4], 16), int(p[5]), p[6]))
            elif p[0] == "F":
                self.gens.append([])
                self.dispatch.append([])
        self.modules = sorted(m for m in modules if m[1] > 0)
        self.module_starts = [m[0] for m in self.modules]
        for gen in self.gens:
            gen.sort()
        self.gen_starts = [[b[0] for b in gen] for gen in self.gens]
        self.blocks = sum(len(g) for g in self.gens)

    def block(self, addr):
        for gen, starts in zip(reversed(self.gens), reversed(self.gen_starts)):
            i = bisect.bisect_right(starts, addr) - 1
            if i >= 0 and addr < gen[i][0] + gen[i][1]:
                return gen[i]
        return None

    def in_dispatch(self, addr):
        return any(start <= addr < start + size for gen in self.dispatch for start, size in gen)

    def module(self, guest):
        i = bisect.bisect_right(self.module_starts, guest) - 1
        if i >= 0 and guest < self.modules[i][0] + self.modules[i][1]:
            return self.modules[i]
        return None


def guest_report(pmap, samples, target, share):
    """samples: (host address, count) in 12L1R's code cache."""
    by_module, by_block, other = collections.Counter(), collections.Counter(), collections.Counter()
    for addr, n in samples:
        b = pmap.block(addr)
        if b:
            m = pmap.module(b[2])
            by_module[m[2] if m else "outside any module"] += n
            by_block[b] += n
        elif pmap.in_dispatch(addr):
            other["12L1R's dispatcher"] += n
        else:
            other["in the code cache, no block"] += n
    total = sum(n for _, n in samples)
    print(f"\nThe recompiled code by guest module ({pmap.blocks} blocks in the map; share of the emulator's samples):")
    for name, n in (by_module + other).most_common(20):
        print(f"  {share(n, target)}  {name}")
    if by_block:
        host = sum(b[1] * n for b, n in by_block.items())
        guest = sum(b[3] * n for b, n in by_block.items())
        print(f"\nThe recompiled code's size, weighted by samples: {host / max(guest, 1):.1f} host bytes a guest byte")
        print("\nHottest guest blocks (share of the emulator's samples):")
        for b, n in by_block.most_common(30):
            m = pmap.module(b[2])
            where = f"{m[2]}+0x{b[2] - m[0]:x}" if m else "?"
            print(f"  {share(n, target)}  0x{b[2]:08x}  {where}: {b[4]} instructions "
                  f"({'Thumb' if b[5] == 't' else 'ARM'}), {b[1]} host bytes for {b[3]}")
    if total:
        matched = sum(by_block.values())
        print(f"  ({share(matched, total).strip()} of the code cache's samples matched a block)")


def main():
    args = sys.argv[1:]
    pmap = None
    if "--map" in args:
        i = args.index("--map")
        pmap = ProfileMap(args[i + 1]) if i + 1 < len(args) else None
        args = args[:i] + args[i + 2:]
    if len(args) != 2:
        raise SystemExit(__doc__)
    head, secs = sections(args[0])
    symdir = args[1]
    info = dict(re.match(r"^(\S+) (.*)$", l).groups() for l in head if " " in l)
    total = int(re.search(r"\d+", info.get("samples", "0")).group())
    target = int(re.search(r"target (\d+)", info.get("samples", "target 0")).group(1))
    procs = [l.split(None, 3) + [""] * (4 - len(l.split(None, 3))) for l in secs.get("processes", [])]
    idle = sum(int(p[0]) for p in procs if p[2] == "0")

    def share(n, of):
        return f"{100 * n / max(of, 1):5.1f}%"

    print(f"Profile: {info.get('elapsed_s', '?')} s, {total} samples on the console: "
          f"{share(target, total).strip()} in the emulator, {share(idle, total).strip()} idle"
          f"{', ' + info['perf_error'] if 'perf_error' in info else ''}")
    clock = next((l for l in head if l.startswith("cpufreq")), "")
    print(f"CPU: {info.get('measured_mhz', '?')} MHz measured as fkprof started; {clock}")

    print("\nAll processes (share of all samples, of which in the kernel):")
    for count, kcount, pid, name in procs[:10]:
        label = "idle" if pid == "0" else f"{name or '?'} ({pid})"
        print(f"  {share(int(count), total)}  {label}, {share(int(kcount), total).strip()} in the kernel")

    threads = [l.split(None, 3) for l in secs.get("target threads", [])]
    if threads:
        print("\nThe emulator's threads (share of the emulator's samples, of which in the kernel):")
        for count, kcount, tid, *name in threads:
            print(f"  {share(int(count), target)}  {name[0] if name else '?'} ({tid}), "
                  f"{share(int(kcount), target).strip()} in the kernel")

    maps = [Mapping(l) for l in secs.get("maps", []) if re.match(r"^[0-9a-f]+-[0-9a-f]+ ", l)]
    bases, spans = {}, {}
    for m in maps:
        if m.path.startswith("/"):
            bases[m.path] = min(bases.get(m.path, m.start - m.offset), m.start - m.offset)
            lo, hi = spans.get(m.path, (m.start, m.end))
            spans[m.path] = (min(lo, m.start), max(hi, m.end))
    symcache = {}

    def symbols(path):
        name = os.path.basename(path)
        if name not in symcache:
            f = os.path.join(symdir, name + ".nm")
            symcache[name] = load_syms(f) if os.path.exists(f) else None
        return symcache[name]

    def where(addr):
        for m in maps:
            if m.start <= addr < m.end:
                if not m.path.startswith("/"):
                    if "x" in m.perms and not m.path:
                        return "12L1R code (the game's, recompiled)", None
                    return m.path or "[anon]", None
                syms = symbols(m.path)
                if not syms:
                    return os.path.basename(m.path), None
                # Shared objects are linked at 0, the (non-PIE) emulator at its load address: told apart by where the
                # middle symbol falls (the lowest can be a thread-local variable's offset, which nm lists as 'W')
                lo, hi = spans[m.path]
                off = addr if lo <= syms[len(syms) // 2][0] < hi else addr - bases[m.path]
                i = bisect.bisect_right([s[0] for s in syms], off) - 1
                if i < 0 or (syms[i][1] and off >= syms[i][0] + syms[i][1] + 16):
                    return os.path.basename(m.path), "?"
                return os.path.basename(m.path), syms[i][2]
        return "unmapped", None

    regions, funcs, recompiled = collections.Counter(), collections.Counter(), []
    for line in secs.get("user", []):
        n, addr = line.split()
        region, func = where(int(addr, 16))
        regions[region] += int(n)
        if func:
            funcs[(region, func)] += int(n)
        if region.startswith("12L1R code"):
            recompiled.append((int(addr, 16), int(n)))
    kernel, others = collections.Counter(), collections.Counter()
    for line in secs.get("kernel", []):
        p = line.split()
        if len(p) == 3:
            (kernel if p[1] == "1" else others)[p[2]] += int(p[0])
    ktotal = sum(kernel.values())
    if ktotal:
        regions["the kernel, for the emulator"] = ktotal

    print("\nThe emulator's samples by where they ran:")
    for region, n in regions.most_common():
        print(f"  {share(n, target)}  {region}")
    if pmap:
        guest_report(pmap, recompiled, target, share)
    print("\nTop functions in the emulator (user space):")
    for (region, func), n in funcs.most_common(30):
        print(f"  {share(n, target)}  {short(func)}  ({region})")
    print("\nTop kernel functions in the emulator (share of the emulator's samples):")
    for func, n in kernel.most_common(12):
        print(f"  {share(n, target)}  {func}")
    print("\nTop kernel functions outside the emulator (share of all samples):")
    for func, n in others.most_common(12):
        print(f"  {share(n, total)}  {func}")

    vm = dict(l.split(None, 1) for l in secs.get("vmstat delta", []) if " " in l)
    if vm:
        print("\nPaging during the profile: " + ", ".join(
            f"{k} {vm[k].strip()}" for k in ("pgmajfault", "pswpin", "pswpout", "pgpgin", "allocstall") if k in vm))
    swap = info.get("max_vmswap_kb")
    if swap:
        print(f"Most swap the emulator used: {swap} kB")


if __name__ == "__main__":
    main()
