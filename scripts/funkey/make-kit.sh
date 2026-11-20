#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Put together the console test kit: a folder laid out like the FunKey's USB share, to copy onto it as it is.
#
#   out/kit/Native games/EKA2L1.opk           the emulator (scripts/funkey/make-opk.sh), in GMenu2X's emulators and
#   out/kit/Native games/EKA2L1.png           RetroFE's Native games, with its picture there
#   out/kit/FunKey/eka2l1/firmware.rom        your device firmware dump: the launcher installs the device from it on the
#                                             first start (once; the file can go afterwards)
#   out/kit/N-Gage/<card>/system/...          your game card, as a folder
#
# The notes in docs-private/ go in too when there are any (that folder stays on this computer; the kit is made without
# them otherwise). Nothing in out/ is committed: the ROM and the card are yours. The kit is for your own console.
#
# usage: scripts/funkey/make-kit.sh <firmware dump (.rom)> <game card folder> [kit directory]
#   e.g. scripts/funkey/make-kit.sh rom/firmware.rom rom/game-a
set -euo pipefail
source "$(dirname "$0")/../env.sh"

rom="${1:?usage: make-kit.sh <firmware .rom> <card folder> [kit dir]}"
card="${2:?usage: make-kit.sh <firmware .rom> <card folder> [kit dir]}"
kit="${3:-$EFK_REPO/out/kit}"
opk="$EFK_REPO/out/EKA2L1.opk"
picture="${opk%.opk}.png"

[ -f "$opk" ] && [ -f "$picture" ] || { echo "no $opk or $picture: scripts/funkey/make-opk.sh" >&2; exit 1; }
[ -f "$rom" ] || { echo "no ROM at $rom" >&2; exit 1; }
[ -d "$card" ] && ls "$card" | grep -qix system || { echo "$card is not a game card folder (no system/ in it)" >&2; exit 1; }

rm -rf "$kit"
mkdir -p "$kit/Native games" "$kit/FunKey/eka2l1" "$kit/N-Gage"
cp "$opk" "$picture" "$kit/Native games/"
cp "$rom" "$kit/FunKey/eka2l1/firmware.rom"
name="$(basename "$card" | sed 's/-card$//')"
cp -R "$card" "$kit/N-Gage/$name"
rm -f "$kit/N-Gage/$name"/*.nfo "$kit/N-Gage/$name"/*.NFO "$kit/N-Gage/$name"/FILE_ID.DIZ
for note in "$EFK_REPO"/docs-private/*.txt; do
    [ -f "$note" ] && tr -d '\r' < "$note" > "$kit/$(basename "$note")"
done
echo "kit in $kit ($(du -sh "$kit" | cut -f1)):"
find "$kit" -maxdepth 3 | sed "s#^$kit#  #" | head -20
