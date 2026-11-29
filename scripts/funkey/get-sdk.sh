#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Download the FunKey SDK (toolchain and the libraries of FunKey-OS 2.3.0) and unpack it into $EFK_FUNKEY_SDK.
#
# usage: scripts/funkey/get-sdk.sh
set -euo pipefail
source "$(dirname "$0")/../env.sh"

version=2.3.0
url="https://github.com/FunKey-Project/FunKey-OS/releases/download/FunKey-OS-$version/FunKey-sdk-$version.tar.gz"
sha256=f0b12a4a5300f674af8169ae03039fd0dd2fb94588ba96d17a353daba1ac3e35
dir="$(dirname "$EFK_FUNKEY_SDK")"
archive="$dir/FunKey-sdk-$version.tar.gz"

mkdir -p "$dir"
# Downloaded to .part and kept only once its checksum is right, and unpacked aside then moved into place, so that an
# interrupted run starts that step over. relocate-sdk.sh can run again safely; the stamp records that it finished.
if [ ! -f "$archive" ]; then
    curl -fSL -o "$archive.part" "$url"
    echo "$sha256  $archive.part" | sha256sum -c --quiet
    mv "$archive.part" "$archive"
fi
echo "$sha256  $archive" | sha256sum -c --quiet
if [ ! -d "$EFK_FUNKEY_SDK" ]; then
    tmp="$(mktemp -d "$dir/.sdk.XXXXXX")"
    tar xzf "$archive" -C "$tmp"
    mv "$tmp/FunKey-sdk-$version" "$EFK_FUNKEY_SDK"
    rmdir "$tmp"
fi
if [ ! -f "$EFK_FUNKEY_SDK/.ofk-relocated" ]; then
    "$EFK_FUNKEY_SDK/relocate-sdk.sh" > /dev/null
    touch "$EFK_FUNKEY_SDK/.ofk-relocated"
fi
# The musl loader links to /lib/libc.so, an absolute path that qemu-arm -L doesn't redirect into the sysroot.
ln -sf libc.so "$EFK_FUNKEY_SYSROOT/lib/ld-musl-armhf.so.1"
"$EFK_FUNKEY_SDK/bin/arm-funkey-linux-musleabihf-gcc" --version | head -1
