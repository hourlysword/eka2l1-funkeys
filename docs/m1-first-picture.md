# M1: the first picture (2026-10-26)

What it took to get from "it cross-compiles" to Game A's 3D view on the host build of the FunKey frontend, in
one evening, and what was learned. Everything here ran on the Linux PC build (`scripts/build.sh host`, the dyncom
interpreter); the console comes in M3.

## The files

My own files live in the ignored `rom/` folder (which they are, a local `game-labels.md` says): a device
firmware dump, also as an EKA2L1 data folder made on Windows, and Game A's card as an archive (a split RAR set,
extracted to `rom/game-a/` with Windows 7-Zip, since WSL's 7z lacks the RAR codec: 1,940 files, 23 MB, installed onto
E: with `--game`). The device was installed from the firmware dump with `--install-rom`; the pre-made data folder must
not be used (below).

Installing the device from the ROM is the only path that works on Linux. EKA2L1's start-up rescans `drives/z`, and
when its product-info probe fails on a folder (it looks for `resource/versions/*.txt` or `system/install/dev*.sis`,
with lower-case names) it **deletes** that device's `roms/` and `drives/z/` folders as "broken". A data folder made on
Windows has `System` and its `roms/<firmware code>` folder in upper case, so on a case-sensitive filesystem it is
deleted on first start. `--install-rom` extracts the ROM itself into lower-case `drives/z/<code>` and `roms/<code>`,
which the rescan accepts.

## What stood between the build and the picture

In the order they were found; each is in the patch series or the frontend.

1. **Shutdown hung or crashed.** The frontend joined the OS thread before aborting the graphics driver, and
   destroyed the drivers before the system. The Qt frontend's order (abort the graphics driver, join the OS thread,
   destroy the system, then the drivers) fixed both.
2. **The media server died: "Unable to load LDD audio".** EKA2L1 replaces several phone DLLs with its own
   (`patch/*.dll`), loaded from the working directory; the Qt frontend copies them from its install folder into the
   data folder, mine did not, so the game used the ROM's `mediaclientaudio.dll`. The frontend now copies `patch/`,
   `resources/`, `scripts/`, `compat/` (if missing) and `panic.json` from beside its executable at every start.
3. **"Unable to create new DSP out stream"**, then the game's audio thread crashed. The DSP output stream exists
   only with FFmpeg, except for a PCM-only version gated to iOS. Patch 0005 opens that gate to every build without
   FFmpeg. With it the audio stream starts (cubeb found WSLg's PulseAudio, so host runs have sound).
4. **Keys skipped the title but did nothing in menus.** A `key_raw` input event's code is taken by the window
   server as the Symbian scan code itself; only `key` events go through the configuration's key table. The frontend
   sent Linux codes as `key_raw`. Fixed by sending `key` events.
5. **The default key table** followed Game A's own tutorial (5 selects and attacks, 3 interacts, 0 cycles,
   7 acts in combat): A, X, Y and L send those digits; B and Start are the soft keys.

6. **The ARM build died with an illegal instruction the moment guest code ran.** QEMU's instruction trace put a
   `udf #0` inside `get_arm_decode_table`, the 12L1R recompiler's own table builder: a trap GCC plants where it
   proves a code path undefined. `arm_BKPT` (and `thumb16_BKPT`) take no handler arguments, but their bit strings
   named argument fields, so the builder wrote those fields' masks into a zero-length array. The 32-bit Android
   build never saw it (clang, and the write lands harmlessly on the stack); GCC 14 compiles the code for the first
   time here. Patch 0006 marks those fields as ignored.
7. **`--no-audio` crashed the ARM build in the DSP stream** once the PCM stream existed with no driver behind it.
   Patch 0007 adds a null audio driver (streams pull samples at their rate and discard them); the frontend uses it
   for `--no-audio` and when cubeb cannot open a device, so a guest always has a driver.

For scripted runs on a PC or under QEMU the frontend grew `--keys` (timed presses with a hold time), `--shots`
(timed screenshots) and `--cpu` (the recompiler or the interpreter), the `fakekeys` idea of my other projects.

## What the software driver drew right at the first attempt

The title screen, the logos, the copyright text, the story slides with their fades, the main menu with its
highlight, the options screen with sliders, the character pages with long text, the name grid, and the 3D view of
the starting room with the HUD, then the tutorial boxes. No artefact was seen in any of about 90 screenshots. Speed
on the PC is not a measurement (the interpreter runs the guest; about 20 frames a second were presented).

## Game A's screens, for scripts

Title (any key) → logos → copyright → story slides (B skips one each) → main menu (idle for about 20 s and the
slides play again) → new game → character creation (choices with left/right and 5; a name grid where 5 types and
Done is four rows down) → start → the room, with tutorial boxes closed by 5.

A run that reaches the room from a fresh data directory on the PC (timings for the host build; the game card is
installed on the way):

```bash
eka2l1_funkey --data RUN --fbdev none --seconds 70 --screenshot out.png --shots 62 \
  --keys 8.5:a:0.08,9.5:a:0.08,11:b:0.08,12:b:0.08,13:b:0.08,14:b:0.08,15:b:0.08,16:b:0.08,17:b:0.08,18:b:0.08,19:b:0.08,20:b:0.08,21:b:0.08,24:a:0.08,27:a:0.08,32:a:0.08,36:a:0.08,42:a:0.08,44:down:0.08,45:down:0.08,46:down:0.08,47:down:0.08,49:a:0.08,54:down:0.08,56:a:0.08 \
  --game rom/game-a
```

## The ARM build under QEMU

With patches 0006 and 0007 the FunKey binary (GCC 14, musl, the 12L1R recompiler) runs Game A under
`qemu-arm -cpu cortex-a7` with the SDK's sysroot: copyright screen, main menu and story slides drawn as on the PC,
four minutes without a fault. The frame rate (4-8 presented a second) and the resident set (QEMU's own, about
240 MB) say nothing about the console; the measurement is M2's VM. To run it:

```bash
scripts/funkey/qemu-funkey.sh ~/eka2l1-funkeys-work/build-funkey/bin/eka2l1_funkey --data RUN --install-rom rom.ROM
scripts/funkey/qemu-funkey.sh ~/eka2l1-funkeys-work/build-funkey/bin/eka2l1_funkey --data RUN --fbdev none --no-audio   --seconds 240 --screenshot out.png --shots 30,120 --keys 20:a,25:a --game rom/game-a
```

## Open points carried into M2

* The EKA1 application list comes back empty (`--list-apps`: 0 registrations), so a game picker on the console
  will have to scan `E:\System\Apps` itself or launch by the card's UID as now.
* Memory on the PC build (55-58 MB resident, x86-64 with PulseAudio) says nothing about the console: the ARM build
  in my other projects' VM under a cgroup cap is the measurement.
* Nothing presents when no application is launched: EKA2L1 runs no shell. A game must be given.
* The screen is drawn centred at 176×208; the fit-to-height mode is untested on a picture.
