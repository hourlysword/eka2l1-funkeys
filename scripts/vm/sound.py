#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Report what the test VM's sound card played (run.sh records it to a WAV file).

usage: scripts/vm/sound.py <run.wav>

Prints the loudness (RMS, and the peak in brackets) of each channel for every
second that isn't silent, then each channel's peak over the whole recording.
FunKey-OS's /etc/asound.conf, in the VM as on the console, adds both channels
into the right one (the speaker's) and leaves the left one silent; on a FunKey
the emulator's ALSA driver writes (L+R)/2 to the right channel and nothing to
the left, so that sum can't clip. A recording with sound on the left channel
means that mix is not in place.

From my other FunKey S projects.
"""
import math
import struct
import sys
import wave


def main():
    if len(sys.argv) != 2:
        raise SystemExit(__doc__)
    with wave.open(sys.argv[1]) as w:
        channels, width, rate, frames = w.getnchannels(), w.getsampwidth(), w.getframerate(), w.getnframes()
        data = w.readframes(frames)
    if channels != 2 or width != 2:
        raise SystemExit(f"sound: {channels} channel(s) of {8 * width} bits: expected 16-bit stereo")
    loud = []
    peaks = [0, 0]
    for second in range(math.ceil(frames / rate)):
        chunk = data[second * rate * 4 : (second + 1) * rate * 4]
        samples = struct.unpack(f"<{len(chunk) // 2}h", chunk)
        rms = [math.sqrt(sum(v * v for v in samples[c::2]) / max(1, len(samples) // 2)) for c in (0, 1)]
        peak = [max((abs(v) for v in samples[c::2]), default=0) for c in (0, 1)]
        peaks = [max(p, q) for p, q in zip(peaks, peak)]
        if rms[0] >= 10 or rms[1] >= 10:
            loud.append(f"{second} s: left {rms[0]:.0f} ({peak[0]}), right {rms[1]:.0f} ({peak[1]})")
    print(f"sound: {frames / rate:.1f} s at {rate} Hz; RMS (peak) of the seconds that aren't silent: "
          + ("; ".join(loud) if loud else "none"))
    print(f"sound: peaks: left {peaks[0]}, right {peaks[1]}")


if __name__ == "__main__":
    main()
