# M4: Game A's time by guest code (2026-10-28)

The console profiles of M3 ([m3-console.md](m3-console.md)) put 82% of the first room's time in "12L1R code": the
recompiler's output, one anonymous buffer to a sampling profiler. This names it: which guest module, which guest
blocks, and what the recompiler made of them. The answer pointed at one thing to fix first, 12L1R's code for guest
memory accesses; patches 0024–0029 did, and took the room from 3.7 to 7.9 frames a second
([below](#what-changed-in-12l1r-patches-00240029)); patches 0033–0034 (stack accesses, LDM/STM lists) took it to
about 11 ([below](#stack-runs-and-whole-ldmstm-lists-patches-00330034)), and patches 0035–0037 (no sleep at clock
reads, one more register) to about 12, the outdoor streets to 13 ([below](#the-emulators-own-time-patches-00350037)).

## How

Patch 0023: with `EKA2L1_PROFILE_MAP` set to a file name, the emulator writes each code segment attached to a
process (guest address, size, name), 12L1R's dispatch code, every block it compiles (host address and size, guest
address and size, instruction count, ARM or Thumb) and each time the code cache is emptied. 12L1R kept no host size
for a block; it is now set when the block is finished. `scripts/device/devrun.sh` turns the map on for profiled
runs (written to the card, not to `/tmp`, which is RAM), and `scripts/device/fkreport.py --map` gives each fkprof
sample in the code cache to the block it falls in, and the block to its module.

The run: the console with the custom FunKey-OS build, the same keys and profile windows as M3 (the main menu 35–60 s, the room's 3D view
145–225 s), `out/device-runs/guest1`. The map held 30,702 blocks; the cache was emptied only at start-up and at the
end, so no host address was reused while profiling, and 99.3% of the samples in the code cache fell in a block. The
frame rates were M3's (menus 6.2–7.9, room 3.7 profiled).

## The first room

| Of the emulator's time | |
|---|---:|
| **Game A's own code** (its application: 1 MB of code at 0xE0000000) | **75.2%** |
| The ROM's `euser.dll` (the user library: memory copies, maths, descriptors) | 4.0% |
| 12L1R's dispatcher | 0.5% |
| Every other ROM and patch library together | under 1% |

72% of the recompiled code's samples fall in one stretch of the game's code, its application + 0x51000–0x5F000: 579 blocks, 25 KB
of guest code. The hottest are texture-mapping span loops: per pixel, a texel's address from fixed-point u and v,
two byte loads for a 16-bit texel, the pixel stored, the coordinates stepped (3.6% of the emulator's time in one
20-instruction loop); others step a span's variables kept on the stack. These loops are load/store-heavy, 35–45% of
their instructions, many of them to the stack, as the compilers of 2004 left them.

Replacing ROM routines natively (as EKA2L1's `patch/` DLLs do for some) would win little here: the ROM is about 5%.

## The menus

| Of the emulator's time | |
|---|---:|
| Game A's own code | 20.7% |
| The ROM's text and graphics: `fntstr.dll` 11.4%, `bitgdi.dll` 8.7%, `gdi.dll` 7.6%, `fbscli.dll` 4.1%, `scdv.dll` 2.7% | 34.5% |
| `euser.dll` | 11.2% |
| 12L1R's dispatcher | 1.6% |

The menus spend a third of the emulator's time drawing text through the phone's own font and bitmap libraries (Thumb
code in the ROM), and the game's share is mostly a sprite loop: a palette lookup and a transparent-colour test per
pixel (6.8% in one 14-instruction block). Here native replacements for the ROM's glyph drawing would pay; but the 3D
view is where the game is played, so the menus come second.

A long block hot in both scenes (444 instructions, half of them loads and stores, add/subtract pairs and multiplies:
a transform, perhaps the music's decoder) takes 0.8%.

## What 12L1R makes of it

**The recompiled code is 21 times the size of the guest code it came from** (by bytes, weighted by where the time
goes; 28 times over the whole map: 0.41 MB of guest code became 11.4 MB). The room's hot 25 KB of game code, which on
the Cortex-A7 would sit in its 32 KB instruction cache, becomes 553 KB of host code, beyond the instruction cache and
the L2 alike. A 20-instruction loop is 1,236 bytes; the 444-instruction block is 33,600.

Most of it is the guest memory access. For each guest load or store, 12L1R's `emit_memory_access` emits:

| Part | Host instructions | Run every time? |
|---|---:|---|
| Saving the guest's flags (`emit_cpsr_update_nzcvq`: MRS, two masks, ORR), whether or not they changed since the last access, and restoring them after it (MSR), since the lookup's compares overwrite them | 5 | yes |
| The base register copied, the offset added | 1–3 | yes |
| The software TLB lookup (`emit_address_lookup`): page number, index, the table's address loaded from the core state, the entry loaded and compared, the host page loaded and tested, the page offset masked and added | about 17 | yes |
| Test and branch to the fast path | 2 | yes |
| The slow path, inline: push four registers, set up the arguments, call the C++ router, pop, move the result | about 12 | no (TLB miss) |
| The access itself | 1–2 | yes |

So about 28 host instructions run for every guest access, with four loads that depend on one another (the table's
address, the entry, the host page, the data), and another dozen sit inline beside it, never run, filling the
instruction cache. That accounts for both M3 findings: the instruction counts under `qemu-arm` (85.6 M a frame in
the room) and the low rate the Cortex-A7 runs them at (0.28 instructions a cycle), from fetching code that doesn't fit
in its caches and waiting on the dependent loads.

## What changed in 12L1R (patches 0024–0029)

1. **No flag save when the flags are unchanged** (0024). 12L1R already tracked whether a guest instruction has set the
   flags since they were last saved (`cpsr_ever_updated_`); its block exits skip the save when none has, relying on
   the saved copy being current. Single accesses and LDM/STM chains now rely on the same thing. The invariant holds
   on both paths of a conditional region, since every region starts with the flags saved; flag-setting translations
   (ARM and Thumb) all mark the flags, and the guest's own MRS saves before reading. The restore after each access
   stays: the lookup's compares overwrite the host flags.
2. **The slow path out of line** (0025): the miss path's dozen instructions are emitted after the block's end
   (`finalize`), and the access keeps one branch to it; the slow path jumps back with the registers as they were.
3. **A shorter lookup** (0026): the TLB's address as an immediate (the TLB is the core's and stays put), the index with
   `UBFX`, the tag compared whole with the page's address, so that an empty slot's tag (0xFFFFFFFF, no page's address)
   never matches and a matching slot always has its host page (the MMU fills a slot only with one), and the hit or
   miss by conditional execution instead of branches: 11 instructions instead of 18, three dependent loads instead of
   four. A load or store without writeback adds its offset straight into its address register instead of copying the
   base first.
4. **Host offsets in the TLB** (0027): an entry keeps its page's host address minus the guest page address, so that a
   guest address plus the entry's value is the host address. A single load or store branches to its slow path on the
   tag compare itself and does `[guest address, offset]` with a register offset: no page offset extracted, no add, no
   zero on a miss, no compare with zero. The LDM/STM chains keep the lookup that returns the host address.
5. **The entry from the core state register** (0028): the TLB lies at a fixed distance (about 360 bytes) from the core
   state, which `CORE_STATE_REG` points at in all recompiled code, so the entry is that register plus the index times
   16, the distance folded into the loads' offsets, instead of the TLB's address as an immediate (MOVW, MOVT).
6. **No flag restore between consecutive accesses** (0029): when the next ARM instruction is a load or store too, the
   restore after an access is skipped. The next access doesn't read the flags and overwrites them again, nothing in
   between reads them, and should the block end there, the next block starts by restoring them. Thumb code (the
   ROM's) keeps the restore.

After these, a guest load or store that hits the TLB runs 8 host instructions (index, entry address, page number, tag,
compare, conditional offset load, branch, the access), and the flag restore only before an instruction that isn't
one; it was about 28. Steps 4–6 went after single accesses rather than the LDM/STM chains because of the hot code's
mix (the sampled blocks' guest instructions, weighted by their samples): in the room 45% single loads and stores and
3% LDM/STM, PUSH/POP; in the menus 30% and 11%.

Measured as before: instructions a frame in the main menu under `qemu-arm` (the menu held with B, 60–120 s; the
`qemu-arm` key script did not get through the name grid this time, so the room is measured on the console only), and
the console's frames a second with fkprof running (`out/device-runs/guest1`, `step1` to `step6`; profiling costs
1–2%).

| | Main menu, instructions a frame | Console, intro and menus | Console, the room's 3D view | Recompiled code's size, by time |
|---|---:|---:|---:|---:|
| Before | 31.95 M | 6.2–7.9 fps | 3.7 fps | 21.4× |
| 1. No needless flag saves | 27.08 M (−15%) | 6.3–8.4 | 4.1–4.2 | 19.4× |
| 2. Slow paths out of line | 27.28 M | 7.8–8.2 | 5.0 | 19.4× |
| 3. Shorter lookup | 23.63 M (−26%) | 7.5–9.9 | 6.5–6.6 | 16.6× |
| 4. Host offsets in the TLB | 21.29 M | 9.4–9.7 | 7.3 | 14.8× |
| 5. The entry from the core state register | 20.18 M | 9.8–10.0 | 7.6–7.7 | 13.7× |
| 6. No restore between consecutive accesses | **19.95 M (−38%)** | **9.7–10.0** | **7.9 (2.1×)** | 13.6× |

Step 2 runs the same instructions as step 1 and still gained a fifth in the room: the hot loops' recompiled code stopped
carrying cold slow paths through the instruction cache. Step 6 changes little in the menus, much of whose time is the
ROM's Thumb code. In the room, the time the recompiled code takes per frame went from about 196 ms to about 79 ms; it is
still 73% of the emulator's time there, the emulator's own code now 12% and the kernel 10%.

Each step left the picture exactly as it was: the console's screen dumps (the main menu at 50 s, the room at 140 and
220 s) and the `qemu-arm` main menu at 100 s are byte for byte those of the run before, and every scripted key took
effect on its first press, as before.

The next candidates by the same profile were a fast path for stack accesses and the LDM/STM chains; patches 0033
and 0034 took them (below).

## Stack runs and whole LDM/STM lists (patches 0033–0034)

A second 3D scene joined the room for these: a saved game, which loads into a village street (the main menu's Load
Game, then the save: `out/device-runs/outdoor-base`). The street is drawn the same way every frame while the player
stands, so its screen dumps compare byte for byte. The guest instructions run, by kind (the sampled blocks' guest code,
weighted by samples, as above):

| Of the guest instructions run | Room | Street | Main menu |
|---|---:|---:|---:|
| Loads and stores at `[sp, #imm]` | 28.1% | 29.2% | 9.2% |
| Other single loads and stores | 14.4% | 13.8% | 17.3% |
| LDM, STM, PUSH, POP | 3.1% | 3.0% | 11.9% |
| Literal loads (`[pc, #imm]`) | 0.6% | 0.7% | 1.6% |

In both 3D scenes more than half of the stack accesses' samples fall in runs of ten or more within one block (between
changes of SP by an unknown amount); in the menus the runs are one to four long.

7. **Stack runs** (0033). A run is a stretch of a block's ARM code in which SP changes only by amounts known when
   translating (ADD/SUB SP, SP, #imm, push and pop, writeback by an immediate), so each of its `[sp, #imm]` accesses is
   at a known offset from SP as it is at the run's start. The run's first access decodes ahead to find the run
   (conservatively: anything that could set SP otherwise, a branch or another condition ends it), and translates the
   whole window the run touches once: the window's low end looked up in the TLB and the window checked to lie in its
   page (12 host instructions). SP's host address then stays in R11, a register the recompiled code never allocated and
   C++ calls keep, and each access of the run is one host load or store from it, instead of about 9 instructions. A TLB
   miss, or a window across a page boundary, goes out of line to a helper that also takes windows over two pages when
   both are present and contiguous on the host (a chunk of guest memory is one host reservation, so a stack's pages
   are). Should that fail too, the block is left just before the run, with the guest's state as the register cache had
   it there (a snapshot of the cache taken when translating), no run starts in that stretch again, and the blocks
   holding it are translated again at the next dispatch. That way out is not seen in play; `EKA2L1_12L1R_STACK_TEST=N`
   forces it (every run through the helper, every Nth failing), and the main menu's picture stays byte for byte the
   same with N = 1 and 3. `EKA2L1_12L1R_STACK_RUNS=0` turns the runs off.
8. **One lookup per LDM/STM list** (0034). An LDM or STM's words lie in `[low, low + 4n)`: the low end is looked up once
   and the words checked to stay in its page, then each register is one load or store from the host address; before,
   every register had its own lookup, page check and inline slow path. The rare miss goes out of line: the registers to
   the core state, the whole list done by a helper through the memory callbacks, and the registers the fast path leaves
   in host registers loaded back, so that both paths meet in the same state.

| | Main menu, instructions a frame (`qemu-arm`) | Console, menus | Console, the room | Console, the street | Recompiled code's size, by time (room / menus) |
|---|---:|---:|---:|---:|---:|
| Before (step 6, measured again) | 20.55 M | 9.8–9.9 fps | 7.9–8.3 fps | 8.0 fps | 13.5× / 20.9× |
| 7. Stack runs | 19.80 M | | | 10.5 | (street 9.7×) |
| 8. One lookup per LDM/STM list | **19.22 M (−6%)** | **10.8–11.4** | **10.9–11.3 (+37%)** | **11.1–11.4 (+40%)** | 8.2× / 15.4× |

The console runs (`out/device-runs/step8`, `step8-base`, `outdoor-*`) use the picture mode picked in the menu,
stretched; the build before was measured again the same way, so the columns compare (in the room it made the same 7.9
frames a second as step 6, at the original size). Every screen dump of the new build, the main menu, the room and the
street, is byte for byte that of the build before. Under `qemu-arm` the main menu loses key presses, and the route to
the street there failed twice, so the street is measured on the console only; there, the recompiled code's share of the
emulator's time went from 72% to 65%.

## The emulator's own time (patches 0035–0037)

With the recompiled code down to 64% of the emulator's time, the rest came next: the graphics thread 11%, the timing
thread 9.5%, the console 10% idle. First, the reports' function names had been wrong since the in-game menu: the
symbol table `run.sh` names functions from was made once by `make-tools.sh`, and every build since had moved the code
(the "hot" `save_png` of those reports). `run.sh` now refreshes it whenever the build is newer, and warns when the
console's OPK is not the build's. `devrun.sh` also samples each emulator thread's context switches (`threads.txt`), and
`FK_ENV` passes variables to the emulator, such as `EKA2L1_TIMING_STATS=1` (patch 0035), which logs the timer thread's
wakeups and events by type.

The timing thread switched about 480 times a second, and the game's thread was preempted 600 times a second and slept
126 times: guest threads' sleeps ending were the commonest timer event, then guest timers, then the window server's
animations. Most sleeps came from EKA2L1's compatibility table, which has Game A sleep 1 ms at every read of the clock
(`time-delay`), so that on a fast host a game waiting for its next frame by reading the clock idles instead of spinning.
On the FunKey the game runs behind its own pace and never waits, so each sleep was lost time: hence the 10% idle.

9. **Timer statistics** (0035), as above.
10. **R9 for guest registers** (0036): recompiled code kept guest registers in seven host registers, while R9 sat
    unused since step 5; it is the eighth now. `EKA2L1_12L1R_NO_R9=1` leaves it out.
11. **No sleep at clock reads** (0037): the FunKey frontend sets the compatibility table's delay to 0 when it launches a
    game (`EKA2L1_TIME_DELAY=keep` keeps it). The swapchain is no longer cleared at every frame, only when the picture
    leaves some of it uncovered and has moved, and the scripted keys' screen watch stops once they are played (3% of a
    3D scene in test runs).

| The street (a later save) | Frames a second | Console idle | Timer wakeups a second |
|---|---:|---:|---:|
| Before (patches to 0034) | 11.3–11.5 | 12.3% | 237 |
| 9–11 | **12.8–13.1 (+13%)** | **4.5%** | 215 |
| 9–11 but the delay (`EKA2L1_TIME_DELAY=keep`) | 11.4–11.6 | 10.8% | 241 |
| 9–11 but R9 (`EKA2L1_12L1R_NO_R9=1`) | 12.6–12.8 | 4.5% | 219 |

The clock-read sleeps were nearly all of it; R9 adds about 2%. The first room went from 10.9–11.3 to 11.9–12.7 frames a
second and the menus from 10.8–11.4 to 10.7–12.0; under `qemu-arm` the main menu runs 18.60 M instructions a frame
instead of 18.83 M, and 11.1 frames a second instead of 9.8. Every screen dump of every build compares byte for byte
(`out/device-runs/r2-*`). The street's dumps differ from the earlier runs' only because the game was saved further along in
between.

The timing thread still takes 10% and switches about 500 times a second, twice its own wakeups, so each wakeup seems to
wait once more, probably for a lock its event callbacks take (the next section has what it was).

## The timing thread (patches 0038–0040)

The timing thread was the next 10% of the emulator's time, 7 points of it in the kernel, and it switched about 500
times a second for 215 wakeups. It did more than timing: the timer's callbacks include the window server's screen
redraws (its animation scheduler), so the timing thread built every frame's command lists, the frontend's present
among them. Two things made that dear.

**Every command list was 1.2 MB, written in full.** A graphics command builder reserves room for 12,800 commands of 96
bytes, and allocating the array constructed, that is cleared, every one of them. musl maps an allocation that size
from the kernel each time and unmaps it when it is freed, so each list also took 300 page faults, each page zeroed by
the kernel and then again by the constructors: two or three lists a frame, about 600 page faults a frame, the 8,300 a
second in the street's profile (fkprof's vmstat counts) and the kernel's `__memzero` and page-fault functions at the
top of its list. `qemu-arm -strace` showed the pattern: in 100 s of the main menu the timing thread mapped 1,228,820
bytes 2,470 times and the graphics thread unmapped them. The two functions oddly high among the emulator's own,
`bind_bitmap` and `set_swapchain_size` (0.8–0.9% each), were the first command of a list each, with the constructors'
loop inlined into them.

**Each early wake cost three switches.** When the game's thread scheduled an event due before all the others (about
130 times a second: guest sleeps, guest timers, a screen redraw's scan), it woke the timing thread while still holding
the timer's lock and the wake event's own. On one core the woken thread ran at once, blocked on the event's lock, ran
again when that was let go, blocked on the timer's, and only then went back to sleep with its new timeout.

12. **Command lists** (0038): the array is storage only, and the builder constructs (clears) each command when it hands
    it out. A redraw's list touches a few pages, not 300.
13. **Timer events on the emulator's thread** (0039–0040): with one core there is no timing thread. The emulator's loop
    gives each run of guest code about as many instructions as fit before the next event is due, at the speed the runs
    so far went; fires the events that are due between runs, without the kernel lock, which their callbacks take; and,
    every guest thread waiting, sleeps until the next one. An event scheduled before all the others, from any thread,
    wakes the sleeping loop or ends the run early (the kernel's `stop_cores_idling` and `prepare_reschedule`, as the
    timing thread's callbacks did when they woke a guest thread). The queue keeps its order by inserting, not by a sort
    after every change. `EKA2L1_TIMER_THREAD=1` brings the timing thread back, now woken outside the timer's lock;
    `EKA2L1_TIMING_STATS` also logs how late the events fire. `devrun.sh` now samples each thread's page faults and its
    time in user space and in the kernel, which `scripts/device/threads.py` turns into rates.

| The street (the saved game) | Frames a second | Console idle | Page faults a second | The game's thread preempted a second | The timing thread |
|---|---:|---:|---:|---:|---:|
| Before (patches to 0037) | 12.4 | 4.4% | 8,350 | 690 | 10.3% (7.0% in the kernel) |
| 12, the timing thread kept (`EKA2L1_TIMER_THREAD=1`) | 13.1–13.2 | 8.9% | 1,230 | 620 | 3.4% (1.7%) |
| 12–13 | **13.3–13.4 (+8%)** | 9.6% | 1,230 | 290 | none |

The page faults left are mostly other processes', the run's own sampling among them: the emulator's threads take
about 110 a second (`threads.txt`), where the timing thread alone took 7,470. The emulator's time in the kernel went
from 12.7% of it to 5.0%, and the recompiled code's share from 68.5% to 76.6%. The first room went from 11.9–12.7
frames a second to 12.9–13.4 and the menus (character creation) from 10.7–12.0 to 12.2–12.9; every screen dump is byte
for byte the same as before (`out/device-runs/r3-*`). On the emulator's thread the events fire 0.5–0.7 ms late on
average, as with the timing thread; the rare outliers of 30–130 ms come with either, from long stretches the emulator
spends in one HLE call. Under `qemu-arm`, where every thread has a core of the PC to itself, so that neither the page
faults nor the switches cost anything, the main menu went from 18.58 to 18.22 M instructions a frame with the same
picture.

The console's idle time doubled: with less to do, the game now waits for something else. When a window's content
changes, the window server schedules its composite for the next 1/60 s boundary of a clock all windows share, and the
drawing thread sleeps until then (`canvas_base::schedule_update`), so that its frame is on the screen before it goes on.
At 13 frames a second that is half a refresh interval on average, about 8 ms of each 75 ms frame, with nothing to run.

**Next candidates**: the window server's frame pacing and the picture's last steps in one pass (both in the next
section); the flag-restore skip and stack runs for Thumb code (the menus' ROM code); push and pop inside stack runs
from R11; literal loads as constants; native glyph drawing for the menus' text.

## The window server's frame pacing and the picture in one pass (patches 0041–0044)

After every window update the window server put the game's drawing thread to sleep until the next 1/60 s boundary,
where it composites the update. Upstream composites every update on a boundary since August 2026 (before, a window that
had not drawn for a whole frame was composited at once, and an app that drew its background and its finished scene a
millisecond apart showed the first for a frame). The sleep is a frame limit: a game that draws faster than the screen
refreshes is held to 60 frames a second. Game A draws 13, so it was held back for nothing, half a refresh interval a
frame on average, with the console idle meanwhile.

The sleep could also have guarded the game drawing its next frame into a bitmap the composite has not read yet. It
need not: when the game draws a bitmap into a window, the window server uploads the bitmap there and then
(`canvas_base::add_draw_command`) and the composite draws that copy; a bitmap changed while a draw still holds its copy
gets a new one.

14. **Only a game faster than the screen waits** (0041–0042): the drawing thread waits for the composite only when it
    took less than a frame interval since it went on after its last update. A slower one goes on at once, and its
    update is still composited on the next boundary, so updates that land in one interval still make one composite,
    and the second of two quick updates waits as before. With direct screen access on the screen the thread still
    waits (the composite also copies the screen into the buffer such a game draws into); Game A uses none.
    `EKA2L1_FRAME_PACING=boundary` keeps the wait.
15. **The picture in one pass** (0043–0044): the frontend drew the phone's 176×208 screen, scaled, into the 240×240
    swapchain, and the display then converted the swapchain into the framebuffer's RGB565. Now the frontend presents
    the screen's bitmap itself (`present_bitmap`, a new driver command), and the display scales and converts it
    straight into the framebuffer, a row at a time, by the software driver's own nearest-pixel arithmetic; the rows
    that repeat a source row (32 of the 240 when stretched) are copies of the one above. `EKA2L1_PICTURE_PASS=two`
    keeps the swapchain.

| The street (the saved game) | Frames a second | Console idle | The emulator's thread waits a second | The graphics thread |
|---|---:|---:|---:|---:|
| Before (patches to 0040) | 13.2–13.3 | 8.9% | 38 | 10.4% |
| 14, the picture through the swapchain (`EKA2L1_PICTURE_PASS=two`) | 15.0–15.2 (+14%) | 0.0% | 3 | 10.9% |
| 15, the composite waited for (`EKA2L1_FRAME_PACING=boundary`) | 13.3–13.5 | 10.6% | 40 | 9.0% |
| 14–15 (two runs) | **15.2–15.5 (+15%)** | **0.0%** | 3 | 8.9–9.2% |

The wait was nearly all of it. The street's frame went from 75 ms to 66 ms, a little more than the half interval the
wait cost on average: the emulator's thread also stopped going idle about three times a frame (`threads.py`'s
voluntary switches, 38 a second before, 3 now). The one pass took the swapchain copy and the conversion from 5.5% of
the emulator's time to 3.5% (`blit_unrotated` 4.4% to 2.7%, the display's write 1.1% to 0.8%); with the wait kept, that
became idle time instead.

The console now has no idle time left in any scene measured: the street, the first room (7.3% idle before) and
character creation (6.8%). The first room went from 12.9–13.4 frames a second to 14.6–15.4, character creation from
12.2–12.9 to 13.0–14.0. Every screen dump is byte for byte the same as before (`out/device-runs/r4-*`), the street's
with each change alone and with both, so the one-pass picture is the swapchain's to the byte. Under `qemu-arm` the main
menu went from 14.1–14.6 to 16.1–16.7 frames a second, with the same picture. One street run (`r4-all`) went astray:
the first scripted "down" in the main menu showed no effect within 10 s, the retry moved the cursor twice, and the
game went to its story screens; the street was measured twice more.

**Next candidates**: the console is busy all the time now, 77–79% of the emulator's time in the recompiled code. Of
the rest, the composite draws the game's window twice a frame (a copy and a blend that does not read what is under
it: `blit_unrotated` 2.7%, `blend_as` 1.0%) and after each composite copies the screen back into the guest's screen
buffer, EKA1's default for games that read the screen (`soft_read_pixels`, 1.3%); then the flag-restore skip and stack
runs for Thumb code (the menus' ROM code); push and pop inside stack runs from R11; literal loads as constants; native
glyph drawing for the menus' text. (The blend turned out to be something else, the window server's store merging its
frames once a second: next section.)

## The composite's own work (patches 0045–0047)

The profiles had the game's window drawn twice a frame, a copy and a blend. A temporary trace of the software
driver's commands (in no patch) showed what a frame does in the street:

1. the composite copies Game A's frame bitmap (176×233, 4096 colours) into the 176×208 screen, the scissor cutting the
   rest, a `memmove` a row;
2. the window server reads the screen back into the phone's screen buffer as 12-bit pixels, EKA1's default for games
   that read the screen through its address;
3. the frontend presents the screen.

When the picture changes, as it does whenever the player moves or turns, the game's bitmap is uploaded first. In the
standing street it never is: the bitmap cache hashes the bitmap every frame and finds it unchanged. So the street,
which these rounds measured, never paid for the uploads that play pays for at every frame; this round adds a scene
that does, the same street with Left held from 50 s on, so that the view turns all the time (`50:left:60` after the
street's keys; its screen dumps differ from run to run).

The blend was something else. Outside a redraw, a window's drawing goes into "non-redraw" segments of the window
server's store, a new segment every second, so that the window can be put back when something over it goes away. When
a segment ages out, it and every older one are merged into one texture by replaying all they hold. Game A draws each
frame into its window as one bitmap, so a segment holds about a second of frames, and once a second the store
replayed all of them: 17 blended draws of the whole frame, 2.1 ms each on the console, 51 ms in one go, about 5% of
the time and a frame twice as long as the others. Every one of those frames is hidden by the next. And while a stored
draw held the bitmap's previous version, the bitmap cache had to upload each changed frame into a new 164 KB texture,
so a turning view kept a second of frames' textures alive, newly mapped by the kernel each time (878 page faults a
second on the graphics thread).

16. **The store drops what a whole-window drawing hides** (0045): a bitmap drawn without a mask over the whole window,
    under no clipping or clipping around the whole window, replaces every pixel wherever the store is replayed (with
    blending off, or a blend that does not read the target), so the store forgets all that came before it, and does so
    before the bitmap cache looks at the bitmap. The store now holds one frame, there is nothing to merge, and a changed
    frame is uploaded into the same texture. A bitmap with an alpha channel is left out, as Symbian blends those.
17. **4096-colour bitmaps uploaded in one pass** (0046): the shared driver code repacked a 12-bit bitmap's pixels into
    GL's RGBA4444 order, in a buffer of its own, and the software texture then converted that a pixel at a time,
    choosing the conversion again for each pixel. The software driver now takes these uploads itself, one lookup a
    pixel in a 4096-entry table, to the same colours. The read-back's division of each channel by 17 became a multiply
    and a shift for two channels at once, the same nibble for every byte.
18. **The scripted keys stop watching the screen after the last key that waits on it** (0047): a held key counts as
    played only when it is released, so with Left held to the end every frame was copied and compared for keys that
    were all played, and the picture took the watch's two-pass path. That cost the turning runs about 7%, which play
    does not pay; it changes measurements only.

The read-back itself stays. It could have waited until a game asks for the screen buffer's address, since nothing
else can read the buffer, but every EKA1 application gets that address while its UI library starts (EikCore, through
the HAL), so the rule would never have let Game A skip it; tried and dropped. After each read-back the window server
also copies the buffer into a second copy, so as to tell the game's writes from its own: left as it is.

| The street (the saved game) | Frames a second | Graphics thread (of the console) | Resident |
|---|---:|---:|---:|
| Standing, before (patches to 0044) | 16.4 | 8.8% | 36 MB |
| Standing, 16–17 | **17.3–17.4 (+6%)** | 4.2% | 37 MB |
| Turning, before | 13.4 | 12.0% (878 page faults a second) | 38 MB + 1 MB swap |
| Turning, 16–17 | **14.4 (+7%)** | 7.2% (none) | 37 MB |
| Turning, 16–18 (no screen watch while Left is held) | **15.4** | 5.8% | 36 MB |

Each line is one run (the turning ones the 60–90 s stats line, all turning). The profiler costs 6–9% of the console's
time, so the profiled runs of these rounds read lower: standing, 15.2–15.5 frames a second before
(`r4-all2`, `r4-all3`) and 15.9–16.2 after (two runs); turning, 12.4 before and 13.1 after, 14.4 with 18. In the
profiles the graphics thread went from 9.2% of the emulator's time to 5.1% standing and from 12.6% to 7.7% turning
(5.6% with 18): `blit_unrotated` and `blend_as`, the merge's draws, are gone; the upload's three functions (1.4%) are
one (1.1–1.2%, its loop six instructions a pixel and now waiting on memory, the texture being larger than the cache);
the read-back went from 1.1–1.3% to 0.7–0.9%. The recompiled code has 81% of the emulator's time while turning and
84% in the room.

The first room went from 14.6–15.4 frames a second to 15.3–16.2 and character creation from 13.0–14.0 to 13.8–15.0
(both profiled, as before). Every screen dump is byte for byte the same as before: the standing street's, character
creation's and the first room's (`out/device-runs/r6-*`). Under `qemu-arm` the main menu, whose bitmap was uploaded 149
times in the run, ends on the same picture.

**Next candidates**: the recompiled code is now 81–84% of the emulator's time in 3D, so 12L1R again: the flag-restore
skip and stack runs for Thumb code (the menus' ROM code), push and pop inside stack runs from R11, literal loads as
constants; native glyph drawing for the menus' text. In the composite, what is left is memory traffic: keeping the
game's 12-bit frame as it is and converting it as the composite copies it would save writing and reading a 164 KB
texture every frame of a moving scene.

## The recompiler's block edges (patches 0048–0053)

With the recompiled code at 81–84% of the emulator's time in 3D, this round read it host instruction by host
instruction. Two tools came first.

**The host code, saved** (0048). With `EKA2L1_PROFILE_CODE` set as well as `EKA2L1_PROFILE_MAP`, the emulator writes the
host code of every block as it compiles it; `FK_CODE=on` turns that on for a profiled console run (about 8 MB), and
`scripts/device/hostcode.py` gives each of fkprof's samples (16-byte buckets, shared out between their four
instructions) to the host instructions it falls on, sorts those by what they do (from the registers 12L1R gives each
role), tells how the hot blocks end, and prints the hottest blocks' guest and host code side by side.

**A differential test** (0049). `r12l1_difftest` (`-DEKA2L1_BUILD_12L1R_DIFFTEST=ON` on a 32-bit ARM target, run under
`qemu-arm`) runs random programs on 12L1R and on the dyncom interpreter over the same memory and compares what the guest
can see: the registers, the flags, a 32 KB data window. Its ARM and Thumb instruction mixes come from upstream's dyncom
test; the program shapes added go after what this round changes: code that changes condition all the time (up to nine
instructions in ten conditional, with compares among them), loops counted down to a branch back to their first
instruction, runs of stack accesses, some of them in loops. Before any change, 100,000 programs ran the same on both,
once the generator left out SBC, RSC, TEQ and CMN with an operand shifted by a register, which 12L1R doesn't implement
(it raises an undefined instruction exception for them; compilers rarely emit them, and Game A never runs one). After
each change 12,000 to 100,000 programs ran, every one the same on both; 100,000 on the final build.

What the standing street spent its recompiled time on with round 6's build, by host instruction (`r7-diag`):

| Of the recompiled code's samples | |
|---|---:|
| Guest memory: the TLB lookups and the accesses | 26.5% |
| The guest's own work | 18.8% |
| Guest registers loaded from the core state | 11.0% |
| The flags saved and put back | 10.5% |
| Branches (stretches skipped, slow paths, links) | 9.8% |
| Moves into scratch registers, most of them the block's address for the PC store at its entry | 7.3% |
| Guest registers stored | 4.8% |
| Stack run accesses | 3.3% |
| The cycles counted and checked | 3.0% |
| The PC stored at the entry, and the way out when out of cycles | 4.4% |

About a third went to the edges of blocks. Each entry stored the block's address as the guest PC and checked the
cycles left (eight instructions with the flags' restore); each exit stored the dirty guest registers and saved the
flags; the next block loaded the registers again. Two kinds of block made the edges frequent: 21% of the emulator's time
was in loops of one block, whose branch back left the block and entered it again every round, and 17% in blocks that
ended only because the next instruction had another condition. 12L1R ended a block at every change of condition, so a
`movlt` after a `cmp` was a block of its own, with a whole exit and entry around one instruction; a fifth of the time
was in blocks of one to three guest instructions.

19. **Stretches of several conditions in a block** (0050). A conditional stretch is skipped by a branch on the inverse
    condition, as before, but the block goes on after it: where the stretch ends, its path is brought back to the state
    of the path that skipped it (guest registers it took on stored if dirty and let go, those it let go loaded back),
    the flags put back into the host flags if an access left them, and the two paths meet. The flags needn't be saved
    at a stretch's start: where the paths meet, CPSR_REG counts as holding the guest's flags only if it does on both.
    A branch still ends the block. In the test's condition-heavy programs a block went from 1.3 guest instructions to
    12.7, and its code from 106 host bytes a guest instruction to 75.
20. **A lean entry** (0051). The entry stored the block's address as the guest PC for one way out, the dispatcher's when
    the cycles run out; that way out now stores it itself, out of line, and the entry is a compare, a branch and the
    flags' restore. The calls from recompiled code that can raise a guest exception (the memory slow paths, LDM and
    STM's, the exclusives) store their own instruction's PC first, where the core state had the block's start.
21. **The flags put back only when read** (0052). After a guest access the lookup's compare has overwritten the host
    flags; they were put back unless the next instruction was another single access, and always after an LDM, an STM
    or a stack run's prologue. A scan of the next instructions now skips that whenever none reads the flags before one
    sets them all from its result (CMP, CMN, ADDS, SUBS, RSBS) or the block ends by an unconditional branch.
22. **Page numbers as the TLB's tags** (0053). The tags held page addresses, so each lookup shifted the guest address
    into a scratch register and back to compare it; a page number compares with the guest address shifted in the
    compare itself. A lookup is seven host instructions, not eight.

| The street (the saved game), without the profiler | Frames a second |
|---|---:|
| Turning, round 6's build (the same session as 19–21) | 15.4 |
| Turning, 19–21 | 17.7 (17.8 in the final session) |
| Turning, 19–21 without 19 (`EKA2L1_12L1R_ONE_CONDITION=1`) | 16.7 |
| Turning, 19–21 without 20 (`EKA2L1_12L1R_FULL_ENTRY=1`) | 17.1 |
| Turning, 19–21 without 21 (`EKA2L1_12L1R_FLAGS_SCAN=0`) | 17.5 |
| Turning, 19–22 | **18.1–18.2 (+18%)** |
| Standing, 19–22 | **19.7** (round 6: 17.3–17.4; the game draws at most 20) |

Each line is one run, the turning ones the 60–90 s stats line. With the profiler, the street turning went from 14.4
frames a second (round 6) to 16.6 with 19–21 and 17.1 with 19–22, the first room from 15.3–16.2 to 18.0–19.5, character
creation from 13.8–15.0 to 15.1–17.0. Every screen dump is byte for byte the same as round 6's: the standing street's,
character creation's and the first room's (`out/device-runs/r7*`). Under `qemu-arm` the main menu went from 16.46 M
instructions a frame to 16.25 with 19 and 14.38 with 19–21 (−13%), on the same picture; the menus are mostly the ROM's
Thumb code, which only 20 helps. (Later in the session the `qemu-arm` runs slowed down a hundredfold whatever the
build, that of 19–21 included, which had run at full speed earlier, and never reached the menu; so 22 has no count
there. The console's character creation, the same picture, covers it.)

Tried and dropped: **loops of one block that keep their registers**. Such a block was translated twice, the second time
with its six most used guest registers loaded once at a head after the entry, and the branch back going to the head with
the registers where the head has them. It ran correctly (the test's loops) and changed nothing on the console: turning
17.8 frames a second with it and without it, 17.8 keeping four registers, 18.0 keeping eight (`r7b-*`). The hottest loop
uses eleven guest registers for the cache's eight host registers: the body pushes the head's registers out within a few
instructions, and the branch back stored five registers and loaded five every round, as many as an exit and an entry.
It would take more host registers for guest ones, not a better branch.

With 19–22 the recompiled code's samples, turning (`r7c-turn-prof`): the guest's own work 25.8%, the TLB lookups and
the accesses 25.1%, guest registers loaded 12.1% and stored 5.8%, branches 10.7%, the flags 8.5%, stack run accesses
and the cycles 4.3% each; the entry's PC store is gone (0.5% left, in the ways out that store it now), no block ends at a change
of condition any more, and blocks of one to three guest instructions have 8% of the time, from 19%. Loops of one block
have 24%. The recompiled code is 79% of the emulator's time.

**Next candidates**: the guest registers' traffic, for which the register cache has eight host registers (the cycles,
the flags, the core state, a stack run's SP and two scratch registers hold the others): fewer of those, or registers
kept across blocks, would serve the loops that 0048–0053 left as they were; the TLB lookups, which a run of accesses
off one base register could share as stack runs share SP's; Thumb code for the menus (the flags scan and stack runs);
the game's 12-bit frame kept as it is until the composite copies it.

## The register cache's traffic (patches 0054–0057)

Round 7's last profile of the street turning, read again with the report's lookups counted whole (since the tags
became page numbers, the tag compare and the page checks had gone to the guest's own work, and so had a load or store
of guest R0, at offset 0 in the core state): the TLB lookups and the accesses 29.8% of the recompiled code's samples,
the guest's own work 19.1%, guest registers loaded 13.4% and stored 6.5%, branches 10.7%, the flags 8.5%, stack run
accesses and the cycles 4.3% each.

The hottest block, 6.9% of the emulator's time, is a loop of one block: 20 guest instructions using eleven guest
registers. Each pass loaded 16 guest registers and stored 12. Five of the loads fetched a value the next instruction
overwrote: the register cache loaded every register it mapped, a destination too. And each guest access's lookup took a
host register of the cache's for the page's host offset, an access with an offset one more for its address: with eleven
guest registers for the cache's eight host registers, those pushed live guest registers out, to be loaded again a few
instructions on.

23. **Destinations written whole aren't loaded** (0054). Before each ARM instruction a decoder works out the guest
    registers it reads and those it writes whole (ARMv4T's instructions, the N-Gage's; anything else reads them all and
    writes none), and the cache maps a register written whole and not read without loading it. In a conditional stretch
    the write is on the stretch's path, which is brought back to the other path's state where the stretch ends, as for
    any register. Should a translation give up before writing (an exception handler), those registers are let go
    unstored.
24. **The register to spill is the one read furthest ahead** (0055). With all eight taken, the cache spilled the least
    recently used register, though the next instruction might read it. The ARM code ahead (32 instructions, or to the
    block's end) is decoded once a block, and the register spilled is the one read furthest ahead, or not at all; then a
    clean one, which needs no store. The registers the instruction being translated has mapped stay put while others
    can go: the translations count on that, as the least recently used order made sure.
25. **A single access's offset in R14, a load's address in its target** (0056). The page's host offset goes in R14,
    which nothing holds across an access (the slow path takes it once the offset is of no use), and a load's address in
    its own target when the load writes it whole. LDM, STM and a stack run's start check their words' page first and
    take the offset in R14 too; a stack run whose window starts at SP looks SP itself up. A guest access takes no
    register of the cache's now but its base, its target and, for a store with an offset, its address.
26. **The flags saved per way out, only where they are read** (0057). A block's exit saved the flags into CPSR_REG
    (four instructions) whenever the block had set them, once before a B or BL for both ways on, for the next block to
    restore after its entry check overwrites the host flags. Each way out now saves them for its own target, and only
    if the code there reads them before setting N, Z, C and V (a strict form of round 7's scan, which follows
    unconditional branches and calls, 64 instructions at most); unless the block holds an instruction the decoder
    doesn't know, which might have set Q or GE. A loop's branch back skips the save when the loop sets the flags before
    reading them, its exit saves them. A first version, which skipped the save only when both ways on set the flags
    first, skipped none in the three hottest loops: the code after each of them doesn't.

The differential test checked each step (10,000 to 25,000 programs a suite, every one the same on 12L1R and dyncom;
100,000 on the final build). Its multiplies include UMULL, UMLAL, SMULL and SMLAL now, and half its loops start with a
compare, as does the code after them, so that 26 skips the save on both ways out of each such loop's branch back (about
9,000 skipped saves in 2,000 of its loop programs). In its programs the host code per guest instruction went from 68.0
bytes to 64.3 in the loops, 59.6 to 57.4 in the mixed programs and 60.5 to 58.0 in the stack runs with 23–25:
switching 23 off gives back 2.2 bytes of the loops' 3.7, 24 1.3, 25 none.

| The street (the saved game), without the profiler | Frames a second |
|---|---:|
| Turning, round 7's build (the same session as 23–25) | 18.2 |
| Turning, 23–25 | 18.4, 18.4 |
| Turning, 23–25 all switched off | 18.0 |
| Turning, 23–25 without 23 (`EKA2L1_12L1R_WRITE_ONLY=0`) | 18.1 |
| Turning, 23–25 without 24 (`EKA2L1_12L1R_SPILL=lru`) | 18.4 |
| Turning, 23–25 without 25 (`EKA2L1_12L1R_ACCESS_REGS=0`) | 18.5 |
| Turning, 23–26 (another session) | **19.0, 18.9** |
| Turning, 23–26 without 26 (`EKA2L1_12L1R_EXIT_FLAGS=0`) | 18.5 |
| Turning, 23–26 all switched off (round 7's code, that session) | 17.9 |
| Standing, 23–25 and 23–26 | 19.9–20.0 (the game's limit) |

Each line is one run's 60–90 s stats line; runs of the same build vary by about 0.2 within a session and a little more
between sessions. 23 and 26 gain, 24 and 25 stay within that spread, though they leave the code smaller (24) and take
fewer of the cache's registers (25): turning goes from 17.9–18.2 to 18.9–19.0, 4–6%. With the profiler, turning went from
17.1 frames a second to 17.6 with 23–25 and 18.1 with 23–26 (+6%); the first room from 18.0–19.5 to 18.9–19.6; character
creation stayed at 14.9–17.0 (round 7: 15.1–17.0), the ROM's Thumb code, to which only 25 applies. Every screen dump is
byte for byte round 7's: the standing street's, character creation's and the first room's (`out/device-runs/r8*`); in
two turning runs and one room run the route pressed a key again (no change on the screen within 10 s) and still reached
the same scene.

With 23–26 the recompiled code's samples, turning (`r8c-turn-prof`): the TLB lookups and the accesses 33.3%, the guest's
own work 20.4%, branches 12.6%, guest registers stored 7.2% and loaded 7.0% (from 6.5% and 13.4%: a register let go is
stored now where it used to be loaded again), the flags 6.7% (8.5%), stack run accesses 4.9%, the cycles 4.2%. The
recompiled code is 78% of the emulator's time (79%). The hottest loop runs 147 host instructions a pass (160): 6 guest
registers loaded (16), 9 stored (12), no flag save on its branch back, and its four TLB lookups, seven instructions each,
are 46% of its time.

**Next candidates**: the TLB lookups, a third of the recompiled code's time now. Accesses off one base register could
share a lookup as stack runs share SP's: in the turning profile, 24% of the single accesses not off SP or PC have a base
an earlier access of the block used, unchanged since (94% of them within 256 bytes of it), but those are 3% of the
samples, a gain of 2% at most. A lookup without the tag compare would go further: a flat table of host offsets for the
whole address space (4 MB), a page not mapped pointing at a guard area, and a fault handler doing what the slow path
does (an access three host instructions instead of seven); a large change, with the signal handling to prove first. The
guest registers' traffic at the edges of blocks (a loop of one block stores its dirty registers and loads them again
each pass) remains for keeping registers across blocks, for which eight host registers are still few. Thumb code for the
menus (the flags scan, stack runs and the decoder); the game's 12-bit frame kept as it is until the composite copies it.

## The flat TLB (patches 0058–0059)

Round 8's profile of the street turning, read with the report's classifier fixed (objdump prints raw register names, so
a window's page check and a stack run's host address, both made through R14, had gone to the guest's own work): the TLB
lookups and the accesses 34.9% of the recompiled code's samples. A single access's lookup took the slot's address from
the page number's low bits (a UBFX, an ADD from CORE_STATE_REG), loaded the slot's tag and compared it with the guest
address shifted, loaded the page's host offset under the compare's condition and branched to the slow path on a miss:
six instructions before the access, two of them loads, the second waiting on the first. And the 512 slots held pages
2 MB apart in the same slot.

27. **A flat TLB below the core state** (0058). A word for every 4 KB page of the guest's 4 GB: the page's host address
    less its guest address, or 0 for a page the table doesn't hold. The table ends where the core state begins, in one
    mapping with it, so page p's word lies at CORE_STATE_REG − 4 − 4p, which the recompiled code reads as
    `[CORE_STATE_REG, ~p, lsl #2]`: an MVN of the guest address shifted right by 12, the word's load, a compare with 0
    and the branch, four instructions and one load before the access, and no register but R14 (LDM, STM, a stack run's
    start and the general chain look up the same way). No two pages share a word; the slow path fills them as it filled
    the slots, and a flush clears only the words filled since the last. The table is 4 MB of address space, of which
    only the host pages holding a used page's word take memory: the emulator's resident memory in the 3D view stayed
    at 36 MB. The words keep no permissions, which the slow path never checked either. The interpreter keeps the
    512-slot TLB.
28. **An access's address in its base or R0** (0059). A single load or store without writeback took a register of the
    cache's for its address when its target couldn't hold it, and copied its base into one when it had no offset. An
    access with no offset now looks its base itself up; any other address goes into R0, which the new lookup leaves
    alone (the slow path stores the PC through R14 before it reads the address). Only a 64-bit access or one into a host
    register takes a register of the cache's for its address.

The differential test checked both: 100,000 programs with the TLB filled once, 40,000 with it flushed before each
program and 40,000 with it never filled, so that every access takes the slow path (`R12L1_DIFFTEST_TLB=flush`,
`cold`), all the same on 12L1R and dyncom, for 27 and for 27–28.

The TLB's counts (`EKA2L1_12L1R_TLB_STATS=1`): through the start-up and the main menu about 9 flushes a second (the
kernel's process switches), 31 pages cleared each; in the 3D view none, since the window server and the other servers
are the emulator's own code, and after its first seconds not one page filled: 1,525 pages held, 6 MB of the guest's
memory. The slow path's functions, 1.4% of the emulator's samples in round 8's turning profile, are gone from it.

| The street (the saved game) | Frames a second |
|---|---:|
| Turning, round 8's build (the same session), without the profiler | 18.9 |
| Turning, 27–28, without the profiler | **20.0, 19.9** |
| Standing, 27–28, without the profiler | 20.4 (the game's limit) |
| Turning, round 8's build, with the profiler (round 8's session) | 18.1 |
| Turning, 27–28, with the profiler | 19.3 |

Turning without the profiler now reaches the game's own limit of 20 frames a second, so it no longer shows a gain in
full; with the profiler, which costs 6–9%, it went from 18.1 to 19.3 (+7%) while the console's idle time went from 1.6%
to 7.1%: the game now waits for its next frame some of the time. As the emulator's processor time a frame (its share of
the samples over the frames a second), 48.8 ms became 42.4 ms (−13%). Under QEMU the main menu (the ROM's Thumb code,
held with B) went from 12.80 M instructions a frame to 11.17 with 27 and 11.10 with 27–28 (11.19 with 28 switched off):
13% fewer, the same picture. The standing street's screen dumps are byte for byte round 8's. A turning run with 28
switched off doesn't count: in the seconds between two runs another program was started from the menu,
which ran alongside the emulator for 70 s and set the clock back to 1008 MHz. The first room and the menus were run
after the console had been played on (`r9-room`, profiled): the room went from 18.9–19.6 frames a second to 19.6–20.0 with the console
idle 10.7% of the time (2.8%), character creation from 14.9–17.0 to 15.1–18.9 (idle 2.7%, from 0.6%), and the three
screen dumps are byte for byte round 8's.

With 27–28 the recompiled code's samples, turning (`r9-turn-prof`): the TLB lookups and the accesses 27.0% (34.9%),
the guest's own work 20.6%, branches 14.5%, guest registers stored 8.4% and loaded 8.1%, the flags 7.4%, stack run
accesses 5.4%, the cycles 4.9%. A frame's lookups and accesses take 8.6 ms where they took 13.0 (−34%). The recompiled
code is 76% of the emulator's time (78%). The hottest loop runs 139 host instructions a pass (147), its memory accesses
37% of its time (49%).

**Next candidates**: with no flushes and no misses once the 3D view runs, a lookup can drop its compare and branch. The
words of pages not held would point into the kernel's half of the address space (the console's kernel is a 3G/1G split:
any access from user space at 0xC0000000 or above faults), mapped copy-on-write from one page of such words for each
512 MB of guest addresses, so that only the host pages holding a used page's word take memory; a SIGSEGV handler sends
a faulting access to its slow path. An access becomes three host instructions, and with no compare it leaves the host
flags alone: no flag save before an access, none restored after. A window's page check (LDM, STM, a stack run's start)
can be three instructions, not four (the page offset shifted to the top and a CMN). Then guest registers across blocks,
Thumb code for the menus, and the game's 12-bit frame.

## A TLB miss that faults (patch 0060)

With round 9's flat TLB a single access was an MVN, the word's load, a compare with 0 and a branch before the access.
The compare overwrote the host flags, so in code whose guest flags were live across an access, each access saved them
first (four instructions) and put them back after; the ROM's Thumb code, which sets them with almost every
instruction, did so at most accesses. And in the 3D view the compare and the branch only ever went one way: once warm,
the table neither flushed nor missed.

29. **A TLB miss faults** (0060). The word of a page not held is now a guard word: the page's guest addresses plus it
    land in the kernel's half of the address space (0xC0000000 to 0xE0000000 on the console's 3G/1G split), where any
    access from user space faults. One guard word serves each 512 MB of guest addresses, so the table's 1024 host pages
    start as copy-on-write views of the eight pages of a memfd (16 ms of mapping at start-up), and only those holding a
    used page's word take memory. A SIGSEGV handler, installed at the core's first run so that it comes after the
    frontend's crash handler (which it hands every fault not its own), looks the faulting host address up among the
    single accesses' (each registered as its slow path is emitted) and goes on at that access's slow path, which keeps
    the host flags in the core state across its call. A single access is now three host instructions, an MVN, the
    word's load and the access, and leaves the host flags alone: no save before it, no restore after (but for a load
    of PC, whose write to PC tests the address). LDM, STM, a stack run's start and the general chain check the host
    address against 0xC0000000 instead of the word against 0. `EKA2L1_12L1R_FAULT_TLB=0` compares with 0 as before.

The ground was tested first with a standalone program on the console: an access at 0xC0000000 or above faults with
its address in `si_addr`, setting the PC in the signal context skips it, a fault costs 6.6 µs, and the copy-on-write
views read their guard words until written. Their one oddity: resident memory counts the shared guard page once for
each view read, up to 4 MB that take no memory (the emulator's stayed at 35–37 MB). The differential test: 180,000
programs with the fault TLB (the table filled once, flushed before each program, never filled so that every access
faults) and 30,000 without, all the same on 12L1R and dyncom.

The TLB's counts now include the faults. Under QEMU in the main menu: 186 a second while the menu comes up, then none;
on the console in the 3D view, none at all (1,523 pages held).

| Profiled (the profiler costs 6–9%) | Frames a second | Console idle | Emulator's processor time a frame |
|---|---:|---:|---:|
| Street turning, round 9's build (the same session) | 19.5 | 7.8% | 42.1 ms |
| Street turning, 29 | **19.7** | 10.5% | **40.3 ms** |
| Street turning, 29 switched off (`EKA2L1_12L1R_FAULT_TLB=0`) | 19.5 | 7.5% | 42.2 ms |
| Character creation, round 9 → 29 | 15.1–18.9 → 15.9–19.2 | 2.7% → 7.7% | 45.9 → 42.7 ms |
| The first room, round 9 → 29 | 19.6–20.0 → 19.9–20.3 | 10.7% → 14.7% | 40.0 → 37.4 ms |

Without the profiler the street stands and turns at the game's limit (20.5 and 20.2). With turning and the room at that
limit even with the profiler, the gain shows as processor time a frame: 4.5% less turning, 6.5% in the room, 7% in
character creation, the ROM's Thumb code, where under QEMU the main menu takes 13% fewer instructions a frame (11.22 M
with 29 switched off, 9.79 M with it, the same picture). The standing street's and the room's screen dumps are byte
for byte round 9's.

With 29 the recompiled code's samples, turning (`r10-turn-prof`): the TLB lookups and the accesses 27.4% (27.0%),
the guest's own work 24.7%, branches 9.7% (14.5%), guest registers stored 9.1% and loaded 8.2%, stack run accesses
6.2%, the flags 6.0% (7.4%), the cycles 5.0%. The hottest loop runs six host instructions fewer a pass (its three
single accesses' compares and branches); its memory accesses stay at 37% of its time, as each access now waits on its
word's load at once.

**Next candidates**: that wait, a load's latency before every access: a lookup started earlier, or a word kept for
accesses to the same page off one base register; a window's page check in three instructions; guest registers across
blocks; Thumb code for the menus (the flags scan, stack runs and the decoder); the game's 12-bit frame.

## The dispatcher's traffic (patches 0061–0064)

A lookup started earlier needs an instruction scheduler, which 12L1R, translating one guest instruction at a time,
doesn't have; and the 3D view is at the game's limit. The menus are the slowest screens now (character creation 15–20
frames a second), so this round looked at them. Their profile (`r10-room`): the recompiled code 58% of the emulator's
time, a third of it in blocks of two to six instructions (the ROM's font code, Thumb, a call every few instructions;
the game's own pixel loop, four blocks a pixel), and the dispatcher, which takes a block's way out through a register
to the next block, 6.4% (`lookup_block` 3.3%, the dispatcher's code 3.1%).

Counted (31, below) under QEMU in the main menu: about 403,000 dispatches a second, 18,800 a frame, 5.7% of them
missing the dispatcher's fast table and looked up in the block map. A temporary trace of their targets, matched against
the firmware: 62% are returns (the instruction before the target is a call), 38% function entries, nearly all reached
through an import stub, `ldr rN, [pc, #k]; ldr rN, [rN]; bx rN`, which the ROM's Thumb libraries use for every call
into another library (the slot in the exporting library's export table) and the game for its imports (414 of them).

30. **A write to PC saves the flags before it tests the address** (0061). A BX, a BLX through a register and a load
    of PC tested the address's low bit (for the T bit) before saving the guest's flags, which the test had overwritten:
    a function ending in a compare and BX LR returned with the wrong N, Z, C and V. The calling convention keeps flags
    out of returns, so compiled code didn't notice; the differential test's new suite (33) found it.
31. **The dispatcher's counts** (0062). `EKA2L1_12L1R_TLB_STATS=1` logs the dispatcher's entries a second, its fast
    table's misses and the block map's lookups too; the counting code is emitted only with the switch on.
32. **A fast dispatch table the caches keep** (0063). The fast table had 64K slots, 512 KB, four times the console's
    L2 cache, indexed by the address's bits from bit 4 up: Thumb blocks under 16 bytes apart shared a slot. It has
    4,096 (32 KB) now, indexed by the bits from bit 1 up mixed with those from bit 14 up, right after the core state,
    so the dispatcher reaches a slot from CORE_STATE_REG: twelve host instructions, not sixteen. Misses in the QEMU
    main menu: 9,900 a second, from 22,800.
33. **Import stubs linked directly** (0064). A block that starts with an import stub is translated whole: the stub's
    register set to the target, read when translating, the T bit to the target's bit 0, and a direct link to it. The
    literal and the slot don't change while the stub's code is loaded (an import table is written as its library
    loads, an export table never; EKA2L1 patches the code it redirects, not the tables), and the block covers the
    literal, so that an IMB of the stub drops it. `EKA2L1_12L1R_STUB_LINKS=0` goes through the dispatcher. The
    differential test's new stubs suite calls an ARM or Thumb function through such a stub from ARM or Thumb code.

The differential test: 225,000 programs, 45,000 of them the stubs suite's, with the TLB filled once, flushed before
each program and never filled, all the same on 12L1R and dyncom. (A first version of the suite ran functions of the
other mode with that mode's pointer registers unset: their wild jumps crashed the test after about 5,000 programs, with
or without this round's changes. Executing garbage is outside what the test checks; the suite sets both modes'
pointers now.)

Under QEMU, the main menu: 300,000 dispatches a second (403,000), and 9.46 M instructions a frame (9.74 M; 9.57 with 32
alone, 9.58 with 33 switched off): 2.9% fewer, the same picture.

| Profiled, the same session | Round 10 | 30–33 |
|---|---:|---:|
| Character creation (30–60 s): frames a second | 19.5 | 19.7 |
| Character creation: console idle | 7.9% | 12.6% |
| Character creation: the emulator's processor time a frame | 42.1 ms | **39.3 ms** |
| The first room: processor time a frame | 37.5 ms | 37.1 ms |
| The street turning: processor time a frame | 38.1 ms | 38.1 ms |

Character creation takes 6.6% less processor time a frame, the room 1% less, the 3D view (which also dispatches about
300,000 times a second, with 2,300 misses, mostly returns) as much as before. The first room's screen dumps are byte
for byte round 10's, and so are the standing street's against round 10's build in the same session: the save
had moved on since round 10 (another spot outdoors, lighter: turning at the game's limit even with the profiler), so
the street compares only within the session.

**Next candidates**: returns, 62% of the dispatches: a return address stack would spare the dispatcher's lookup but
costs about as many instructions at each call, so it would gain only the dispatcher's cache misses; the menus' pixel
loop and the font code end a block at every branch and call (a conditional branch's way not taken could stay in the
block); Thumb code (the flags scan, stack runs and the decoder); the game's 12-bit frame.

## Blocks that go on past branches (patches 0065–0070)

A conditional branch ended a block: the block stored every guest register its cache held, and the way not taken went
on in another block, which loaded them again. In the menus that made blocks of a few instructions. The game's own
pixel loop (a palette entry looked up, a transparent one skipped, the drawing mode tested, the pixel stored) took four
blocks a pixel, and the ROM's font cache search in `fntstr.dll` (a Thumb loop over the cache's slots, comparing each
slot's font and size) five blocks a slot. At the pixel loop's block edges about ten guest registers were stored and nine
loaded a pixel, besides the cycle count's bookkeeping; the two loops took 18% of the emulator's time in character
creation (round 11's profile).

34. **The differential test's branches suite** (0065). Programs of forward branches only, ARM or Thumb: conditional ones
    over a few instructions or further, unconditional ones, calls of a function placed after the program's end,
    compares among them so that the branches go both ways, and data words after an unconditional branch, which jumps
    over them. Every branch goes forward and every call comes back, so each program ends at its last instruction.
35. **A range flush finds every block over the range** (0066). The block cache's range flush (an IMB, code unloaded)
    looked at the blocks starting in the range and at the one block before it, as PPSSPP's cache, where it came from,
    does. 12L1R's blocks overlap, one starting in the middle of another, and longer blocks would make it miss more: a
    block that started further below the range and ran into it kept its code after the guest's had changed. A block
    now covers at most 4 KB of guest code, and the flush looks that far below the range.
36. **A conditional branch's way not taken stays in the block** (0067). A conditional B to code further on, ARM or
    Thumb, no longer ends the block. Its way taken leaves out of line: a branch on the condition to code after the
    block's end, which stores the registers the cache holds dirty at the branch, saves the flags if the target reads
    them first, counts the cycles and goes on to the target's link. The way not taken goes on with the cache as it
    was: nothing stored, nothing loaded again. A branch back, a loop's, ends the block as before.
    `EKA2L1_12L1R_SIDE_EXITS=0` ends the block at the branch.
37. **A short jump forward followed within the block** (0068). An unconditional B at most 256 bytes forward no longer
    ends the block: the block goes on at its target, its guest range covering the bytes jumped over, so that a change
    there drops the block too. The ARM flags scan that lets a memory access leave the host flags unrestored when the
    guest sets them again before reading them (0052) took a B for the block's end, where the next block restores them
    from the core state; it follows such a jump now, as the block does (with the old scan, the flags read after a
    followed jump were a lookup's). `EKA2L1_12L1R_FOLLOW_JUMPS=0` ends the block at the jump.
38. **Short skips made conditional stretches** (0069). A conditional branch forward over at most 16 instructions makes
    them a conditional stretch, as ARM's conditional instructions are (0050): the branch is the stretch's skip
    branch, the skipped instructions run on the stretch's path, and both paths meet at the target in one state before
    the block goes on. Thumb code has no conditional instructions, so its compilers branch over one or two all the
    time. The skipped instructions are scanned first. Let in: instructions under no condition, conditional branches
    to the stretch's end or past it (side exits from the stretch's path), and a last way out (a branch, a call, a BX,
    a load or move of PC), after which nothing is looked at (the stretch's path leaves the block there, and the block
    goes on at the stretch's end for the path that skipped it); a jump to the stretch's end is followed. Anything
    else, and the branch is a side exit. `EKA2L1_12L1R_IF_CONVERT=0` makes every such branch a side exit.
39. **A stack run started in a skip stretch ends with it** (0070). The first console runs found the 3D room 2% slower.
    In its hottest loop (a texture span: a depth test, a texel looked up, a transparent one skipped) a stack run
    analysed from an access in a skip stretch went on past the stretch's end. Its prologue is on the stretch's path
    only, so the run ended where the paths meet, and the analysis's mark kept another from starting: the dozen stack
    accesses after the stretch took a TLB lookup each where they had been one load or store. A run started in a skip
    stretch now ends with it, and the next starts after it. The differential test didn't see it (the result was
    right, only slower); the branches suite's ARM programs hold stack accesses a third of the time since, SP set up
    as in the stack suite.

The main menu's blocks under QEMU, from the block map: the game's pixel loop is one block a pixel (26 instructions: a
transparent pixel leaves by a side exit, a drawing mode other than the plain copy by the skip stretch's ways out), and
the font cache search one block a slot (37 instructions, its rare ways out going to blocks of their own).

The differential test: 243,000 programs on 0065–0069, 143,000 of them the branches suite's, with the TLB filled once,
flushed before each program and never filled, and 80,000 more of the branches and stack suites on 0070 (TLB filled
and never filled), all the same on 12L1R and dyncom. Two mistakes put in on purpose, to check the suite reaches what
they break, were found at once: the old flags scan with jumps followed (the first divergence at the 169th program),
and a skip stretch whose path's way out didn't send the block on at the stretch's end (at the 17th).

Under QEMU, the main menu, the same picture each time:

| Instructions a frame | M |
|---|---:|
| Round 11's (36–38 switched off) | 9.48 |
| 37 alone | 9.21 |
| 36 and 37 | 8.49 |
| 36 and 38 | 8.02 |
| 36–38 | 7.76 |
| 36–39, the final build | **7.74** (−18%) |

On the console, round 12's OPK with 36–38 switched off (`EKA2L1_12L1R_SIDE_EXITS=0`, `FOLLOW_JUMPS=0`,
`IF_CONVERT=0`) and on, one after the other:

| Profiled, the same session | Off | On |
|---|---:|---:|
| Character creation (35–60 s): frames a second | 19.7 | 20.4 |
| Character creation: console idle | 12.1% | 19.1% |
| Character creation: the emulator's processor time a frame | 40.1 ms | **35.0 ms** |
| The first room (145–225 s): frames a second | 20.1 | 20.2 |
| The first room: console idle | 15.2% | 17.2% |
| The first room: processor time a frame | 37.3 ms | **36.1 ms** |

Character creation takes 12.5% less processor time a frame and now runs at the game's limit with a fifth of the time
to spare; the room takes 3% less. The street turning, measured before 39 against round 11's OPK in the same session,
was as before (37.5 and 37.4 ms a frame). Every screen dump is byte for byte round 11's: the standing street's (before
39), and character creation's and the room's (with 39, the switches off and on).

**Next candidates**: stack runs that go on past side exits and skip stretches without SP changes (a run still ends at
every branch, so the room's hottest loop starts several a pixel); a side exit's taken way through the link's own stub
(one jump fewer); returns, 62% of the dispatches; Thumb code (the flags scan, stack runs and the decoder); the game's
12-bit frame.
