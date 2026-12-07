#!/usr/bin/env bash
# Build a 64-bit AppImage of LaserGRBL (Wine + wine-mono + the app in one file).
#
#   ./package-appimage.sh                # bundles Wine 10.0 (nothing to install)
#   ./package-appimage.sh --system-wine  # small AppImage, uses the host's wine
#   ./package-appimage.sh --no-mono      # wine-mono fetched on first start
#
# The AppImage is 64-bit because that is what the app's 64-bit-only features
# (centerline tracing) need, and because a wine64-only prefix needs no
# wine32:i386.
#
# First start creates the prefix (~500 MB, wine-mono + winetricks gdiplus are
# installed into it) under $XDG_DATA_HOME/lasergrbl, so the AppImage itself
# stays read-only and reusable.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$HERE"

VERSION=$(sed -n 's/^\[assembly: AssemblyVersion ("\(.*\)")\].*/\1/p' ../LaserGRBL/AssemblyInfo.cs | head -1)
VERSION=${VERSION:-0.0.0}
NAME=LaserGRBL-$VERSION-x86_64
DIST=$HERE/dist
BUILD=$DIST/appimage
APPDIR=$BUILD/$NAME.AppDir
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/lasergrbl
# Wine 10 is the minimum for the 64-bit build: Wine 9.0 crashes when
# WaitCommEvent() is used from a 64-bit process (wine spawns its wait_for_event
# worker with a NULL argument), and mono's System.IO.Ports - i.e. the app's
# serial layer - calls exactly that.
WINE_VERSION=${WINE_VERSION:-10.0}
MONO_VERSION=${MONO_VERSION:-9.4.0}

with_wine=1
with_mono=1
while [[ $# -gt 0 ]]; do
	case $1 in
	--system-wine) with_wine=0 ;;
	--no-mono) with_mono=0 ;;
	--wine-version)
		WINE_VERSION=$2
		shift
		;;
	-h | --help)
		sed -n '2,13p' "$0"
		exit 0
		;;
	*)
		echo "error: unknown option $1" >&2
		exit 2
		;;
	esac
	shift
done

mkdir -p "$CACHE" "$DIST"

fetch() { # fetch URL FILE
	[[ -s $2 ]] && return 0
	echo ">> downloading $(basename "$2")"
	curl -fL --retry 2 -o "$2.part" "$1"
	mv "$2.part" "$2"
}

# --- app (PE32+ / x64) ------------------------------------------------------
echo ">> building 64-bit app"
make -s build64 >/dev/null

# --- AppDir -----------------------------------------------------------------
echo ">> staging $APPDIR"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib/lasergrbl" \
	"$APPDIR/usr/share/applications" "$APPDIR/usr/share/icons/hicolor/256x256/apps"

# same relative layout as this directory, so run.sh needs no changes
mkdir -p "$APPDIR/usr/lib/lasergrbl/bin/x64/Release/net48"
cp -a bin/x64/Release/net48/. "$APPDIR/usr/lib/lasergrbl/bin/x64/Release/net48/"
rm -f "$APPDIR/usr/lib/lasergrbl/bin/x64/Release/net48"/*.pdb
cp run.sh setup-prefix.sh "$APPDIR/usr/lib/lasergrbl/"

if [[ $with_mono == 1 ]]; then
	msi=$(ls "${TMPDIR:-/tmp}"/wine-mono-*-x86.msi "$CACHE"/wine-mono-*-x86.msi 2>/dev/null | sort -V | tail -1 || true)
	if [[ -z $msi ]]; then
		msi=$CACHE/wine-mono-$MONO_VERSION-x86.msi
		fetch "https://dl.winehq.org/wine/wine-mono/$MONO_VERSION/wine-mono-$MONO_VERSION-x86.msi" "$msi"
	fi
	echo ">> bundling wine-mono $(basename "$msi")"
	cp "$msi" "$APPDIR/usr/lib/lasergrbl/"
fi

# --- optional bundled Wine (wine64 only, no i386 needed) --------------------
if [[ $with_wine == 1 ]]; then
	tarball=$CACHE/wine-$WINE_VERSION-amd64.tar.xz
	fetch "https://github.com/Kron4ek/Wine-Builds/releases/download/$WINE_VERSION/wine-$WINE_VERSION-amd64.tar.xz" "$tarball"
	echo ">> unpacking bundled wine $WINE_VERSION"
	mkdir -p "$APPDIR/usr/lib/wine"
	tar -xf "$tarball" -C "$APPDIR/usr/lib/wine" --strip-components=1
fi

# --- icon + desktop ---------------------------------------------------------
python3 - "$HERE/../LaserGRBL/Grafica/LaserGrbl.ico" "$APPDIR" <<'PY'
import sys
from PIL import Image
src, appdir = sys.argv[1], sys.argv[2]
img = Image.open(src).convert("RGBA")
img.resize((256, 256), Image.LANCZOS).save(f"{appdir}/usr/share/icons/hicolor/256x256/apps/lasergrbl.png")
img.resize((256, 256), Image.LANCZOS).save(f"{appdir}/lasergrbl.png")
PY
ln -s usr/share/icons/hicolor/256x256/apps/lasergrbl.png "$APPDIR/.DirIcon"

cat >"$APPDIR/usr/share/applications/lasergrbl.desktop" <<'EOF'
[Desktop Entry]
Type=Application
Name=LaserGRBL
GenericName=Laser engraver controller
Comment=Laser optimized GUI for Grbl
Exec=lasergrbl %f
Icon=lasergrbl
Terminal=false
Categories=Graphics;Engineering;
Keywords=laser;grbl;engraver;cnc;
X-AppImage-Version=
EOF
cp "$APPDIR/usr/share/applications/lasergrbl.desktop" "$APPDIR/lasergrbl.desktop"
sed -i "s/^X-AppImage-Version=.*/X-AppImage-Version=$VERSION/" "$APPDIR/lasergrbl.desktop"

cat >"$APPDIR/usr/bin/lasergrbl" <<'EOF'
#!/bin/sh
HERE=$(dirname "$(readlink -f "$0")")
exec "$HERE/../lib/lasergrbl/run.sh" --win64 "$@"
EOF
chmod +x "$APPDIR/usr/bin/lasergrbl"

cat >"$APPDIR/AppRun" <<'EOF'
#!/bin/sh
# AppRun - entry point of the AppImage (no FUSE, no extraction).
HERE=$(dirname "$(readlink -f "$0")")

# bundled wine (wine64 only, relocatable Kron4ek build); falls back to the host
if [ -x "$HERE/usr/lib/wine/bin/wine" ]; then
	export PATH="$HERE/usr/lib/wine/bin:$PATH"
	export WINELOADER="$HERE/usr/lib/wine/bin/wine"
	export WINEDLLPATH="$HERE/usr/lib/wine/lib/wine"
	export LD_LIBRARY_PATH="$HERE/usr/lib/wine/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
fi

# per-user data: prefix + settings live outside the (read-only) AppImage
export LASERGRBL_ARCH=64
export WINEPREFIX="${WINEPREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/lasergrbl/prefix}"
export WINEDEBUG="${WINEDEBUG:--all}"

exec "$HERE/usr/lib/lasergrbl/run.sh" --win64 "$@"
EOF
chmod +x "$APPDIR/AppRun"

# AppImage wants everything world-readable
chmod -R a+rX "$APPDIR"

# --- build the AppImage -----------------------------------------------------
tool=$CACHE/appimagetool-x86_64.AppImage
fetch "https://github.com/AppImage/appimagetool/releases/download/continuous/appimagetool-x86_64.AppImage" "$tool"
chmod +x "$tool"

out=$DIST/$NAME.AppImage
rm -f "$out"
echo ">> squashing"
if ! "$tool" --version >/dev/null 2>&1; then
	# appimagetool is itself an AppImage: without FUSE, run it extracted
	echo ">> appimagetool cannot run through FUSE, extracting it"
	(cd "$CACHE" && "$tool" --appimage-extract >/dev/null 2>&1)
	ARCH=x86_64 "$CACHE/squashfs-root/AppRun" "$APPDIR" "$out"
else
	ARCH=x86_64 "$tool" "$APPDIR" "$out"
fi

[[ -s $out ]] || { echo "error: appimagetool failed to produce $out" >&2; exit 1; }
chmod +x "$out"

# --- smoke test -------------------------------------------------------------
echo ">> smoke test"
if timeout -k 5 120 "$out" --appimage-extract-and-run --help >/tmp/lasergrbl-appimage-test.log 2>&1 ||
	timeout -k 5 120 "$out" --help >>/tmp/lasergrbl-appimage-test.log 2>&1; then
	echo "   ok: launcher answers --help"
else
	echo "   warning: smoke test failed, see /tmp/lasergrbl-appimage-test.log" >&2
fi

echo
echo "done:"
ls -lh "$out"
echo "  $out                 # run it (needs FUSE2, or --appimage-extract-and-run)"
echo "  first start creates ${WINEPREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/lasergrbl/prefix}"
