# SPDX-License-Identifier: GPL-3.0-or-later
# Included after every project() of a FunKey build (CMAKE_PROJECT_INCLUDE in funkey.cmake): CMake's platform files would
# otherwise reset the library suffixes the toolchain file sets. Only static libraries are found, so that the emulator
# needs nothing from the console but its C library (and libasound, which the audio backend loads at run time).
set(CMAKE_FIND_LIBRARY_SUFFIXES .a)
