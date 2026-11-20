# SPDX-License-Identifier: GPL-3.0-or-later
# CMake toolchain for the FunKey S: GCC 14 for arm-linux-musleabihf (built with musl-cross-make, as in my other
# FunKey S projects: scripts/funkey/build-gcc.sh) with the FunKey SDK's sysroot (FunKey-OS 2.3.0:
# musl 1.2.1 and the console's libraries), and correct maths functions linked into every program (FUNKEY_LIBM).
# scripts/build.sh passes the three paths. Libraries come from the sysroot only, never from the host.
#
# Adapted from my other FunKey S projects.

set(CMAKE_SYSTEM_NAME Linux)
set(CMAKE_SYSTEM_PROCESSOR arm)

if(NOT FUNKEY_SDK AND DEFINED ENV{EFK_FUNKEY_SDK})
    set(FUNKEY_SDK "$ENV{EFK_FUNKEY_SDK}")
endif()
if(NOT FUNKEY_GCC AND DEFINED ENV{EFK_FUNKEY_GCC})
    set(FUNKEY_GCC "$ENV{EFK_FUNKEY_GCC}")
endif()
if(NOT FUNKEY_LIBM AND DEFINED ENV{EFK_FUNKEY_LIBM})
    set(FUNKEY_LIBM "$ENV{EFK_FUNKEY_LIBM}")
endif()
if(NOT FUNKEY_SDK OR NOT FUNKEY_GCC OR NOT FUNKEY_LIBM)
    message(FATAL_ERROR "funkey.cmake needs FUNKEY_SDK, FUNKEY_GCC and FUNKEY_LIBM (scripts/build.sh passes them)")
endif()
if(NOT EXISTS "${FUNKEY_LIBM}")
    message(FATAL_ERROR "no ${FUNKEY_LIBM}: scripts/funkey/build-libm.sh")
endif()
# Try-compile projects run the toolchain file again without the cache: pass the paths on.
list(APPEND CMAKE_TRY_COMPILE_PLATFORM_VARIABLES FUNKEY_SDK FUNKEY_GCC FUNKEY_LIBM)

set(CMAKE_SYSROOT "${FUNKEY_SDK}/arm-funkey-linux-musleabihf/sysroot")
set(CMAKE_C_COMPILER "${FUNKEY_GCC}/bin/arm-linux-musleabihf-gcc")
set(CMAKE_CXX_COMPILER "${FUNKEY_GCC}/bin/arm-linux-musleabihf-g++")
set(CMAKE_ASM_COMPILER "${FUNKEY_GCC}/bin/arm-linux-musleabihf-gcc")

# Allwinner V3s: one Cortex-A7 core with NEON, VFPv4 and hardware integer division (ARMv7VE; plain ARMv7-A divides by
# calling libgcc). ARM mode rather than Thumb-2 for now: EKA2L1's 12L1R recompiler emits ARM code and calls C helpers
# from it; until its calls are checked for interworking (BLX for Thumb callees, as my other projects had to do), the whole
# program is ARM code. Switching to -mthumb later is a size/speed experiment, not a correctness one, once that is done.
set(EFK_ARM_FLAGS "-march=armv7ve -mtune=cortex-a7 -mfpu=neon-vfpv4 -mfloat-abi=hard -marm")
# funkey-include: headers that replace the SDK's where they don't match the console (linux/input.h: the size of an
# input event, found by the earlier ports).
set(EFK_INCLUDE_FLAGS "-isystem ${CMAKE_CURRENT_LIST_DIR}/funkey-include")
# Every function and variable in its own section, so that the linker drops what nothing uses: code is file-backed, but
# under memory pressure the kernel has less of it to keep or read back.
set(CMAKE_C_FLAGS_INIT "${EFK_ARM_FLAGS} ${EFK_INCLUDE_FLAGS} -ffunction-sections -fdata-sections")
set(CMAKE_CXX_FLAGS_INIT "${EFK_ARM_FLAGS} ${EFK_INCLUDE_FLAGS} -ffunction-sections -fdata-sections")
set(CMAKE_ASM_FLAGS_INIT "${EFK_ARM_FLAGS}")

# Everything but the C library is linked statically, the C++ runtime included: FunKey-OS firmwares differ in the
# libraries they ship, and a missing one stops a program before it can log anything; GCC 14's C++ runtime is newer than
# the console's (GCC 10's). --as-needed drops libraries linked by name but unused (libatomic: ARMv7 has the
# instructions). stack-size: musl gives threads 128 KB of stack unless the program asks for more; EKA2L1's kernel and
# services recurse deeper than that. FUNKEY_LIBM: the whole archive, so that calls from the C++ runtime and libgcc,
# which come later in the link, use the correct maths too; --exclude-libs keeps them out of the exported symbols.
# scripts/check-elf.sh checks that none is left to the C library.
get_filename_component(EFK_LIBM_NAME "${FUNKEY_LIBM}" NAME)
set(EFK_LIBM_FLAGS "-Wl,--whole-archive ${FUNKEY_LIBM} -Wl,--no-whole-archive -Wl,--exclude-libs,${EFK_LIBM_NAME}")
set(CMAKE_EXE_LINKER_FLAGS_INIT
    "-static-libstdc++ -static-libgcc -Wl,--gc-sections -Wl,--as-needed -Wl,-z,stack-size=2097152 ${EFK_LIBM_FLAGS}")
set(CMAKE_PROJECT_INCLUDE "${CMAKE_CURRENT_LIST_DIR}/funkey-static.cmake")

set(CMAKE_FIND_ROOT_PATH "${CMAKE_SYSROOT}")
set(CMAKE_FIND_ROOT_PATH_MODE_PROGRAM NEVER)
set(CMAKE_FIND_ROOT_PATH_MODE_LIBRARY ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_INCLUDE ONLY)
set(CMAKE_FIND_ROOT_PATH_MODE_PACKAGE ONLY)

# The SDK's pkg-config wrapper looks in the sysroot (and prefixes paths with it).
set(PKG_CONFIG_EXECUTABLE "${FUNKEY_SDK}/bin/pkg-config" CACHE FILEPATH "pkg-config for the FunKey")

# Run target binaries (try_run, generators) through qemu, with the SDK's musl loader and libraries.
set(CMAKE_CROSSCOMPILING_EMULATOR qemu-arm -cpu cortex-a7 -L "${CMAKE_SYSROOT}")
