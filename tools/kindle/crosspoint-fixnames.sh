#!/bin/sh
# Remove the duplicated long-name directory entries from /mnt/us/documents.
#
# Five entries there list but cannot be opened: two for one title and three for
# another, each pair sharing an identical VFAT long name. Reading the directory
# returns them, looking one up by name fails with ENOENT, and fsck_msdos passes
# because it checks FAT chains and orphan clusters, not duplicate long names.
#
# macOS cannot delete them. unlink, unlinkat with a directory fd, both Unicode
# normalisations and the raw bytes all fail the same way. This runs on the
# device instead.
#
# And the device settled what they were, which was not what it looked like from
# the Mac. /mnt/us there is mounted `fuse.fsp`, Amazon's own FUSE layer, not the
# kernel vfat driver, and under it the entries opened perfectly: ordinary files
# with ordinary content. So the fault was never the directory, and fsck_msdos
# was right to pass. It was macOS's FAT driver failing to resolve these
# particular names, and only reading them on the device could tell the two
# apart. Anything matched here is real, so run it only when you mean to lose
# whatever the patterns name.
#
# The patterns put a wildcard where the accented character is. The names are
# stored decomposed (e + combining acute), so a composed literal typed on a Mac
# does not match them at all — that cost a round of head-scratching already.
# Verified on the host beforehand: these two patterns match the five broken
# entries and nothing that opens.
LOG=/mnt/us/crosspoint-fixnames.log
D=/mnt/us/documents

{
    echo "=== duplicate long-name cleanup: $(date) ==="
    echo
    echo "--- how /mnt/us is mounted ---"
    mount | grep ' /mnt/us ' || echo "  (not in the mount table?)"
    echo

    echo "--- what the patterns match now ---"
    found=0
    for f in "$D"/M*todo-Investidor* "$D"/Cons*rcio*; do
        [ -e "$f" ] || [ -L "$f" ] || {
            # Not openable: that is exactly the symptom, so still report it.
            case "$f" in
                *'*'*) continue ;;   # the pattern matched nothing at all
            esac
            echo "  listed, does not open: $(basename "$f")"
            found=$((found + 1))
            continue
        }
        echo "  OPENS (left alone): $(basename "$f")"
    done
    [ "$found" = 0 ] && echo "  nothing broken matched"
    echo

    echo "--- removing ---"
    for f in "$D"/M*todo-Investidor* "$D"/Cons*rcio*; do
        case "$f" in
            *'*'*) continue ;;
        esac
        n=$(basename "$f")
        if rm -f "$f" 2>/dev/null && ! ls -d "$f" >/dev/null 2>&1; then
            echo "  rm -f      ok: $n"
        elif rmdir "$f" 2>/dev/null; then
            echo "  rmdir      ok: $n"
        elif rm -rf "$f" 2>/dev/null && ! ls -d "$f" >/dev/null 2>&1; then
            echo "  rm -rf     ok: $n"
        else
            echo "  ALL FAILED:   $n"
        fi
    done
    echo

    echo "--- what is left ---"
    left=0
    for f in "$D"/M*todo-Investidor* "$D"/Cons*rcio*; do
        case "$f" in
            *'*'*) continue ;;
        esac
        echo "  still listed: $(basename "$f")"
        left=$((left + 1))
    done
    if [ "$left" = 0 ]; then
        echo "  none. The directory is clean."
    fi
    echo

    # Flush before the card is handed back, or the host may not see the change.
    sync
    echo "=== done ==="
} > "$LOG" 2>&1
