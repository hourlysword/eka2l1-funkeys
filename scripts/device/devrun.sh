#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Runs on the FunKey (scripts/device/run.sh pushes and starts it): EKA2L1's OPK as the menu runs it (opkrun, with
# FunKey-OS's /etc/profile and HOME=/mnt/FunKey), while the menu is stopped; scripted keys through EKA2L1_KEYS; the
# memory and swap sampled; the screen dumped at given times. Then the emulator is stopped with SIGTERM (a quit, as the
# Menu button) and the menu put back, also when the run is cut short.
#
# usage: devrun.sh <seconds> <result dir> [keys] [dump times] [game file]
#   keys: EKA2L1_KEYS, e.g. "20:b:0.5,40:a!10:0.05" (see the README); dump times: e.g. "60 120"
#   game file: default the first card's application in /mnt/N-Gage (<card>/system/apps/<app>/<app>.app)
# From the environment:
#   FK_PROFILE="name:start:seconds ...": an fkprof (next to this script) for each, profiling the whole console from
#     <start> seconds after the emulator started, for <seconds>, into fkprof-<name>.txt; and the emulator's map of
#     12L1R's blocks to guest code (EKA2L1_PROFILE_MAP, patch 0023) into profile-map.txt
#   FK_CODE=on (with FK_PROFILE): the host code of 12L1R's blocks too (EKA2L1_PROFILE_CODE) into profile-code.bin,
#     for reading a profile instruction by instruction (about 10 MB)
#   FK_SPI=on: the display's SPI controller kept powered during the run (as my other projects do), then put back
#   FK_ENV="NAME=value ...": exported for the emulator (e.g. EKA2L1_TIMING_STATS=1)
# Every 5 s each emulator thread's context switches, page faults and user/kernel CPU time go to threads.txt
# (scripts/device/threads.py turns them into rates).
#
# Adapted from my other FunKey S projects.

seconds="${1:?usage: devrun.sh <seconds> <result dir> [keys] [dump times] [game]}"
out="${2:?usage: devrun.sh <seconds> <result dir> [keys] [dump times] [game]}"
keys="${3:-}"
dumps="${4:-}"
game="${5:-$(ls -d /mnt/N-Gage/*/[Ss][Yy][Ss][Tt][Ee][Mm]/[Aa][Pp][Pp][Ss]/*/*.[Aa][Pp][Pp] 2> /dev/null | head -n 1)}"
opk="/mnt/Native games/EKA2L1.opk"
here="$(cd "$(dirname "$0")" && pwd)"
spi_power=/sys/devices/platform/soc/1c68000.spi/power/control
fb=/sys/class/graphics/fb0
# On the card: /tmp is RAM, which the room leaves little of.
profile_map=/mnt/FunKey/eka2l1/logs/profile-map.txt
profile_code=/mnt/FunKey/eka2l1/logs/profile-code.bin
export PATH="/usr/local/sbin:$PATH"

rm -rf "$out"
mkdir -p "$out"
start=$(cut -d' ' -f1 /proc/uptime)
since() { awk -v s="$start" '{ printf "%.1f", $1 - s }' /proc/uptime; }
note() { echo "$(since) s: $*" | tee -a "$out/result.txt"; }

samplers=""
paused=""
spi_before=""
cleanup() {
    # fkprof writes its profile when it gets SIGTERM.
    [ -n "$samplers" ] && kill $samplers 2> /dev/null && sleep 1
    if pid=$(pidof eka2l1_funkey); then
        kill -TERM $pid 2> /dev/null
        for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
            pidof eka2l1_funkey > /dev/null || break
            sleep 1
        done
        pid=$(pidof eka2l1_funkey) && { note "the emulator did not stop in 15 s: killed"; kill -9 $pid; }
    fi
    # opkrun unmounts the OPK once the launcher ends.
    for _ in 1 2 3 4 5; do
        pidof opkrun > /dev/null || break
        sleep 1
    done
    # The menu loop goes on: it starts the menu again
    [ -n "$paused" ] && kill -CONT $paused 2> /dev/null
    [ -n "$spi_before" ] && echo "$spi_before" > $spi_power
    sync
}
trap 'cleanup; exit 1' INT TERM HUP

[ -f "$opk" ] || { note "no $opk"; exit 1; }
[ -n "$game" ] || { note "no game card in /mnt/N-Gage (and no game file given)"; exit 1; }
[ -e "$game" ] || { note "no $game"; exit 1; }
pidof eka2l1_funkey > /dev/null && { note "an emulator is running already"; exit 1; }

{
    echo "=== $(date), $(uname -r), $(grep PRETTY_NAME /etc/os-release 2>/dev/null)"
    grep -E '^(MemTotal|MemFree|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo | tr -s ' ' | tr '\n' ' '
    echo
    cat /proc/swaps
} >> "$out/result.txt"

# FunKey-OS's menu loop (frontend init) starts the menu again whenever it ends: the loop is paused (SIGSTOP) while the
# emulator runs, and goes on at the end (cleanup), starting the menu again. Not /mnt/disable_frontend, which the loop
# checks every 5 s, as before: a run cut short by a power-off left that file on the card, and no menu at the next boot.
# (My other FunKey S projects' device scripts pause the loop so.)
paused=$(pgrep -f "frontend init" | head -n 1)
[ -n "$paused" ] && kill -STOP $paused
quiet=0
for _ in $(seq 1 30); do
    if pidof gmenu2x > /dev/null || pidof retrofe > /dev/null; then
        killall gmenu2x retrofe 2> /dev/null
        quiet=0
    else
        quiet=$((quiet + 1))
        [ $quiet -ge 2 ] && break
    fi
    sleep 1
done
[ $quiet -ge 2 ] || { note "the menu did not stop, no run"; cleanup; exit 1; }
note "menu stopped${paused:+ (its loop paused)}"

if [ "$FK_SPI" = on ] && [ -w $spi_power ]; then
    spi_before=$(cat $spi_power)
    echo on > $spi_power
    note "the display's SPI controller kept powered (was '$spi_before')"
fi

# Memory every 5 s: the system's, and the emulator's own resident set and swap; the CPU clock; the display driver's
# rates a second (pictures sent by DMA, pan calls, the panel's tearing signal).
(
    while :; do
        p=$(pidof eka2l1_funkey)
        mem=$(awk '/^(MemFree|MemAvailable|Cached|SwapFree):/ { printf "%s %d ", $1, $2 / 1024 }' /proc/meminfo)
        zram=$(awk '$1 ~ /zram/ { printf "zram-used %d ", $4 / 1024 }' /proc/swaps)
        emu=""
        [ -n "$p" ] && emu=$(awk '/^(VmRSS|VmSwap):/ { printf "%s %d ", $1, $2 / 1024 }' /proc/$p/status 2> /dev/null)
        clock=$(/opk/cpuclock 2> /dev/null)
        display="sent $(cat $fb/freq_dma_transfer 2> /dev/null) pans $(cat $fb/freq_ioctl_calls 2> /dev/null) te $(cat $fb/freq_te 2> /dev/null)"
        echo "$(since) s: MB: $mem$zram| emulator: $emu| ${clock:+CPU $clock MHz }| display/s: $display"
        # Each emulator thread's context switches so far (voluntary: it slept; the others: it was preempted), its
        # minor page faults, and its CPU time in user space and in the kernel (in 10 ms ticks), from stat's fields
        # 10, 14 and 15 (counted after the name in brackets, which may hold spaces)
        if [ -n "$p" ]; then
            for t in /proc/$p/task/*; do
                f=$(sed 's/^.*) //' $t/stat 2> /dev/null | awk '{ print $8, $12, $13 }')
                awk -v now="$(since)" -v tid="${t##*/}" -v name="$(cat $t/comm 2> /dev/null)" -v f="$f" \
                    '/^voluntary_ctxt_switches/ { v = $2 } /^nonvoluntary_ctxt_switches/ { n = $2 }
                    END { split(f, s, " ");
                        printf "%s s: %s %s voluntary %s nonvoluntary %s minflt %s utime %s stime %s\n",
                            now, tid, name, v, n, s[1], s[2], s[3] }' \
                    $t/status 2> /dev/null >> "$out/threads.txt"
            done
        fi
        sleep 5
    done
) >> "$out/memory.txt" 2>&1 &
samplers="$!"

# The profiles: each fkprof waits for the emulator, skips to its start and profiles for its seconds.
rm -f "$profile_map" "$profile_code"
for profile in $FK_PROFILE; do
    name=${profile%%:*}
    rest=${profile#*:}
    "$here/fkprof" -p eka2l1_funkey -w 60 -s "${rest%%:*}" -d "${rest#*:}" -o "$out/fkprof-$name.txt" \
        > "$out/fkprof-$name.log" 2>&1 &
    samplers="$samplers $!"
done

for t in $dumps; do
    (
        sleep "$t"
        cat /dev/fb0 > "$out/fb-$t.raw" 2> /dev/null
        cat /sys/class/graphics/fb0/pan > "$out/fb-$t.pan" 2> /dev/null
    ) &
    samplers="$samplers $!"
done

# As the menu launches it: FunKey-OS's profile (PATH, SDL settings), HOME, the OPK through opkrun.
(
    . /etc/profile > /dev/null 2>&1
    export HOME=/mnt/FunKey
    export PATH="/usr/local/sbin:$PATH"
    [ -n "$keys" ] && export EKA2L1_KEYS="$keys"
    [ -n "$FK_PROFILE" ] && export EKA2L1_PROFILE_MAP="$profile_map"
    [ -n "$FK_PROFILE" ] && [ "$FK_CODE" = on ] && export EKA2L1_PROFILE_CODE="$profile_code"
    for kv in $FK_ENV; do export "$kv"; done
    opkrun "$opk" "$game"
    echo "$?" > "$out/opkrun-status"
) > "$out/opkrun.txt" 2>&1 &
note "launched"

end=$(awk -v s="$seconds" '{ print $1 + s }' /proc/uptime)
while awk -v e="$end" '{ exit !($1 < e) }' /proc/uptime; do
    sleep 2
    if [ -f "$out/opkrun-status" ]; then
        note "the launcher ended by itself (status $(cat "$out/opkrun-status"))"
        break
    fi
done

note "stopping"
cleanup
note "menu back"
cp /mnt/FunKey/eka2l1/logs/launch.log "$out/" 2> /dev/null
cp /mnt/FunKey/eka2l1/EKA2L1.log "$out/" 2> /dev/null
[ -n "$FK_PROFILE" ] && cp "$profile_map" "$out/" 2> /dev/null
[ -f "$profile_code" ] && mv "$profile_code" "$out/" 2> /dev/null
grep -E '^(MemFree|MemAvailable|SwapFree):' /proc/meminfo | tr -s ' ' | tr '\n' ' ' >> "$out/result.txt"
echo >> "$out/result.txt"
note "done"
