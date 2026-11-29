#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# A release for players, built from what is committed: the upstream checkout's funkey branch must be the patch series
# exactly. It builds the FunKey program (scripts/build.sh funkey: only what changed), packages it (make-opk.sh, with
# the licence notices and where the source is in licenses/), checks the OPK and writes out/eka2l1-funkeys-<version>.zip
# with what goes on the FunKey's USB share: Native games/EKA2L1.opk and EKA2L1.png, the picture RetroFE shows for it.
# Unzipped at the root of the share, both land in Native games. No firmware and no game goes in: players copy their own
# (README.md, Install). Adapted from my other FunKey S projects.
#
# usage: scripts/funkey/make-release.sh <version>   e.g. make-release.sh v1.0.0
#   then: git tag -a <version> -m "eka2l1-funkeys <version>", and a draft release with out/EKA2L1.opk and
#   out/EKA2L1.png attached
set -euo pipefail
source "$(dirname "$0")/../env.sh"
version="${1:?usage: make-release.sh <version, e.g. v1.0.0>}"
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] ||
    { echo "a version is v<major>.<minor>.<patch>, not $version" >&2; exit 1; }
out="$EFK_REPO/out"
opk="$out/EKA2L1.opk"
png="$out/EKA2L1.png"

[ -z "$(git -C "$EFK_REPO" status --porcelain)" ] || { echo "$EFK_REPO has changes not committed" >&2; exit 1; }
[ "$(git -C "$EFK_UPSTREAM" rev-parse --abbrev-ref HEAD)" = funkey ] ||
    { echo "$EFK_UPSTREAM is not on branch funkey" >&2; exit 1; }
[ -z "$(git -C "$EFK_UPSTREAM" status --porcelain --untracked-files=no)" ] ||
    { echo "$EFK_UPSTREAM has changes not committed" >&2; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git -C "$EFK_UPSTREAM" format-patch -q --no-numbered --no-signature --zero-commit -o "$work/series" \
    "$EFK_UPSTREAM_COMMIT..funkey"
diff -rq "$work/series" "$EFK_REPO/patches/eka2l1" > /dev/null ||
    { echo "branch funkey is not patches/eka2l1: scripts/export-patches.sh, or fetch-upstream.sh" >&2; exit 1; }

"$EFK_REPO/scripts/build.sh" funkey
EFK_RELEASE="$version" "$EFK_REPO/scripts/funkey/make-opk.sh"

contents="$("$EFK_FUNKEY_SDK/bin/unsquashfs" -l "$opk")"
for f in eka2l1_funkey eka2l1.sh eka2l1.funkey-s.desktop eka2l1.png licenses/LICENSE.txt licenses/EKA2L1-LICENSE.txt \
        licenses/SOURCE.txt licenses/THIRD-PARTY-LICENSES.txt; do
    grep -qx "squashfs-root/$f" <<< "$contents" || { echo "$opk has no $f" >&2; exit 1; }
done
if grep -iE '\.(rom|sis|sisx|n-gage)$' <<< "$contents"; then
    echo "$opk carries the files above: no firmware and no game goes in a release" >&2
    exit 1
fi
"$EFK_FUNKEY_SDK/bin/unsquashfs" -d "$work/opk" "$opk" licenses/SOURCE.txt > /dev/null
if ! grep -qx "EKA2L1 for the FunKey S $version" "$work/opk/licenses/SOURCE.txt" ||
        grep -q 'not a release' "$work/opk/licenses/SOURCE.txt"; then
    echo "$opk's licenses/SOURCE.txt names no $version or no commit" >&2
    exit 1
fi

mkdir -p "$work/stage/Native games"
cp "$opk" "$png" "$work/stage/Native games/"
zip="$out/eka2l1-funkeys-$version.zip"
rm -f "$zip"
(cd "$work/stage" && zip -q -r -X "$zip" .)
echo "$zip: $(du -h "$zip" | cut -f1)"
unzip -l "$zip"
