# Building for the Kindle

Nothing here uses PlatformIO. `platformio.ini` only knows how to talk to
ESP32s, and this target is a Linux process.

## Toolchain

One image, built once, holds the cross compiler:

```sh
docker build -f docker/toolchain.Dockerfile -t crosspoint-kindle-tc:latest .
```

That takes about an hour (crosstool-NG builds binutils, then gcc twice, with
glibc in between). It produces `arm-kindlepw2-linux-gnueabi-gcc`, soft-float,
matching the ABI measured off the device. See `docs/kindle-port.md` for why
soft-float and why a container.

## On-device tools

```sh
docker run --rm -v "$PWD:/src" -w /src crosspoint-kindle-tc:latest \
    sh tools/kindle/build.sh
```

Produces three ARM binaries in `build/kindle/`:

| Binary | What it answers |
| --- | --- |
| `smoketest` | Does the display backend paint, and what does each waveform cost? |
| `touchtest` | Do gestures classify, end to end, with feedback on the panel? |
| `inputprobe` | What does this panel's evdev stream actually look like? |

The first run also clones FBInk (pinned to v1.25.0) and builds `libfbink.a`
statically.

### Installing them

Each tool has a matching scriptlet. Copy the binary to `crosspoint/` on the
Kindle and the `.sh` to `documents/`, where it appears as a book on the home
screen; opening the book runs it.

```sh
cp build/kindle/touchtest /Volumes/Kindle/crosspoint/
cp tools/kindle/crosspoint-touchtest.sh /Volumes/Kindle/documents/
```

Eject before tapping: the Kindle's UI is locked while it is in USB drive mode.
Each tool writes its findings to a log on the card, which is the only way to
get results back from a device nobody is watching.

## From a clean checkout

Five things are missing from a fresh clone, and each one fails differently.
Written down in order because discovering them one at a time costs a build
cycle each, and the first one lies about what went wrong:

```sh
git submodule update --init --recursive   # freeink-sdk, and lucide inside it
sh tools/kindle/fetch-deps.sh             # JPEGDEC (+ its patches), PNGdec, QRCode, ArduinoJson
python3 scripts/gen_i18n.py                # lib/I18n/I18nKeys.h and friends
python3 scripts/build_html.py              # the five src/network/html/*.generated.h
sh tools/kindle/census.sh                  # writes build/kindle/census-defines.h
```

The last one is the liar. `census-defines.h` is force-included into every
compile with `-include`, so when it is absent EVERY source fails before its
first line is read. The link then reports one undefined symbol, `main`,
because there is no object for anything else to be missing from, and
"distinct undefined references: 1" reads like the finish line. `trylink.sh`
now says so out loud when it produces fewer than a hundred objects, and keeps
the compiler's errors in `$OUT/compile-errors.txt` instead of discarding them.

## Generated sources

`lib/I18n/I18nKeys.h` is generated and gitignored. PlatformIO runs the
generator as a pre-action; a build outside PlatformIO has to run it:

```sh
python3 scripts/gen_i18n.py
```

## Two devices, two binaries

`trylink.sh` takes `KINDLE_MODEL`: 1 is the KT3 and the default, 2 is the
Paperwhite 1. Each gets its own object tree, `build/kindle/link-kt3` and
`build/kindle/link-pw1`, because the flags hash would otherwise throw away the
other model's objects on every switch and the two binaries would overwrite each
other at one path.

```sh
docker run --rm -e KINDLE_MODEL=2 -v "$PWD:/src" -w /src \
    crosspoint-kindle-tc:latest sh tools/kindle/trylink.sh
```

The two binaries come out the same size, which is not a sign that the model
define was ignored: 600 and 758 are both 16-bit immediates, so the instruction
sequence is identical and only the operands change. Read them instead of
trusting the size — in `KindleFrameBuffer::begin` the KT3 compares against
`#600`/`#800` and the Paperwhite against `#758`/`#1024`.

## Third-party headers

`pngle.h` and `stb_truetype.h` are no longer fetched: the SDK submodule
vendors them under `FreeInkBook/third_party/`, and `trylink.sh` sweeps every
directory there rather than naming them. Two copies were a chance to disagree,
and the repository the table below pointed at for pngle no longer exists.

`ArduinoJson.h` is fetched by `fetch-deps.sh`, pinned, and checked for an
include guard so a saved 404 cannot pass for a library.

Still fetched into `build/kindle/thirdparty/` by hand:

| Header | Source | Used by |
| --- | --- | --- |
| `ArduinoJson.h` | ArduinoJson v7.4.2 single-header release | settings, OPDS, sync |
| `stb_truetype.h` | nothings/stb | `FreeInkBook` TTF rendering |
| `pngle.h` | kikuchan98/pngle | `FreeInkBook` image decode |
| `linebreak.h` | vendored inside FBInk's libunibreak | `FreeInkBook` chapter layout |

Still missing: `tjpgd.h`, `PNGdec.h`, `JPEGDEC.h`, `MD5Builder.h`, `base64.h`,
`qrcode.h`. Turning this table into a real dependency step is part of the build
system work that has not been done.

## Measuring progress

`build/kindle/census.sh` runs the cross-compiler over every source in `src/`,
`lib/` and the SDK and reports how many compile, grouped by failure cause. It
is how this port decides what to work on next: attack whatever appears most
often. That is what turned Print.h and SdFat into the first two shims written.

```sh
docker run --rm -v "$PWD:/src" -w /src crosspoint-kindle-tc:latest \
    sh build/kindle/census.sh
```
