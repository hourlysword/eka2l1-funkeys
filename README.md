# eka2l1-funkeys (EKA2L1 - FunKey S)

This project is a port of [EKA2L1](https://github.com/EKA2L1/EKA2L1), the Symbian OS and N-Gage emulator, to the
[FunKey S](https://www.funkey-project.com/), for N-Gage games on its buttons.

## Features

- **N-Gage games on the FunKey S:** EKA2L1 runs the N-Gage's own system from your firmware dump, and the game cards
  you dumped from your N-Gage. It was built and measured with one 3D game, Game A.
- **Full speed in Game A:** the game's own limit of 20 frames a second in its menus, its rooms and outdoors, on the
  console's single core.
- **Sound:** music and effects through the console's speaker.
- **Display modes:** the phone's screen at its own size, zoomed to the screen's height, or stretched.
- **FunKey menu:** volume, brightness, aspect ratio, the controls and exit game, in the style of FunKey-OS's own
  emulators. The game pauses, its clock too, while the menu is open.
- **Installs itself:** the first start installs the N-Gage from your firmware dump and copies the game card; later
  starts go straight to the game.
- **Launchers:** an EKA2L1 entry in both GMenu2X and RetroFE, with its own picture.

**NOTE** No firmware and no games are included, and none ever will be. You need your own N-Gage firmware dump (a
`.rom` file) and your own game cards, dumped from an N-Gage you own. This repository holds no firmware and no game
data, and EKA2L1 itself is fetched from upstream: the changes from this project are a patch series on it.

## Limitations/Considerations

- Tested with one game, Game A, from its first start through character creation into its first rooms and outdoors.
  Other N-Gage games are untried.
- The CPU runs at 1296 MHz while a game plays (warmer, shorter battery life) and goes back to its usual clock
  afterwards. A text file `FunKey/eka2l1/launcher.cfg` with the line `cpu_mhz=1008` keeps the usual clock (480 to
  1296 MHz in steps of 48; 0 leaves the clock alone).
- The power button and the lid were tried in a test VM only: there the game stops, its files are written, and the
  console powers off within FunKey-OS's time. Not yet tried on a console.
- No save states: after a power-off, the game starts again from its title (its own saves are kept).
- Started from RetroFE, which gives it no file, EKA2L1 plays the game card installed last (the first one in the
  `N-Gage` folder the very first time). GMenu2X lets you pick the card.
- The first start installs the N-Gage (about 10 seconds) and copies the game card, with nothing on the screen while
  the card copies.
- Tested on stock FunKey-OS 2.3.0 and on a custom FunKey-OS build.

## Install

1. Copy `EKA2L1.opk` and `EKA2L1.png` (its picture in RetroFE) into the **Native games** folder of the FunKey's USB
   share.
2. Copy your N-Gage firmware dump (a file ending in `.rom`) into the folder `FunKey/eka2l1`, and each game card, as a
   folder, into a folder named `N-Gage` at the top of the share.
3. Start EKA2L1 from GMenu2X (among the emulators, then pick the game's `.APP` file in
   `N-Gage/<game>/system/apps/<app>/`), or from RetroFE's Native games. The very first start installs the N-Gage from
   the firmware dump (about 10 seconds, once: the `.rom` file can be deleted afterwards) and copies the game card;
   later starts go straight to the game.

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
- **From 3.7 to 20 frames a second:** the first room ran at 3.7 frames a second on the console at first. Twelve
  rounds of measured changes, to the recompiler, the window server's frame pacing, the timer and the picture path,
  brought it to the game's own limit.
- **A recompiler tuned for the console's Cortex-A7:** EKA2L1's ARM-to-ARM recompiler, 12L1R, was profiled on the
  console host instruction by host instruction. A guest memory access went from about 28 host instructions to 3: a
  flat table of host offsets, read with one load, and a miss that faults into a signal handler instead of costing a
  compare at every access.
- **Blocks that run past branches:** a conditional branch's way not taken stays in the recompiled block, and a short
  skip becomes a conditional stretch; the menus' pixel loop went from four blocks a pixel to one.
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
| `scripts/funkey/` | the FunKey SDK and GCC 14 (`get-sdk.sh`, `build-gcc.sh`), correct maths (`build-libm.sh`), ELF checks, the CPU clock tool, `make-opk.sh` (the OPK and its RetroFE picture), `make-kit.sh` (a kit for console tests), QEMU |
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

hourlysword.dev@gmail.com: bugs, suggestions, rights-holder requests. Issues are welcome here too.

## Credits

- [EKA2L1](https://github.com/EKA2L1/EKA2L1) by the EKA2L1 team: the Symbian OS and N-Gage emulator this port builds
  on.
- Libraries built into the program, most of them through EKA2L1: [libarchive](https://libarchive.org),
  [bzip2](https://sourceware.org/bzip2/), [cubeb](https://github.com/mozilla/cubeb),
  [fmt](https://github.com/fmtlib/fmt), [FreeType](https://freetype.org), [GLM](https://github.com/g-truc/glm),
  [libfat16](https://github.com/Vita3K/libfat16), [libpng](http://www.libpng.org/pub/png/libpng.html),
  [libtess2](https://github.com/memononen/libtess2), [libuv](https://libuv.org) and
  [uvw](https://github.com/skypjack/uvw), [LunaSVG](https://github.com/sammycage/lunasvg) and
  [PlutoVG](https://github.com/sammycage/plutovg), [Mbed TLS](https://www.trustedfirmware.org/projects/mbed-tls/),
  [miniBAE](https://github.com/EKA2L1/miniBAE), [MiniUPnP](https://miniupnp.tuxfamily.org),
  [pugixml](https://pugixml.org), [RE2](https://github.com/google/re2),
  [RectangleBinPack](https://github.com/juj/RectangleBinPack), [spdlog](https://github.com/gabime/spdlog),
  [SQLite](https://sqlite.org), [stb_truetype](https://github.com/nothings/stb),
  [xxHash](https://github.com/Cyan4973/xxHash), [XZ Utils](https://tukaani.org/xz/) (liblzma),
  [yaml-cpp](https://github.com/jbeder/yaml-cpp), [zlib](https://zlib.net), the maths functions of
  [musl](https://musl.libc.org), and the menu's fallback font, [font8x8](https://github.com/dhepper/font8x8) by
  Daniel Hepper.

## License

GPL-3.0-or-later ([LICENSE](LICENSE)), the same as EKA2L1: this repository's patches, scripts, launcher files and
documentation. The patches change EKA2L1's code (© the EKA2L1 team, GPL-3.0-or-later); a few FunKey-OS files from my
other projects keep their GPL-2.0-or-later notice. The N-Gage firmware and Game A belong to their owners and are not
covered: none of either is here. This project is not affiliated with or endorsed by the EKA2L1 team, Nokia, or any
game's publisher.
