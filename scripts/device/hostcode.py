#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Read a console profile of 12L1R's code instruction by instruction.

usage: scripts/device/hostcode.py <fkprof-*.txt> <profile-map.txt> <profile-code.bin> [options]
  --blocks N        annotate the N hottest blocks (default 8)
  --guest APP,ROM   the game's application file and the phone's ROM, to disassemble the blocks' guest code too
  --objdump PATH    an ARM objdump (default: arm-linux-musleabihf-objdump from $EFK_FUNKEY_GCC, else on PATH)

A run with FK_PROFILE and FK_CODE=on (scripts/device/run.sh) leaves the three files: fkprof's samples of the emulator's
user-space addresses (16-byte buckets), the emulator's map of 12L1R's blocks (EKA2L1_PROFILE_MAP) and their host code
as compiled (EKA2L1_PROFILE_CODE). Each sample is shared out evenly between the instructions of its bucket.

The report sorts the hot blocks' host instructions into what they do, by the registers 12L1R gives each role
(reg_loc.h: R10 the core state, R8 the guest's flags, R7 the cycles left, R11 a stack run's SP, R0 and R14 scratch):
guest registers loaded from and stored to the core state, the block's entry (the PC stored, the cycle check, the flags
restored), flag saves, the cycle count, block links, guest memory accesses (the TLB lookups and the accesses), stack run
accesses and the rest, the guest's own work.
"""
import collections
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import fkreport  # noqa: E402

# core_state (12l1r/core_state.h): gprs_[16] at 0, cpsr_ at 64, fprs_[64], fpscr_, uprw_, ticks_left_, should_break_...
GPRS_END = 64
CPSR_OFFSET = 64


def load_code(path):
    """Records of EKA2L1_PROFILE_CODE (common/profmap.h): one dict host address -> bytes per code cache generation."""
    gens = [{}]
    data = open(path, "rb").read()
    pos = 0
    while pos + 16 <= len(data):
        host, size, kind = struct.unpack_from("<QII", data, pos)
        pos += 16
        if kind == 2:
            gens.append({})
            continue
        gens[-1][host] = data[pos:pos + size]
        pos += size
    return gens


def objdump_path(given):
    if given:
        return given
    gcc = os.environ.get("EFK_FUNKEY_GCC") or next(
        (d for d in (os.path.expanduser("~/funkey-shared/funkey/gcc14"),
                     os.path.expanduser("~/eka2l1-funkeys-work/funkey/gcc14")) if os.path.isdir(d)), "")
    for cand in (os.path.join(gcc, "bin", "arm-linux-musleabihf-objdump"), shutil.which("arm-linux-musleabihf-objdump"),
                 shutil.which("arm-none-eabi-objdump")):
        if cand and os.path.exists(cand):
            return cand
    raise SystemExit("no ARM objdump: give --objdump")


def disassemble(objdump, code, vma, thumb=False):
    """[(address, text)] of the code, with raw register names (r10, not sl)."""
    with tempfile.NamedTemporaryFile(suffix=".bin", delete=False) as f:
        f.write(code)
        name = f.name
    try:
        out = subprocess.run([objdump, "-D", "-b", "binary", "-m", "arm", "-M", "reg-names-raw"]
                             + (["-M", "force-thumb"] if thumb else []) + [f"--adjust-vma=0x{vma:x}", name],
                             capture_output=True, text=True, check=True).stdout
    finally:
        os.unlink(name)
    insts = []
    for line in out.splitlines():
        m = re.match(r"^\s*([0-9a-f]+):\s+(?:[0-9a-f]{4,8} ?)+\s+(.*)$", line)
        if m:
            insts.append((int(m.group(1), 16), m.group(2).split(";")[0].strip()))
    return insts


def classify(text):
    """What a host instruction of 12L1R's code does, by its registers' roles."""
    t = text.replace("\t", " ")
    op = t.split()[0] if t.split() else ""
    m = re.search(r"\[r10(?:, #(\d+))?\]", t)
    if m and re.match(r"^(ldr|str)(eq|ne|le|gt|lt|ge|al)?\b", op):
        off = int(m.group(1)) if m.group(1) else 0
        if off < GPRS_END:
            if off == 60:
                return "entry: PC stored" if op.startswith("str") else "guest registers: loads"
            return "guest registers: loads" if op.startswith("ldr") else "guest registers: stores"
        if off == CPSR_OFFSET:
            return "flags"
        return "core state, other"
    if re.search(r"\[r11(, #-?\d+)?\]", t):
        return "stack run accesses"
    if op.startswith(("mrs", "msr")) or re.search(r"\br8\b", t) or re.match(r"^and r0, r0, #-134217728", t):
        return "flags"
    if re.search(r"\br7\b", t):
        return "cycles: count and check"
    if op == "nop" or op.startswith("nop"):
        return "block links"
    # The TLB lookup, the host address made from it (LDM, STM, a stack run's start), and the access itself, a load or
    # store at [guest address, host offset]: recompiled code makes no other register-offset access, and guest registers
    # never live in R14, which holds a single access's host offset. The lookup is, since the flat TLB, an MVN of the
    # guest address shifted, the page's word loaded from below CORE_STATE_REG at [r10, rX, lsl #2] and compared with 0;
    # before, the 512-slot TLB's entry from the page number, its tag compared with the guest address's page number and
    # the page's host offset. A window's page check too.
    if op.startswith("ubfx") or re.search(r"\[r0, #\d{3,}\]", t) or re.match(r"^add r0, r10, r0, lsl #4", t) \
            or re.match(r"^cmp (r\d+|lr), (r\d+|lr), lsr #12$", t) or re.match(r"^cmp (lr|r14), (r0|#\d+)$", t) \
            or re.match(r"^mvn r\d+, r\d+, lsr #12$", t) or re.match(r"^ldr r\d+, \[r10, r\d+, lsl #2\]$", t) \
            or re.match(r"^add r\d+, r\d+, (lr|r14)$", t) \
            or re.match(r"^(ldr|str)(b|h|sb|sh|d)?(eq|ne)?\s+(r\d+|lr), \[r\d+, (r\d+|lr)\]$", t):
        return "guest memory: TLB lookup and access"
    if re.match(r"^b(eq|ne|cs|cc|mi|pl|vs|vc|hi|ls|ge|lt|gt|le|al)?(\.w)?\s+0x", t) or re.match(r"^b\s", t):
        return "branches"
    if re.search(r"\b(r0|r14|lr)\b", t) and re.match(r"^(mov|movw|movt)\b", op):
        return "scratch set-up"
    return "the guest's work"


def main():
    args = sys.argv[1:]
    opts = {"--blocks": "8", "--guest": "", "--objdump": "", "--table": "0"}
    rest = []
    i = 0
    while i < len(args):
        if args[i] in opts and i + 1 < len(args):
            opts[args[i]] = args[i + 1]
            i += 2
        else:
            rest.append(args[i])
            i += 1
    if len(rest) != 3:
        raise SystemExit(__doc__)
    prof_path, map_path, code_path = rest
    objdump = objdump_path(opts["--objdump"])
    head, secs = fkreport.sections(prof_path)
    info = dict(re.match(r"^(\S+) (.*)$", l).groups() for l in head if " " in l)
    target = int(re.search(r"target (\d+)", info.get("samples", "target 0")).group(1))
    pmap = fkreport.ProfileMap(map_path)
    code = load_code(code_path)
    guest_files = opts["--guest"].split(",") if opts["--guest"] else []
    app = open(guest_files[0], "rb").read() if len(guest_files) > 0 else None
    rom = open(guest_files[1], "rb").read() if len(guest_files) > 1 else None

    buckets = collections.Counter()
    for line in secs.get("user", []):
        n, addr = line.split()
        buckets[int(addr, 16)] += int(n)

    # Samples by block, and by instruction (a bucket's samples shared between its four instructions)
    per_block = collections.Counter()
    per_inst = collections.Counter()
    for addr, n in buckets.items():
        for slot in range(4):
            a = addr + 4 * slot
            b = pmap.block(a)
            if b:
                per_block[b] += n / 4
                per_inst[a] += n / 4

    def gen_code(b):
        for gen in reversed(code):
            if b[0] in gen and len(gen[b[0]]) == b[1]:
                return gen[b[0]]
        return None

    def guest_bytes(addr, size):
        if app and addr >= 0xE0000000:
            off = 0x7C + addr - 0xE0000000
            return app[off:off + size]
        if rom and 0x50000000 <= addr < 0x50000000 + len(rom):
            return rom[addr - 0x50000000:addr - 0x50000000 + size]
        return None

    def share(n):
        return f"{100 * n / max(target, 1):5.2f}%"

    total_blocks = sum(per_block.values())
    print(f"{share(total_blocks).strip()} of the emulator's samples in {len(per_block)} blocks")

    categories = collections.Counter()
    executed = collections.Counter()  # host instructions by category, weighted by samples (time) of the block
    missing = 0
    hot = per_block.most_common()
    for b, n in hot:
        data = gen_code(b)
        if data is None:
            missing += n
            continue
        for addr, text in disassemble(objdump, data, b[0]):
            categories[classify(text)] += per_inst.get(addr, 0)
    print(f"\nWhere the blocks' samples fall, by what the host instructions do"
          f"{f' ({share(missing).strip()} in blocks without code)' if missing else ''}:")
    for cat, n in categories.most_common():
        print(f"  {share(n)}  {100 * n / max(total_blocks - missing, 1):5.1f}% of the blocks'  {cat}")

    # How the hot ARM blocks end: a branch back to their own start (a loop of one block), another branch, or none (the
    # recompiler ended the block, as it does where the condition changes: the next instruction is of another condition)
    if app or rom:
        ends = collections.Counter()
        sizes = collections.Counter()
        for b, n in hot:
            if b[5] != "a":
                ends["Thumb"] += n
                continue
            g = guest_bytes(b[2], b[3] + 4)
            if not g or len(g) < b[3] + 4:
                ends["unknown"] += n
                continue
            last = struct.unpack_from("<I", g, b[3] - 4)[0]
            following = struct.unpack_from("<I", g, b[3])[0]
            if (last >> 25) & 0b111 == 0b101 and (last >> 28) != 0xF:
                offset = ((last & 0xFFFFFF) ^ 0x800000) - 0x800000
                target_addr = (b[2] + b[3] - 4 + 8 + 4 * offset) & 0xFFFFFFFF
                if target_addr == b[2] and not (last & (1 << 24)):
                    kind = "a loop of one block (branches back to its start)"
                else:
                    kind = "a branch or call"
            elif (last & 0x0FFFFFF0) == 0x012FFF10 or ((last >> 12) & 0xF) == 15:
                kind = "a jump through a register or a write to PC"
            elif (following >> 28) != (last >> 28):
                kind = "no branch: the next instruction is of another condition"
            else:
                kind = "no branch: other (a call to the kernel, a block size limit...)"
            ends[kind] += n
            sizes["1-3" if b[4] <= 3 else "4-8" if b[4] <= 8 else "9-20" if b[4] <= 20 else "over 20"] += n
        print("\nHow the hot blocks end (share of the emulator's samples):")
        for kind, n in ends.most_common():
            print(f"  {share(n)}  {kind}")
        print("\nThe hot ARM blocks by their guest instructions:")
        for size in ("1-3", "4-8", "9-20", "over 20"):
            print(f"  {share(sizes[size])}  {size}")

        if int(opts["--table"]):
            print("\nThe hottest blocks: share, guest address, instructions, the first and last guest instructions, "
                  "host instructions, then the block's samples by kind (registers in and out, entry and exit, memory)")
            for b, n in hot[:int(opts["--table"])]:
                data = gen_code(b)
                g = guest_bytes(b[2], b[3])
                first = last = ""
                if g:
                    gl = disassemble(objdump, g, b[2], thumb=(b[5] == "t"))
                    if gl:
                        first, last = gl[0][1], gl[-1][1]
                kinds = collections.Counter()
                if data:
                    for addr, text in disassemble(objdump, data, b[0]):
                        kinds[classify(text)] += per_inst.get(addr, 0)
                regs = kinds["guest registers: loads"] + kinds["guest registers: stores"]
                edge = (kinds["entry: PC stored"] + kinds["cycles: count and check"] + kinds["flags"]
                        + kinds["scratch set-up"] + kinds["core state, other"] + kinds["branches"] + kinds["block links"])
                mem = kinds["guest memory: TLB lookup and access"] + kinds["stack run accesses"]
                tot = max(sum(kinds.values()), 1e-9)
                print(f"  {share(n)} {b[2]:08x} {b[4]:3d} {first[:22]:22s} .. {last[:24]:24s} {b[1] // 4:4d}  "
                      f"regs {100 * regs / tot:3.0f}% edge {100 * edge / tot:3.0f}% mem {100 * mem / tot:3.0f}%")

    for b, n in hot[:int(opts["--blocks"])]:
        data = gen_code(b)
        m = pmap.module(b[2])
        where = f"{m[2]}+0x{b[2] - m[0]:x}" if m else "?"
        print(f"\n=== {share(n)}  guest 0x{b[2]:08x} ({where}), {b[4]} instructions "
              f"({'Thumb' if b[5] == 't' else 'ARM'}), host 0x{b[0]:x}: {b[1]} bytes")
        g = guest_bytes(b[2], b[3])
        if g:
            for addr, text in disassemble(objdump, g, b[2], thumb=(b[5] == "t")):
                print(f"      {addr:08x}  {text}")
            print("      ---")
        if data is None:
            print("      (no host code recorded)")
            continue
        for addr, text in disassemble(objdump, data, b[0]):
            s = per_inst.get(addr, 0)
            mark = f"{100 * s / max(n, 1):5.1f}" if s else "     "
            print(f"  {mark}  {addr:08x}  {text:44s} {classify(text)}")


if __name__ == "__main__":
    main()
