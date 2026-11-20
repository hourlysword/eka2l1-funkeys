# M2: Game A measured, and the console bring-up in the test VM (2026-10-27)

How much memory and CPU Game A needs on the FunKey S, measured before the first console run, and what the
FunKey-specific parts of the port (the launcher, the power-off, the sound mix, the framebuffer) did in a copy of
FunKey-OS. Nothing here ran on a console: the numbers are predictions, with the console runs of M3 to confirm them.

## How it was measured

**Memory, and everything FunKey-OS-specific: the test VM** (`scripts/vm/`, adapted from my other projects). QEMU's
`virt` machine with one Cortex-A7 and 256 MB, Debian 13's armhf kernel, and FunKey-OS's own tools replaced by
stand-ins: `opkrun` mounts the OPK and runs its desktop entry with the game, as the console does; `pid`,
`powerdown`, `notif`, `audio_amp`, `keymap` and `instant_play` behave like FunKey-OS's. A uinput keyboard
(`fakekeys`) presses the buttons at given times; the screen is virtio-gpu's framebuffer at 240×240; the sound goes
to a loopback card that stands for the console's codec, through the console's `/etc/asound.conf`, and is copied to
a sound card QEMU records to a WAV file. A file bound over the device tree's `compatible` makes the frontend take
FunKey-OS's power-off over, as on the console.

The launcher runs in a cgroup whose `memory.max` can be set to the console's free memory, about 46 MB
(`FKVM_CAP=46M`); `memory.current` and its split into anonymous memory and page cache are sampled every 5 s. The VM
has no swap and the cgroup is denied it, so a capped run is stricter than the console, which has 128 MB of swap on
its card: everything the emulator writes has to stay in RAM, and only file pages (the program, the ROM, the game's
files) can be dropped and read back.

What the VM does not tell: its CPU speed (QEMU translates every instruction; its frame rates say nothing about the
console), the console's RGB565 framebuffer driver (fbtft; the VM's is 32-bit), the card's FAT32 and its speed.

**Speed: instructions counted under `qemu-arm`** with the armprof plugin of my other projects
(`scripts/measure/qemu-armprof.sh`). Every ARM instruction the emulator executes is counted, including the code
the 12L1R recompiler generates for the game, and the count is recorded at every frame presented
(`EKA2L1_FRAME_MARKS`, patch 0013); `scripts/measure/frame-cost.py` turns that into instructions per frame.
Instructions convert to console time with my other projects' measurements on this console: about 490 M a second as
measured, with the CPU really at about 780 MHz at the time, and about 1.57 times that (≈770 M a second) at a real
1296 MHz, the clock this port's launcher sets.

## Memory

The launcher's cgroup in the VM, with Game A played from the phone's start-up to the end of character creation;
the first room's figure is an estimate.
MB here are MiB, as the cap: `46M` is 48,234,496 bytes. *Anonymous* memory is what the emulator itself allocates (the
emulated phone's memory, the recompiler's code, the window server's bitmaps); without swap it has to stay in RAM.
*Page cache* is file data: the program, the ROM, the game's files, which the kernel can drop and read back.

| Run | Anonymous | Page cache | Total |
|---|---:|---:|---:|
| Before patch 0009 (code buffer poisoned whole), uncapped, menus | 49–52 MB | 77 MB | 133 MB |
| Uncapped, the phone starting (30 s) | 8 MB | 75 MB | 90 MB |
| Uncapped, intro and menus (5 min) | 24–28 MB | 77 MB | 108–114 MB |
| **Capped at 46M**, intro, menus, character creation (three runs, 19–30 min each) | **26–28 MB** | **14–15 MB** | **43 MB** |
| The first room, estimated (below) | about 34 MB | about 10 MB | 44 MB |

The capped VM runs did not get into the room: the VM draws a frame every half second to a second, and its key
script lost presses in the name grid in ways the faster `qemu-arm` runs no longer did (the room was reached there,
for the speed count, where memory cannot be read). The estimate comes from the host build, whose resident set rises
from 51–52 MB in the menus to 58 MB in the room, 6–7 MB; the same rise on the ARM build puts its anonymous memory
near 34 MB, still inside the 46 MB with less page cache beside it, and the console has swap besides. The launcher's
`stats:` lines will show the real figure on the console.

**It fits.** Under the console's budget the anonymous memory stays at 26–28 MB, the same as uncapped, and the
kernel keeps 14–15 MB of page cache beside it. The cgroup reached its limit about a hundred times in each run and
dropped page cache each time; nothing was killed in 70 minutes of capped runs, and the frame rate stayed what it was
uncapped (1.0–2.4 frames a second in the VM), so the dropped pages were seldom needed again. The emulator's own resident set (`VmRSS`, which counts the
program's mapped pages too) was 41–44 MB, and its swap 0. The console has 128 MB of swap besides, which the VM run
did not have: there the anonymous memory could go partly to swap if a later scene needs more.

The 12L1R code cache is no longer a concern after patch 0009: only the part the recompiler has written is resident,
so the 32 MB buffer stays reserved address space. The plan's fallback, shrinking that buffer, is not needed so far.

## Speed

Instructions per frame presented, from the armprof plugin under `qemu-arm` (the ARM build, the 12L1R recompiler,
`--no-audio`, no framebuffer), and the frame rates they convert to on the console; as first measured, before the
software driver went by rows (patch 0022, below):

| Scene | Frames | Instructions per frame | At 490 M/s | At 770 M/s (1296 MHz) |
|---|---:|---:|---:|---:|
| Intro, story slides and main menu (7 min, no keys) | 3,000 | 44–47 M (45 M on average) | 10.8 fps | 17 fps |
| Main menu, held there with B (100 s) | 684 | 50.6 M | 9.7 fps | 15.2 fps |
| **The first room, the 3D view** (95 s) | 274 | **124.7 M** | **3.9 fps** | **6.2 fps** |
| The first story box over the room | 1,793 | 68.8 M | 7.1 fps | 11.2 fps |

The keyed runs include about 3 M instructions a frame of the test's own screen watching (patch 0020, compared on
every frame), which a console run does not have: the room is nearer 122 M.

Game A caps itself at 20 frames a second: in the room the host build presents 20.0 a second while using 0.69 of
a core, so the cap is the game's, not the host's.

Where the instructions went, from the plugin's profile of the whole keyed run (menus and the story box weigh most in
it): about 60% outside the program's own symbols, which is Game A's code as the 12L1R recompiler emits it plus
the C library; about 32% in the software graphics driver's per-pixel blit (`blend_pixel`, `soft_texture::fetch`,
`write_pixel`, `pixel_visible`, `draw_bitmap`), hundreds of instructions per pixel where a plain copy needs a few;
4% the test's screen watch. The driver is this port's own code (patch 0002), so it was the first thing to speed up.

### The software driver by rows (patch 0022)

A census of the driver's draws (a temporary counter, by configuration) showed every Game A frame, in the menus
and in the room alike, to be three unrotated 1:1 bitmap draws without mask, brush or clip region: the screen buffer
copied (about 41,000 pixels after the scissor), the same blended with RGB times source alpha (the destination not
read; about 41,000), and the frontend's screen onto the swapchain (36,608); plus a rare premultiplied-alpha blend
and small fills. Patch 0022 does the unrotated draw without a clip region by rows: the clipped rectangle once, the
sampled source and mask columns once per draw (by the same float arithmetic as the per-pixel path), opaque runs of
consecutive texels with `memmove`, and the window server's blend formulas in integer code with `blend_pixel`'s
rounding. A clip region, rotation and other blend formulas keep the per-pixel path; fills and readbacks also go by
rows.

The results are pixel for pixel the same: a temporary mode that did every row-based draw, fill and readback both ways
and compared the two found no difference in over 4,000 draws (174 M pixels compared) and 1,800 readbacks on the host
build, and none in 4,000 draws and 1,400 readbacks on the ARM build under `qemu-arm` (where GCC may fuse the float
arithmetic differently), from the intro into the room; the screenshots hash as before.

| Scene | Before | After | At 490 M/s | At 770 M/s (1296 MHz) |
|---|---:|---:|---:|---:|
| Main menu, held with B | 50.6 M | **30.6 M** (−40%) | 9.7 → 16.0 fps | 15.2 → 25.2 fps (the game stops at 20) |
| **The first room, the 3D view** | 124.7 M | **85.6 M** (−31%) | 3.9 → **5.7 fps** | 6.2 → **9.0 fps** |

The room's 85.6 M include about 2.6 M of the test's screen watch, which the console does not run: nearer 83 M, 6 to
9 frames a second. The driver itself is now about 2 M instructions a frame (`blit_unrotated` 0.9 M, readbacks 0.8 M,
blending 0.6 M), from about 39 M in the room before; 84% of the instructions are now Game A's code under 12L1R
and the C library.

**Verdict: the menus will run at the game's own 20 frames a second, the 3D view at about a third to a half of it**,
6 to 9 frames a second at 1296 MHz. That is playable for a turn-paced dungeon walk, if not smooth. What is left is
12L1R's code and Game A's own work, for M4: the console's profile with `fkprof` (from my other projects), a profile-guided
build, Thumb-2, the recompiler's hot spots.

*On the console (M3, [m3-console.md](m3-console.md)) it was 7 and 4 frames a second: the instruction counts held,
the rate did not. The console runs 12L1R's code at about 330 M instructions a second in the room and 225 M in the
menus, not 490–770 M.*

What the count leaves out: the sound (the runs used the null audio driver; the ALSA driver's mixing and resampling
of a 44.1 kHz stereo stream is a few million instructions a second), and the copy of each frame into the console's
RGB565 framebuffer (176×208 pixels, well under a million instructions a frame). And what it cannot tell: the
Cortex-A7's real rate on this code, which depends on its caches and memory. The two rates bracket it: 490 M/s is
the rate measured in my other projects with the CPU at about 780 MHz, a pessimistic floor; about 770 M/s is the same work
at a real 1296 MHz.

The VM's own frame rates (1–2.6 frames a second in the intro and menus) are QEMU's speed, several times slower than
`qemu-arm`'s, and say nothing about the console.

## The console bring-up, in the VM (M3's plumbing)

What the OPK does on a FunKey, and what of it the VM showed working:

| Part | What it does | In the VM |
|---|---|---|
| Launcher (`opk/eka2l1.sh`) | Data in `FunKey/eka2l1`, cards in `/mnt/N-Gage`, its log and the emulator's output in `FunKey/eka2l1/logs/launch.log` (rotated, with a `stats:` line every 30 s); `pid record`, the CPU clock (1296 MHz, `launcher.cfg` `cpu_mhz=`), `audio_amp on`; the exit status turned into a message on the overlay | Runs as `opkrun` starts it; the log, the PID, the messages (`notif`) as expected |
| First start | No device yet: installs it from a `*.rom` in `FunKey/eka2l1`, with a message on the screen; then the game card | A VM with only the firmware dump and the card: the device installed in 8.4 s with the message on the overlay, the card copied, the game's first screen about a minute after the start and its main menu at 3 minutes with no key pressed |
| Game card | A card folder is copied onto E: once (patch 0016: not again at every start); an archive is extracted, not again while unchanged (a marker in `FunKey/eka2l1`) | "Game card already installed: not copied again" on every start after the first |
| Screen | `/dev/fb0`: one page, panned after every frame (patch 0011), as fbtft needs | Every screen drawn; dumps every 10 s |
| Sound | The ALSA driver mixes the game's streams and writes (L+R)/2 to the right channel (patches 0010, 0011) | Plays (music and effects, peaks to 6,849), right channel only, the left silent |
| Buttons | evdev, Linux key codes through EKA2L1's key table as `key` events | The VM's uinput keyboard and the emulator's scripted keys move through the menus and character creation |
| Power-off | SIGUSR1 from FunKey-OS: the guest stopped, the stdio streams flushed, `sync`, `powerdown now`, inside FunKey-OS's 2 s (fkos's watchdog) | The power button 158 s into the intro: taken over in 80 ms (FunKey-OS's own scheduled power-off killed), the guest stopped in 60 ms, finished 304 ms after the signal, `powerdown now` run by the emulator with no file open for writing, 0.7 s after the button; and that in a VM several times slower than the console |

## What the console has to confirm (M3)

*The first console runs answered the speed, the memory and the first start: [m3-console.md](m3-console.md).*

The first console runs were to answer these:

* **The speed.** The launcher logs a `stats:` line every 30 s (frames a second, resident memory, swap): the room's
  frame rate there settles the 490–770 M/s question and with it how far M4 has to go.
* **Lost presses.** Game A misses presses shorter than one of its frames. Under emulation that took
  re-pressing; at the console's 6–9 frames a second in the 3D view a quick press may still be missed there. If so, the
  frontend can hold a short press until the game has drawn a frame.
* **The picture through fbtft and the sound level** on the real speaker, which the VM stands in for.
* **The first start** from the firmware dump (8 s in the VM) and the game card's copy on the console's card.
* **Power-off and the lid** on real hardware, and the Menu button's quit.

## What broke on the way, and the fixes

In the order they were found. The EKA2L1 changes are in `patches/eka2l1`; the launcher, VM and tool fixes are in
this repository.

1. **Powering off took longer than FunKey-OS allows.** FunKey-OS gives a running program 2 s after the power
   button's signal before it powers off by itself; the emulator's full teardown took longer (and a `sync` on WSL
   7.7 s). The power-off path now stops the guest, so no game code writes a file any more, skips the system's
   teardown, flushes every stdio stream (the guest's files are stdio streams), syncs and runs `powerdown now`:
   5 ms to stop on a PC, 0.75 s to the power-off command (patch 0008).
2. **The game's second sound stream could not be opened.** FunKey-OS's ALSA `default` device is a route plugin on
   the codec without dmix. cubeb opens one PCM per stream, and the second one failed ("Error trying to initialize
   cubeb stream!"). A small ALSA driver of our own (patch 0010) opens the device once and mixes every stream
   itself, resampled to 44.1 kHz; on a FunKey it writes (L+R)/2 to the right channel, the speaker's, as my other
   projects do (patch 0011).
3. **32 MB of memory went to poisoning the recompiler's code buffer.** At every code cache flush (one happens at
   start-up) the ARM code block filled its whole 32 MB buffer with breakpoints, which made every page of it
   resident: the emulator's anonymous memory was 51–55 MB in the menus, more than the console has free. It now
   fills only the part it had written (patch 0009).
4. **The console's framebuffer reports memory it does not back.** fbtft announces more memory and a taller virtual
   screen than the frames it holds (FunKey-OS: three frames of memory, two of height; DrUm78's firmware: one and
   three), and touching anything past the first frame is a bus error. The frontend maps a second page only when the
   memory covers it and the driver accepts a pan to it; on a FunKey it uses one page and pans after every frame,
   which makes the driver send each frame once, as in my other projects (patch 0011).
5. **A 4-second run hung for six hours at its end.** With every guest thread waiting, EKA2L1's OS thread sleeps in
   the kernel's scheduler until one is woken. Stopping set the quit flag and joined the thread without waking it,
   so the join never returned; `timeout` could not end the process either, since the frontend turns the first
   SIGTERM into a quit request. Stopping now wakes the scheduler first, as upstream's Qt frontend does (patch
   0012). The power-off and the Menu button stop the same way: on the console, a game sitting idle would have hung
   there until FunKey-OS's watchdog cut the power. That run had ended early for a simple reason, a relative
   `--game` path, which the frontend read after entering its data folder; command-line paths are now relative to
   where the emulator was started (patch 0014).

   A second, rarer hang turned up in repeated stop tests (one run in three): a window server animation timer
   fired right after the frontend aborted the graphics driver, and its redraw read the screen bitmap back with a
   synchronous driver command. The aborted driver never ran it, and the wait in `send_sync_command` did not look
   at `aborted()`; the timing thread waited there holding the kernel lock, and the OS thread waited for the lock.
   The wait now ends on the abort, and the software driver sets its stop flag under the mutex its waiters check
   it under (patch 0017).
6. **The ARM build crashed with `std::bad_alloc` on a data folder made by the PC build.** EKA2L1's stream strings
   stored their length as a `std::size_t`: 8 bytes on a 64-bit PC, 4 on the FunKey. The message server's MTM list,
   written on the PC, was read on ARM with 4-byte lengths, the second "length" came from the text of a path, and a
   string was resized to 825 million characters. The length is now 64 bits on every host, the format 64-bit builds
   already wrote, and a length longer than the rest of the file is refused (patch 0015). This matters beyond the
   tests: an EKA2L1 data folder copied from a PC onto the FunKey would have crashed the same way.
7. **Every start copied the whole game card again**: 23 MB at every launch, onto the console's SD card. The check
   for a card already on E: listed the card's folders with a directory iterator whose `detail` flag was off, and
   EKA2L1 fills in an entry's type only with it on, so every folder was skipped as "not a directory"; and it
   compared paths written with backslashes, where the registered one is joined with `/` on Linux. Both are fixed
   (patch 0016).
8. **`cpuclock` wrote into the VM's boot flash.** The OPK's clock tool sets the V3s's clock registers through
   `/dev/mem`, and on QEMU's `virt` machine that address is flash. It now leaves the clock alone unless the
   register reads as a running V3s PLL.
9. **About one quit in thirty crashed in the teardown** (a segmentation fault, seen on the host build and under
   `qemu-arm`). The system's destruction asked the window server for a last screen redraw, and the frontend's
   redraw callback called `symsys->get_graphics_driver()` while `symsys` was null: `unique_ptr::reset` clears the
   pointer before it destroys the object. The callback now does nothing once the emulator is stopping (patch
   0021). On the console this was the Menu button's quit; the power-off path skips the teardown. As a second
   guard, the game's files are flushed as soon as the guest has stopped, before the teardown (patch 0019).

Driving Game A from a script under emulation took its own fixes, which matter for testing only: Game A
reads keys in a way that misses a press shorter than one of its frames (a few hundred milliseconds under QEMU),
and repeats a held direction or A by itself, while its screens take from seconds to a minute to appear depending
on the load. Scripted keys now follow the game's frames (patch 0018), and a key written `<button>!<seconds>` waits
for a steady screen, is held for one frame, and is pressed again if the screen does not change (patch 0020). The
test VM passes such a script to the emulator (`FKVM_KEYSTO=frontend`) instead of pressing at fixed times.

The sequence that reaches the first room under `qemu-arm` (in the VM: `!30`, and `!600` for the two long ones):

```
20:b:0.5,22:b:0.5,...,120:b:0.5   B every 2 s: skips the intro, and holds the main menu (no idle slides)
124:a!10:0.05                     new game
125:a!10:0.05                     character creation
126:a!10:0.05                     the first choice
127:a!10:0.05                     the second
128:a!10:0.05                     the third
129:up!10:0.05                    the name grid: up from A wraps round to Done (the name stays "None")
130:a!300:0.05                    Done
131:down!10:0.05                  Start Game, which exists only once a character does
132:a!300:0.05                    the first room, after a loading screen
```

The room's first story box did not close with these short presses; closing it from a
script is left for later.
