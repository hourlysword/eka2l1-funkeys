#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs EKA2L1's OPK on a FunKey S over its USB network (devrun.sh on the console: the menu stopped, the OPK through
# opkrun as the menu does, scripted keys, memory and swap sampled, the screen dumped) and copies the results back:
# result.txt, memory.txt, the launcher's and the emulator's logs, the screen dumps as PNGs.
#
# usage: scripts/device/run.sh <seconds> <result dir> [keys] [dump times] [game file on the console]
#   e.g. scripts/device/run.sh 300 out/device-runs/room "10:b:0.5,40:a!10:0.05" "60 120"
# The kit must be on the console (scripts/funkey/make-kit.sh, copied to it). FK_DEVICE (default 192.168.137.2),
# FK_DEVICE_KEY (default ~/.ssh/funkey); the console needs FunKey-OS's "USB network" started after each boot.
#
# FK_PROFILE="name:start:seconds ...": profiles of the whole console with fkprof, each from <start> seconds after the
# emulator started, for <seconds>, reported by fkreport.py into profile-<name>.txt; e.g. "menu:35:25 room:140:80".
# FK_TOOLS: fkprof and syms/, from scripts/device/make-tools.sh (default ~/eka2l1-funkeys-work/device). Settings
# of this computer's (FK_TOOLS, FK_DEVICE_KEY...) may go in scripts/local.env, which is not committed.
# FK_CODE=on (with FK_PROFILE): 12L1R's host code saved too, profile-code.bin (scripts/device/hostcode.py reads it).
# FK_SPI=on: the display's SPI controller kept powered during the run.
# FK_ENV="NAME=value ...": environment variables for the emulator (e.g. EKA2L1_TIMING_STATS=1); no spaces in values.
#
# Adapted from my other FunKey S projects.
set -euo pipefail

seconds="${1:?usage: run.sh <seconds> <result dir> [keys] [dump times] [game]}"
out="${2:?usage: run.sh <seconds> <result dir> [keys] [dump times] [game]}"
keys="${3:-}"
dumps="${4:-}"
game="${5:-}"
here="$(cd "$(dirname "$0")" && pwd)"
[ -f "$here/../local.env" ] && . "$here/../local.env"
device="${FK_DEVICE:-192.168.137.2}"
key="${FK_DEVICE_KEY:-$HOME/.ssh/funkey}"
profile="${FK_PROFILE:-}"
spi="${FK_SPI:-}"
code="${FK_CODE:-}"
env_vars="${FK_ENV:-}"
tools="${FK_TOOLS:-$HOME/eka2l1-funkeys-work/device}"
if [ -n "$profile" ] && [ ! -f "$tools/fkprof" ]; then
	echo "run.sh: no fkprof in '$tools' (scripts/device/make-tools.sh builds it)" >&2
	exit 1
fi
# The console's SSH server makes a new host key at every boot: host keys aren't checked. BatchMode: never stop at a
# password prompt. The console has no sftp server: scp -O uses the old protocol.
options=(-i "$key" -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR
	-o ConnectTimeout=10)
remote=/tmp/eka2l1-devrun

# fkreport.py names the emulator's functions from the build's symbol table (make-tools.sh): refreshed here when the
# build is newer, or every name lands on another function. They are the build's, so the console must run the OPK made
# from it (out/EKA2L1.opk): run.sh says so when it doesn't.
if [ -n "$profile" ]; then
	repo="$(cd "$here/../.." && pwd)"
	syms="$tools/syms/eka2l1_funkey.nm"
	build="$(dirname "$tools")/build-funkey/bin/eka2l1_funkey"
	if [ ! -s "$syms" ] || [ "$build" -nt "$syms" ]; then
		echo "run.sh: the build is newer than its symbol table: refreshing it"
		nm_cmd='. "$1/scripts/env.sh" && "$EFK_FUNKEY_GCC/bin/arm-linux-musleabihf-nm" -n -S -C --defined-only \
			"$EFK_WORK/build-funkey/bin/eka2l1_funkey" > "$EFK_WORK/device/syms/eka2l1_funkey.nm"'
		if grep -qi microsoft /proc/version 2> /dev/null; then
			bash -c "$nm_cmd" _ "$repo"
		else
			# From Windows' Git Bash, which would turn the /mnt/c path into a Windows one on the way to wsl.exe
			MSYS_NO_PATHCONV=1 MSYS2_ARG_CONV_EXCL='*' wsl.exe -u root -e bash -c "$nm_cmd" _ \
				"$(echo "$repo" | sed 's#^/\([a-zA-Z]\)/#/mnt/\L\1/#')"
		fi
	fi
	opk_here="$(md5sum < "$repo/out/EKA2L1.opk" 2> /dev/null | cut -d' ' -f1)"
	opk_there="$(ssh "${options[@]}" "root@$device" "md5sum < '/mnt/Native games/EKA2L1.opk'" | cut -d' ' -f1)"
	if [ "$opk_here" != "$opk_there" ]; then
		echo "run.sh: the console's OPK is not out/EKA2L1.opk: the emulator's function names may be wrong" >&2
	fi
fi

ssh "${options[@]}" "root@$device" "mkdir -p $remote"
tr -d '\r' < "$here/devrun.sh" | ssh "${options[@]}" "root@$device" "cat > $remote/devrun.sh"
if [ -n "$profile" ]; then
	ssh "${options[@]}" "root@$device" "cat > $remote/fkprof && chmod +x $remote/fkprof" < "$tools/fkprof"
fi
# The run outlives a dropped SSH connection (nohup) and puts the menu back by itself; this side waits for it.
ssh "${options[@]}" "root@$device" "rm -f $remote/finished; nohup sh -c 'FK_PROFILE=\"$profile\" FK_SPI=\"$spi\" FK_CODE=\"$code\" FK_ENV=\"$env_vars\" sh $remote/devrun.sh $seconds $remote/out \"$keys\" \"$dumps\" $game; touch $remote/finished' > $remote/devrun.txt 2>&1 &"
echo "running on $device for $seconds s"
deadline=$(( $(date +%s) + seconds + 120 ))
finished=1
until ssh "${options[@]}" "root@$device" "test -f $remote/finished" 2> /dev/null; do
	[ "$(date +%s)" -lt "$deadline" ] || { echo "run.sh: no end of the run on the console" >&2; finished=0; break; }
	sleep 10
done

rm -rf "$out"
mkdir -p "$out"
ssh "${options[@]}" "root@$device" "tar -C $remote/out -cf - ." | tar -C "$out" -xf -
# The console's /tmp is RAM, which other projects share: the staging folder goes once the run is over (kept, but for
# its results, if the run didn't end, for a look at its log)
if [ "$finished" = 1 ]; then
	ssh "${options[@]}" "root@$device" "rm -rf $remote"
else
	ssh "${options[@]}" "root@$device" "rm -rf $remote/out"
fi
for raw in "$out"/fb-*.raw; do
	[ -f "$raw" ] && python3 "$here/../vm/fb-dumps.py" --raw "$raw" && rm -f "$raw"
done
cat "$out/result.txt"
map=()
[ -s "$out/profile-map.txt" ] && map=(--map "$out/profile-map.txt")
for prof in "$out"/fkprof-*.txt; do
	[ -f "$prof" ] || continue
	name="$(basename "$prof" .txt)"
	python3 "$here/fkreport.py" "$prof" "$tools/syms" "${map[@]}" > "$out/profile-${name#fkprof-}.txt"
	echo "=== ${name#fkprof-}"
	head -40 "$out/profile-${name#fkprof-}.txt"
done
