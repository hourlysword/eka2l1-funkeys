#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# The licence notices that go with the program (licenses/ in the OPK, make-opk.sh): this repository's LICENSE
# (GPL-3.0-or-later, the program as a whole), EKA2L1's, where the program's source is (SOURCE.txt), and the notices of
# the third-party code built into eka2l1_funkey (THIRD-PARTY-LICENSES.txt), which links everything statically but the
# console's C library: EKA2L1's libraries, with the licence files of their submodules in the upstream checkout; libpng
# and bzip2, the FunKey SDK's static libraries; musl's maths functions (libfkm.a: musl 1.2.1's src/math, with musl's
# COPYRIGHT); and the FunKey menu's fallback font. Adapted from my other FunKey S projects.
#
# usage: scripts/funkey/licenses.sh <folder>
#   EFK_RELEASE (make-release.sh sets it) names the release in SOURCE.txt
set -euo pipefail
source "$(dirname "$0")/../env.sh"
dir="${1:?usage: licenses.sh <folder>}"
repo_url="https://github.com/hourlysword/eka2l1-funkeys"
ext="$EFK_UPSTREAM/src/external"
include="$EFK_FUNKEY_SYSROOT/usr/include"
mkdir -p "$dir"
install -m 644 "$EFK_REPO/LICENSE" "$dir/LICENSE.txt"
install -m 644 "$EFK_UPSTREAM/LICENSE" "$dir/EKA2L1-LICENSE.txt"

# musl's release, as build-libm.sh finds it
tarball=""
for candidate in "$EFK_WORK/funkey/musl-cross-make/sources/musl-1.2.1.tar.gz" \
        "$EFK_SHARED/funkey/musl-cross-make/sources/musl-1.2.1.tar.gz" \
        "$(dirname "$EFK_FUNKEY_LIBM")/musl-1.2.1.tar.gz"; do
    [ -f "$candidate" ] && { tarball="$candidate"; break; }
done
[ -n "$tarball" ] ||
    { echo "licenses.sh: no musl-1.2.1.tar.gz (scripts/funkey/build-libm.sh downloads it)" >&2; exit 1; }
# bzip2's licence is written out below as its 1.0.8 release has it: the SDK's bzip2 must be that one.
grep -q 'version 1\.0\.8 ' "$include/bzlib.h" ||
    { echo "licenses.sh: the FunKey SDK's bzip2 is not 1.0.8" >&2; exit 1; }
png_version="$(sed -nE 's/^#define[[:space:]]+PNG_LIBPNG_VER_STRING[[:space:]]+"([^"]+)".*/\1/p' "$include/png.h")"
freetype_h="$ext/freetype/include/freetype/freetype.h"
ft_version="$(awk '/^#define FREETYPE_(MAJOR|MINOR|PATCH)/ { printf "%s%s", sep, $3; sep = "." }' "$freetype_h")"
ft_year="$(grep -m1 -oE 'Copyright \(C\) [0-9]{4}-[0-9]{4}' "$freetype_h" | grep -oE '[0-9]{4}$')"

# Where the source is, as the GPL asks of whoever passes the program on.
commit="$(git -C "$EFK_REPO" rev-parse HEAD)"
[ -z "$(git -C "$EFK_REPO" status --porcelain)" ] || commit="$commit, with changes not committed (not a release)"
cat > "$dir/SOURCE.txt" <<EOF
EKA2L1 for the FunKey S${EFK_RELEASE:+ $EFK_RELEASE}

The program in this OPK, eka2l1_funkey, is EKA2L1 (https://github.com/EKA2L1/EKA2L1) at commit
$EFK_UPSTREAM_COMMIT, with its submodules, changed by the patch series of eka2l1-funkeys and
built with its scripts: $repo_url at commit
$commit
(patches/eka2l1; scripts/fetch-upstream.sh, scripts/build.sh funkey, scripts/funkey/make-opk.sh). These two are its
source. It is free software under the GNU General Public License, version 3 or later (LICENSE.txt);
THIRD-PARTY-LICENSES.txt has the notices of the libraries built into it.
EOF

# notice <heading line>... -- [file...]: a heading, then each file's text indented by two spaces (with no file, stdin)
notice() {
    echo "================================================================================"
    while [ $# -gt 0 ] && [ "$1" != -- ]; do
        echo "$1"
        shift
    done
    shift
    echo
    if [ $# -eq 0 ]; then
        sed 's/[[:space:]]*$//; s/^/  /; s/^  $//'
        echo
    fi
    for f in "$@"; do
        sed 's/[[:space:]]*$//; s/^/  /; s/^  $//' "$f"
        echo
    done
}

{
    cat <<EOF
Third-party code in eka2l1_funkey, the program in this OPK, and the notice each one asks to go with it. The program
links all of it statically; the only shared library it loads is the console's C library. The C++ runtime of GCC 14
(libstdc++, libgcc) is in it too, under the GCC Runtime Library Exception, which asks for no notice.

EOF
    notice "bzip2 1.0.8 (https://sourceware.org/bzip2/), libbz2 from the FunKey SDK" -- <<'EOF'
This program, "bzip2", the associated library "libbzip2", and all
documentation, are copyright (C) 1996-2019 Julian R Seward.  All
rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

2. The origin of this software must not be misrepresented; you must
   not claim that you wrote the original software.  If you use this
   software in a product, an acknowledgment in the product
   documentation would be appreciated but is not required.

3. Altered source versions must be plainly marked as such, and must
   not be misrepresented as being the original software.

4. The name of the author may not be used to endorse or promote
   products derived from this software without specific prior written
   permission.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR ``AS IS'' AND ANY EXPRESS
OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE
ARE DISCLAIMED.  IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY
DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE
GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS
INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY,
WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING
NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Julian Seward, jseward@acm.org
bzip2/libbzip2 version 1.0.8 of 13 July 2019
EOF
    notice "Capstone (https://www.capstone-engine.org), with code from LLVM" -- \
        "$ext/capstone/LICENSE.TXT" "$ext/capstone/LICENSE_LLVM.TXT"
    notice "cubeb (https://github.com/mozilla/cubeb)" -- "$ext/cubeb/LICENSE"
    notice "{fmt} (https://github.com/fmtlib/fmt)" -- "$ext/fmt/LICENSE"
    sed -n '2,16p' "$EFK_UPSTREAM/src/emu/funkey/src/font8x8_basic.h" | sed -E 's/^ \* ?//' |
        notice "font8x8 (https://github.com/dhepper/font8x8), the FunKey menu's fallback font; from its source:" --
    notice "FreeType $ft_version (https://freetype.org), under the FreeType License: portions of this software are" \
        "copyright (C) $ft_year The FreeType Project (www.freetype.org). All rights reserved." -- \
        "$ext/freetype/docs/FTL.TXT"
    notice "GLM (https://github.com/g-truc/glm)" -- "$ext/glm/copying.txt"
    notice "libarchive (https://libarchive.org)" -- "$ext/libarchive/COPYING"
    notice "libfat16 (https://github.com/Vita3K/libfat16)" -- "$ext/libfat/LICENSE"
    sed -n '/COPYRIGHT NOTICE, DISCLAIMER, and LICENSE/,/END OF COPYRIGHT NOTICE, DISCLAIMER, and LICENSE/p' \
            "$include/png.h" | sed -E 's/^ \*( |$)//' |
        notice "libpng $png_version (http://www.libpng.org/pub/png/libpng.html), from the FunKey SDK" --
    notice "libtess2 (https://github.com/memononen/libtess2)" -- "$ext/libtess2/LICENSE.txt"
    notice "libuv (https://libuv.org)" -- "$ext/libuv/LICENSE" "$ext/libuv/LICENSE-extra"
    notice "LunaSVG (https://github.com/sammycage/lunasvg)" -- "$ext/lunasvg/LICENSE"
    notice "Mbed TLS (https://www.trustedfirmware.org/projects/mbed-tls/), here under the Apache License 2.0" -- \
        "$ext/mbedtls/LICENSE"
    notice "miniBAE (https://github.com/EKA2L1/miniBAE)" -- "$ext/miniBAE/LICENSE"
    notice "MiniUPnP's client library (https://miniupnp.tuxfamily.org)" -- "$ext/miniupnp/miniupnpc/LICENSE"
    tar -xzOf "$tarball" musl-1.2.1/COPYRIGHT |
        notice "musl (https://musl.libc.org), its maths functions: src/math of musl 1.2.1, built in as libfkm.a (the" \
            "console's own copy computes some of them wrong). musl's COPYRIGHT file:" --
    notice "PlutoVG (https://github.com/sammycage/plutovg)" -- "$ext/lunasvg/plutovg/LICENSE"
    notice "pugixml (https://pugixml.org)" -- "$ext/pugixml/LICENSE.md"
    notice "RE2 (https://github.com/google/re2)" -- "$ext/re2/LICENSE"
    grep -h -m1 'released to Public Domain' "$ext/RectangleBinPack/Rect.h" | sed 's/^[[:space:]]*//' |
        notice "RectangleBinPack by Jukka Jylänki (https://github.com/juj/RectangleBinPack); from its source:" --
    notice "spdlog (https://github.com/gabime/spdlog)" -- "$ext/spdlog/LICENSE"
    awk '/The author disclaims copyright/ { f = 1 } f { print } /never taking more than you give/ { exit }' \
            "$ext/sqlite3/sqlite3.h" | sed -E 's/^\*\*( |$)//' |
        notice "SQLite (https://sqlite.org), in the public domain; from its source:" --
    notice "stb_image and stb_truetype (https://github.com/nothings/stb)" -- "$ext/stb/LICENSE"
    notice "thread-pool (https://github.com/bshoshany/thread-pool)" -- "$ext/thread-pool/LICENSE.txt"
    notice "TinySoundFont (https://github.com/schellingb/TinySoundFont)" -- "$ext/TinySoundFont/LICENSE"
    notice "uvw (https://github.com/skypjack/uvw)" -- "$ext/uvw/LICENSE"
    notice "xxHash (https://github.com/Cyan4973/xxHash), its library" -- "$ext/xxHash/LICENSE"
    notice "XZ Utils' liblzma (https://tukaani.org/xz/), under the BSD Zero Clause License" -- "$ext/xz/COPYING.0BSD"
    notice "yaml-cpp (https://github.com/jbeder/yaml-cpp)" -- "$ext/yaml-cpp/LICENSE"
    notice "zlib (https://zlib.net)" -- "$ext/zlib/LICENSE"
} > "$dir/THIRD-PARTY-LICENSES.txt"
