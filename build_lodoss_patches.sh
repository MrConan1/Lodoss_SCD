#!/bin/zsh
# build_lodoss_patches.sh - builds every patched file of the English translation of
# Record of Lodoss War (Sega CD) into Build/Patch_Out.  macOS / Linux counterpart of
# build_lodoss_patches.bat (same build, same results).
#
#   Reads   Original_Files/   the untouched Japanese files (see Original_Files/README.md)
#           Translation/      English text, font, map labels, subtitles, credit screens, title text
#   Writes  Build/Patch_Out/  121 .X, 57 .SY, MSTART.BIN, SSTART.BIN, 1216.FNT, 14 .AV, PLAY.TSK, START.BG
#           Build/build_log.txt  (warnings included)
#
#   Run it in Terminal from anywhere:   ./build_lodoss_patches.sh
#   (first time only, if macOS refuses:  chmod +x build_lodoss_patches.sh)
#   Options:                            ./build_lodoss_patches.sh --clean
#                                       ./build_lodoss_patches.sh --new-dictionary
#
#   Needs Python 3.8 or later (python.org installer, Homebrew, or Xcode's python3) and, once:
#       python3 -m pip install numpy pillow
#   (with Homebrew's Python add --user, or use a virtual environment: see README.md)

cd "${0:A:h}" || exit 1

PY=""
for cand in python3 python; do
    if command -v "$cand" >/dev/null 2>&1 && \
       "$cand" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 8) else 1)' >/dev/null 2>&1; then
        PY="$cand"
        break
    fi
done
if [[ -z "$PY" ]]; then
    print "Python 3.8 or later was not found.  Install it from https://www.python.org"
    print "(or: brew install python) and run this again."
    exit 1
fi

"$PY" Tools/build_all.py "$@"
rc=$?
print
if (( rc != 0 )); then
    print "BUILD FAILED - see the ERROR lines above, or Build/build_log.txt"
else
    print "The patched files are in Build/Patch_Out"
fi
exit $rc
