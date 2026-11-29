#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Package a FunKey build as an OPK (a squashfs image the FunKey launcher mounts at /opk and runs from): the emulator
# (stripped), its launcher script and the CPU clock tool, the data EKA2L1 expects next to its executable (the patch
# DLLs it loads into the guest, the compatibility tables), the licence notices (licenses/, licenses.sh), GMenu2X's
# icon and the desktop entry. Beside it, a PNG named like it: the picture RetroFE shows for it.
#
# On the console both go in the `Native games` folder: RetroFE lists that folder's OPKs by file name (hence EKA2L1.opk)
# with the PNG of the same name as the picture; GMenu2X finds an OPK in any first-level folder and files it under the
# desktop entry's category (emulators).
#
# Nothing of the player's goes in: the N-Gage ROM and the game card stay on the console's USB share.
#
# usage: scripts/funkey/make-opk.sh [build directory] [output.opk]
#   build directory: default $EFK_WORK/build-funkey (scripts/build.sh funkey)
#   output:          default $EFK_REPO/out/EKA2L1.opk (and out/EKA2L1.png)
set -euo pipefail
source "$(dirname "$0")/../env.sh"

build="${1:-$EFK_WORK/build-funkey}"
out="${2:-$EFK_REPO/out/EKA2L1.opk}"
here="$EFK_REPO"
elf="$build/bin/eka2l1_funkey"
[ -f "$elf" ] || { echo "no FunKey build in $build: scripts/build.sh funkey" >&2; exit 1; }

"$EFK_REPO/scripts/funkey/check-elf.sh" "$elf"

stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
chmod 755 "$stage"
"$EFK_FUNKEY_BIN-strip" -o "$stage/eka2l1_funkey" "$elf"
install -m 755 "$here/opk/eka2l1.sh" "$stage/eka2l1.sh"
install -m 644 "$here/opk/eka2l1.funkey-s.desktop" "$stage/"
# The launcher sets the CPU clock with it.
"$EFK_FUNKEY_BIN-gcc" -O2 -Wall -Wextra -Werror -s -o "$stage/cpuclock" "$here/scripts/funkey/cpuclock.c"
python3 "$here/opk/make-icons.py" 32 "$stage/eka2l1.png"

# What EKA2L1 loads from next to its executable (the Qt build's CMakeLists stages the same set, and resources/):
#   patch/      Symbian DLLs that replace the phone's, talking to the emulator (built by upstream from prebuilt binaries)
#   compat/     per-game compatibility settings
#   scripts/    native patch registrations (no Lua on the console)
#   panic.json  Symbian panic category names, for the log
# Not in the OPK: resources/, with GL shaders, SDL's game controller database and EKA2L1's MIDI sound banks
# (defaultbank.sf2, .hsb), whose licence is unclear. Without a bank, MIDI music is silent (the game tested plays none);
# a freely licensed bank, or the player's own, is for later (docs/porting-plan.md).
for d in patch compat scripts; do
    if [ -d "$build/bin/$d" ]; then
        cp -R "$build/bin/$d" "$stage/$d"
    fi
done
[ -f "$build/bin/panic.json" ] && cp "$build/bin/panic.json" "$stage/"
"$EFK_REPO/scripts/funkey/licenses.sh" "$stage/licenses"

mkdir -p "$(dirname "$out")"
rm -f "$out"
"$EFK_FUNKEY_SDK/bin/mksquashfs" "$stage" "$out" -all-root -noappend -no-exports -no-xattrs -quiet
python3 "$here/opk/make-icons.py" 60 "${out%.opk}.png"
echo "$out ($(basename "$build")): $(du -h "$out" | cut -f1); ${out%.opk}.png: RetroFE's picture, to go beside it"
ls -l "$stage"
