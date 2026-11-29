#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run the FunKey build under qemu-arm as a Cortex-A7 with the FunKey SDK's sysroot, with the armprof plugin counting
# the ARM instructions executed (the 12L1R recompiler's output included: it is ARM code too). With EKA2L1_FRAME_MARKS
# set, the frontend writes a marker line at every frame presented, and the plugin records the count at each one in
# $ARMPROF_OUT.marks. The profile itself (per translation block) goes to $ARMPROF_OUT (default armprof.out).
#
#   EKA2L1_FRAME_MARKS=1 ARMPROF_OUT=room.prof scripts/measure/qemu-armprof.sh \
#       ~/eka2l1-funkeys-work/build-funkey/bin/eka2l1_funkey --data RUN --fbdev none --seconds 600 --keys ... \
#       --game rom/game-a
#   scripts/measure/frame-cost.py room.prof.marks
#
# The run has to end by itself (--seconds or --frames): the plugin writes its files when qemu exits.
# Adapted from my other FunKey S projects, whose plugin and qemu it uses (EFK_TOOLS, scripts/env.sh).
set -euo pipefail
source "$(dirname "$0")/../env.sh"
qemu="$EFK_TOOLS/qemu-10.0.3/build/qemu-arm"
plugin="$EFK_TOOLS/libarmprof.so"
[ -x "$qemu" ] && [ -f "$plugin" ] || {
	echo "qemu-armprof.sh: no $qemu or $plugin (EFK_TOOLS in scripts/env.sh)" >&2
	exit 1
}
exec "$qemu" -cpu cortex-a7 -L "$EFK_FUNKEY_SYSROOT" -plugin "$plugin,out=${ARMPROF_OUT:-armprof.out}" "$@"
