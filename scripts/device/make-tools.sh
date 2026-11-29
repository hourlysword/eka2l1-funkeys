#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Builds the console-side tools for scripts/device/run.sh (in WSL): fkprof, with the FunKey SDK's compiler (the
# console's musl), and syms/, the symbol tables fkreport.py names functions from: the unstripped emulator from the
# ARM build, and the console's own libc (copied from the console over its USB network: FunKey-OS 2.3.0's libc.so,
# which custom builds keep, is not the same build as the SDK's).
#
# usage: scripts/device/make-tools.sh [output dir]   (default $EFK_WORK/device)
# FK_DEVICE, FK_DEVICE_KEY as for run.sh; without the console, libc's symbols are left out.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
. "$here/../env.sh"
out="${1:-$EFK_WORK/device}"
sdk="$EFK_FUNKEY_BIN"
cross="$EFK_FUNKEY_GCC/bin/arm-linux-musleabihf"
binary="$EFK_WORK/build-funkey/bin/eka2l1_funkey"
device="${FK_DEVICE:-192.168.137.2}"
key="${FK_DEVICE_KEY:-$HOME/.ssh/funkey}"

mkdir -p "$out/syms"
"$sdk-gcc" -O2 -Wall -o "$out/fkprof" "$here/fkprof.c"
"$sdk-strip" "$out/fkprof"
"$cross-nm" -n -S -C --defined-only "$binary" > "$out/syms/eka2l1_funkey.nm"
# WSL may not reach the console's USB network (Windows shares it): then copy the console's /lib/libc.so to
# <output dir>/console-libc.so from Windows and run this again.
if ssh -i "$key" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		-o ConnectTimeout=10 "root@$device" 'cat /lib/libc.so' > "$out/console-libc.so.new" 2> /dev/null &&
		[ -s "$out/console-libc.so.new" ]; then
	mv "$out/console-libc.so.new" "$out/console-libc.so"
else
	rm -f "$out/console-libc.so.new"
	echo "make-tools.sh: no console at $device from here: libc's symbols from an earlier copy, if any" >&2
fi
if [ -s "$out/console-libc.so" ]; then
	"$cross-nm" -D -n -S --defined-only "$out/console-libc.so" > "$out/syms/libc.so.nm"
	cp "$out/syms/libc.so.nm" "$out/syms/ld-musl-armhf.so.1.nm"
fi
ls -la "$out" "$out/syms"
