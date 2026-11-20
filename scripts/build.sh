#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build the FunKey frontend of EKA2L1, cross-compiled for the FunKey S or for this PC.
#
# usage: scripts/build.sh [target] [extra cmake args...]
#   target:  funkey (default) - cross-compile for the FunKey S: GCC 14 for arm-linux-musleabihf with the FunKey SDK's
#                               sysroot (scripts/funkey/get-sdk.sh, build-gcc.sh) and correct maths functions
#                               (build-libm.sh, which this runs)
#            host             - the same frontend built for this machine, for development (needs a C++20 compiler;
#                               the picture goes to PNG files, there is no window)
#
# The upstream checkout is $EFK_UPSTREAM (scripts/fetch-upstream.sh); the build goes to $EFK_WORK/build-<target>.
# EFK_JOBS sets the number of parallel compiles (default: one per CPU).
set -euo pipefail
source "$(dirname "$0")/env.sh"

target="${1:-funkey}"
shift $(( $# < 1 ? $# : 1 ))
build="$EFK_WORK/build-$target"

[ -f "$EFK_UPSTREAM/CMakeLists.txt" ] || { echo "no upstream checkout in $EFK_UPSTREAM: scripts/fetch-upstream.sh" >&2; exit 1; }

args=(
    -DCMAKE_BUILD_TYPE=Release
    -DEKA2L1_FUNKEY=ON
    # uvw would otherwise clone libuv at configure time; the submodule is the same source.
    -DFETCHCONTENT_SOURCE_DIR_LIBUV="$EFK_UPSTREAM/src/external/libuv"
)
case "$target" in
    funkey)
        [ -x "$EFK_FUNKEY_GCC/bin/arm-linux-musleabihf-gcc" ] ||
            { echo "no GCC 14 for the FunKey in $EFK_FUNKEY_GCC: scripts/funkey/build-gcc.sh" >&2; exit 1; }
        "$EFK_REPO/scripts/funkey/build-libm.sh"
        args+=(-DCMAKE_TOOLCHAIN_FILE="$EFK_REPO/cmake/funkey.cmake" -DFUNKEY_SDK="$EFK_FUNKEY_SDK"
            -DFUNKEY_GCC="$EFK_FUNKEY_GCC" -DFUNKEY_LIBM="$EFK_FUNKEY_LIBM") ;;
    host)
        # Without the dynarmic submodule (not fetched: a 32-bit ARM host never uses it) the PC build runs the dyncom
        # interpreter, which is slow but enough to develop the frontend and the software driver against.
        args+=(-DEKA2L1_CPU_DYNCOM_ONLY=ON) ;;
    *) echo "unknown target: $target" >&2; exit 1 ;;
esac

cmake -S "$EFK_UPSTREAM" -B "$build" -G Ninja "${args[@]}" "$@"
# The maths archive is only named in the link flags, so the build doesn't know to link again when it changes.
if [ "$target" = funkey ] && [ "$EFK_FUNKEY_LIBM" -nt "$build/bin/eka2l1_funkey" ]; then
    rm -f "$build/bin/eka2l1_funkey"
fi
# -k 0: keep going past failures so one pass reports every broken file.
cmake --build "$build" --target eka2l1_funkey -j"${EFK_JOBS:-$(nproc)}" -- -k 0

echo "built: $build/bin/eka2l1_funkey"
if [ "$target" = funkey ]; then
    "$EFK_REPO/scripts/funkey/check-elf.sh" "$build/bin/eka2l1_funkey"
else
    size "$build/bin/eka2l1_funkey"
fi
