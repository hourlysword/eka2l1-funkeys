# eka2l1-funkeys (EKA2L1 - FunKey S)

This project is a port of [EKA2L1](https://github.com/EKA2L1/EKA2L1), the Symbian OS and N-Gage emulator, to the
[FunKey S](https://www.funkey-project.com/), for N-Gage games on its buttons.

![release](https://img.shields.io/github/v/release/hourlysword/eka2l1-funkeys)
![platform](https://img.shields.io/badge/platform-FunKey_S-blue)
![licence](https://img.shields.io/badge/licence-GPL--3.0--or--later-blue)

## Features

- **N-Gage games on the FunKey S:** EKA2L1 runs the N-Gage's own system from your firmware dump, and the game cards
  you dump from your N-Gage.
- **Full speed in Game A:** the game's own limit of 20 frames a second in its menus, its rooms and outdoors, on the
  console's single core.
- **Sound:** music and sound effects are supported.
- **Display modes:** a few different display modes: the original aspect ratio, zoomed to the screen's height, or stretched.
- **FunKey menu:** A Funkey OS style menu with: volume, brightness, aspect ratio, the controls and exit game.
- **Installs itself:** the first start installs the N-Gage OS from your own firmware dump and copies a game card if applicable; later starts will boot straight to your installed game.
- **Launchers:** supports both GMenu2X and RetroFE.

**NOTE** No firmware/games/apps are included. You need your own N-Gage firmware dump and your own game cards, dumped from an N-Gage you own. This repository holds no firmware and no game
data, and EKA2L1 itself is fetched from upstream: the changes from this project are a patch series on it.

## Limitations/Considerations

- Currently only tested with one game. Other N-Gage games and apps are untested.
- No MIDI music for now: the release carries no MIDI sound bank, so music a game plays as MIDI stays silent (the game tested plays none). A freely licensed bank, or support for one of your own, may come later.
- The CPU overclocks to 1296 MHz while EKA2L1 is running (warmer, shorter battery life) and goes back to its usual clock afterwards. A text file `FunKey/eka2l1/launcher.cfg` with the line `cpu_mhz=1008` keeps the usual clock (480 to 1296 MHz in increments of 48; 0 leaves the clock alone).
- The power button and the lid were tried in a test VM only: there the game stops, its files are written, and the console powers off within FunKey-OS's time. Not yet tried on a console.
- No save states: after a power-off, the game starts again from its title (its own saves are kept).
- If you start it from the RetroFE launcher, it will launch the last game/app you selected by default. If you'd like to switch the game/app to a different one you need to launch it through GMenu2x for full file browser support.
- The first start installs the N-Gage OS (about 10 seconds) and copies the game card. The screen is blank during this process so please do not power it off.
- Tested on stock FunKey-OS 2.3.0 and on my custom Funkey OS build (Mollusk-OS)

## Install

1. Copy `EKA2L1.opk` and `EKA2L1.png` (its picture in RetroFE) into the **Native games** folder of the FunKey while it's mounted to your PC.
2. Copy your N-Gage firmware dump (a file ending in `.rom`) into the folder `FunKey/eka2l1`, and each game card, as a
   folder, into a folder named `N-Gage` at the top of the share.
3. Start EKA2L1 from GMenu2X (among the emulators, then pick the game's `.APP` file in
   `N-Gage/<game>/system/apps/<app>/`), or from RetroFE's Native games. The very first start installs the N-Gage from
   the firmware dump (about 10 seconds: the `.rom` file can be deleted afterwards) and copies the game card;
   later starts are quicker and boot straight to the game.

## Controls

| FunKey | In play (the N-Gage key, and what it does in Game A) | In the game's menus |
|---|---|---|
| D-pad | the arrows: move and turn | move, type |
| A | 5: attack | select |
| B | right soft key | back |
| X | 3: interact | |
| Y | 0: cycle items | |
| L | 7: combat | |
| R | 9 | |
| Start | left soft key: options | menus |
| Fn | # | |
| Fn + Left, Down, L, R, Right | 1, 2, 4, 6, * | |
| Menu | the FunKey menu (the game waits) | |

The FunKey menu: VOLUME and BRIGHTNESS (Left and Right, kept for the next boot), ASPECT RATIO (ORIGINAL, the phone's
screen at its size; ZOOMED to the screen's height; or STRETCHED; kept for the next start), CONTROLS (what each button
is on the N-Gage) and EXIT GAME (A, then A again). Up and Down move between them, and Menu again goes back to the
game.

## How it's made

- **EKA2L1 at a pinned commit, changed by a patch series:** 70 patches add a headless build for the FunKey, a
  software graphics driver (the console has no GPU), an ALSA sound driver and a FunKey frontend with FunKey-OS's
  power-off, CPU clock and menu.
- **A recompiler tuned for the console's Cortex-A7:** EKA2L1's ARM-to-ARM recompiler, 12L1R, was profiled on the
  console host instruction by host instruction. A guest memory access went from about 28 host instructions to 3: a
  flat table of host offsets, read with one load, and a miss that faults into a signal handler instead of costing a
  compare at every access.
- **A differential test:** random ARM and Thumb programs run through the recompiler and through EKA2L1's interpreter,
  their results compared: hundreds of thousands of programs in each round since it was written, and every speed
  change also kept the console's screen dumps byte for byte the same.

The full write-ups are in [docs/](docs/).

## Layout

| Path | What |
|---|---|
| `docs/` | the plan, the hardware notes, one write-up per milestone, building and testing (`development.md`) |
| `patches/eka2l1/` | our changes to EKA2L1, as a `git am` series on the pinned commit |
| `scripts/` | `env.sh` (paths), `fetch-upstream.sh`, `export-patches.sh`, `build.sh funkey\|host` |
| `scripts/funkey/` | the FunKey SDK and GCC 14 (`get-sdk.sh`, `build-gcc.sh`), correct maths (`build-libm.sh`), ELF checks, the CPU clock tool, `make-opk.sh` (the OPK and its RetroFE picture, with the licence notices from `licenses.sh`), `make-release.sh` (a release, built from what is committed), `make-kit.sh` (a kit for console tests), QEMU |
| `scripts/vm/` | a FunKey test VM: the OPK run as FunKey-OS runs it, buttons pressed at set times, screen dumps, the sound recorded, the memory sampled under a cap |
| `scripts/measure/` | instructions counted under `qemu-arm` (armprof), and per frame |
| `scripts/device/` | running on the console over its USB network: scripted keys, memory, screen dumps, profiles (`fkprof`), the recompiled code's samples by host instruction |
| `opk/` | the OPK's launcher and desktop entry, and its picture (`eka2l1-icon.png`, shrunk by `make-icons.py` to GMenu2X's icon and RetroFE's picture) |
| `cmake/` | the FunKey toolchain |

Builds run in WSL (Debian) as root: the upstream checkout and the builds live in `~/eka2l1-funkeys-work`, on WSL's
own filesystem. Needed there: CMake, Ninja, Python 3, curl, qemu-user, and the FunKey SDK and a GCC 14 for the
FunKey (`scripts/env.sh` says where it looks for them; the first two commands set them up otherwise):

```bash
bash scripts/funkey/get-sdk.sh    # the FunKey SDK
bash scripts/funkey/build-gcc.sh  # GCC 14 for the FunKey (30 to 60 minutes)
bash scripts/fetch-upstream.sh    # EKA2L1 at the pinned commit, its submodules and the patches, on branch funkey
bash scripts/build.sh funkey      # ~/eka2l1-funkeys-work/build-funkey/bin/eka2l1_funkey
bash scripts/funkey/make-opk.sh   # out/EKA2L1.opk and out/EKA2L1.png
```

Working on the patches, the frontend's options and the test tools: [docs/development.md](docs/development.md).

## Contact

hourlysword.dev@gmail.com: bugs, suggestions, rights-holder requests. Feel free to start an issue here on the github page as well for bugs, feature requests, ports to other platforms, etc.

## Credits

- [EKA2L1](https://github.com/EKA2L1/EKA2L1) by the EKA2L1 team: the Symbian OS and N-Gage emulator this port builds
  on.
- Libraries built into the program, most of them through EKA2L1: [libarchive](https://libarchive.org),
  [bzip2](https://sourceware.org/bzip2/), [Capstone](https://www.capstone-engine.org),
  [cubeb](https://github.com/mozilla/cubeb),
  [fmt](https://github.com/fmtlib/fmt), [FreeType](https://freetype.org), [GLM](https://github.com/g-truc/glm),
  [libfat16](https://github.com/Vita3K/libfat16), [libpng](http://www.libpng.org/pub/png/libpng.html),
  [libtess2](https://github.com/memononen/libtess2), [libuv](https://libuv.org) and
  [uvw](https://github.com/skypjack/uvw), [LunaSVG](https://github.com/sammycage/lunasvg) and
  [PlutoVG](https://github.com/sammycage/plutovg), [Mbed TLS](https://www.trustedfirmware.org/projects/mbed-tls/),
  [miniBAE](https://github.com/EKA2L1/miniBAE), [MiniUPnP](https://miniupnp.tuxfamily.org),
  [pugixml](https://pugixml.org), [RE2](https://github.com/google/re2),
  [RectangleBinPack](https://github.com/juj/RectangleBinPack), [spdlog](https://github.com/gabime/spdlog),
  [SQLite](https://sqlite.org), [stb_image and stb_truetype](https://github.com/nothings/stb),
  [thread-pool](https://github.com/bshoshany/thread-pool), [TinySoundFont](https://github.com/schellingb/TinySoundFont),
  [xxHash](https://github.com/Cyan4973/xxHash), [XZ Utils](https://tukaani.org/xz/) (liblzma),
  [yaml-cpp](https://github.com/jbeder/yaml-cpp), [zlib](https://zlib.net), the maths functions of
  [musl](https://musl.libc.org), and the menu's fallback font, [font8x8](https://github.com/dhepper/font8x8) by
  Daniel Hepper. Their licence notices travel with the program, in the OPK's `licenses` folder.

## License

GPL-3.0-or-later ([LICENSE](LICENSE)), the same as EKA2L1: this repository's patches, scripts, launcher files and
documentation. The patches change EKA2L1's code (© the EKA2L1 team, GPL-3.0-or-later); a few FunKey-OS files from my
other projects keep their GPL-2.0-or-later notice. The N-Gage firmware and Game A belong to their owners and are not
covered: none of either is here. This project is not affiliated with or endorsed by the EKA2L1 team, Nokia, or any
game's publisher.
