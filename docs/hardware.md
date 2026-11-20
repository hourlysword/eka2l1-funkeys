# FunKey S: what matters for a Symbian emulator

The console and FunKey-OS were measured on a real FunKey S in my other FunKey S
projects: the SoC, clocks, RAM, screen, sound, amplifier, buttons, the overlay, the
menu of FunKey-OS's emulators, the maths-function bug, the input_event layout, the
CPU's speed, the power-off protocol and the ALSA details.

This file only lists what shapes this port.

| Fact | Impact on EKA2L1 |
|---|---|
| One Cortex-A7 (ARMv7VE, NEON, VFPv4) at 1008 MHz, 1296 MHz at the same voltage; my other projects measured about 490 M instructions/s with the CPU really at about 780 MHz, about 770 M/s at a real 1296 MHz | A 32-bit ARM host: EKA2L1 selects its 12L1R recompiler. An N-Gage ran a 104 MHz ARM9; the recompiled guest should run well above the original's speed. The launcher raises the clock while a game runs (`cpuclock`, which leaves the clock alone if the registers don't read as a V3s's). Game A's cost per frame: [m2-measurements.md](m2-measurements.md). |
| 64 MB RAM, about 46 MB free once FunKey-OS is up; 128 MB swap on the SD card | Measured in the test VM under a 46M cgroup cap without swap: Game A's anonymous memory is 26–28 MB, with about 15 MB of page cache beside it; it fits ([m2-measurements.md](m2-measurements.md)). The ROM is mapped from its file; code cache and guest chunks are reserved but committed lazily. |
| No GPU; the display engine drives a 240×240 RGB565 panel over SPI (`fbtft`, ST7789V); the driver reports more memory and virtual height than the frames it backs, and touching past the first frame is a bus error | No OpenGL: a software graphics driver presents to `/dev/fb0`. N-Gage games are 176×208 and fit the screen 1:1 or scaled to the height. One page, panned after every frame so that the driver sends each frame once (as in my other projects). |
| Buttons arrive as keyboard keys from `fkgpiod` on a virtual keyboard (`u d l r a b x y m n s k q`, Fn combos `h i j v o`) | Read from `/dev/input/eventN` (the 16-byte event layout, `cmake/funkey-include`); mapped to Symbian scan codes with a held-button layer for the N-Gage keypad. |
| Speaker on the right channel only; ALSA `default` adds L+R, which clips, and has no dmix (one PCM at a time); the amplifier is off after RetroFE and buzzes when on | An ALSA driver of our own opens the device once and mixes the game's streams itself (patch 0010); (L+R)/2 to the right channel; `audio_amp on` at start. |
| musl 1.2.1, GCC 10.2 in the SDK; the libc's maths functions are wrong; `posix_memalign` crashes on failure | GCC 14 cross toolchain, static everything but `libc.so`; `libfkm.a` linked whole; allocations kept inside the budget. |
| Power button: 0.1 s before `powerdown` acts; lid: 3 s before power is cut; launchers record the game's PID, which the power-off signals (SIGUSR1) | A real-time signal thread takes the power-off over, syncs the game's files and exits inside a watchdog. |
| The display driver has a text overlay (`/sys/class/graphics/fb0/notification`) | Messages ("Saved", errors) without drawing them ourselves. |
| Launchers set `HOME=/mnt/FunKey`; the share is FAT32 (case-insensitive) | Everything in `FunKey/eka2l1`; Symbian's own file names are case-insensitive, which suits FAT. Game saves fsynced on close before a power-off. |
| No RTC battery: the clock starts in 1970 at every boot | Symbian apps that show the date will show 1970; harmless for Game A. |
