#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Clone EKA2L1 at the pinned commit into $EFK_WORK/EKA2L1, with the submodules a FunKey build needs, and apply this
# project's patch series on a "funkey" branch.
#
# usage: scripts/fetch-upstream.sh
#
# Work on the funkey branch of that checkout, then scripts/export-patches.sh refreshes patches/eka2l1. Running this
# again on an existing checkout re-applies the series from scratch (any uncommitted work there is kept aside by git).
#
# Submodules left out, and why: dynarmic and ext-boost (the x86-64/AArch64 JIT; a 32-bit ARM host uses EKA2L1's own
# 12L1R recompiler), ffmpeg and opencore-amr (not built for the FunKey yet; see docs/porting-plan.md), luajit* (no
# Lua scripting on the console, the built-in native patches stay), glfw, sdl2-cmake-scripts and SDL_GameControllerDB
# (no window and no game controller), discord-rpc, rapidjson and libcxxabi (unused on Linux), upscale (GL shaders).
set -euo pipefail
source "$(dirname "$0")/env.sh"

submodules=(
    src/external/Catch2
    src/external/RectangleBinPack
    src/external/TinySoundFont
    src/external/capstone
    src/external/cubeb
    src/external/fmt
    src/external/freetype
    src/external/glm
    src/external/libarchive
    src/external/libfat
    src/external/libtess2
    src/external/libuv
    src/external/lunasvg
    src/external/mbedtls
    src/external/microprofile
    src/external/miniBAE
    src/external/miniupnp
    src/external/pugixml
    src/external/re2
    src/external/spdlog
    src/external/stb
    src/external/thread-pool
    src/external/uvw
    src/external/xxHash
    src/external/xz
    src/external/yaml-cpp
    src/external/zlib
)

mkdir -p "$EFK_WORK"
if [ ! -d "$EFK_UPSTREAM/.git" ]; then
    git clone --no-checkout "$EFK_UPSTREAM_URL" "$EFK_UPSTREAM"
fi
git -C "$EFK_UPSTREAM" fetch -q origin "$EFK_UPSTREAM_COMMIT" 2>/dev/null ||
    git -C "$EFK_UPSTREAM" fetch -q origin
git -C "$EFK_UPSTREAM" checkout -q --detach "$EFK_UPSTREAM_COMMIT"

# Shallow where the server allows fetching the pinned commit by hash (GitHub does); full history otherwise.
# Recursive: lunasvg brings plutovg and mbedtls its framework as nested submodules, which their builds need.
for sub in "${submodules[@]}"; do
    if ! git -C "$EFK_UPSTREAM" submodule update --init --recursive --depth 1 -- "$sub" 2>/dev/null; then
        git -C "$EFK_UPSTREAM" submodule update --init --recursive -- "$sub"
    fi
done

git -C "$EFK_UPSTREAM" checkout -q -B funkey "$EFK_UPSTREAM_COMMIT"
if compgen -G "$EFK_REPO/patches/eka2l1/*.patch" > /dev/null; then
    git -C "$EFK_UPSTREAM" am -q --3way "$EFK_REPO"/patches/eka2l1/*.patch
fi
echo "upstream ready in $EFK_UPSTREAM (branch funkey, $(git -C "$EFK_UPSTREAM" rev-list --count "$EFK_UPSTREAM_COMMIT"..funkey) patches applied)"
