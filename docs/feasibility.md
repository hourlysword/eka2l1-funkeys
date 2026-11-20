# Feasibility: EKA2L1 on the FunKey S, for Game A

Written 2026-10-26 from a read of EKA2L1's source at the commit this project pins
(`d55da28`, master of that day) and of my other FunKey S projects. Nothing here
has been run on a FunKey yet; where a number is an estimate it says so. The earlier
notes (my first question) are revised below where the source says otherwise.

## Verdict

**Do-able, and better placed than the first notes said.** The three blockers those
notes listed were graphics, RAM and the CPU backend. The source changes two of
them:

| Concern | First notes | What the source says |
|---|---|---|
| CPU backend | "Dynarmic has no 32-bit host; build on the dyncom interpreter, 5–10% of native, borderline for Game A's software 3D" | EKA2L1 has **12L1R**, its own ARM-to-ARM dynamic recompiler for 32-bit ARM hosts, used by the 32-bit Android build. It is picked automatically when the compiler defines `__arm__` (`src/emu/cpu/CMakeLists.txt`, `arm_factory.cpp`). Game A's guest code will be recompiled, not interpreted. The "native execution" escape hatch in the notes is not needed. |
| Graphics | "OpenGL 3.2 required; write a new software-rasterizer backend for the GDI layer" | Still true, but smaller than it sounded. Drawing goes through a command list (`drivers::graphics_command_builder`) to a `graphics_driver`; the 2D path (window server, font server, screen) uses about twenty "immediate mode" commands: bitmaps (create, update, resize, read, destroy, bind), clear, brush colour, draw bitmap with an optional mask, rectangle, line, polygon, pen style, clipping, viewport, blend formula, a few state toggles, present. The GLES 1/2 and OpenVG commands come only from the dispatcher's GLES emulation, which an N-Gage 1 game never calls. A 2D software backend is a few thousand lines next to a 2,100-line OpenGL backend and 1,300 lines of shared code. |
| RAM | "64 MB total; a real squeeze" | Unmeasured, still the main risk. See below. |

For Game A in particular the notes' reasoning holds: the game's 3D is its own
software rasterizer running as guest ARM code, drawn into a 176×208 bitmap that the
EKA1 screen driver (EKA2L1's `scdv` patch DLL) hands to the window server as a
buffer upload and one blit (`services/src/window/screen.cpp`,
`sync_screen_buffer_data`). The emulator's graphics work per frame is one 176×208
texture upload and one scaled copy to 240×240. The CPU work is the game itself,
now recompiled. EKA2L1 already runs the game: its 0.0.8 changelog fixed the game's
audio stutter by emulating EKA1 audio latency.

## What the FunKey gives and takes

The hardware is the same as for my other FunKey S projects ([hardware.md](hardware.md)): one
Cortex-A7 at 1008 MHz (1296 while playing), about 46 MB free of 64, no GPU, a
240×240 RGB565 screen, buttons that arrive as keyboard keys, a right-channel
speaker, musl 1.2.1 with wrong maths functions, 128 MB of swap. The screen is the
one piece of luck: 176×208 N-Gage games fit a 240×240 screen without scaling
artefacts (centred, or scaled 240/208 = 1.15× to fill the height).

## Risks, in order

1. **Memory (medium, measurable early).** EKA2L1 was built for PCs and phones with
   gigabytes. Favourable: the ROM is memory-mapped from its file (file-backed pages
   come from the SD card on demand, not from RAM), guest chunks are reserved and
   committed lazily (`mem/src/model/multiple/chunk.cpp`), and the 12L1R code cache
   (32 MB reserved, `block_gen.cpp`) is only backed as it fills. Unfavourable: a
   Symbian kernel, a dozen servers, a font cache and a bitmap cache of C++ objects,
   plus the emulator's own threads. Expect 20–35 MB resident with Game A, which
   fits, but that is an estimate. The QEMU test VM of my other projects runs an OPK
   under a cgroup memory cap, so this is measured before any console time, and the
   32 MB code cache can be cut to 8.
2. **12L1R maturity (medium).** It ships in the 32-bit Android build, so it runs
   real games, but it has far fewer users than dynarmic. Failures would show as
   wrong behaviour in Game A specifically. Mitigation: the dyncom interpreter is
   always compiled in as a fallback (slow but correct), and EKA2L1 has a dyncom
   differential test. Also check that 12L1R's calls into C are safe when the
   program is Thumb-2 (`BL` cannot change instruction set; my other projects hit the
   same thing in its JIT). The build starts in ARM mode to avoid the question.
3. **Cross-compiling 27 third-party libraries under musl with GCC 14 (low–medium,
   a matter of hours).** libuv, re2, mbedtls, freetype, libarchive, xz, lunasvg,
   cubeb, miniupnp, yaml-cpp, spdlog, capstone and the rest. Each may have a
   glibc-only call (my other projects hit `qsort_r`). The EKA2L1 code itself targets
   Android's bionic on 32-bit ARM, which is closer to musl than glibc is.
4. **Qt reaches outside the Qt frontend (low).** Only two files: the desktop camera
   backend (optional already) and TLS certificate trust on Linux
   (`drivers/src/network/tls_trust_qt.cpp`; a null version suffices, Game A has
   no network). The rest of the emulator builds without Qt, as the Android and iOS
   frontends prove.
5. **Audio (low).** cubeb's ALSA backend loads the console's libasound at run time,
   as SDL does in my other projects. If cubeb gives trouble, `audio_output_stream` is
   a small interface, and my other projects have an ALSA output in plain C++.
6. **Controls (low, ergonomic).** An N-Gage has a 12-key keypad, two soft keys, a
   D-pad with a centre press and a Clear key. The FunKey has a D-pad, A/B/X/Y,
   L/R, Start, Fn and Menu. Game A is playable on fewer keys than that with a
   held-button layer for the numbers; the mapping is a per-game table in the
   frontend's configuration, not an emulator change.
7. **Power-off (low).** FunKey-OS gives a program about two seconds before the
   lid or button cuts power. Symbian games save to files themselves; the frontend
   has to exit cleanly (flush and `fsync` the drive folders) within that time. The
   my other projects' takeover code (a real-time signal thread with a watchdog) carries
   over. Save states for a resume on the next boot are a later question: EKA2L1
   has a serializer interface (`system::do_state`) whose completeness is unknown.

## Out of scope

* Any game that uses OpenGL ES or OpenVG (most N-Gage 2.0 and S60v3+ 3D games):
  there is no GPU, and a software GLES is a different project.
* S60v5 and later (touch screens): the FunKey has no touch screen.
* Lua scripting (LuaJIT): built out, as the iOS build does; EKA2L1's built-in
  native game patches stay. No compatibility script in `miscs/compat` targets
  Game A.
* Sound and video formats that need FFmpeg (MP3, AAC, AMR, 3GP video) in the first
  builds. Game A's audio is EKA1 `mediaclientaudio`-era, served by the built-in
  paths. FFmpeg is a later option (my other projects cross-built FFmpeg 3.0.2 for
  this console).
* Shipping any Symbian ROM or game data. The player supplies an N-Gage ROM dump and
  their own Game A game card; EKA2L1 installs both (`install_rom`,
  `install_ngage_game_card` in `system/src/epoc.cpp`).

## Effort compared with my other projects

In my other projects the main mountain was a 3D software renderer written from
scratch and tuned in NEON, or a renderer plus a memory diet. Here the
renderer is a 2D blitter, and the emulator's CPU core needs no new work. The
larger share is build and integration: a headless FunKey build option across
EKA2L1's CMake tree, the software driver, a frontend of about the Android one's
size (1,900 lines, largely reusable logic), and the FunKey-OS plumbing the earlier
ports already solved. A first picture of the N-Gage menu under QEMU is a matter of
weeks of evenings; Game A playable on the console depends on the memory
measurement, which comes right after.
