#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Optional: build a newer cross compiler for the FunKey S (GCC 14 for arm-linux-musleabihf, with musl-cross-make)
# into $EFK_FUNKEY_GCC, for scripts/build.sh funkey-gcc14. EKA2L1 is C++20 and asks for GCC 10.1 or newer, the edge of the SDK's 10.2; GCC 14 makes faster code for the
# software driver's loops too. GCC 14 compiles against the same SDK sysroot (the console's musl 1.2.1 and libraries), and its C++ library is
# linked statically, since the console's libstdc++ is GCC 10's. Takes 30-60 minutes.
#
# usage: scripts/funkey/build-gcc.sh
set -euo pipefail
source "$(dirname "$0")/../env.sh"

src="$EFK_WORK/funkey/musl-cross-make"
[ -d "$src" ] || git clone -q https://github.com/richfelker/musl-cross-make.git "$src"
cat > "$src/config.mak" <<EOF
TARGET = arm-linux-musleabihf
OUTPUT = $EFK_FUNKEY_GCC
GCC_VER = 14.2.0
BINUTILS_VER = 2.44
# (musl-cross-make's own musl, newer than the console's, only serves to build GCC's libraries: it is removed below.
# musl-cross-make's patches don't apply to musl 1.2.1.)
COMMON_CONFIG += --disable-nls CFLAGS="-O2" CXXFLAGS="-O2"
GCC_CONFIG += --enable-languages=c,c++ --disable-multilib --disable-libsanitizer --disable-libquadmath
GCC_CONFIG += --with-arch=armv7ve --with-fpu=neon-vfpv4 --with-float=hard --with-mode=arm
EOF
# musl-cross-make configures and builds a tree only once, whatever config.mak says later: start over when the
# configuration differs from the one last built (or when a tree has no record of it).
stamp="$src/.ofk-config"
if [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$(sha256sum < "$src/config.mak")" ]; then
    rm -rf "$src/build" "$EFK_FUNKEY_GCC" "$stamp"
fi
make -C "$src" -j"$(nproc)" install > "$src/build.log" 2>&1 ||
    { tail -30 "$src/build.log"; echo "(full log: $src/build.log)"; exit 1; }

# GCC searches its own target directory before --sysroot: remove musl's headers and libraries from it, so that the
# game is compiled and linked against the console's musl (1.2.1, in the SDK's sysroot). Something in GCC's libraries
# that only newer musl has then fails to link instead of failing to start on the console.
target="$EFK_FUNKEY_GCC/arm-linux-musleabihf"
find "$target/include" -mindepth 1 -maxdepth 1 ! -name c++ -exec rm -rf {} +
rm -f "$target"/lib/{crt1,crti,crtn,rcrt1,Scrt1}.o "$target/lib/ld-musl-armhf.so.1" "$target"/lib/libc.{a,so} \
    "$target"/lib/lib{crypt,dl,m,pthread,resolv,rt,util,xnet}.a
# GCC's own limits.h was made to sit behind musl's in that directory: make it hand over to the sysroot's instead, as
# GCC's build does when it finds a system limits.h (otherwise PATH_MAX and the like are missing).
gcc_src="$src/gcc-14.2.0/gcc"
gcc_include="$EFK_FUNKEY_GCC/lib/gcc/arm-linux-musleabihf/14.2.0/include"
cat "$gcc_src/limitx.h" "$gcc_src/glimits.h" "$gcc_src/limity.h" > "$gcc_include/limits.h"
cp "$gcc_src/gsyslimits.h" "$gcc_include/syslimits.h"

libc="$("$EFK_FUNKEY_GCC/bin/arm-linux-musleabihf-gcc" --sysroot="$EFK_FUNKEY_SYSROOT" -print-file-name=libc.so)"
[ "$libc" = "$EFK_FUNKEY_SYSROOT/usr/lib/libc.so" ] || [ "$libc" = "$EFK_FUNKEY_SYSROOT/lib/libc.so" ] ||
    { echo "GCC still finds another libc: $libc" >&2; exit 1; }
sha256sum < "$src/config.mak" > "$stamp"
"$EFK_FUNKEY_GCC/bin/arm-linux-musleabihf-gcc" --version | head -1
