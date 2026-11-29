# Porting plan

## Goal

Run EKA2L1, the Symbian OS / N-Gage emulator, on the FunKey S well enough to play
a 3D N-Gage game (Game A in these docs) with sound, at the game's own
pace, from the console's launcher. Other N-Gage 1 and S60v1/v2 keypad games that
draw in 2D should follow for free; anything that needs OpenGL ES or a touch screen
is out of scope ([feasibility.md](feasibility.md)).

## Architecture

```
        FunKey launcher (GMenu2X / RetroFE + opkrun, OPK mounted at /opk)
                                   |
                                   v  opk/eka2l1.sh (CPU clock, logs, PID for the power-off)
 +---------------------------------------------------------------------------+
 | eka2l1_funkey  (src/emu/funkey in the patched upstream tree)              |
 |  - creates config, system, device (N-Gage ROM), mounts C:/D:/E:           |
 |  - picks the game (game card on E:) and launches it by UID               |
 |  - screen redraw callback -> draw the screen bitmap -> present            |
 |  - buttons from /dev/input (the console's virtual keyboard) ->            |
 |    key_raw events -> window server, through a per-game key table         |
 |  - FunKey-OS plumbing: power-off takeover + watchdog, crash handler,      |
 |    overlay messages, log with speed/memory, 1296 MHz while playing        |
 +---------------------+-----------------------------+-----------------------+
                       |                             |
                       v                             v
 +----------------------------------+   +---------------------------------+
 | software graphics driver         |   | audio driver                    |
 | drivers/graphics/backend/soft    |   | cubeb (ALSA, libasound loaded   |
 | CPU bitmaps, blits, fills, text  |   | at run time) or a small ALSA    |
 | glyphs, clipping; presents the   |   | output of our own; (L+R)/2 to   |
 | 240x240 RGB565 frame to /dev/fb0 |   | the right channel (the speaker) |
 +----------------------------------+   +---------------------------------+
                       ^
                       | command lists (graphics_command_builder)
 +---------------------------------------------------------------------------+
 | EKA2L1 core (unchanged): kernel, memory models, services (window server,  |
 | font/bitmap server, file server, ...), HLE libraries, loader, package     |
 | manager, dispatcher. CPU: 12L1R (ARM-to-ARM recompiler) on this host,    |
 | dyncom interpreter as the fallback.                                       |
 +---------------------------------------------------------------------------+
   Every binary links libfkm.a (correct maths functions, scripts/funkey/build-libm.sh).
```

## Decisions

* **Upstream pinned to a commit, changes as a patch series.** EKA2L1 has no
  release tags to pin (its `continous` tag moves), so `scripts/env.sh` names a
  commit. Our changes are commits on a `funkey` branch of the checkout in
  `$EFK_WORK/EKA2L1`, exported with `scripts/export-patches.sh` into
  `patches/eka2l1/` and re-applied by `scripts/fetch-upstream.sh` (the workflow of
  my other projects). New code lives in the upstream tree too (the software driver under
  `src/emu/drivers/.../backend/soft/`, the frontend under `src/emu/funkey/`), so a
  patch is a normal commit and the series can be offered upstream later.
* **One build option, `EKA2L1_FUNKEY`.** It turns off everything that needs a
  window system or a GPU (the Qt frontend, X11/Wayland/EGL contexts, the OpenGL
  backend, SDL2 game controllers, the Qt camera and TLS trust), FFmpeg, LuaJIT,
  tools and tests, and adds the software driver and our frontend. Everything else
  is upstream's code path for a non-Android, non-iOS Linux host.
* **GCC 14 for `arm-linux-musleabihf` with the FunKey SDK's sysroot**, the
  toolchain of my other projects (shared through `EFK_SHARED`, which
  `scripts/env.sh` reuses). EKA2L1 is C++20 and asks for
  GCC 10.1 or newer; the SDK's GCC 10.2 would be at the edge. The C++ runtime is
  linked statically (the console's is GCC 10's). Only `libc.so` (musl) is needed
  from the console, plus `libasound.so.2` loaded at run time for sound;
  `scripts/funkey/check-elf.sh` enforces it.
* **ARM mode, not Thumb-2, to begin with.** 12L1R emits ARM code and calls C
  helpers from it; until those calls are checked for interworking, everything is
  ARM code. A lesson from my other projects (`BLInRange` refusing Thumb callees) says how
  to switch later for smaller code.
* **A 2D software driver, nothing more.** It implements the immediate-mode
  commands and `present`; GLES/VG commands log once and are ignored. Pixel format
  inside: 32-bit RGBA like the rest of EKA2L1's bitmap handling (the font atlas,
  `read_bitmap` callers and the screen buffer sync assume it); the final frame is
  converted to RGB565 for the display. Scaling 176×208 to the 240×240 screen:
  centred 1:1, or nearest/bilinear to 203×240 (fit height), chosen in the menu as
  my other projects do with aspect modes.
* **The frontend is modelled on the Android native frontend**
  (`src/emu/android/app/src/main/cpp`, 1,900 lines): the same stage-one/stage-two
  start, the same screen redraw callback and `present`, the same `key_raw` input
  path through `window_server::queue_input_from_driver`. The FunKey-OS parts
  (power-off, watchdog, CPU clock, overlay, logs, ALSA details) come from my
  other FunKey S projects, which were written for this console.
* **Data lives in `FunKey/eka2l1` on the console's share** (`$HOME/eka2l1`,
  `HOME=/mnt/FunKey` under the launchers): EKA2L1's `data/` folder with the
  installed device (ROM + drives), the game card on E:, `config.yml`, our
  `funkey.yml` (key tables, picture mode, clock) and `logs/`.
* **GPL-3.0-or-later**, EKA2L1's licence, for everything here.

### Taken from my other FunKey S projects

| Finding (on the console) | Here |
|---|---|
| FunKey-OS's libc maths functions are wrong (built with `-Ofast`) | `libfkm.a` linked whole into the binary; the build fails if a maths symbol is still imported from libc |
| Power-off gives 0.1 s to react, the lid 3 s before power is cut | signal thread at real-time priority, `powerdown schedule` killed at once, clean exit with files synced, watchdog |
| 1296 MHz at 1008's voltage, about 30% more speed (with the PLL-factor fix) | set while a game runs, restored at exit and on power-off |
| Speaker on the right channel only; ALSA's default device adds L+R, which clips | write (L+R)/2 to the right channel |
| The amplifier is switched off after each game by RetroFE | `audio_amp on` at start |
| Nobody sees stderr on the console | log file with rotation, a speed/memory line every few seconds, launcher log |
| `struct input_event` is 16 bytes on the console, 24 in the SDK's headers | `cmake/funkey-include/linux/input.h` |
| musl's `posix_memalign` crashes instead of failing without memory | keep allocations well inside the 46 MB; the VM's memory cap finds the edge first |
| Only `libc.so` is sure to exist on every firmware | static linking of everything else, checked |

## Milestones

### M0: ground work

- [x] Read of EKA2L1's source: CPU backends, driver interface, frontends, memory
      models, dependencies ([feasibility.md](feasibility.md))
- [x] Repository: `scripts/env.sh` (work tree in WSL, toolchain reuse),
      `fetch-upstream.sh` (pinned commit, the submodules a FunKey build needs,
      patch series), `export-patches.sh`, `build.sh`, `cmake/funkey.cmake`,
      `scripts/funkey/` (SDK, GCC 14, libfkm, ELF checks, OPK), `opk/`
- [x] Patch 0001: `EKA2L1_FUNKEY` build option, headless (no Qt, X11, GL, SDL2,
      FFmpeg, LuaJIT), null TLS trust, FFmpeg-only libraries made conditional
- [x] Patch 0002: a software graphics driver: the immediate-mode commands
      (bitmaps, blits with masks/brush/rotation, fills, lines, polygons, pen
      styles, clipping, blending, colour mask, state backup, present) in plain
      C++, nearest sampling; GLES/VG commands ignored. Compiles; nothing has
      drawn through it yet (M1 tests it against upstream's GL output)
- [x] Patch 0003: `src/emu/funkey`, a frontend that boots the system, launches
      an app or installs and launches a game card, presents to `/dev/fb0` or
      captures to PNG, reads the console's keys from `/dev/input`, installs the
      FunKey's default key table, logs speed and memory. Power-off plumbing,
      menu and overlay are for M3
- [x] Patch 0004: a one-line upstream fix (`PAGE_SIZE` in a 12L1R test, a
      macro musl does not define)
- [x] **The whole tree cross-compiles for the FunKey with GCC 14/musl**
      (2026-10-26): every third-party library and EKA2L1 module built at the
      first attempt but for that test; the binary links against `libc.so`
      alone (12.4 MB of text unstripped at -O3), `check-elf.sh` passes, and
      the OPK packs (6.1 MB: binary, patch DLLs, resources, compat tables,
      launcher, clock tool, icon). Under `qemu-arm` with the SDK's sysroot it
      starts, writes `config.yml` and the FunKey key table, lists devices,
      and without a device refuses stage two with a clear message and exit
      code 1
- [x] On a 32-bit ARM host EKA2L1 hard-selects 12L1R (`system_impl`
      constructor), whatever `config.yml`'s `cpu:` says: no frontend work
      needed for the recompiler
- [x] A host (x86-64 Linux) build of the same frontend for development
      (`scripts/build.sh host`, the dyncom interpreter in place of a JIT):
      builds and starts the same way (2026-10-26)

### M1: a picture (done on the PC build, 2026-10-26: [m1-first-picture.md](m1-first-picture.md))

- [x] The software driver: bitmaps, update/read, blits with masks and brush,
      fills, lines, polygons, pen styles, clipping, blend formulas the window
      server uses, the font atlas path (text), `present` to a buffer. Drew
      Game A's title, menus, text pages and the 3D view with no artefact seen
- [x] Present to a PNG on a PC (`--screenshot`, `--shots`); `/dev/fb0` output is
      written (RGB565 or 32-bit, panning when the device allows) but untested
      until the console
- [x] An N-Gage device installed from a ROM dump (`--install-rom`, the
      only path that survives EKA2L1's rescan on Linux); Game A's game card
      installed and launched (`--game`), to the 3D view, on the host build
- [x] Buttons: FunKey keys to Symbian scan codes as `key` events through the
      configuration's table; the default table after Game A's own tutorial
      (A 5, X 3, Y 0, L 7, B and Start the soft keys). A held-button layer and
      per-game tables: later
- [x] Scripted presses and timed screenshots (`--keys`, `--shots`) for PC and
      QEMU runs
- [ ] Compared with upstream's Qt build on the same ROM: not done (no Qt build
      at hand); the screenshots were judged by eye

### M2: Game A under emulation, measured (2026-10-27: [m2-measurements.md](m2-measurements.md))

- [x] The game card installed (`install_ngage_game_card`) and the game launched
      by UID from the frontend; title and first scene on screen (host build)
- [x] The same with the ARM build under `qemu-arm` (the 12L1R recompiler):
      copyright, menu and story slides drawn as on the PC, four minutes without
      a fault (2026-10-27). Two fixes on the way: a GCC trap in the recompiler's
      decode table (patch 0006) and a null audio driver for runs without a sound
      device (patch 0007). QEMU's frame rate and memory say nothing about the
      console
- [x] Memory: the OPK in a test VM adapted from my other projects (`scripts/vm/`)
      under a cgroup cap at the console's 46 MB, no swap: 26–28 MB of anonymous
      memory and 14–15 MB of page cache through the intro, menus and character
      creation (70 minutes over three runs), nothing killed, no slowdown; about
      34 MB estimated in the first room (from the host build's rise), still
      inside. The code cache was not cut: poisoning only the part written
      (patch 0009) took the anonymous memory from 51–55 MB to that
- [x] Speed: instructions per frame under `qemu-arm` with the `armprof`
      plugin of my other projects (`scripts/measure/`): 45–51 M in the intro and menus,
      125 M in the first room's 3D view, against the console's 490 M (measured,
      CPU at 780 MHz) to 770 M (1296 MHz) instructions a second: menus at 10–15
      frames a second, the room at 4–6, where Game A caps itself at 20. A
      third of the cost was the software driver's per-pixel blit; done by rows
      (patch 0022) the menus cost 31 M and the room 86 M: menus at the game's
      20, the room at 6–9
- [x] Sound through an ALSA driver of our own in the VM (cubeb could not open a
      second stream on FunKey-OS's device): plays, right channel only

### M3: on the console

- [x] OPK, launcher script (first start: the device installed from a ROM dump
      in `FunKey/eka2l1`; cards from `/mnt/N-Gage`; logs in
      `FunKey/eka2l1/logs`; clock, `pid record`, `audio_amp`), desktop entry,
      icon; checked in the VM, with the first start from a ROM alone
- [x] The console test kit (`scripts/funkey/make-kit.sh`)
- [x] Power-off takeover in the VM: guest stopped in 60 ms, `powerdown now`
      0.7 s after the button, inside FunKey-OS's 2 s; the stop paths fixed on
      the way (patches 0012, 0017, 0019, 0021)
- [x] First runs on the FunKey (2026-10-28, my console on a custom FunKey-OS build,
      `scripts/device/`): first start from the ROM in 8 s, the card copied,
      title to the first room with scripted keys, pictures right, clean stop.
      33–36 MB resident, 8–9 MB left in the room. Menus at 7 frames a second,
      the 3D view at 4: busy all the time, 82% of the room in the recompiled
      game code (fkprof). See `docs/m3-console.md`
- [ ] By hand: the sound level, every button, quick
      presses, the feel of the 3D view
- [x] The same runs on my second console, on stock FunKey-OS 2.3.0:
      the same frame rates, memory and CPU overhead as on the custom build;
      the first install took 11 s there (its card), 8 s on the custom build
- [ ] Power-off and lid on the console; whether EKA2L1's `do_state` is complete
      enough for a resume (now: a clean stop, the game restarts from its title)
- [x] The menu on the Menu button in the style of FunKey-OS's emulators
      (patches 0030–0032): built from my other projects' menu, its structure
      and code (the best of their menus). VOLUME, BRIGHTNESS,
      ASPECT RATIO (original, zoomed, stretched; saved in `menu.cfg`),
      CONTROLS (a page of each button's N-Gage key), EXIT GAME. The game
      pauses while it is open (the OS thread waits, the guest's clock stands
      still) and its frames wait. On the console: over the main menu and the
      3D room, volume and brightness changed and put back, EXIT GAME back to
      the launcher in under a second, the zoomed picture as fast as the
      original (the phone's screen stays at its size, only the final copy
      scales). No save states in it: `do_state` is unproven (below)
- [x] By hand: the menu on the buttons (key feel, the slide, the sound
      stopping and coming back, settings kept at the next start): all worked
      in my first play test, which went out of the first house, into the
      village (its streets now measured, M4)
- [x] The launcher entries (round 12): the emulator is EKA2L1 in GMenu2X
      (among the emulators) and in RetroFE's Native games, where the OPK now
      goes (`EKA2L1.opk`: RetroFE names an entry by its file), with its own
      picture, a duck tank, shrunk to GMenu2X's 32x32 icon and
      RetroFE's 60x60 picture (`opk/make-icons.py`). Tried on the console from
      RetroFE: the game installed last starts (RetroFE gives no file), with as
      much memory left as from GMenu2X, and EXIT GAME goes back to RetroFE.
      The device scripts pause FunKey-OS's menu loop during a run, so that a
      power-off then leaves nothing behind

### M4: speed and polish

- [x] The software driver's blit by rows (patch 0022): opaque runs copied
      whole, the window server's blends in integer code, clipping worked out
      once; verified pixel for pixel against the old path on the host and ARM
      builds. The room from 124.7 M to 85.6 M instructions a frame (−31%), the
      main menu from 50.6 M to 30.6 M
- [x] Profile on the console (`fkprof`, from my other projects):
      the room 82% in 12L1R's code, the emulator's own code 7%, the kernel 7%
      (`docs/m3-console.md`). The console runs 12L1R's code at about 330 M
      instructions a second, not the 490–770 M M2 assumed
- [x] Guest-level profile (patch 0023, `docs/m4-guest-profile.md`): the room
      is 75% Game A's own code (texture-mapping span loops: 25 KB of game
      code take 72% of the recompiled time), the ROM 5%; the menus spend a
      third in the ROM's font and bitmap code. 12L1R's code is 21 times the
      guest's size, and each guest load or store runs about 28 host
      instructions, with four dependent loads
- [x] 12L1R's memory accesses (patches 0024–0029): no flag save when the
      flags are unchanged, the slow path out of line, a shorter TLB lookup,
      host offsets in the TLB used as register offsets, the entry from the
      core state register, no flag restore between consecutive accesses: 8
      host instructions an access instead of 28. Main menu from 31.95 M to
      19.95 M instructions a frame; on the console the menus from 6.2–7.9 to
      9.7–10.0 frames a second, the room from 3.7 to 7.9; pictures byte for
      byte the same
- [x] 12L1R's stack accesses and LDM/STM lists (patches 0033–0034): a run of
      `[sp, #imm]` accesses translates SP's window once and keeps SP's host
      address in a register, each access one host load or store; an LDM or
      STM looks its list up once. With a saved game as a second 3D scene
      (a village street): the street from 8.0 to 11.1–11.4 frames a second,
      the room from 7.9–8.3 to 10.9–11.3, the menus from 9.8–9.9 to
      10.8–11.4; pictures byte for byte the same
- [x] The emulator's own time (patches 0035–0037): the profiles' function
      names right again (the symbol table refreshed with each build); the
      compatibility table's 1 ms sleep at every clock read turned off on the
      FunKey (the console was 12% idle); R9 for guest registers; fewer
      swapchain clears. The street from 11.3–11.5 to 12.8–13.1 frames a
      second, the room to 11.9–12.7; pictures byte for byte the same
- [x] The timing thread (patches 0038–0040): it built the frames too (the
      window server's redraws ran in its callbacks), each command list 1.2 MB
      written in full and newly mapped by the kernel, 8,300 page faults a
      second; a command list now sets up only the commands used, and the
      timer's events run on the emulator's thread between runs of guest code,
      with no timing thread. The street from 12.4 to 13.3–13.4 frames a
      second, the room to 12.9–13.4, the menus to 12.2–12.9; pictures byte for
      byte the same
- [x] The window server's frame pacing and the picture in one pass (patches
      0041–0044): after every window update the game slept to the next
      1/60 s boundary, a frame limit for games faster than the screen; now
      only a game faster than the screen waits. The frontend presents the
      phone's screen itself and the display scales and converts it straight
      into the framebuffer, with no swapchain in between. The street from
      13.2–13.3 to 15.2–15.5 frames a second, the room from 12.9–13.4 to
      14.6–15.4, the menus from 12.2–12.9 to 13.0–14.0, the console no longer
      idle; pictures byte for byte the same
- [x] The composite's own work (patches 0045–0047): the "second draw" was
      the window server's store merging a second of the game's frames, all
      but one hidden, once a second (51 ms at once); the store now drops what
      a whole-window drawing hides, so a changed frame also reuses its
      texture. 12-bit uploads in one pass, a cheaper read-back, and the
      scripted keys' screen watch no longer on while a key is held to the
      end. The street from 16.4 to 17.3–17.4 frames a second standing and
      from 13.4 to 14.4 turning (15.4 without the watch), the room from
      14.6–15.4 to 15.3–16.2, the menus from 13.0–14.0 to 13.8–15.0
      (profiled); pictures byte for byte the same
- [x] The recompiler's block edges (patches 0048–0053): the host code saved
      with a profile (`FK_CODE=on`, `scripts/device/hostcode.py`) and a
      differential test against the dyncom interpreter (`r12l1_difftest`)
      first. A third of the recompiled time went to blocks' entries and exits:
      a change of condition ended the block, every entry stored the PC, the
      flags were put back after every access. Now a block holds stretches of
      several conditions, the entry is a compare and a branch, the flags are
      put back only when read, and the TLB's tags are page numbers (a lookup
      seven instructions, not eight). The street turning from 15.4 to
      18.1–18.2 frames a second, standing 19.7 (the game's limit is 20), the
      room from 15.3–16.2 to 18.0–19.5 and the menus from 13.8–15.0 to
      15.1–17.0 (profiled); pictures byte for byte the same. Loops of one
      block keeping their registers were tried and gained nothing (eight host
      registers for eleven guest ones)
- [x] The register cache's traffic (patches 0054–0057): a decoder of what
      each ARM instruction reads and writes; a destination written whole is no
      longer loaded first (the 3D view's guest register loads halved), the
      register spilled is the one read furthest ahead, a guest access's lookup
      takes R14 and a load's own target rather than the cache's registers, and
      the flags are saved on each way out of a branch only where they are read
      (a loop's branch back skips the save). The street turning from
      17.9–18.2 to 18.9–19.0 frames a second (from 17.1 to 18.1 profiled), the
      room from 18.0–19.5 to 18.9–19.6 (profiled), the menus as they were (the
      ROM's Thumb code); pictures byte for byte the same. Of the four, the
      first and the last gain; the other two are within the measurements'
      spread
- [x] The flat TLB (patches 0058–0059): the recompiled code looks a guest
      page up in a flat table of host offsets right below its core state, a
      word a page, with one load from CORE_STATE_REG (an access five host
      instructions where it took seven, one load fewer, and no two pages
      sharing a slot), and an access's address goes into its base or R0
      rather than a register of the cache's. The street turning from 18.9 to
      20.0 frames a second without the profiler, the game's own limit (with
      the profiler from 18.1 to 19.3, the console idle 7% of the time where
      it was 2%): the emulator's processor time a frame 13% less, and 13%
      fewer instructions a frame in the QEMU main menu; the room from
      18.9–19.6 to 19.6–20.0 and character creation from 14.9–17.0 to
      15.1–18.9 (profiled); pictures byte for byte the same. In the 3D view
      the table neither flushes nor misses once warm
- [x] A TLB miss that faults (patch 0060): the words of pages not held
      point into the kernel's half of the address space, so a miss faults,
      and a SIGSEGV handler goes on at the access's slow path; a single access
      is three host instructions without a compare, and leaves the guest's
      flags in the host flags (no save before, no restore after). The
      emulator's processor time a frame 4.5% less turning, 6.5% in the room
      and 7% in character creation (profiled; turning and the room at the
      game's limit), 13% fewer instructions a frame in the QEMU main menu;
      no faults at all in the 3D view; pictures byte for byte the same
- [x] The dispatcher's traffic (patches 0061–0064): the menus dispatch
      18,800 times a frame, 62% returns and 38% calls through import stubs.
      The fast dispatch table is 32 KB, not 512 KB (the caches keep it), and
      doesn't mix up Thumb blocks a few bytes apart; import stubs are linked
      straight to their targets (25% fewer dispatches). Character creation
      6.6% less processor time a frame, the room 1%, the 3D view as before;
      pictures byte for byte the same. The new differential test of calls
      through stubs found a lost-flags bug at BX, fixed (0061)
- [x] Blocks that go on past branches (patches 0065–0070): a conditional
      branch's way not taken stays in the block (the way taken leaves out of
      line), a short skip becomes a conditional stretch, a short jump forward
      is followed. The menus' pixel loop is one block a pixel where it was
      four, the ROM's font cache search one block a slot where it was five.
      Character creation 12.5% less processor time a frame, at the game's
      limit with a fifth of the time to spare; the room 3% less; 18% fewer
      instructions in the QEMU main menu; pictures byte for byte the same. On
      the way: a range flush that missed long blocks (0066), and stack runs
      cut short by a skip stretch (0070, found by the room's first console
      run, 2% slower until then)
- [ ] The game's 12-bit frame kept as it is in the software driver and
      converted as the composite copies it (one 164 KB texture less to write
      and read every frame of a moving scene)
- [ ] More of 12L1R: the TLB lookups, still a quarter of the recompiled
      code's time, now mostly each access waiting on its word's load: the
      lookup started earlier (needs a scheduler), or one word for the
      accesses to a page off one base register; a window's page check an
      instruction shorter. Stack runs that go on past side exits and skip
      stretches; guest registers kept from one block to the next; the flags
      scan, stack runs and the register decoder for Thumb code; push and pop
      inside stack runs; literal loads as constants
- [ ] The menus: native glyph drawing in place of the ROM's font code
- [ ] Smaller: the guest CPU thread's name (over 15 characters)
- [ ] Thumb-2 build once interworking is checked; profile-guided build (as
      in my other projects)
- [ ] Other N-Gage games tried; per-game key tables
- [ ] MIDI music: releases carry no MIDI sound bank (EKA2L1's own two, whose
      licence is unclear, stay out of the OPK), so music a game plays as MIDI
      is silent; Game A plays none. A freely licensed SF2 bank in the OPK, or
      one of the player's own read from `FunKey/eka2l1` (EKA2L1's config
      already has the bank paths)
- [x] Publishing: README, licences and notices (EKA2L1's GPL-3.0, the libraries
      linked: `licenses/` in the OPK, `scripts/funkey/licenses.sh`), credit to
      the EKA2L1 team; releases by `scripts/funkey/make-release.sh`

## Open questions

* How much of EKA2L1's serializer (`do_state`) works: it decides whether
  "instant play" (resume after power-off) is possible or whether the FunKey
  path is a clean exit only.
* Whether Game A uses any dispatcher feature beyond 2D (it should not:
  an N-Gage 1 game on Symbian 6.1 has no GLES).
* ~~cubeb versus a small ALSA output of our own~~: our own (patch 0010), since
  FunKey-OS's ALSA device takes one stream and cubeb opens one per sound.
* Whether the console misses quick button presses as the VM does: Game A
  reads keys once per frame and repeats held ones by itself, so a press shorter
  than a frame can go unseen. If the console shows it, the frontend can hold a
  short press until the game has drawn a frame. On the console, scripted
  0.05 s presses (held until the game drew a frame) took effect at the first
  press 17 times in 18; real presses are still to try.
