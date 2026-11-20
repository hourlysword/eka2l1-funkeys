#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Run a FunKey build on this PC under qemu-arm as a Cortex-A7, with the SDK's musl loader and libraries (the console's).
#
# usage: scripts/funkey/qemu-funkey.sh <program> [args...]
set -euo pipefail
source "$(dirname "$0")/../env.sh"
exec qemu-arm -cpu cortex-a7 -L "$EFK_FUNKEY_SYSROOT" "$@"
