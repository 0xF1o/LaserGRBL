#!/usr/bin/env bash
# Create the Wine prefix used by LaserGRBL: 32-bit prefix + wine-mono + native
# gdiplus, which is the combination upstream recommends for Linux
# (https://lasergrbl.com/faq/ -> "Linux Users").
#
#   ./setup-prefix.sh             # 32-bit prefix: ~/.wine-lasergrbl
#   ./setup-prefix.sh --win64     # 64-bit prefix: ~/.wine-lasergrbl64
#   ./setup-prefix.sh --force     # recreate from scratch
#   PREFIX=/some/where ./setup-prefix.sh
#
# 64-bit is required for features that are 64-bit only (centerline tracing),
# and needs neither wine32:i386 nor native gdiplus.
set -euo pipefail

arch=32
force=0
for arg in "$@"; do
	case $arg in
	--win64) arch=64 ;;
	--win32) arch=32 ;;
	--force) force=1 ;;
	esac
done

if [[ $arch == 64 ]]; then
	WINEARCH=win64
	default_prefix=$HOME/.wine-lasergrbl64
else
	WINEARCH=win32
	default_prefix=$HOME/.wine-lasergrbl
fi
WINEPREFIX=${WINEPREFIX:-${PREFIX:-$default_prefix}}
export WINEPREFIX WINEARCH
export WINEDEBUG=${WINEDEBUG:--all}

# --- dependency checks ------------------------------------------------------
fail=0
need() {
	if ! command -v "$1" >/dev/null 2>&1; then
		echo "error: missing dependency: $1 ${2:+(apt install $2)}" >&2
		fail=1
	fi
}
need wine "wine"
need curl "curl"
# /usr/bin/wine silently degrades to wine64 without the 32-bit loader
if [[ $arch == 32 && ! -x /usr/lib/wine/wine ]]; then
	echo "error: 32-bit Wine loader missing (wine32:i386)." >&2
	echo "       sudo dpkg --add-architecture i386 && sudo apt install wine32:i386" >&2
	echo "       ...or use the 64-bit build: $0 --win64" >&2
	fail=1
fi
[[ $fail == 0 ]] || exit 1

if [[ $force == 1 && -d $WINEPREFIX ]]; then
	echo ">> removing $WINEPREFIX"
	wineserver -k 2>/dev/null || true
	rm -rf "$WINEPREFIX"
fi

# --- prefix -----------------------------------------------------------------
# wine refuses to bootstrap into a directory that does not exist yet ("chdir to
# <prefix>: No such file or directory"), e.g. a fresh
# ~/.local/share/lasergrbl/prefix where the parent is missing too.
mkdir -p "$WINEPREFIX"

if [[ ! -d $WINEPREFIX/drive_c/windows ]]; then
	echo ">> creating ${arch}-bit prefix $WINEPREFIX"
	if ! wineboot -i >/dev/null 2>&1; then
		echo "error: 'wineboot -i' failed for $WINEPREFIX" >&2
		echo "       try: WINEDEBUG= wineboot -i" >&2
		exit 1
	fi
fi

# --- wine-mono (the .NET Framework replacement) -----------------------------
mono_lib=libmono-2.0-x86.dll
[[ $arch == 64 ]] && mono_lib=libmono-2.0-x86_64.dll
if [[ ! -e $WINEPREFIX/drive_c/windows/mono/mono-2.0/bin/$mono_lib ]]; then
	# a packaged copy next to this script avoids the download entirely
	msi=$(ls "$HERE"/wine-mono-*-x86.msi 2>/dev/null | tail -1 || true)
	if [[ -z $msi ]]; then
		if [[ -z ${WINE_MONO_VERSION:-} ]]; then
			wine_major=$(wine --version | sed -E 's/^wine-([0-9]+).*/\1/')
			WINE_MONO_VERSION=$(curl -fsSL https://dl.winehq.org/wine/wine-mono/ |
				grep -oE "$wine_major\.[0-9]+(\.[0-9]+)?" | sort -uV | tail -1)
		fi
		msi=${TMPDIR:-/tmp}/wine-mono-$WINE_MONO_VERSION-x86.msi
		if [[ ! -s $msi ]]; then
			echo ">> downloading wine-mono $WINE_MONO_VERSION"
			curl -fL -o "$msi" \
				"https://dl.winehq.org/wine/wine-mono/$WINE_MONO_VERSION/wine-mono-$WINE_MONO_VERSION-x86.msi"
		fi
	fi
	echo ">> installing wine-mono from $msi"
	wine msiexec /i "$msi" /qn >/dev/null 2>&1 || true
fi

# --- native gdiplus ---------------------------------------------------------
# mono's System.Drawing goes through gdiplus; Wine's builtin one mis-renders
# some of LaserGRBL's panels, so use Microsoft's.
# 64-bit: the winetricks verb only ships the 32-bit DLL, which a PE32+ app never
# loads, so keep Wine's builtin gdiplus there.
if [[ $arch == 32 ]] && ! wine reg query 'HKCU\Software\Wine\DllOverrides' 2>/dev/null | grep -qi gdiplus; then
	if command -v winetricks >/dev/null 2>&1; then
		echo ">> installing native gdiplus (winetricks)"
		winetricks -q gdiplus >/dev/null 2>&1 || echo "warning: winetricks gdiplus failed"
	else
		echo "warning: winetricks not installed, skipping native gdiplus." >&2
		echo "         sudo apt install winetricks && $0   # then re-run to apply" >&2
	fi
fi

# --- prime the prefix -------------------------------------------------------
# The first prefix update rewrites dosdevices/com1..com32 -> /dev/ttyS*, which
# would silently undo serial port mappings.  Run it once now, while no app is
# using a mapping.
echo ">> priming prefix (this also stops later com* symlink resets)"
timeout -k 5 120 wine cmd /c exit >/dev/null 2>&1 || true

echo
echo "prefix ready: $WINEPREFIX"
echo "  wine-mono: $(ls "$WINEPREFIX/drive_c/windows/mono/mono-2.0/bin/$mono_lib" 2>/dev/null || echo MISSING)"
echo "  gdiplus:   $(wine reg query 'HKCU\Software\Wine\DllOverrides' 2>/dev/null | grep -i gdiplus | tr -s ' ' || echo 'builtin')"
echo
if [[ $arch == 64 ]]; then
	echo "next: ./run.sh --win64 --port /dev/ttyUSB0     # -> COM10"
else
	echo "next: ./run.sh --port /dev/ttyUSB0     # -> COM10"
fi
