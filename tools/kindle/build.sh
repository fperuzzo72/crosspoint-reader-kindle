#!/bin/sh
# Cross-compile the Kindle on-device tools. Runs INSIDE the toolchain
# container (docker/toolchain.Dockerfile), which already has
# arm-kindlepw2-linux-gnueabi on PATH.
#
#   docker run --rm -v "$PWD:/src" crosspoint-kindle-tc:latest \
#       sh tools/kindle/build.sh
#
# Output: soft-float ARM binaries for the KT3 in build/kindle/:
#   smoketest   display backend first light, verifies pixels land
#   touchtest   touch and display together: gestures draw on screen
#   inputprobe  dumps the evdev devices and a capture of real touches
set -eu

CROSS_TC=arm-kindlepw2-linux-gnueabi
OUT=build/kindle
FBINK_REV=v1.25.0

# Same selector as trylink.sh: 1 = KT3 (default), 2 = Paperwhite 1.
#
# These tools link KindleFrameBuffer.cpp, so they carry a panel geometry too,
# and begin() refuses to open /dev/fb0 when the kernel disagrees with it. A
# tool built for the wrong model does not misdraw, it declines to start, which
# is the right failure but an expensive one to debug on a device nobody is
# watching. Hence a directory per model rather than one set of binaries whose
# name does not say which panel they expect.
KINDLE_MODEL=${KINDLE_MODEL:-1}
case "$KINDLE_MODEL" in
    1) MODEL_TAG=kt3 ;;
    2) MODEL_TAG=pw1 ;;
    *) echo "KINDLE_MODEL must be 1 (KT3) or 2 (PW1), got '$KINDLE_MODEL'" >&2; exit 2 ;;
esac
TOOLS=$OUT/tools-$MODEL_TAG

mkdir -p "$OUT" "$TOOLS"

# FBInk is built from source rather than vendored: it is a moving target that
# tracks Amazon's firmware quirks, and pinning a rev here keeps the binary
# reproducible without carrying its tree in this repo.
if [ ! -d "$OUT/FBInk" ]; then
    echo "--- cloning FBInk $FBINK_REV"
    git clone --depth 1 --branch "$FBINK_REV" --recursive \
        https://github.com/NiLuJe/FBInk.git "$OUT/FBInk"
fi

echo "--- building libfbink (static, kindle)"
# MINIMAL drops the font/image/OpenType machinery: this port composes its own
# frames and only needs fbink for the ioctls and the per-model quirk table.
CROSS_TC="$CROSS_TC" make -C "$OUT/FBInk" \
    KINDLE=1 MINIMAL=1 DRAW=1 staticlib -j"$(nproc)"

echo "--- building smoketest"
# -lrt is not optional here: this toolchain targets a glibc old enough
# (2.4-era, matching the device) that clock_gettime still lives in librt
# rather than having been folded into libc, which happened in 2.17.
"$CROSS_TC-g++" \
    -std=c++20 -Os -Wall -Wextra \
    -DCROSSPOINT_KINDLE_MODEL="$KINDLE_MODEL" \
    -I "$OUT/FBInk" \
    -o "$TOOLS/smoketest" \
    tools/kindle/smoketest.cpp \
    lib/hal/kindle/KindleGrayExpand.cpp \
    lib/hal/kindle/KindleFrameBuffer.cpp \
    "$OUT/FBInk/Release/libfbink.a" \
    -lrt

echo "--- building touchtest"
"$CROSS_TC-g++" \
    -std=c++20 -Os -Wall -Wextra \
    -DCROSSPOINT_KINDLE_MODEL="$KINDLE_MODEL" \
    -I "$OUT/FBInk" \
    -o "$TOOLS/touchtest" \
    tools/kindle/touchtest.cpp \
    lib/hal/kindle/KindleGrayExpand.cpp \
    lib/hal/kindle/KindleFrameBuffer.cpp \
    lib/hal/kindle/KindleTouchClassifier.cpp \
    lib/hal/kindle/KindleTouchDevice.cpp \
    "$OUT/FBInk/Release/libfbink.a" \
    -lrt

echo "--- building inputprobe"
# No FBInk here: this one only talks to evdev.
"$CROSS_TC-g++" \
    -std=c++20 -Os -Wall -Wextra \
    -DCROSSPOINT_KINDLE_MODEL="$KINDLE_MODEL" \
    -o "$TOOLS/inputprobe" \
    tools/kindle/inputprobe.cpp

for b in "$TOOLS"/smoketest "$TOOLS"/touchtest "$TOOLS"/inputprobe; do
    "$CROSS_TC-strip" "$b"
done

echo "--- done"
for b in "$TOOLS"/smoketest "$TOOLS"/touchtest "$TOOLS"/inputprobe; do
    file "$b"
done
