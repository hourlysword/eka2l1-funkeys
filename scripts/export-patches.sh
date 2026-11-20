#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Write the commits on the "funkey" branch of the upstream checkout as the patch series patches/eka2l1.
#
# usage: scripts/export-patches.sh
set -euo pipefail
source "$(dirname "$0")/env.sh"

series="$EFK_REPO/patches/eka2l1"
rm -rf "$series"
mkdir -p "$series"
git -C "$EFK_UPSTREAM" format-patch -q --no-numbered --no-signature --zero-commit -o "$series" "$EFK_UPSTREAM_COMMIT..funkey"
echo "$series: $(ls "$series" | wc -l) patches"
