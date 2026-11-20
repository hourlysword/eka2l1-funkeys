#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Build a small 32-bit ARM VM that runs the EKA2L1 OPK the way FunKey-OS does: QEMU's "virt" machine with one
# Cortex-A7, a 240x240 framebuffer (virtio-gpu) the frontend draws on, the console's C library and ALSA from the
# FunKey SDK, FunKey-OS's ALSA configuration (etc/asound.conf: both channels into the right one, the speaker's) on a
# loopback card that stands for the console's codec, whose sound sndfwd.c copies to a sound card QEMU records, a
# stand-in for the button daemon (fakekeys.c, a uinput keyboard the frontend reads) and for FunKey-OS's opkrun, pid,
# notif, powerdown, instant_play, keymap and audio_amp (sbin/: they log what they are asked to do). run.sh starts it.
#
# usage: scripts/vm/make-vm.sh <opk> <name> [file...]
#   files: a folder named data (an EKA2L1 data folder with the installed device: devices.yml, drives/, roms/, as
#          `eka2l1_funkey --install-rom` makes it, with or without a game card on E:) goes to /mnt/FunKey/eka2l1/data;
#          a ROM dump (.rom) to /mnt/FunKey/eka2l1, where the launcher installs it from on the first start; a game
#          card (a folder holding system/apps, or a .zip/.7z) goes to /mnt/N-Gage; a .sh goes to /usr/local/bin, to
#          run as the launcher (run.sh: FKVM_LAUNCHER)
#
# Produces in $EFK_WORK/vm: vmlinuz, initramfs.cpio.gz (busybox, the kernel modules needed) and disk-<name>.img
# (ext4: the OPK in /mnt/Emulators, the files, FunKey-OS's libraries from the SDK and its /etc/asound.conf, busybox,
# fakekeys, sndfwd, the stand-ins). The kernel and busybox are Debian 13 armhf packages, downloaded once into
# $EFK_WORK/vm/cache.
#
# Adapted from my other FunKey S projects.
set -euo pipefail
source "$(dirname "$0")/../env.sh"

usage="usage: $0 <opk> <name> [file...]"
[ $# -ge 2 ] || { echo "$usage" >&2; exit 1; }
opk="$(realpath "$1")"
name="$2"
shift 2
[ -f "$opk" ] || { echo "make-vm: no OPK at $opk (scripts/funkey/make-opk.sh)" >&2; exit 1; }
files=()
for file in "$@"; do
	files+=("$(realpath "$file")")
done

here="$(cd "$(dirname "$0")" && pwd)"
sdk="$EFK_FUNKEY_SDK"
sysroot="$EFK_FUNKEY_SYSROOT"
cross="$sdk/bin/arm-funkey-linux-musleabihf-"
[ -x "${cross}gcc" ] || { echo "make-vm: no FunKey SDK at $sdk (scripts/funkey/get-sdk.sh)" >&2; exit 1; }
for tool in curl xz cpio mkfs.ext4 ar tar sha256sum unsquashfs; do
	command -v "$tool" > /dev/null || { echo "make-vm: $tool is missing" >&2; exit 1; }
done
vm="$EFK_WORK/vm"
cache="$vm/cache"
mkdir -p "$cache" "$vm"

# --- Debian packages: the kernel and busybox -----------------------------------------------------------------------
# Pinned, and checked; snapshot.debian.org keeps them once deb.debian.org has moved on to newer versions.
snapshot=https://snapshot.debian.org/archive/debian/20261016T000000Z
kernel_deb=pool/main/l/linux/linux-image-6.12.107+deb13-armmp_6.12.107-1_armhf.deb
kernel_sha256=9db6efc15fcc408acdc417911bdb7ac2c3ee0dd04fd1535a16b34744293a4380
busybox_deb=pool/main/b/busybox/busybox-static_1.37.0-6+b9_armhf.deb
busybox_sha256=8b35210e08d559ecc0ddb660dd96f6f9694f69eb27f1dc608f5eeda56d94509e

# fetch <pool path> <sha256>: the package in the cache, downloaded if needed.
fetch() {
	local file
	file="$cache/$(basename "$1")"
	if ! echo "$2  $file" | sha256sum -c --status 2> /dev/null; then
		for base in https://deb.debian.org/debian "$snapshot"; do
			echo "Downloading $base/$1" >&2
			curl -fL --retry 3 -o "$file.part" "$base/$1" && break
		done
		if ! echo "$2  $file.part" | sha256sum -c --status 2> /dev/null; then
			echo "make-vm: could not download $1 (or its SHA-256 is wrong)" >&2
			exit 1
		fi
		mv "$file.part" "$file"
	fi
	echo "$file"
}

# unpack <deb> <dir>
unpack() {
	local member
	member="$(ar t "$1" | grep '^data\.tar')"
	rm -rf "$2" && mkdir -p "$2"
	case "$member" in
		*.xz) ar p "$1" "$member" | xz -dc | tar -x -C "$2" ;;
		*.zst) ar p "$1" "$member" | zstd -dc | tar -x -C "$2" ;;
		*) ar p "$1" "$member" | tar -xz -C "$2" ;;
	esac
}

linux="$vm/linux"
if [ "$(cat "$linux/.deb" 2> /dev/null)" != "$kernel_deb" ]; then
	deb="$(fetch "$kernel_deb" "$kernel_sha256")"
	unpack "$deb" "$linux"
	echo "$kernel_deb" > "$linux/.deb"
fi
busybox="$vm/busybox"
if [ "$(cat "$busybox/.deb" 2> /dev/null)" != "$busybox_deb" ]; then
	deb="$(fetch "$busybox_deb" "$busybox_sha256")"
	unpack "$deb" "$busybox"
	echo "$busybox_deb" > "$busybox/.deb"
fi
kver="$(ls "$linux/usr/lib/modules")"
cp "$linux/boot/vmlinuz-$kver" "$vm/vmlinuz"

# --- initramfs -----------------------------------------------------------------------------------------------------
initramfs="$vm/initramfs"
rm -rf "$initramfs" && mkdir -p "$initramfs"/{bin,dev,proc,sys,mnt,tmp,lib/modules}
cp "$busybox/usr/bin/busybox" "$initramfs/bin/busybox"
tr -d '\r' < "$here/init.sh" > "$initramfs/init"
chmod 755 "$initramfs/init"

# The modules, after the ones they depend on (their .modinfo says which): the disk (virtio_blk, ext4), the OPK
# (loop, squashfs), the screen (virtio-gpu), the keyboard (uinput; evdev as on the console), the sound: a loopback
# card as card 0 (snd-aloop), which stands for the console's codec, and the sound card QEMU records (virtio_snd).
declare -A loaded=()
module_order=()
add_module() {
	local name="$1" file dep
	[ -z "${loaded[$name]:-}" ] || return 0
	loaded[$name]=1
	file="$(find "$linux/usr/lib/modules/$kver/kernel" \( -name "$name.ko.xz" -o -name "${name//_/-}.ko.xz" \
		-o -name "${name//-/_}.ko.xz" \) -print -quit)"
	[ -n "$file" ] || { echo "make-vm: no kernel module $name" >&2; exit 1; }
	for dep in $(xz -dc "$file" | tr '\0' '\n' | sed -n 's/^depends=//p' | head -n 1 | tr ',' ' '); do
		add_module "$dep"
	done
	xz -dc "$file" > "$initramfs/lib/modules/$name.ko"
	module_order+=("$name")
}
for module in virtio_blk crc32c_generic ext4 loop squashfs virtio-gpu evdev uinput snd-aloop virtio_snd; do
	add_module "$module"
done
declare -A module_params=([snd-aloop]="index=0 pcm_substreams=1")
for module in "${module_order[@]}"; do
	echo "$module ${module_params[$module]:-}"
done > "$initramfs/lib/modules/order"
(cd "$initramfs" && find . | cpio -o -H newc --quiet | gzip -9 > "$vm/initramfs.cpio.gz")

# --- disk image ----------------------------------------------------------------------------------------------------
root="$vm/root-$name"
rm -rf "$root"
mkdir -p "$root"/{bin,lib,usr/lib,usr/bin,usr/sbin,sbin,proc,sys,dev,tmp,run,var,opk} \
	"$root"/usr/local/{bin,sbin} "$root/mnt/Emulators" "$root/mnt/N-Gage" "$root/mnt/FunKey/eka2l1"
ln -s ../run "$root/var/run"
ln -s ../run/lock "$root/var/lock"
cp "$busybox/usr/bin/busybox" "$root/bin/busybox"
ln -s busybox "$root/bin/sh"
cp "$opk" "$root/mnt/Emulators/"
for f in "$here"/sbin/*; do
	tr -d '\r' < "$f" > "$root/usr/local/sbin/$(basename "$f")"
done
chmod 755 "$root"/usr/local/sbin/*
"${cross}gcc" -O2 -Wall -Wextra -o "$root/usr/local/bin/fakekeys" "$here/fakekeys.c"
"${cross}strip" "$root/usr/local/bin/fakekeys"

for file in ${files[@]+"${files[@]}"}; do
	base="$(basename "$file")"
	if [ -d "$file" ] && [ -f "$file/devices.yml" ]; then
		cp -R "$file" "$root/mnt/FunKey/eka2l1/data"
	elif [ -d "$file" ] && [ -d "$file/system/apps" ]; then
		cp -R "$file" "$root/mnt/N-Gage/$base"
	else
		case "${file,,}" in
			*.zip | *.7z) cp "$file" "$root/mnt/N-Gage/" ;;
			*.rom) cp "$file" "$root/mnt/FunKey/eka2l1/" ;;
			*.sh)
				tr -d '\r' < "$file" > "$root/usr/local/bin/$base"
				chmod 755 "$root/usr/local/bin/$base" ;;
			*) echo "make-vm: don't know where to put $file" >&2; exit 1 ;;
		esac
	fi
done

# FunKey-OS's libraries, from the SDK: the C library (also the loader) and what the OPK's programs need, as on the
# console (lib/ or usr/lib/), plus ALSA's, which the audio backend loads when it opens the sound device.
cp -L "$sysroot/lib/libc.so" "$root/lib/libc.so"
ln -s libc.so "$root/lib/ld-musl-armhf.so.1"
opk_files="$vm/opk-$name"
rm -rf "$opk_files"
unsquashfs -q -n -d "$opk_files" "$opk" > /dev/null
declare -A copied=([libc.so]=1)
copy_libraries() {
	local elf="$1" lib dir
	for lib in $("${cross}readelf" -d "$elf" 2> /dev/null | sed -n 's/.*Shared library: \[\(.*\)\]/\1/p'); do
		[ -z "${copied[$lib]:-}" ] || continue
		copied[$lib]=1
		for dir in lib usr/lib; do
			if [ -e "$sysroot/$dir/$lib" ]; then
				cp -L "$sysroot/$dir/$lib" "$root/$dir/$lib"
				copy_libraries "$root/$dir/$lib"
				continue 2
			fi
		done
		[ -e "$opk_files/$lib" ] || echo "make-vm: warning: $(basename "$elf") needs $lib, which the SDK lacks" >&2
	done
}
while IFS= read -r -d '' elf; do
	copy_libraries "$elf"
done < <(find "$opk_files" -type f -print0)
if [ -e "$sysroot/usr/lib/libasound.so.2" ]; then
	cp -L "$sysroot/usr/lib/libasound.so.2" "$root/usr/lib/"
	copy_libraries "$root/usr/lib/libasound.so.2"
	mkdir -p "$root/usr/share" "$root/etc"
	cp -R "$sysroot/usr/share/alsa" "$root/usr/share/"
	tr -d '\r' < "$here/etc/asound.conf" > "$root/etc/asound.conf"
	"${cross}gcc" -O2 -Wall -Wextra -o "$root/usr/local/bin/sndfwd" "$here/sndfwd.c" -lasound
	"${cross}strip" "$root/usr/local/bin/sndfwd"
fi
rm -rf "$opk_files"

# Room for ext4's own structures and for what the runs write (the game's saves, logs, the installed card).
size_mb=$(( $(du -sm "$root" | cut -f1) * 110 / 100 + 96 ))
rm -f "$vm/disk-$name.img"
truncate -s "${size_mb}M" "$vm/disk-$name.img"
mkfs.ext4 -q -O ^metadata_csum,^64bit -L fkvm -d "$root" "$vm/disk-$name.img"
rm -rf "$root"
echo "built $vm/disk-$name.img (${size_mb} MB, OPK $(basename "$opk")), kernel $kver"
