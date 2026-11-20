#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run the test VM built by make-vm.sh: the OPK as FunKey-OS runs it, with keys pressed at given times.
#
# usage: scripts/vm/run.sh <name> [keys] [tag]
#   keys: <seconds>:<key>[:<hold seconds>][,...], key being a FunKey button (up down left right a b x y l r start fn
#         menu fn+l fn+r fn+down fn+left fn+right) or a Linux key code; see fakekeys.c. E.g. 12:a,20:b:0.5
#   FKVM_SHOTS: screen dumps at these times, e.g. 13,22
#   FKVM_FBDUMP: and/or a screen dump every this many seconds (default 0: none)
#   FKVM_POWEROFF: press the power button (`powerdown schedule 0.1`) at this time
#   FKVM_TIMEOUT: stop whatever still runs after this long (default 300 s)
#   FKVM_GAME: the game card in /mnt/N-Gage (default: the first one; "none" for a launch without a game)
#   FKVM_LAUNCHER: opkrun (default: the stand-in, which mounts the OPK and runs its desktop entry with the game) or
#                  a test script given to make-vm.sh, which gets the game's path
#   FKVM_RAM: the VM's RAM in MB (default 256); FKVM_CAP: memory.max of the launcher's cgroup (default max; the
#             console has about 46M free)
#   FKVM_SAMPLE: seconds between memory samples of the launcher's cgroup (default 5)
#   FKVM_WATCHDOG: the frontend's power-off watchdog in seconds (default: the console's 2 s)
#   FKVM_KEYSTO: frontend: the emulator presses the keys itself (EKA2L1_KEYS), each held until the game has drawn
#                two frames, its times counting from its own start once the game is launched; default fakekeys
#                (the button daemon's stand-in, at fixed times from the launcher's start: short presses can fall
#                between two of the VM's slow frames)
# Times count from the launcher's start, in seconds (decimals allowed).
#
# The serial console log goes to $EFK_WORK/vm/runs/<name>[-tag].log, the screen dumps to PNGs in
# $EFK_WORK/vm/runs/<name>[-tag]-fb/, the sound to $EFK_WORK/vm/runs/<name>[-tag].wav.
#
# Adapted from my other FunKey S projects.
set -euo pipefail
source "$(dirname "$0")/../env.sh"

name="${1:?usage: run.sh <name> [keys] [tag]}"
keys="${2:-}"
tag="${3:+-$3}"
here="$(cd "$(dirname "$0")" && pwd)"
vm="$EFK_WORK/vm"
[ -f "$vm/disk-$name.img" ] || { echo "run.sh: no $vm/disk-$name.img (make-vm.sh)" >&2; exit 1; }
command -v qemu-system-arm > /dev/null || { echo "run.sh: qemu-system-arm is missing" >&2; exit 1; }
mkdir -p "$vm/runs"
log="$vm/runs/$name$tag.log"

append="console=ttyAMA0 rdinit=/init quiet loglevel=3 vt.global_cursor_default=0"
append+=" fkvm.keys=$keys fkvm.timeout=${FKVM_TIMEOUT:-300} fkvm.cap=${FKVM_CAP:-max} fkvm.sample=${FKVM_SAMPLE:-5}"
append+=" fkvm.fbdump=${FKVM_FBDUMP:-0}${FKVM_SHOTS:+ fkvm.shots=$FKVM_SHOTS}"
append+="${FKVM_POWEROFF:+ fkvm.poweroff=$FKVM_POWEROFF}${FKVM_GAME:+ fkvm.game=$FKVM_GAME}"
append+="${FKVM_LAUNCHER:+ fkvm.launcher=$FKVM_LAUNCHER}${FKVM_WATCHDOG:+ fkvm.watchdog=$FKVM_WATCHDOG}"
append+="${FKVM_KEYSTO:+ fkvm.keysto=$FKVM_KEYSTO}"
# A sound card whose output goes to a WAV file (QEMU 8.2 or later).
rm -f "$vm/runs/$name$tag.wav"
sound=()
if qemu-system-arm -device help 2> /dev/null | grep -q '"virtio-sound-pci"'; then
	sound=(-audiodev "wav,id=snd0,path=$vm/runs/$name$tag.wav" -device virtio-sound-pci,audiodev=snd0)
fi
timeout 1h qemu-system-arm -M virt,highmem=off -cpu cortex-a7 -smp 1 -m "${FKVM_RAM:-256}" \
	-nographic -no-reboot -snapshot -nic none -device virtio-gpu-pci,xres=240,yres=240 ${sound[@]+"${sound[@]}"} \
	-kernel "$vm/vmlinuz" -initrd "$vm/initramfs.cpio.gz" -append "$append" \
	-drive if=none,file="$vm/disk-$name.img",format=raw,id=hd0 -device virtio-blk-pci,drive=hd0 \
	> "$log" 2>&1 || true
sed -i 's/\r$//' "$log" # the serial console's line ends

echo "log: $log"
grep -aE "^FKVM (start|fb0|launch|power|exit|timeout|error|insmod|notification|memory.peak|events (oom|max)|mem )" "$log" || true
# The stand-ins' log and the emulator's own main lines (its start, the device, the game, its speed and memory).
sed -n '/^FKVM file \/tmp\/funkey-os.log/,/^FKVM [a-z]/p' "$log" | grep -a '^FKLOG' || true
grep -aE "^FKLOG .*(Frontend|Null audio|ALSA audio driver|audio device|cubeb|Framebuffer|Keys from|Device:|Launched|Game card|stats:|Power-off|\[funkey\]|Access violation|bad_alloc|panic|terminated)" "$log" |
	sed 's/^FKLOG [A-Z] [^]]*\]: /FKLOG /' | cut -c1-200 || true
rm -rf "$vm/runs/$name$tag-fb"
python3 "$here/fb-dumps.py" "$log" "$vm/runs/$name$tag-fb"
[ ! -s "$vm/runs/$name$tag.wav" ] || python3 "$here/sound.py" "$vm/runs/$name$tag.wav"
grep -aq "^FKVM end" "$log" || { echo "run.sh: the VM did not finish (see the log)" >&2; exit 1; }
