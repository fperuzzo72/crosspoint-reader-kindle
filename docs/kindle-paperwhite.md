# The Kindle Paperwhite 1

Everything this port knows about the Paperwhite 1 (EY21), measured on the
device rather than inferred. Written so the next person does not have to
rediscover any of it.

The KT3 came first and `docs/kindle-port.md` is its story. This file is only
what is *different*, plus the handful of things that looked true from the Mac
and turned out not to be.

## One binary per model

Panel geometry is compile-time, selected by `CROSSPOINT_KINDLE_MODEL` in
`lib/hal/kindle/KindleFrameBuffer.h`: 1 is the KT3 and the default, 2 is the
Paperwhite. `trylink.sh` and `build.sh` both take `KINDLE_MODEL` and keep a
separate object tree per model.

Not one binary that adapts at runtime. The buffer sizes are `constexpr` all
the way up through `HalDisplay`, so making them dynamic would reach into every
static buffer in the project to serve two devices that are each perfectly
static. Same shape as the PaperS3 tree building two machines.

## What the device is

| | |
| --- | --- |
| model | Paperwhite 1, EY21 |
| codename / platform | Celeste / Yoshime, device id 27 |
| firmware | 5.6.1.1 (the last one for this model) |
| kernel | 2.6.31-rt11-lab126, armv7l |
| panel | 758 x 1024, 8bpp grayscale, 212 ppi |
| scanline stride | 768 |
| rotation as reported | 3 |
| user partition | ~1.3 GB, FAT32 |

The geometry was measured twice over, before any code ran: the screenshots the
Kindle itself had written to the card are 758x1024 8bpp, and `fbink_get_state`
on the device agreed. The stride is the device's own number — a 768 that was
first written into a host test as a plausible stand-in and only later
confirmed, which is backwards and worth not repeating.

## 758 is not a multiple of 8

The single most expensive fact here. `758 / 8` is 94.75, and every Kindle
before this one was byte-aligned, so `width / 8` was correct everywhere in
this tree **by accident** rather than by decision.

Truncating costs the last six pixels of every row AND shifts each row into the
start of the next, so the failure does not look like arithmetic. It looks like
a skewed panel: thick diagonal bands of black and white marching down the
screen. If you see a diagonal, this is it and nothing else.

`rowBytesFor()` in `KindleFrameBuffer.h` rounds up and everything that needs a
1bpp row stride goes through it. It bit twice, in two different places, weeks
apart in understanding but minutes apart in the same session:

* `HalDisplay::DISPLAY_WIDTH_BYTES`, `KindleFrameBuffer`'s two expansion calls,
  and `ScreenshotUtil` — found by reading, fixed before first boot.
* `smoketest.cpp` and `touchtest.cpp`, which carried their own `width / 8` and
  were missed because the first sweep looked at `lib/` and `src/`. Found by the
  device drawing diagonals.

The reader was never affected, because its renderer goes through
`DISPLAY_WIDTH_BYTES`. That asymmetry — tools wrong, reader right — is itself
the clue if it ever recurs.

There is a host test for it: `test/kindle_gray_expand` asserts
`PW1_WIDTH_BYTES == 95` and that the expansion writes exactly 758 pixels per
row with the padding untouched.

## The userland is BusyBox 1.17.1 from 2015

Two traps, both found by reading a log that had been lying for weeks.

`grep` has no `-E`. Three of the launcher's own diagnostics printed grep's
usage message instead of an answer, so the boot evidence, the input device
list and the upstart job list were all blank by construction. Repeated `-e`
patterns work.

There is no `cksum`, only `md5sum`. The launcher's checksum line falls back to
it silently, which means it cannot be compared against a `cksum` taken on the
Mac. Compare md5 on both sides. The binary that ran on 27 Nov was confirmed
that way.

The kernel is older than the binaries claim, too: 2.6.31, against the
`for GNU/Linux 3.0.35` the ELF header carries. It runs regardless, and that
gap is why `CLOCK_BOOTTIME` is missing and suspend detection stays off.

## ABI: identical to the KT3

Measured off the `fbink` the jailbreak had already installed on the device,
before building anything:

```
ELF32 ARM, e_flags 0x05000200 (Version5 EABI, soft-float ABI)
GLIBC_2.4 only
NEEDED: libc.so.6, libm.so.6
```

So the existing `arm-kindlepw2-linux-gnueabi` toolchain produces compatible
binaries and nothing about the cross compiler changes between the two devices.
`-lrt` stays mandatory: on a glibc this old `clock_gettime` still lives in
librt rather than having been folded into libc, which happened in 2.17.

Reading the ABI off a binary the device already runs is cheaper and more
reliable than reasoning about the SoC, and it is the first thing to do on any
further Kindle.

## Display

Verified by reading panel memory back after a paint, not by assuming the
refresh returned success. Three probes: inside the corner block, clear
background, and the last column — that last one is the 758 edge and is the one
that failed before `rowBytesFor()`.

Waveform cost, blocking `display()` over a full frame, consistent across two
runs:

| waveform | cost |
| --- | --- |
| Full (GC16, flashing) | ~790 ms |
| Half (GL16) | ~830 ms |
| Fast (DU) | ~315 ms |

**Half is slower than Full here**, by about 35 ms, in both measurements. That
is inverted from what the code expects: `Waveform::Half` is commented as "the
'text on white' waveform: what a page turn should use", and on this device it
is the slowest of the three while also flashing less than Full. More time for
less ghost-scrubbing.

The likely reason is that this model is not REAGL, so GL16 has none of the
acceleration it gets on later panels. The consequence is real: a page turn at
830 ms against DU's 315 ms is a 2.6x difference felt on every page.

This is **not** fixed, deliberately. DU is two-level and would destroy
grayscale images, and the backend already carries a reasoned decision to avoid
the fastest waveforms because residue forces more flashing later, a net loss.
Deciding it properly needs timings taken while reading real pages, with text
and with figures, not a test pattern.

Async submit is ~13 ms for all three, with the waveform deferred.

## Touch

Works with no device-specific configuration. `KindleTouchDevice` scans for a
node reporting `ABS_MT_POSITION_X/Y` and finds it; nothing needed to be
hardcoded, and KOReader's table naming `/dev/input/event0` for this model was
never needed.

Mapping is correct across the whole panel: a 45-second session logged
coordinates from x=3 to x=757 and y=0 to y=1023, classifying 10 taps, 9 long
presses and 7 swipes. Long presses register at 563-578 ms held.

A first session logged zero long presses, which looked like a classifier
problem and was not: nobody had held long enough. Worth remembering before
tuning a threshold against one reading.

## Frontlight: deliberately untouched

The Paperwhite has one and CrossPoint does not drive it. Whatever the user set
in the Kindle's own UI stays put.

This costs no code, and that is why it is written down. The frontlight feature
in `src/` is gated twice and both gates are already shut on this target:
`FREEINK_CAP_FRONTLIGHT` in the SDK's `BoardConfig.h` does not list Kindle, so
the settings entry does not compile; and `BoardConfig::ACTIVE` falls back to a
profile declaring `NO_FRONTLIGHT`, so `Frontlight.present()` is false and the
reader-menu entry and top-edge swipe stay hidden.

For reference if it is ever wanted: KOReader drives it through
`/sys/devices/system/fl_tps6116x/fl_tps6116x0/fl_intensity`, and on this model
the light cannot be driven fully off. The scale's maximum was never measured,
so anyone implementing this starts by measuring it.

## The framework is a second writer on /dev/fb0

There is one framebuffer and the Kindle's own UI never stopped using it. Its
status bar redraws on a schedule of its own, because the clock ticks, into the
same mapping this process holds. So our top rows get replaced while the reader
is running and perfectly healthy.

The reader watches for this (`panelContentWasReplaced`) and that part worked.
What was wrong was the answer: a forced refresh of the page, which on e-ink is
a GC16 flash of the entire screen to undo one line. Three in a three-minute
session, and the symptom reported was not the header at all but the whole
screen degrading. The reaction was worse than the thing it reacted to.

Two defences now, in order of preference:

1. `run.sh` turns off pillow, the framework's UI layer, for the run and
   restores it on every exit path. No status bar means nothing to repaint
   over. This is the fix; the other is the net.
2. The detection reports *where* the samples differed. All inside the top
   tenth of the panel means the clock, answered with a quiet update; anything
   below it means a blanking pass, answered as before. A wholesale blank
   changes samples below the band either way, so classifying too much as "the
   top" cannot mask a real one.

Measured outcome of the first run with both in place: one detection, logged as
`painted over along the top`, answered quietly, no flash. The classification
is what did the work, because the pillow call never executed.

**Confirmed on 5.6.1.1:** `pillow: chrome disabled for this run`, then
`pillow: chrome restored (exit 0)` on the way out. With the chrome off, the
app log records **zero** overpaints: the cause is gone, and the top-band
classification sits unused as the net it was meant to be.

Getting there cost two wrong answers, and the second one is the lesson.

The launcher reported `lipc-set-prop not present` for weeks. The first
explanation was PATH, since the scriptlet is launched by the framework. It was
wrong. The real cause was in the same log, two lines apart: a list containing
`/usr/bin/lipc-set-prop`, immediately followed by the claim that it was not
there.

**This shell has no `command -v`.** BusyBox 1.17.1's ash does not support it,
so every guard written as `command -v X >/dev/null 2>&1` was false for
everything, including programs that exist. The question could not be answered
in the form it was asked, and the negative read as a fact. A guard that cannot
succeed is worse than one that fails, because it looks like an answer. Guards
are now `[ -x ]` against real paths, and the launcher self-tests the shell
with `command -v echo` so a log never lies about this again. It currently
prints:

```
shell: command -v unsupported; guards written with it never fire
```

Everything behind those guards had therefore never run once, including the
power-button simulation on the exit path. That had its own visible symptom and
is why the menu bar never came back.

## /mnt/us is FUSE, not kernel vfat

On the device:

```
fsp on /mnt/us type fuse.fsp (rw,nosuid,nodev,noatime,...)
```

Amazon's own FUSE layer, not the kernel's vfat driver. This is not trivia: it
means the device and a Mac can genuinely disagree about the same directory.

Five entries in `documents/` listed on macOS and could not be opened. `stat`,
`unlink`, `unlinkat` with a directory fd, both Unicode normalisations and the
raw bytes all failed with ENOENT, while `fsck_msdos -n` reported the volume
clean with no orphan clusters. Read on the device, under `fuse.fsp`, the same
five entries opened perfectly: ordinary files with ordinary content.

So the card was never corrupt, `fsck` was right, and the fault was macOS's FAT
driver failing to resolve those particular names. Only reading them on the
device could tell the two apart.

Related and separate: **filenames are stored decomposed (NFD)** on this
volume. A composed literal typed on a Mac does not match them, which silently
breaks prefix matching, globbing, and anything that hashes a path. It has
already orphaned a book cache once on the KT3, where the per-book cache
directory is named from `hash(filepath)`. Normalise both sides, or put a
wildcard where the accent is.

`tools/kindle/crosspoint-fixnames.sh` is the scriptlet that did the removal.
Read its header before running it: what its patterns match is real.

## Building for it

The toolchain lives in one Docker image and `docs/kindle-build.md` has the
details, including the five things a clean checkout is missing and why the
first of them lies about what went wrong.

On a Mac without admin rights, Colima provides the daemon in user space with
no password and no Docker Desktop:

```sh
colima start                     # after a reboot
docker run --rm -e KINDLE_MODEL=2 -v "$PWD:/src" -w /src \
    crosspoint-kindle-tc:latest sh tools/kindle/trylink.sh
docker run --rm -e KINDLE_MODEL=2 -v "$PWD:/src" -w /src \
    crosspoint-kindle-tc:latest sh tools/kindle/build.sh
```

The two models' binaries come out the same size, which is **not** a sign the
model define was ignored: 600 and 758 are both 16-bit immediates, so the
instruction sequence is identical and only the operands change. Read them
instead of trusting the size. In `KindleFrameBuffer::begin` the KT3 compares
against `#600`/`#800` and the Paperwhite against `#758`/`#1024`.

Note that 758 needs `movw` because it is not encodable as a Thumb-2 modified
immediate, while 600 is — which is also why the encodings differ slightly
while the totals match.

## Handing the screen back

Also settled, and by the same fix. After this process released the panel, the
Kindle's menu bar did not redraw: each icon came back only when touched, the
framework repainting one widget at a time with no idea the rest was stale.
Starting the home booklet through appmgrd had been tried and repainted
nothing, because home was already the foreground app and nothing changed
state.

What works is `lipc-set-prop com.lab126.powerd powerButton 1`, which sleeps
the device, draws the screensaver (the full repaint that was missing) and
comes back on the user's own press with the correct UI. It now reports
`powerButton: exit 0`. It had been in the launcher since September behind a
`command -v` guard, so it had never executed.

## Running something on the device

There is no interactive shell in use here. The mechanism is a scriptlet:

1. binary into `crosspoint/` on the card, `.sh` into `documents/`
2. eject — the Kindle's UI is locked while the card is in USB drive mode
3. the `.sh` appears as a book on the home screen; opening it runs it as root
4. it writes a log to the card, which is the only way to get an answer back
   from a device nobody is watching

Everything measured in this file came back that way.

## State

Working and verified on the device: display (panel memory read back), touch
(taps, long presses, swipes, full-panel mapping), the reader's interface, and
a library it can read.

Open:

* the waveform inversion above
* **TLS is built but not yet exercised.** wolfSSL 5.7.2 is cross-built and
  linked into both binaries, verified by symbol count rather than by a clean
  link. What it still needs is one real download. Note the second half: the
  CA bundle is not optional. `HttpDownloader` refuses https when
  `/crosspoint/cacert.pem` is absent, deliberately, so a wolfSSL build with no
  bundle beside it would have looked like a broken port. Both devices have one
  now, 118 certificates.
* the KT3 has not been re-tested since the shared code changed, and one of
  those changes alters its behaviour: the BMP row cap in `ScreenshotUtil` was
  hardcoded at 68 bytes, the rotated row of a 528px X3, so screenshots on the
  KT3 had been failing with "Row size exceeds buffer capacity" rather than
  saving. The cap now derives from the panel, so screenshots there will start
  attempting what they previously refused, untested.

## Things that looked true and were not

Kept because each one cost real time and the pattern is the same: a plausible
reading of indirect evidence, settled only by measuring the thing itself.

| looked true | actually |
| --- | --- |
| "distinct undefined references: 1" means nearly linked | `objects: 0`. Nothing compiled, so `main` was the only symbol that could be missing. A missing forced-include header, and the compile errors were going to `/dev/null`. |
| the two binaries are the same size, so the model define was ignored | identical instruction sequences, different immediates. |
| the card is mildly corrupt | `fsck_msdos` clean. macOS could not resolve some names the device reads fine. |
| 136 `.azw6` files are orphans worth 80 MB | each belongs to a book that is present, stored under a name with a content hash appended. |
| the `.asc` files are the user's annotations | Amazon author-profile data. The real annotations are 0.37 MB across 540 files and were never the space problem. |
| GL16 is the fast page-turn waveform | slowest of the three on this panel. |
| the blinking Kindle header was the display problem | the header is one line. The full-screen flash the reader answered it with was the damage. |
