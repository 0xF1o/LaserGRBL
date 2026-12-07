#!/usr/bin/env bash
# Create the 64-bit Wine prefix used by LaserGRBL: win64 prefix + wine-mono.
#
#   ./setup-prefix.sh             # ~/.wine-lasergrbl64
#   ./setup-prefix.sh --force     # recreate from scratch
#   WINEPREFIX=/some/where ./setup-prefix.sh
#
# A win64 prefix needs no wine32:i386, no i386 multiarch and no native gdiplus
# (the app is PE32+, so Windows' 32-bit gdiplus.dll would never be loaded).
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

WINEPREFIX=${WINEPREFIX:-$HOME/.wine-lasergrbl64}
export WINEPREFIX WINEARCH=win64
export WINEDEBUG=${WINEDEBUG:--all}

force=0
[[ ${1:-} == "--force" ]] && force=1

for tool in wine curl; do
	command -v "$tool" >/dev/null 2>&1 || {
		echo "error: missing dependency: $tool" >&2
		exit 1
	}
done

if [[ $force == 1 && -d $WINEPREFIX ]]; then
	echo ">> removing $WINEPREFIX"
	wineserver -k 2>/dev/null || true
	rm -rf "$WINEPREFIX"
fi

# Wine refuses to bootstrap into a prefix directory that does not exist yet
# ("chdir to <prefix>: No such file or directory"), which is exactly the case
# for a fresh ~/.local/share/lasergrbl/prefix whose parent is missing too.
mkdir -p "$WINEPREFIX"

if [[ ! -d $WINEPREFIX/drive_c/windows ]]; then
	echo ">> creating 64-bit prefix $WINEPREFIX"
	if ! wineboot -i >/dev/null 2>&1; then
		echo "error: 'wineboot -i' failed for $WINEPREFIX (try: WINEDEBUG= wineboot -i)" >&2
		exit 1
	fi
fi

# --- wine-mono (the .NET Framework replacement) -----------------------------
if [[ ! -e $WINEPREFIX/drive_c/windows/mono/mono-2.0/bin/libmono-2.0-x86_64.dll ]]; then
	# a copy shipped next to this script (AppImage) avoids the download
	msi=$(ls "$HERE"/wine-mono-*-x86.msi 2>/dev/null | tail -1 || true)
	if [[ -z $msi ]]; then
		WINE_MONO_VERSION=${WINE_MONO_VERSION:-9.4.0}
		msi=${TMPDIR:-/tmp}/wine-mono-$WINE_MONO_VERSION-x86.msi
		if [[ ! -s $msi ]]; then
			echo ">> downloading wine-mono $WINE_MONO_VERSION"
			curl -fL --retry 2 -o "$msi.part" \
				"https://dl.winehq.org/wine/wine-mono/$WINE_MONO_VERSION/wine-mono-$WINE_MONO_VERSION-x86.msi"
			mv "$msi.part" "$msi"
		fi
	fi
	echo ">> installing wine-mono from $(basename "$msi")"
	wine msiexec /i "$msi" /qn >/dev/null 2>&1 ||
		echo "warning: wine-mono installer returned an error" >&2
fi

# --- renderer ---------------------------------------------------------------
# The FBO preview path is the one that misbehaved for one user (import dialog
# stopped reacting); DIB is the same OpenGL preview with double buffering and
# has been stable.  Set it as the prefix default; the Settings dialog can
# change it later.  Override with LASERGRBL_GRAPHICS=nogl|swgl|fbo|auto.
mode=${LASERGRBL_GRAPHICS_MODE:-2}     # 0=auto 1=gdi(nogl) 2=dib(swgl) 3=fbo
helper=""
for cand in "$HERE"/bin/*/net48/SetGraphicMode.exe "$HERE/SetGraphicMode.exe"; do
	[[ -f $cand ]] && helper=$cand && break
done
if [[ -n $helper ]]; then
	echo ">> setting graphic mode to $mode"
	wine "$helper" "$mode" >/dev/null 2>&1 || echo "warning: could not set the graphic mode" >&2
fi

# --- prime the prefix -------------------------------------------------------
# The first prefix update rewrites dosdevices/com1..com32 -> /dev/ttyS* and
# would silently undo a serial port mapping, so run it once now.
echo ">> priming prefix"
timeout -k 5 180 wine cmd /c exit >/dev/null 2>&1 || true

echo
echo "prefix ready: $WINEPREFIX"
echo "  wine-mono: $(ls "$WINEPREFIX/drive_c/windows/mono/mono-2.0/bin/libmono-2.0-x86_64.dll" 2>/dev/null || echo MISSING)"
echo
echo "note: the app's serial layer needs Wine >= 10 (Wine 9 crashes in WaitCommEvent)."
echo "next: ./run.sh --port /dev/ttyUSB0     # -> COM10"
