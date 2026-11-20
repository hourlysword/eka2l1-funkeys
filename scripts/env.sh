# SPDX-License-Identifier: GPL-3.0-or-later
# Common settings for the eka2l1-funkeys scripts. Source this file from bash, on Linux (in WSL: as root).
#
# The repository (this checkout, EFK_REPO) holds our patches, scripts and docs; it may sit on Windows (/mnt/c). The
# upstream EKA2L1 checkout and every build live in EFK_WORK, which must be on a Linux filesystem (in WSL: under $HOME,
# not /mnt/c): EKA2L1 and its submodules are thousands of files, and building through /mnt/c is many times slower.

EFK_REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EFK_WORK="${EFK_WORK:-$HOME/eka2l1-funkeys-work}"

# Upstream EKA2L1, pinned to a commit (there are no releases to pin to; "continous" moves). Our changes are a patch
# series in patches/eka2l1, applied on a "funkey" branch (scripts/fetch-upstream.sh, scripts/export-patches.sh).
EFK_UPSTREAM_URL="https://github.com/EKA2L1/EKA2L1.git"
EFK_UPSTREAM_COMMIT="d55da28f59d56d0cd1f49d9e9780047960d973e5"   # master, 2026-10-26
EFK_UPSTREAM="$EFK_WORK/EKA2L1"

# Tools shared with my other FunKey S projects, used when they are there: EFK_SHARED (default ~/funkey-shared) holds
# funkey/FunKey-sdk-2.3.0, funkey/gcc14, funkey/musl-cross-make/sources and tools/qemu-10.0.3; otherwise each is
# looked for under EFK_WORK (scripts/funkey/get-sdk.sh and build-gcc.sh put them there).
EFK_SHARED="${EFK_SHARED:-$HOME/funkey-shared}"

# FunKey SDK (FunKey-OS 2.3.0: GCC 10.2, musl 1.2.1 and the console's libraries in its sysroot) and GCC 14 for the
# same target.
if [ -z "${EFK_FUNKEY_SDK:-}" ]; then
    if [ -d "$EFK_SHARED/funkey/FunKey-sdk-2.3.0" ]; then
        EFK_FUNKEY_SDK="$EFK_SHARED/funkey/FunKey-sdk-2.3.0"
    else
        EFK_FUNKEY_SDK="$EFK_WORK/funkey/FunKey-sdk-2.3.0"
    fi
fi
if [ -z "${EFK_FUNKEY_GCC:-}" ]; then
    if [ -x "$EFK_SHARED/funkey/gcc14/bin/arm-linux-musleabihf-gcc" ]; then
        EFK_FUNKEY_GCC="$EFK_SHARED/funkey/gcc14"
    else
        EFK_FUNKEY_GCC="$EFK_WORK/funkey/gcc14"
    fi
fi
EFK_FUNKEY_SYSROOT="$EFK_FUNKEY_SDK/arm-funkey-linux-musleabihf/sysroot"
EFK_FUNKEY_BIN="$EFK_FUNKEY_SDK/bin/arm-funkey-linux-musleabihf"
# Correct maths functions, linked into every FunKey program in place of the console's (FunKey-OS builds its C library
# with -Ofast and floor/round/... are wrong there). Built by scripts/funkey/build-libm.sh, in ARM mode like the rest of
# this port (a shared copy may be Thumb-2: it is left alone).
EFK_FUNKEY_LIBM="${EFK_FUNKEY_LIBM:-$EFK_WORK/funkey/libfkm/libfkm.a}"

# The speed measurement's QEMU with plugin support and the armprof plugin, which counts the ARM instructions executed
# (scripts/measure/qemu-armprof.sh), from my other FunKey S projects.
if [ -z "${EFK_TOOLS:-}" ]; then
    if [ -x "$EFK_SHARED/tools/qemu-10.0.3/build/qemu-arm" ]; then
        EFK_TOOLS="$EFK_SHARED/tools"
    else
        EFK_TOOLS="$EFK_WORK/tools"
    fi
fi
