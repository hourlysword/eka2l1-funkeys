#!/bin/busybox sh
# SPDX-License-Identifier: GPL-3.0-or-later
# PID 1 of the test VM (see make-vm.sh): runs the OPK as FunKey-OS does, with a stand-in for the button daemon
# pressing keys, samples the launcher's memory, then reports on the serial console (FKVM lines, files with FKLOG
# lines, screen dumps as FKVMFB blocks) and powers off.
#
# Kernel command line parameters (run.sh sets them):
#   fkvm.keys=12:a:0.1,20:b     key presses for fakekeys, <seconds>:<key>[:<hold>]
#   fkvm.keysto=fakekeys        who presses them: fakekeys (the button daemon's stand-in, at fixed times) or frontend
#                               (EKA2L1_KEYS in the launcher's environment: the emulator presses them itself, each
#                               held until the game has drawn two frames; the VM draws one every 0.4-1 s, and a game
#                               reading the key state once a frame misses fakekeys' short presses). fakekeys still
#                               provides the keyboard.
#   fkvm.shots=13,21            screen dumps at these times (seconds)
#   fkvm.fbdump=0               and/or every this many seconds (0: none)
#   fkvm.poweroff=30            run `powerdown schedule 0.1` at this time, as the power button does
#   fkvm.timeout=300            seconds after which whatever still runs is stopped
#   fkvm.cap=max                memory.max of the launcher's cgroup (e.g. 46M)
#   fkvm.launcher=opkrun        opkrun (the stand-in: mounts the OPK at /opk and runs its desktop entry with the
#                               game), or a program in the PATH, e.g. a test script given to make-vm.sh
#   fkvm.game=game-a    the game card, in /mnt/N-Gage (no spaces; default: the first entry there; "none"
#                               for no game, as RetroFE's launch)
#   fkvm.sample=5               seconds between memory samples of the launcher's cgroup (0: none)
#   fkvm.watchdog=6             the frontend's power-off watchdog in seconds (FUNKEY_TEST_WATCHDOG_SECONDS; default:
#                               the console's 2 s; the VM is slower than the console)
# Times count from the moment the launcher starts.
#
# Adapted from my other FunKey S projects.
/bin/busybox --install -s /bin
mount -t proc proc /proc
mount -t sysfs sysfs /sys
mount -t devtmpfs devtmpfs /dev
mkdir -p /tmp

while read -r mod params; do
	insmod "/lib/modules/$mod.ko" $params || echo "FKVM insmod $mod failed"
done < /lib/modules/order
if ! mount -t ext4 /dev/vda /mnt; then
	echo "FKVM error: cannot mount /dev/vda"
	poweroff -f
fi
mount -t proc proc /mnt/proc
mount -t sysfs sysfs /mnt/sys
mount -t devtmpfs devtmpfs /mnt/dev
mkdir -p /mnt/dev/shm
mount -t tmpfs tmpfs /mnt/dev/shm
mount -t tmpfs tmpfs /mnt/tmp
mount -t tmpfs tmpfs /mnt/run
mkdir -p /mnt/run/lock

keys=""
keysto=fakekeys
shots=""
fbdump=0
poweroff_at=""
timeout=300
cap=max
launcher_name=opkrun
game=""
sample=5
watchdog=""
for arg in $(cat /proc/cmdline); do
	case "$arg" in
		fkvm.keys=*) keys="${arg#fkvm.keys=}" ;;
		fkvm.keysto=*) keysto="${arg#fkvm.keysto=}" ;;
		fkvm.shots=*) shots="${arg#fkvm.shots=}" ;;
		fkvm.fbdump=*) fbdump="${arg#fkvm.fbdump=}" ;;
		fkvm.poweroff=*) poweroff_at="${arg#fkvm.poweroff=}" ;;
		fkvm.timeout=*) timeout="${arg#fkvm.timeout=}" ;;
		fkvm.cap=*) cap="${arg#fkvm.cap=}" ;;
		fkvm.launcher=*) launcher_name="${arg#fkvm.launcher=}" ;;
		fkvm.game=*) game="${arg#fkvm.game=}" ;;
		fkvm.sample=*) sample="${arg#fkvm.sample=}" ;;
		fkvm.watchdog=*) watchdog="${arg#fkvm.watchdog=}" ;;
	esac
done
gamedir="/mnt/N-Gage"
[ -n "$game" ] || game="$(ls "/mnt$gamedir" 2>/dev/null | head -n 1)"
opk="$(ls /mnt/mnt/Emulators/*.opk | head -n 1)"
opk="${opk#/mnt}"

# The frontend recognises a FunKey by its device tree (fkos_is_funkey()): the VM's says linux,dummy-virt. A file in
# its place makes it take FunKey-OS's power-off over as on the console.
printf 'allwinner,sun8i-v3s\0' > /tmp/compatible
mount --bind /tmp/compatible /mnt/sys/firmware/devicetree/base/compatible ||
	echo "FKVM error: cannot pass the VM off as a FunKey (device tree)"

mount -t cgroup2 none /sys/fs/cgroup
echo +memory > /sys/fs/cgroup/cgroup.subtree_control
cg=/sys/fs/cgroup/game
mkdir "$cg"
echo "$cap" > "$cg/memory.max"
echo 0 > "$cg/memory.swap.max" 2>/dev/null
echo "FKVM start cap=$cap keys=$keys shots=$shots poweroff=$poweroff_at game=$game $(grep MemTotal /proc/meminfo | tr -s ' ')"

for _ in 1 2 3 4 5 6 7 8 9 10; do [ -e /dev/fb0 ] && break; sleep 1; done
[ -e /dev/fb0 ] || echo "FKVM error: no /dev/fb0"
fbsize="$(cat /sys/class/graphics/fb0/virtual_size)"
fbbpp="$(cat /sys/class/graphics/fb0/bits_per_pixel)"
fbstride="$(cat /sys/class/graphics/fb0/stride)"
echo "FKVM fb0 $(cat /sys/class/graphics/fb0/name): $fbsize bpp=$fbbpp stride=$fbstride"

chroot /mnt /bin/busybox --install -s /bin
# The display driver's notification overlay doesn't exist here: the notif stand-in writes a file, logged on change.
: > /mnt/tmp/notification
(
	last=""
	while :; do
		m="$(cat /mnt/tmp/notification)"
		[ "$m" != "$last" ] && echo "FKVM notification $(cut -d' ' -f1 /proc/uptime): $m" | tr '\n' '|' && echo
		last="$m"
		sleep 0.2
	done
) &
notifier=$!

# The sound: programs play on card 0, a loopback card, through FunKey-OS's /etc/asound.conf as on the console;
# sndfwd copies it to the sound card that QEMU records, card 1 (see make-vm.sh).
forwarder=""
if [ -x /mnt/usr/local/bin/sndfwd ] && [ -e /proc/asound/card1 ]; then
	chroot /mnt /usr/local/bin/sndfwd hw:0,1 plughw:1 > /tmp/sndfwd.txt 2>&1 &
	forwarder=$!
fi

# Time 0: the button daemon, the timers and the launcher start together. With fkvm.keysto=frontend the emulator
# presses the keys itself (EKA2L1_KEYS), its times counting from its own start, once the game is launched.
fake_keys="$keys"
frontend_keys=""
if [ "$keysto" = frontend ]; then
	fake_keys=""
	frontend_keys="$keys"
fi
chroot /mnt /usr/local/bin/fakekeys $(echo "$fake_keys" | tr ',' ' ') > /tmp/fakekeys.txt 2>&1 &
keyboard=$!
timers=""
for t in $(echo "$shots" | tr ',' ' '); do
	( sleep "$t"; cat /dev/fb0 > "/tmp/fb-${t}s.raw" ) &
	timers="$timers $!"
done
if [ "$fbdump" != 0 ]; then
	(
		t=0
		while :; do
			sleep "$fbdump"
			t=$((t + fbdump))
			cat /dev/fb0 > "/tmp/fb-$(printf %03d $t)s.raw"
		done
	) &
	timers="$timers $!"
fi
if [ -n "$poweroff_at" ]; then
	# As FunKey-OS does on the power button (or the lid, or a low battery).
	( sleep "$poweroff_at"; echo "FKVM power button at $(cut -d' ' -f1 /proc/uptime) s: powerdown schedule 0.1"
	  chroot /mnt /usr/local/sbin/powerdown schedule 0.1 ) &
	timers="$timers $!"
fi
if [ "$sample" != 0 ]; then
	# The launcher's cgroup memory over time: what the console's RAM would have to hold.
	(
		t=0
		while :; do
			sleep "$sample"
			t=$((t + sample))
			echo "FKVM mem ${t}s current=$(cat "$cg/memory.current") peak=$(cat "$cg/memory.peak") $(grep -E '^(anon|file) ' "$cg/memory.stat" | tr '\n' ' ')"
		done
	) &
	timers="$timers $!"
fi

if [ "$launcher_name" = opkrun ]; then
	if [ "$game" = none ] || [ -z "$game" ]; then
		set -- opkrun "$opk"
	else
		set -- opkrun "$opk" "$gamedir/$game"
	fi
else
	set -- "$launcher_name" "$gamedir/$game"
fi
# The environment FunKey-OS's launchers give.
set -- HOME=/mnt/FunKey PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin \
	FUNKEY_NOTIFICATION=/tmp/notification ${watchdog:+FUNKEY_TEST_WATCHDOG_SECONDS=$watchdog} \
	${frontend_keys:+EKA2L1_KEYS=$frontend_keys} "$@"
echo "FKVM launch: $(printf "'%s' " "$@")"
# A child shell moves itself into the cgroup, then becomes the launcher.
export cg
sh -c 'echo $$ > "$cg/cgroup.procs" && exec chroot /mnt /bin/busybox env -i "$@"' sh "$@" \
	> /mnt/tmp/launcher.txt 2>&1 &
launcher=$!
sleep 1
grep -q . "$cg/cgroup.procs" || echo "FKVM error: the launcher isn't in the memory cgroup"
(
	# Powering off: once `powerdown now` has marked it (/run/rebooting), the power goes; whatever still runs a
	# moment later is stopped.
	while [ ! -e /mnt/run/rebooting ]; do sleep 0.2; done
	sleep 1
	procs="$(cat "$cg/cgroup.procs")"
	if [ -n "$procs" ]; then
		echo "FKVM power cut: stopping what still runs: $procs"
		kill -9 $procs
	fi
) &
powercut=$!
(
	sleep "$timeout"
	echo "FKVM timeout: still running after $timeout s, stopped"
	kill $(cat "$cg/cgroup.procs")
	sleep 2
	kill -9 $(cat "$cg/cgroup.procs") 2>/dev/null
) &
watchdog=$!

wait "$launcher"
status=$?
kill $timers "$powercut" "$watchdog" "$notifier" 2>/dev/null
sleep 0.3
kill "$keyboard" $forwarder 2>/dev/null
echo "FKVM exit status=$status at $(cut -d' ' -f1 /proc/uptime) s"
echo "FKVM memory.peak=$(cat "$cg/memory.peak")"
sed 's/^/FKVM events /' "$cg/memory.events"
sed 's/^/FKVM keys /' /tmp/fakekeys.txt
[ -z "$forwarder" ] || sed 's/^/FKVM sound /' /tmp/sndfwd.txt
sed 's/^/FKVM launcher /' /mnt/tmp/launcher.txt
u=/mnt/mnt/FunKey/eka2l1
# The launcher's log, the emulator's own, what FunKey-OS's stand-ins were asked to do.
for f in $u/logs/launch.log $u/EKA2L1.log /mnt/tmp/funkey-os.log; do
	[ -f "$f" ] || continue
	echo "FKVM file ${f#/mnt}"
	sed 's/^/FKLOG /' "$f"
done
ls -la $u $u/data/drives/e 2>/dev/null | sed 's/^/FKVM data /'
for f in $(ls /tmp/fb-*.raw 2>/dev/null | sort -t- -k2 -n); do
	echo "FKVMFB begin $(basename "$f" .raw) $fbsize $fbbpp $fbstride"
	gzip -c "$f" | base64
	echo "FKVMFB end"
done
sync
umount /mnt/sys/firmware/devicetree/base/compatible /mnt/run /mnt/tmp /mnt/dev/shm /mnt/dev /mnt/sys /mnt/proc 2>/dev/null
umount /mnt
echo "FKVM end"
poweroff -f
