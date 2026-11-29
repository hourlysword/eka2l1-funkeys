# Building, the frontend and testing

## Building

Builds run on Linux: in WSL as root, with this checkout on Windows (`/mnt/c`) and the upstream tree and builds on
WSL's own filesystem (`~/eka2l1-funkeys-work`; building through `/mnt/c` is many times slower). Needed there:
CMake, Ninja, Python 3, curl, qemu-user, and for the OPK `mksquashfs` (the SDK has one). The FunKey SDK, GCC 14 for
the FunKey and the speed measurement's QEMU are looked for in `EFK_SHARED` (default `~/funkey-shared`, tools shared
with my other FunKey S projects), then in `~/eka2l1-funkeys-work` (`scripts/env.sh`).

```bash
scripts/funkey/get-sdk.sh        # the FunKey SDK, unless a shared copy is found
scripts/funkey/build-gcc.sh      # GCC 14 for the FunKey, unless a shared copy is found (30-60 minutes)
scripts/fetch-upstream.sh        # EKA2L1 at the pinned commit + submodules + our patches, on branch funkey
scripts/build.sh funkey          # -> ~/eka2l1-funkeys-work/build-funkey/bin/eka2l1_funkey, checked by check-elf.sh
scripts/funkey/make-opk.sh       # -> out/EKA2L1.opk and out/EKA2L1.png, for the console's Native games folder
```

A release is built from what is committed: `scripts/funkey/make-release.sh v1.0.0` checks that the `funkey` branch is
the patch series, builds, packages and checks the OPK (its `licenses/`: the licences, where the source is and the
third-party notices, written by `licenses.sh`), and writes `out/eka2l1-funkeys-v1.0.0.zip`. Then the annotated tag and
a draft release on GitHub with `EKA2L1.opk` and `EKA2L1.png`, published once approved.

`scripts/build.sh host` builds the same frontend for the PC (frames to PNG files, no window), with the dyncom
interpreter in place of the recompiler.

### Working on the patches

The upstream checkout's `funkey` branch holds our commits. Edit and commit there, then `scripts/export-patches.sh`
rewrites `patches/eka2l1/`. `scripts/fetch-upstream.sh` on an existing checkout resets that branch to the pinned
commit and re-applies the series.

## The frontend

```
eka2l1_funkey --data DIR --install-rom ROM [--rpkg RPKG]   # once: install the N-Gage device from a ROM dump
eka2l1_funkey --data DIR --list-apps
eka2l1_funkey --data DIR --game card.zip                   # install the game card onto E: and run it
eka2l1_funkey --data DIR --app 0x101F8A2C --frames 600 --screenshot out.png   # a PC run
eka2l1_funkey --data DIR --app <UID3> --seconds 90 --stats 5 --shots 30,60 --screenshot s.png \
    --keys 24:a!10:0.05,26:a!10:0.05                       # scripted keys, timed shots, statistics
```

On the console the OPK's launcher (`opk/eka2l1.sh`) runs it with `--data /mnt/FunKey/eka2l1 --stats 30`.

Scripted keys (`--keys`, or `EKA2L1_KEYS`) are `<seconds>:<button>[!<retry seconds>][:<hold seconds>]`, played in
order. A key with `!` waits for the screen to be steady, is held for one frame, and is pressed again if the screen
does not change: under QEMU or in the VM Game A misses short presses, repeats long ones by itself, and takes from
seconds to a minute to show a screen, so fixed times do not survive. The frames are copied and compared only until
the last `!` key is played, so plain keys after it (`50:left:60`, Left held to turn the view) are measured as play
runs. [m2-measurements.md](m2-measurements.md) has the key sequence from the main menu into the first room.

The Menu button opens the menu (patch 0032, after the menu of my other projects): one item at a time in a light box
over the darkened game. VOLUME and BRIGHTNESS are FunKey-OS's own settings, kept for the next boot; ASPECT RATIO is
the picture mode (original size, zoomed to the screen's height, stretched), saved in `menu.cfg` in the data directory
(`--picture` overrides it); CONTROLS lists each button's N-Gage key; EXIT GAME asks first. Up and Down move, Left and
Right change, A chooses, B goes back, Menu closes. While it is open the game is paused, its clock too (patch 0031),
and the speaker's amplifier is off. Scripted keys drive it like the buttons (`menu`, then `down`, `a`...); its
pictures count as frames for them, but a `!` key does not see them, so use plain keys in the menu.

## Testing

```
# The FunKey test VM: the OPK, a data folder with the device installed, the game card
scripts/vm/make-vm.sh out/EKA2L1.opk sk ~/eka2l1-funkeys-work/run/data rom/game-a
FKVM_CAP=46M FKVM_FBDUMP=10 scripts/vm/run.sh sk "" capped       # the console's memory budget, screen every 10 s
FKVM_KEYSTO=frontend scripts/vm/run.sh sk "30:b:1,240:a!30:0.05" keys    # the emulator presses the keys itself
FKVM_POWEROFF=150 scripts/vm/run.sh sk "" poweroff               # the power button 150 s in
# Speed: ARM instructions per frame under qemu-arm with the armprof plugin
EKA2L1_FRAME_MARKS=1 ARMPROF_OUT=room.prof scripts/measure/qemu-armprof.sh \
    ~/eka2l1-funkeys-work/build-funkey/bin/eka2l1_funkey --data RUN --fbdev none --no-audio --seconds 600 --keys ...
scripts/measure/frame-cost.py room.prof.marks --from 180 --to 275
# A kit for the console: the OPK, your ROM and card where the launcher looks for them
scripts/funkey/make-kit.sh <firmware dump .rom> rom/game-a   # -> out/kit
# On the console, from Windows' Git Bash (the kit copied to its card; its USB network on): 300 s with keys, dumps
scripts/device/run.sh 300 out/device-runs/room "8:b:0.2,...,64:a!10:0.05,..." "60 180"
# The same with profiles of two scenes (fkprof and the symbol tables first: scripts/device/make-tools.sh, in WSL);
# the emulator also writes its map of 12L1R's blocks (EKA2L1_PROFILE_MAP), so the report names the guest code
FK_PROFILE="menu:35:25 room:145:80" scripts/device/run.sh 235 out/device-runs/profile "$keys" "50 220"
# Variables for the emulator go through FK_ENV, e.g. the timer's runs, events and their lateness in the log; every
# device run also writes each emulator thread's context switches, page faults and CPU time to threads.txt
FK_ENV="EKA2L1_TIMING_STATS=1" FK_PROFILE="room:145:80" scripts/device/run.sh 235 out/device-runs/timer "$keys" "220"
scripts/device/threads.py out/device-runs/timer/threads.txt 150 220     # as rates: sleeps, preemptions, faults, CPU
# 12L1R's host code saved too (profile-code.bin, about 8 MB); then, in WSL, the samples by host instruction, how the
# hot blocks end, and the hottest blocks' guest and host code side by side
FK_CODE=on FK_PROFILE="room:145:80" scripts/device/run.sh 235 out/device-runs/code "$keys" "220"
scripts/device/hostcode.py out/device-runs/code/fkprof-room.txt out/device-runs/code/profile-map.txt \
    out/device-runs/code/profile-code.bin --blocks 4 --table 30 --guest <the game's .app>,<the firmware dump>
# The recompiler against the dyncom interpreter on random programs (patch 0049), under qemu-arm
cmake -B ~/eka2l1-funkeys-work/build-funkey -DEKA2L1_BUILD_12L1R_DIFFTEST=ON && \
    cmake --build ~/eka2l1-funkeys-work/build-funkey --target r12l1_difftest
scripts/funkey/qemu-funkey.sh ~/eka2l1-funkeys-work/build-funkey/src/emu/cpu/r12l1_difftest 25000 1   # per suite
```

The device scripts read settings of this computer's from `scripts/local.env` when it exists (not committed): the
device tools' folder as Windows' Git Bash reaches it (`FK_TOOLS`), the console's key (`FK_DEVICE_KEY`). The VM writes
its serial log, screen dumps (PNG) and a recording of the sound under `~/eka2l1-funkeys-work/vm/runs`; `run.sh`
prints the memory samples, the emulator's main log lines and each channel's loudness.
