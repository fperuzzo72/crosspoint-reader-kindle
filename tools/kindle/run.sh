#!/bin/sh
# The real launcher. Installed at /mnt/us/crosspoint/run.sh and executed from a
# copy in /tmp by documents/crosspoint.sh, so that replacing it while a session
# is running is safe. See that stub for why that matters.
#
# It runs until it is done: either the user picks "Exit CrossPoint" at the end
# of Settings > System, or something kills it. There used to be a time limit
# here, from when the binary had never executed and holding the panel forever
# was the likelier outcome than working. It works, so the limit is gone.
#
# Everything is still captured. The log costs nothing and it is the only
# window into a run once the device is unplugged.
#
# Two logs, with one job each. This one records how the run STARTED: kernel,
# free space, checksum of the binary that actually ran, boot evidence. The
# application log is /mnt/us/crosspoint.log, which the binary opens for itself
# so it can cap its size; this file would grow without bound inside a long run,
# and a reader runs for hours. See lib/hal/kindle/KindleLog.h.
BASE=/mnt/us/crosspoint
# The scriptlet is launched from the framework, and its environment does not
# carry the system directories. That is not a guess: lipc-probe resolved and
# lipc-set-prop did not, in the same run, which only a PATH can do. Everything
# that reported "not present" was there all along.
PATH="$PATH:/usr/bin:/usr/sbin:/bin:/sbin:/usr/local/bin"
export PATH

# Resolve the tools by path, because this shell cannot be asked.
#
# BusyBox ash here has no `command -v`, so every guard written as
# `command -v X >/dev/null 2>&1` was false for everything, always. That is
# what "lipc-set-prop not present" meant, in a log whose own next line lists
# /usr/bin/lipc-set-prop as existing. Nothing was ever missing: the question
# was unanswerable in the form it was asked. [ -x ] on a real path cannot
# make that mistake.
LIPC_SET=
for c in /usr/bin/lipc-set-prop /usr/local/bin/lipc-set-prop /bin/lipc-set-prop; do
    if [ -x "$c" ]; then
        LIPC_SET="$c"
        break
    fi
done
LOG=/mnt/us/crosspoint-run.log

# Keep the previous run. The log is truncated on every launch, so retrying
# after a crash destroyed the only record of it: the fastest reaction to a
# failure was also what erased its evidence. One generation back is enough,
# because the interesting run is almost always the one just before this.
[ -f "$LOG" ] && mv -f "$LOG" "$LOG.prev" 2>/dev/null

{
    echo "=== CrossPoint run: $(date) ==="
    echo "uname:  $(uname -a)"
    echo "free:   $(df -h /mnt/us 2>/dev/null | tail -1)"
    echo "binary: $(ls -l $BASE/crosspoint 2>&1)"
    # Size and mtime are not enough to tell two builds apart: stripped ARM
    # binaries land on section alignment, so an added function can come out to
    # exactly the same byte count, and it has. A checksum ends the "did I run
    # the new one?" question that cost a round of testing.
    echo "cksum:  $( (cksum "$BASE/crosspoint" 2>/dev/null || md5sum "$BASE/crosspoint" 2>/dev/null) | head -1)"
    echo "applog: /mnt/us/crosspoint.log (and .prev), written and rotated by the binary"
    echo

    # How this boot started. Written at launch, so it describes the boot BEFORE
    # this run: if the device restarted on its own, this is where the reason
    # shows up. The Kindle's own logs live on the root filesystem, which is not
    # reachable from a Mac over USB, so asking here is the only way to see them.
    echo "--- how this boot started ---"
    echo "uptime: $(cat /proc/uptime 2>/dev/null | cut -d' ' -f1)s"
    dmesg 2>/dev/null | grep -i -e watchdog -e panic -e oops -e "reset source" -e reboot -e wdog | tail -12
    echo

    # Which input devices exist and what each one reports. Asked because the
    # reader opens only the node with ABS_MT_POSITION_X/Y, the touchscreen, so
    # a power button press never reaches it. Whether there is a node to open
    # for that is a question with an answer, and this is where the answer is.
    echo "--- input devices ---"
    cat /proc/bus/input/devices 2>/dev/null | grep -e "^N" -e "^H" -e "^B: KEY" -e "^B: ABS" | head -30
    echo

    echo "--- what is on the card ---"
    for d in /mnt/us/fonts /mnt/us/ebooks /mnt/us/crosspoint; do
        echo "$d: $(ls "$d" 2>/dev/null | wc -l) entries"
    done
    echo

    chmod +x "$BASE/crosspoint" 2>/dev/null

    # Run from RAM, not from the card, and the reason is not speed.
    #
    # Plugging in USB unmounts /mnt/us on the device and hands the raw block
    # device to the host. A running process still has its code pages mapped
    # from that filesystem: the ones already resident keep working, which is
    # why reading carried on fine, but the first branch into code that had not
    # been paged in yet sends the kernel back to the file, where a newly copied
    # binary now sits at those offsets. It reads another program's bytes and
    # dies. That is what "opened Settings and it crashed" was.
    #
    # Copying to tmpfs first breaks the link: the image being executed is in
    # RAM and no longer cares what happens to the card.
    RUN="$BASE/crosspoint"
    # The margin is deliberately fat. /tmp is RAM that the Kindle's own
    # framework uses, and taking 3 MB of a small tmpfs to save this process a
    # hazard would be trading our problem for the system's. If there is not
    # room to spare, run from the card and say so.
    NEED_KB=$(( $(ls -l "$BASE/crosspoint" | awk '{print $5}') / 1024 + 6144 ))
    FREE_KB=$(df -k /tmp 2>/dev/null | tail -1 | awk '{print $4}')
    if [ -n "$FREE_KB" ] && [ "$FREE_KB" -gt "$NEED_KB" ] && cp "$BASE/crosspoint" /tmp/crosspoint 2>/dev/null; then
        chmod +x /tmp/crosspoint
        RUN=/tmp/crosspoint
        echo "running from tmpfs: need ${NEED_KB}KB, free ${FREE_KB}KB"
    else
        echo "running from the card: /tmp has ${FREE_KB:-?}KB free, needed ${NEED_KB}KB"
        echo "  (replacing the binary while this runs will crash it later)"
    fi

    # The framework shares /dev/fb0 with us, and it never stopped drawing.
    #
    # Its status bar redraws on a schedule of its own, because the clock ticks,
    # straight into the framebuffer we are both holding. Our top rows get
    # replaced, the reader notices (it watches for exactly that) and repaints,
    # and on e-ink a repaint of the page is a full flash of the whole screen
    # for the sake of one line. Reported as "the Kindle header blinks and
    # degrades the whole screen", which is both halves of that sentence.
    #
    # pillow is the Kindle's own UI layer: status bar, dialogs, notifications.
    # Turning it off removes the cause instead of reacting to it.
    PILLOW=no
    restore_pillow() {
        [ "$PILLOW" = yes ] || return 0
        PILLOW=no
        "$LIPC_SET" com.lab126.pillow disableEnablePillow enable 2>&1
        echo "pillow: chrome restored (exit $?)"
    }
    echo "--- the framework's chrome ---"
    echo "lipc tools on this firmware: $(ls /usr/bin/lipc-* 2>/dev/null | tr '\n' ' ')"
    if [ -n "$LIPC_SET" ]; then
        if "$LIPC_SET" com.lab126.pillow disableEnablePillow disable 2>&1; then
            PILLOW=yes
            # Restored on every exit path, normal or not: leaving the Kindle's
            # own UI without a status bar would be our bug showing up in their
            # software, with nothing on screen to explain it.
            trap restore_pillow EXIT HUP INT TERM
            echo "pillow: chrome disabled for this run"
        else
            echo "pillow: disableEnablePillow refused (exit $?); the status bar will keep painting"
            # If the property name is wrong on this firmware, the answer is
            # here rather than in another round of guessing.
            echo "  what com.lab126.pillow actually offers:"
            lipc-probe com.lab126.pillow 2>&1 | head -30
        fi
    else
        echo "pillow: no lipc-set-prop on this firmware; the status bar will keep painting"
    fi
    echo

    echo "--- starting ---"
    if [ -x "$RUN" ]; then
        "$RUN" &
    else
        echo "not executable via the vfat mount; going through the loader"
        /lib/ld-linux.so.3 "$RUN" &
    fi
    pid=$!
    echo "pid: $pid"

    wait "$pid"
    status=$?
    echo "exit status: $status"
    # 128+N is death by signal N: 139 is SIGSEGV, 134 SIGABRT, 143 SIGTERM.
    if [ "$status" -gt 128 ]; then
        echo "  (killed by signal $((status - 128)))"
    fi

    # Hand the screen back.
    #
    # The first attempt at this asked appmgrd to start the home booklet, which
    # returned success and repainted nothing: home was ALREADY the foreground
    # app, so there was no state change for the framework to redraw. It never
    # knew its screen had been taken. The device came back only on replug,
    # because entering USB mode IS a state change.
    #
    # So: leave a readable screen first, collect the evidence while the CPU is
    # certainly awake, and only then force a real state change. If the force
    # works the framework paints over the message; if it does not, the message
    # is still standing and says what to do. A blank panel with no way back is
    # the one outcome worth ruling out.
    FBINK=/mnt/us/libkh/bin/fbink
    [ "$RUN" = /tmp/crosspoint ] && rm -f /tmp/crosspoint

    echo "--- leaving a message on the panel ---"
    if [ -x "$FBINK" ]; then
        # One call per line, and no empty strings. fbink refuses to print an
        # empty string and ABORTS THE WHOLE CALL with 255 when it meets one, so
        # the blank line between these used to take the two lines after it down
        # with it: the panel said "CrossPoint closed." and nothing about how to
        # get back. A separate call per row also means one bad row cannot
        # silence the others.
        row=18
        for line in \
            "CrossPoint closed." \
            " " \
            "Press the power button to return" \
            "to the Kindle."
        do
            "$FBINK" -q -m -y "$row" "$line" 2>&1
            echo "  fbink row $row: exit $?"
            row=$((row + 1))
        done
    else
        echo "  fbink not found at $FBINK"
    fi

    # Evidence for next time, cheap and read-only. It runs BEFORE the power
    # press because that press suspends the CPU, and a log half-written across
    # a suspend is the kind of thing that costs a run to notice.
    echo
    echo "--- what this firmware exposes ---"
    echo "lipc services (names only; -40 used to cut the list off above pillow):"
    lipc-probe -a 2>&1 | grep "com\." | head -60
    # Which service owns the chrome, and what it will answer to. Asked because
    # the menu bar does not come back on its own after this process hands the
    # panel over: each icon repaints only when it is touched, which is the
    # framework redrawing one widget at a time with no idea the rest is stale.
    echo "pillow properties:"
    lipc-probe com.lab126.pillow 2>&1 | head -30
    echo "winmgr properties:"
    lipc-probe com.lab126.winmgr 2>&1 | head -20
    echo "home booklet properties:"
    lipc-probe com.lab126.booklet.home 2>&1 | head -20
    # Cheap self-test, because a guard that cannot succeed is worse than one
    # that fails: it reads as an answer. `echo` is certainly present.
    if command -v echo >/dev/null 2>&1; then
        echo "shell: command -v works"
    else
        echo "shell: command -v unsupported; guards written with it never fire"
    fi
    echo "powerd properties:"
    lipc-probe com.lab126.powerd 2>&1 | head -30
    echo "upstart jobs:"
    initctl list 2>&1 | grep -i -e gui -e framework -e pillow -e powerd | head -10
    echo "/etc/upstart:"
    ls /etc/upstart 2>&1 | head -20

    echo
    echo "=== finished: $(date) ==="

    # Last, because it suspends the device. One press, not two: the first one
    # sleeps the CPU and this script with it, so a second press would not fire
    # until the user had already woken the device by hand, and would then put
    # it straight back to sleep. Going down draws the screensaver, which is the
    # full repaint that was missing; coming back up is the user's own press and
    # lands on the Kindle home screen.
    restore_pillow

    echo "--- simulating a power button press ---"
    if [ -n "$LIPC_SET" ]; then
        "$LIPC_SET" com.lab126.powerd powerButton 1 2>&1
        echo "  powerButton: exit $?"
    else
        echo "  no lipc-set-prop on this firmware; the message on screen is the fallback"
    fi
} > "$LOG" 2>&1
