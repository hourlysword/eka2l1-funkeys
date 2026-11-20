#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# EKA2L1 on the FunKey S: the OPK's launcher.
#
# Everything the emulator keeps is in FunKey/eka2l1 ($HOME/eka2l1 on the console's USB share): the installed N-Gage
# device (data/), the configuration and the logs. logs/launch.log is this launcher's (what it found, the emulator's
# own output, how it ended); EKA2L1.log is the emulator's log. Every 30 s the emulator logs its frame rate, resident
# memory and swap ("stats:" lines), the console's own measurement of what the test VM predicted.
#
# First start: with no device installed yet, the launcher installs one from an N-Gage ROM dump (a file ending in .rom,
# e.g. the ROM of an EKA2L1 device folder) found in FunKey/eka2l1. That takes a minute, once; the ROM file can be
# deleted afterwards.
#
# The game: GMenu2X's file browser gives a file from /mnt/N-Gage: a game card's .app file (inside the card folder, at
# system/apps/<name>/<name>.app), or the card as a .zip or .7z. The card is installed onto the emulated phone's E:
# drive (a folder only the first time; an archive each time) and run. Without a file (RetroFE), the card installed on
# E: runs; if there is none, the first card found in /mnt/N-Gage is installed and run.
#
# As FunKey-OS's own launchers do, the emulator runs with its PID recorded, so that powering off signals it: it then
# stops the game, flushes its files and powers off within FunKey-OS's time budget.

opk="$(cd "$(dirname "$0")" && pwd)"
export HOME="${HOME:-/mnt/FunKey}"
data="$HOME/eka2l1"
cards="/mnt/N-Gage"
logs="$data/logs"
log="$logs/launch.log"
mkdir -p "$logs" "$cards"
[ -f "$log.1" ] && mv -f "$log.1" "$log.2"
[ -f "$log" ] && mv -f "$log" "$log.1"

note() {
    echo "--- $(cut -d' ' -f1 /proc/uptime) s: $*" >> "$log"
}

# A message on the screen for a while, over whatever is shown (FunKey-OS's notif: '^' starts a new line).
tell() {
    command -v notif > /dev/null && notif set "$1" "$2"
}

# The card a file stands for: an .app file inside a card folder gives the folder (what holds system/apps), an
# archive or a folder is the card itself.
card_of() {
    case "$1" in
        *.[aA][pP][pP])
            # .../<card>/system/apps/<name>/<name>.app, whatever the case of system/apps.
            echo "$1" | sed 's#/[sS][yY][sS][tT][eE][mM]/[aA][pP][pP][sS]/[^/]*/[^/]*$##' ;;
        *) echo "$1" ;;
    esac
}

# The first card in /mnt/N-Gage: a folder holding system/apps (any case), or an archive.
first_card() {
    for entry in "$cards"/*; do
        [ -e "$entry" ] || continue
        if [ -d "$entry" ] && ls "$entry" | grep -qix system; then
            echo "$entry"
            return
        fi
        case "$entry" in
            *.[zZ][iI][pP] | *.7[zZ]) echo "$entry"; return ;;
        esac
    done
}

{
    echo "EKA2L1 launcher, uptime $(cut -d' ' -f1 /proc/uptime) s"
    echo "OPK: $opk ($(cat /mnt/last_opk 2>/dev/null)), started by: $(tr '\0' ' ' < "/proc/$PPID/cmdline" 2>/dev/null)"
    echo "arguments: $*"
    uname -a
    echo "--- memory"
    grep -E '^(MemTotal|MemFree|MemAvailable|SwapTotal|SwapFree):' /proc/meminfo
    echo "--- storage"
    df -k /mnt | tail -n 1
    ls -la "$data"
    echo "--- display"
    for f in name virtual_size bits_per_pixel stride; do
        echo "fb0 $f: $(cat "/sys/class/graphics/fb0/$f" 2>/dev/null)"
    done
    echo "--- input"
    grep -E '^(N: Name|H: Handlers)' /proc/bus/input/devices
} >> "$log" 2>&1
cd "$data" || exit 1

# --- The device -----------------------------------------------------------------------------------------------------
if [ ! -f "$data/data/devices.yml" ]; then
    rom="$(ls "$data" | grep -i '\.rom$' | head -n 1)"
    if [ -z "$rom" ]; then
        note "no device installed and no ROM dump (*.rom) in $data"
        tell 10 "No N-Gage device yet:^put your N-Gage ROM dump^(a .rom file) in^FunKey/eka2l1"
        sleep 6
        exit 1
    fi
    note "installing the device from $rom"
    tell 60 "Installing the N-Gage^from $rom...^(once, about a minute)"
    "$opk/eka2l1_funkey" --data "$data" --install-rom "$data/$rom" >> "$log" 2>&1
    status=$?
    command -v notif > /dev/null && notif clear
    if [ $status -ne 0 ] || [ ! -f "$data/data/devices.yml" ]; then
        note "device install failed (status $status)"
        tell 10 "Installing $rom failed^See FunKey/eka2l1/logs"
        sleep 6
        exit 1
    fi
    note "device installed"
fi

# --- The game -------------------------------------------------------------------------------------------------------
game=""
if [ -n "$1" ]; then
    game="$(card_of "$1")"
elif ! ls "$data/data/drives/e/system/apps" > /dev/null 2>&1; then
    game="$(first_card)"
    if [ -z "$game" ]; then
        note "no game given, none installed, none in $cards"
        tell 10 "No game: put an N-Gage^game card folder in^the N-Gage folder"
        sleep 6
        exit 1
    fi
fi
[ -n "$game" ] && note "game card: $game"

# A card given as an archive is extracted onto E: by the emulator, which takes a while: the same archive (path, size,
# date) as the last one installed is not extracted again. (A card folder is not copied again by the emulator itself.)
marker="$data/installed-card"
signature=""
if [ -n "$game" ] && [ -f "$game" ]; then
    signature="$game $(ls -ln "$game" | awk '{print $5, $6, $7, $8}')"
    if [ "$(cat "$marker" 2> /dev/null)" = "$signature" ] && ls "$data/data/drives/e/system/apps" > /dev/null 2>&1; then
        note "$game is the card installed last: not extracted again"
        game=""
        signature=""
    fi
fi

# The CPU clock while the emulator runs: 1296 MHz, the highest the FunKey's kernel lists, at the same voltage as its
# usual 1008 MHz. A line cpu_mhz=1008 in FunKey/eka2l1/launcher.cfg keeps the usual clock (480 to 1296, in steps of
# 48; 0 leaves it alone). The clock is put back when the emulator ends.
mhz="$(sed -n 's/^[[:space:]]*cpu_mhz[[:space:]]*=[[:space:]]*\([0-9][0-9]*\)[[:space:]]*$/\1/p' \
    "$data/launcher.cfg" 2> /dev/null | tail -n 1)"
mhz="${mhz:-1296}"
old_mhz=""
if [ "$mhz" -ne 0 ] && old_mhz="$("$opk/cpuclock" 2>> "$log")"; then
    note "CPU clock $old_mhz MHz, for the emulator: $("$opk/cpuclock" "$mhz" 2>&1)"
fi

# RetroFE switches the amplifier off after each game.
command -v audio_amp > /dev/null && audio_amp on

[ -n "$game" ] && case "$game" in *.[zZ][iI][pP] | *.7[zZ]) tell 20 "Installing the game card...";; esac
note "emulator started"
sync
if [ -n "$game" ]; then
    "$opk/eka2l1_funkey" --data "$data" --stats 30 --game "$game" >> "$log" 2>&1 &
else
    "$opk/eka2l1_funkey" --data "$data" --stats 30 >> "$log" 2>&1 &
fi
emu=$!
command -v pid > /dev/null && pid record "$emu"
wait "$emu"
status=$?
command -v pid > /dev/null && pid erase
[ -n "$old_mhz" ] && "$opk/cpuclock" "$old_mhz" >> "$log" 2>&1
if [ -n "$signature" ] && grep -q "Game card installed" "$log"; then
    echo "$signature" > "$marker"
fi

# Once FunKey-OS is powering off (powerdown now): nothing more, not even the log.
[ -f /run/rebooting ] && exit 0

reason=""
case "$status" in
    0) ;;
    1) reason="ended with an error (see logs/launch.log)" ;;
    126) reason="couldn't be run" ;;
    127) reason="couldn't start: a system library is missing" ;;
    132) reason="crashed (illegal instruction)" ;;
    134) reason="crashed (abort)" ;;
    135) reason="crashed (bus error)" ;;
    137) reason="was killed (out of memory?)" ;;
    138 | 143) ;; # SIGUSR1 (power-off), SIGTERM
    139) reason="crashed (segmentation fault)" ;;
    *) [ "$status" -gt 128 ] && reason="was killed (signal $((status - 128)))" || reason="ended with status $status" ;;
esac
note "emulator ended with status $status${reason:+: $reason}"
if [ -n "$reason" ]; then
    tell 6 "EKA2L1 $reason^See FunKey/eka2l1/logs"
fi
sync
exit "$status"
