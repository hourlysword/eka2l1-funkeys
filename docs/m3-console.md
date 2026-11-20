# M3: Game A on the console (2026-10-28)

The port's first runs on a FunKey S: my console, running a custom build of FunKey-OS (from DrUm78's FunKey OS
1.0.3, with a kernel trimmed for memory and zram swap), driven over its USB
network; then the same runs on a second FunKey with stock FunKey-OS 2.3.0, for comparison. Game A ran from the
phone's first start-up to the first room without a fault, in every run; it fits in memory; it is about half as fast
as M2 predicted, and the profile says why. The two systems made no difference to it.

## How it was run

`scripts/device/run.sh` (adapted from my other projects) pushes `scripts/device/devrun.sh` to the console and starts it
there: GMenu2X stopped (FunKey-OS's menu loop paused, since round 12; `/mnt/disable_frontend` before, which a
power-off during a run would have left on the card), the kit's OPK started through `opkrun` with
FunKey-OS's profile, as the menu starts it; the screen-aware key sequence from M2 (`EKA2L1_KEYS`: B to skip the
intro, then New Game, class, race, the name grid's Done, Start Game); every 5 s the memory, the emulator's
resident set and swap, the CPU clock and the display driver's rates; screen dumps at given times; then SIGTERM, as
the Menu button sends, and the menu put back. The results come back to `out/device-runs/<name>`.

`FK_PROFILE="menu:35:25 room:145:80"` adds a profile of each scene: `fkprof`, from my other FunKey S
projects (`scripts/device/fkprof.c`, here with `-d`, the seconds to profile), samples the whole console 1,000
times a second with a perf software clock: every process, the emulator's threads, kernel functions, the emulator's
addresses. `scripts/device/fkreport.py` names the emulator's functions from the unstripped build and libc's from the
console's own copy (FunKey-OS 2.3.0's `libc.so`, which custom builds keep, is not the SDK's), and counts 12L1R's code cache as one region:
Game A's code as the recompiler emitted it (with the ROM's libraries the game calls). `scripts/device/make-tools.sh`
builds fkprof and the symbol tables.

## What worked

| Part | On the console |
|---|---|
| First start | The device installed from the firmware dump in 7.9 s, the game card copied onto the phone's E:, then the title; the second start skipped both |
| CPU clock | 1008 → 1296 MHz while playing, 1008 again afterwards. Checked with `fkclock`, from my other projects (a chain of dependent adds, one a cycle): 1185 MHz measured at 1296, 907–909 at 1008, the same ratio, so the PLL really runs at 1296 |
| Picture | One fbdev page, panned after every frame (patch 0011): every dump right, from the main menu through the name grid to the first room's 3D view and its story box |
| Keys | evdev from FunKey-OS's `ample` device; all nine screen-aware keys took effect, at the first press but one (the name grid's Up, at the second press in the second run) |
| Stop | SIGTERM: the emulator ended with status 0 within a second, the clock put back, GMenu2X back |
| Logs | `FunKey/eka2l1/logs/launch.log` with a `stats:` line every 30 s, `FunKey/eka2l1/EKA2L1.log` |

Still to check by hand: the sound from the speaker (the ALSA driver opened and played; nobody
listened), the power button and the lid, real presses.

## Memory

From the 5-second samples, in MB (MemTotal on the custom build: 59,124 kB):

| Scene | Emulator resident | Emulator swap | MemAvailable | Page cache | zram used |
|---|---:|---:|---:|---:|---:|
| Intro, menus, character creation | 32–33 | 0 | 13–17 | 9–11 | 1–2 |
| The first room | 35–36 | 1–2 | 8–9 | 5–7 | 2–4 |

**It fits**, as M2 estimated (34 MB of the emulator's own memory in the room): the room leaves 8–9 MB available, the
little that is swapped goes to zram, and paging is negligible (78–94 major faults in 25–80 s of profile, 160–180
pages swapped in). GMenu2X hands the console to `opkrun` and ends. RetroFE stays resident beside the game: since
round 12 it lists the emulator in Native games (`EKA2L1.opk` with its picture `EKA2L1.png`; RetroFE names entries by
file name and gives an OPK no file, so the game installed last starts). Tried on the console: RetroFE held 12 MB in its
menus and 5 MB once the game ran, and at the game's main menu 22.7 MB were available, as in the scripted runs (21–22
MB), which stop the menu; EXIT GAME went back to RetroFE.

## Speed

Frames presented a second, from the `stats:` lines (30 s each), against M2's prediction from the instructions counted
under `qemu-arm`:

| Scene | Instructions a frame (M2) | Predicted, 490–770 M/s | On the console |
|---|---:|---:|---:|
| Intro and main menu | 30.6 M | 16–25 (the game stops at 20) | **6.9–7.6** |
| The first room, 3D view | 83 M (85.6 M less the test's screen watch) | 5.7–9.0 | **3.9–4.0** (3.6–3.7 profiled) |
| The story box over the room | | | 5.0 |

The profiles, 25 s of the main menu and 80 s of the room's 3D view:

| Share of the console | Main menu | First room |
|---|---:|---:|
| The emulator | 87.6% | 90.5% |
| Idle | 6.3% | 3.0% |
| Everything else (fkgpiod, the display's `spi0`, fkprof, ssh) | 6.1% | 6.5% |

| Share of the emulator's time | Main menu | First room |
|---|---:|---:|
| 12L1R's code: Game A's own, recompiled | 69.8% | 82.3% |
| The emulator's own code | 14.7% | 7.3% |
| The kernel, for the emulator | 9.3% | 6.9% |
| libc (mostly `memcpy`) | 5.1% | 2.3% |
| libasound | 1.1% | 1.1% |

By thread, of the emulator's time (main menu / room): the guest CPU's thread 81% / 88%, the timing thread 6.7% /
4.2% (two thirds of it in the kernel), the graphics thread 6.6% / 3.4%, the ALSA mixer 2.5% / 2.6%, the main thread
3.0% / 1.7%.

**The console is busy, and with Game A's own code.** Nothing waits: not on the display, not on timers (EKA2L1's
timers run on real time and the scheduler idles the core when no guest thread is ready, so 3–6% idle means the game
has work), not on memory. What M2 got wrong is the rate: the console runs the recompiled code at about 330 M ARM
instructions a second in the room (3.9–4.0 frames of 83 M) and about 225 M in the menus (7.3 of 30.6 M), where M2
took 490–770 M from my other projects' measurements. On the CPU time the emulator gets, that is about 0.28 instructions
a cycle in the room and 0.2 in the menus. The count still describes the work: the profile splits the time much as
the count split the instructions (84% recompiled code and libc in the room). But each instruction of 12L1R's code
costs this Cortex-A7 about twice the cycles PPSSPP's did. Why, the count can't say: cache and TLB misses and
dependent loads don't show as instructions. Every guest memory access goes through 12L1R's software TLB, for a
start. The menus' lower rate goes with more of the emulator's own work and the kernel's (context switches between
the guest, graphics and timing threads).

The display costs about 1%. The FunKey's `fbtft` driver (`fb_st7789v`) rotates each panned picture by 270° in the
kernel (`fbtft_rotate_270cw_soft`, 0.2–0.5%) and sends it by DMA at the panel's tearing signal, 59 times a second. A
program that pans fewer than 9 times a second has its last picture sent again at every signal after 1/9 s
(`MIN_FPS_WITHOUT_APPLICATIVE_TEARING`, the custom build's `fbtft-core.c`): 4–8 pans a second here, 19–45 sends. The
re-sends are DMA only (the `spi0` thread 0.4–0.7%). `/sys/class/graphics/fb0/freq_dma_transfer`, `freq_ioctl_calls`
and `freq_te` show the rates; `devrun.sh` logs them. Another display change from my other projects, keeping the SPI controller
powered (`power/control` = `on`; `FK_SPI=on` here), has little to save at these rates and was not measured.

Smaller things the profile shows, for M4: the kernel zeroing fresh pages and taking page faults for the emulator
(about 2–3% of it in the menus: `__memzero`, `do_page_fault`), probably buffers allocated and freed every frame (musl
maps large blocks from the kernel and gives them back on free), the
timing thread's 4–7%, 12L1R's block lookup (`lookup_block`, 0.6–1.6%: returns and indirect branches that are not
linked), the test's own screen watch (0.8–1.7%, keyed runs only). The guest CPU's thread has no name: "Symbian OS
thread" is 17 characters, and Linux takes 15.

**What it means.** The menus play at about 7 frames a second, the 3D view at about 4: a turn-paced dungeon walk at 4
frames a second is slow but not stuck. The game's own code under the recompiler is 82% of the room, so M4's speed
work is there. The guest-level profile that followed ([m4-guest-profile.md](m4-guest-profile.md)) names it:
Game A's own texture loops, not the ROM, and 12L1R's code for guest memory accesses as the thing to improve;
six changes to that code (patches 0024–0029) took the room to 7.9 frames a second and the menus to about 10.

## The custom build against stock FunKey-OS

The same kit and the same runs on my second FunKey, on stock FunKey-OS 2.3.0 (DrUm78's, kernel built
2025-04-18), copied over its USB network in 32 s. Its card is a different one (237 GB, FAT32).

| | The custom build | FunKey-OS 2.3.0 |
|---|---:|---:|
| MemTotal | 59,124 kB | 57,196 kB |
| MemAvailable at idle, GMenu2X running | 41.8 MB | 40.5–40.9 MB |
| Swap | zram 48 MB (lz4, first) + the card's 128 MB | the card's 128 MB |
| `fkclock` at idle, 1008 / 1296 MHz set | 907–909 / 1185 | 901–908 / 1182 |
| Interrupts a second at idle: timer, I2C, display | about 1,000, 760, 59 | 1,043, 760, 58 |
| Device install from the firmware dump, first start | 7.9 s | 11.0 s |
| Intro, menus, character creation | 6.9–7.6 fps | 6.8–7.7 fps |
| The first room's 3D view | 3.9–4.0 fps | 4.0–4.1 fps |
| The room: emulator resident, swapped | 35–36 MB, 1–2 MB (zram) | 35–36 MB, 1 MB (card) |
| The room: MemAvailable, page cache | 8–9 MB, 5–7 MB | 9 MB, 5–6 MB |
| Profile, main menu: the emulator, idle, 12L1R's code (of the emulator) | 87.6%, 6.3%, 69.8% | 88.4%, 5.4%, 70.8% |
| Profile, the room: the emulator, idle, 12L1R's code (of the emulator) | 90.5%, 3.0%, 82.3% | 90.2%, 3.1%, 81.8% |
| Paging in the room's 80 s profile: read from the card, swapped out | 206 KB, 181 pages | 1,586 KB, 363 pages |

**For this port the two are the same.** The frame rates match to a tenth, the clock and the interrupt load match
(so the 907–909 MHz `fkclock` reads at 1008 are the console's, not the build's: an earlier 954–958 came
from another setup), and under the room's memory pressure both settle at about 9 MB available: the custom build's extra
1.3 MB at idle shows up as about 1 MB more page cache, and the 1 MB the emulator swaps goes to zram instead of the
card. The profiles split the time the same way to within a point. The stock console pages a little more (eight
times the reads from the card in the room, 20 KB a second), too little to show in the frame rate. The slower first
install on the stock console is most likely its card (writing a few thousand files into the phone's folders on a
237 GB FAT32 card), not the system.

What the custom build changes that matters here: nothing the port uses is gone (perf events and kernel symbols for fkprof,
`/dev/mem` for the clock, fbtft, ALSA, evdev, gzip squashfs for the OPK), and its headroom would matter for a
bigger game or a later scene that needs more memory than Game A's first room; the speed is the recompiler's.

## The in-game menu

The menu (patches 0030–0032) driven by scripted keys on the console with the custom build, with screen dumps:

| | On the console |
|---|---|
| Over the main menu | Opened over the game darkened, exactly as on the PC (the background checked pixel for pixel there); the frame rate behind it drops to the menu's own pictures (3.7–4.2 a second: one every 0.3 s and one per key), so the game is paused |
| VOLUME, BRIGHTNESS | `volume set 60` then 50 and `brightness set 60` then 50 through FunKey-OS's tools; both read 50 again afterwards (`fw_printenv`) |
| CONTROLS, EXIT GAME | The CONTROLS page and back, "Are you sure ?" and B taking it back |
| Closing | The game's picture back at once and the game going on from where it was (on the PC build the intro's timed slides went on with the slide they had left after 28 s in the menu: the guest's clock stood still) |
| Over the 3D room | The same, and the room back on closing |
| EXIT GAME | Back to the launcher less than a second after the second A (status 0); with the game paused there is nothing left to stop |
| ASPECT RATIO | ZOOMED (176×208 to 203×240) and STRETCHED drawn right; the main menu at 11.0 frames a second zoomed against 10.2 at the original size: the phone's screen stays at its size and only the final copy to the screen scales, by the software driver's row blit |
| Stops while open | (host build) SIGTERM and the power-off signal end the emulator 0.2 s after the signal with the menu open; the guest stopped in 2 ms for the power-off |

The first EXIT GAME logged "Corrupted graphics command list! Emulation halt.": the software driver's abort woke its
thread before setting its stop flag, which only an idle driver (a paused game) shows. Patch 0030 sets the flag
first.

## Runs

| Run | What |
|---|---|
| `out/device-runs/first` | 440 s: first start (device and card installed), menus, character creation, the room's 3D view and story box; dumps every minute |
| `out/device-runs/profile1` | 235 s: second start, the same keys; fkprof on the main menu (35–60 s) and the room's 3D view (145–225 s) |
| `out/device-runs/drumos-first` | The stock FunKey-OS console, 300 s: first start, the same keys into the room |
| `out/device-runs/drumos-profile` | The stock FunKey-OS console: the `profile1` run again |
| `out/device-runs/menu1` | 125 s: the in-game menu over the main menu, every item, opened twice |
| `out/device-runs/menu2` | 240 s: into the room, the menu there, then EXIT GAME |
| `out/device-runs/menu3` | 155 s: ASPECT RATIO through ZOOMED, STRETCHED and back to ORIGINAL in the main menu |
| `out/device-runs/outdoor-base` | 150 s: a saved game loaded (a village street), fkprof on the street (70–130 s); the build before patches 0033–0034 |
| `out/device-runs/outdoor-stack1`, `outdoor-ldm1`, `outdoor-final` | The same with patch 0033, with 0033–0034, and the final build |
| `out/device-runs/outdoor-prof2` | The street profiled again with the symbol table refreshed (the function names right), and the threads' context switches |
| `out/device-runs/r2-base`, `r2-all`, `r2-delay`, `r2-nor9` | The street from a later save with the timer statistics: before patches 0035–0037, with them, without the clock-read change, without R9 |
| `out/device-runs/r2-room` | The M3 key sequence into the room with both profiles, with patches 0035–0037 |
| `out/device-runs/r3-base`, `r3-all`, `r3-thread` | The street from that save with the timer statistics and the threads' page faults and CPU time: before patches 0038–0040, with them, with them but the timing thread kept |
| `out/device-runs/r3-room` | The M3 key sequence into the room with both profiles and the timer statistics, with patches 0038–0040 |
| `out/device-runs/r4-base`, `r4-pacing`, `r4-picture`, `r4-all2`, `r4-all3` | The street from that save: before patches 0041–0044, with the frame pacing change alone (`EKA2L1_PICTURE_PASS=two`), with the one-pass picture alone (`EKA2L1_FRAME_PACING=boundary`), with both, twice. In `r4-all` the scripted keys went to another menu item (a missed press, pressed again): story screens, not the street |
| `out/device-runs/r4-room` | The M3 key sequence into the room with both profiles and the timer statistics, with patches 0041–0044 |
| `out/device-runs/r5-trace`, `r5-trace2` | The street with a temporary trace of the software driver's commands (in no patch) for 4 and 600 frames, before patches 0045–0047: the store's merge once a second |
| `out/device-runs/r6-trace-still`, `r6-trace-turn` | The same trace with patch 0045: the street standing (600 frames) and turning (Left held from 50 s, 100 frames) |
| `out/device-runs/r6-base-still`, `r6-still3` | The street standing without the profiler: before patches 0045–0047, with 0045–0046 |
| `out/device-runs/r6-still`, `r6-still2` | The street standing with the profiler, with 0045–0046 (`r4-all2`, `r4-all3` before them) |
| `out/device-runs/r6-base-turn`, `r6-turn2`, `r6-turn3` | The street turning without the profiler: before patches 0045–0047, with 0045–0046, with 0045–0047 |
| `out/device-runs/r6-base-turn-prof`, `r6-turn`, `r6-turn3-prof` | The same three with the profiler (the base's names from its own symbol table) |
| `out/device-runs/r6-room` | The M3 key sequence into the room with both profiles, with patches 0045–0046 |
| `out/device-runs/r7-diag` | The street standing (50–80 s) and turning (Left held from 85 s), profiled with 12L1R's host code saved (`FK_CODE=on`), before patches 0048–0053: what the recompiled code spends its time on, by host instruction (`scripts/device/hostcode.py`) |
| `out/device-runs/r7-base-turn`, `r7a-still`, `r7a-turn` | The street turning without the profiler before patches 0048–0053 (round 6's OPK), then standing and turning with 0048–0052 |
| `out/device-runs/r7a-turn-ONE_CONDITION`, `r7a-turn-FULL_ENTRY`, `r7a-turn-FLAGS_SCAN` | The street turning with 0048–0052, each of 0050, 0051 and 0052 switched off in turn |
| `out/device-runs/r7a-turn-prof`, `r7a-room` | With 0048–0052: turning profiled with the host code saved; the M3 key sequence into the room with both profiles |
| `out/device-runs/r7b-*` | A build with loops of one block keeping their registers (tried, dropped): standing, turning, turning with it off and with 4 and 8 registers kept, turning profiled with the host code, the room |
| `out/device-runs/r7c-r7a-turn`, `r7c-still`, `r7c-turn`, `r7c-turn2` | The street turning with 0048–0052 again, then standing and turning twice with 0048–0053, without the profiler |
| `out/device-runs/r7c-turn-prof`, `r7c-room` | With 0048–0053: turning profiled with the host code saved; the M3 key sequence into the room with both profiles |
| `out/device-runs/r8a-r7c-turn`, `r8a-still`, `r8a-turn`, `r8a-turn2` | The street turning with round 7's OPK (the session's baseline), then standing and turning twice with 0054–0056, without the profiler |
| `out/device-runs/r8a-turn-off`, `r8a-turn-nowo`, `r8a-turn-lru`, `r8a-turn-noacc` | The street turning with 0054–0056 all switched off, then with each of them off in turn (`EKA2L1_12L1R_WRITE_ONLY=0`, `EKA2L1_12L1R_SPILL=lru`, `EKA2L1_12L1R_ACCESS_REGS=0`) |
| `out/device-runs/r8a-turn-prof`, `r8a-room` | With 0054–0056: turning profiled with the host code saved; the M3 key sequence into the room with both profiles |
| `out/device-runs/r8c-still`, `r8c-turn`, `r8c-turn2`, `r8c-turn-flags`, `r8c-turn-off` | With 0054–0057, without the profiler: standing, turning twice, turning without 0057 (`EKA2L1_12L1R_EXIT_FLAGS=0`) and with all four switched off (round 7's code) |
| `out/device-runs/r8c-turn-prof`, `r8c-room` | With 0054–0057: turning profiled with the host code saved; the M3 key sequence into the room with both profiles |
| `out/device-runs/r9-base-turn`, `r9-still`, `r9-turn`, `r9-turn2` | The street turning with round 8's OPK (the session's baseline), then standing and turning twice with 0058–0059, the second with the TLB's counts (`EKA2L1_12L1R_TLB_STATS=1`), without the profiler |
| `out/device-runs/r9-turn-noaddr`, `r9-turn-prof` | With 0058–0059: turning with 0059 switched off (`EKA2L1_12L1R_ACCESS_ADDR=0`), which doesn't count (another program, started from the menu, ran alongside it for 70 s and set the clock back to 1008 MHz); turning profiled with the host code saved |
| `out/device-runs/r9-room` | With 0058–0059: the M3 key sequence into the room with both profiles, run after the console had been played on |
| `out/device-runs/r10-base-turn-prof`, `r10-still`, `r10-turn-prof`, `r10-turn-prof-nofault` | The street turning profiled with round 9's OPK (the session's baseline); then with 0060: standing without the profiler, turning profiled with the host code saved, turning profiled with 0060 switched off (`EKA2L1_12L1R_FAULT_TLB=0`) |
| `out/device-runs/r10-turn`, `r10-room` | With 0060: turning without the profiler with the TLB's counts (`EKA2L1_12L1R_TLB_STATS=1`, faults included); the M3 key sequence into the room with both profiles |
| `out/device-runs/r11-base-turn-prof`, `r11-base-room`, `r11-base-still` | Round 10's OPK in round 11's session (the save had moved on: another spot outdoors): turning profiled, the room with both profiles, standing |
| `out/device-runs/r11-still`, `r11-turn-prof`, `r11-turn`, `r11-room` | With 0061–0064: standing, turning profiled with the host code saved, turning without the profiler with the TLB's and the dispatcher's counts, the room with both profiles |
| `out/device-runs/r12-base-still`, `r12-base-turn-prof`, `r12-base-room` | Round 11's emulator in the renamed OPK (`/mnt/Native games/EKA2L1.opk`), round 12's session: standing, turning profiled, the room with both profiles; the menu loop paused during runs from here on |
| `out/device-runs/r12-still`, `r12-turn-prof`, `r12-turn`, `r12-room`, `r12-off-room` | With 0065–0069: standing, turning profiled with the host code saved, turning with the TLB's and the dispatcher's counts, the room with both profiles and the host code saved (2% slower: the stack runs of 0070), the room with 0067–0069 switched off |
| `out/device-runs/r12c-room`, `r12c-off-room` | With 0065–0070 (the final OPK): the room with both profiles and the host code saved, then with 0067–0069 switched off |
| `out/device-runs/step8`, `step8-base` | 235 s: the M3 key sequence into the room with both profiles, with patches 0033–0034 and before them, in the stretched picture mode |
