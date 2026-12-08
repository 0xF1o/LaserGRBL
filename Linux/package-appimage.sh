#!/usr/bin/env bash
# Build the 64-bit AppImage: LaserGRBL (PE32+) + Wine 10 + wine-mono in one file.
#
#   ./package-appimage.sh
#
# Everything is bundled, so the target machine needs nothing but a 64-bit Linux
# (and libfuse2, or --appimage-extract-and-run).  No i386 packages, no
# winetricks, no system wine.
#
# The prefix is created on first start under
# ${XDG_DATA_HOME:-~/.local/share}/lasergrbl/prefix and reused afterwards, so
# the AppImage itself stays read-only and can be replaced/moved freely.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$HERE"

VERSION=$(./version.sh)
NAME=LaserGRBL-$VERSION-x86_64
DIST=$HERE/dist
APPDIR=$DIST/appimage/$NAME.AppDir
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/lasergrbl

# Wine 10 is the minimum for the 64-bit build: in Wine 9 the WaitCommEvent()
# worker thread is started with a NULL argument, and mono's System.IO.Ports -
# i.e. the app's serial layer - calls exactly that.
WINE_VERSION=${WINE_VERSION:-10.0}
MONO_VERSION=${MONO_VERSION:-9.4.0}

while [[ $# -gt 0 ]]; do
	case $1 in
	-h | --help)
		sed -n '2,14p' "$0"
		exit 0
		;;
	*)
		echo "error: unknown option $1" >&2
		exit 2
		;;
	esac
done

mkdir -p "$CACHE" "$DIST"

fetch() { # fetch URL FILE
	[[ -s $2 ]] && return 0
	echo ">> downloading $(basename "$2")"
	curl -fL --retry 2 -o "$2.part" "$1"
	mv "$2.part" "$2"
}

# --- app --------------------------------------------------------------------
echo ">> building the 64-bit app"
make -s build >/dev/null
[[ -f bin/Release/net48/LaserGRBL.exe ]] || { echo "error: build produced nothing" >&2; exit 1; }

# --- AppDir -----------------------------------------------------------------
echo ">> staging $APPDIR"
rm -rf "$APPDIR"
mkdir -p "$APPDIR/usr/bin" "$APPDIR/usr/lib/lasergrbl" \
	"$APPDIR/usr/share/applications" "$APPDIR/usr/share/icons/hicolor/256x256/apps"

# same relative layout as this directory, so run.sh needs no changes
mkdir -p "$APPDIR/usr/lib/lasergrbl/bin/Release/net48"
cp -a bin/Release/net48/. "$APPDIR/usr/lib/lasergrbl/bin/Release/net48/"
rm -f "$APPDIR/usr/lib/lasergrbl/bin/Release/net48"/*.pdb
cp run.sh setup-prefix.sh kill.sh "$APPDIR/usr/lib/lasergrbl/"

echo ">> bundling wine-mono $MONO_VERSION"
msi=$CACHE/wine-mono-$MONO_VERSION-x86.msi
fetch "https://dl.winehq.org/wine/wine-mono/$MONO_VERSION/wine-mono-$MONO_VERSION-x86.msi" "$msi"
cp "$msi" "$APPDIR/usr/lib/lasergrbl/"

echo ">> bundling wine $WINE_VERSION"
tarball=$CACHE/wine-$WINE_VERSION-amd64.tar.xz
fetch "https://github.com/Kron4ek/Wine-Builds/releases/download/$WINE_VERSION/wine-$WINE_VERSION-amd64.tar.xz" "$tarball"
mkdir -p "$APPDIR/usr/lib/wine"
tar -xf "$tarball" -C "$APPDIR/usr/lib/wine" --strip-components=1

# --- icon + desktop ---------------------------------------------------------
python3 - "$HERE/../LaserGRBL/Grafica/LaserGrbl.ico" "$APPDIR" <<'PY'
import sys
from PIL import Image
src, appdir = sys.argv[1], sys.argv[2]
img = Image.open(src).convert("RGBA").resize((256, 256), Image.LANCZOS)
img.save(f"{appdir}/usr/share/icons/hicolor/256x256/apps/lasergrbl.png")
img.save(f"{appdir}/lasergrbl.png")
PY
ln -s usr/share/icons/hicolor/256x256/apps/lasergrbl.png "$APPDIR/.DirIcon"

cat >"$APPDIR/usr/share/applications/lasergrbl.desktop" <<EOF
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
X-AppImage-Version=$VERSION
EOF
cp "$APPDIR/usr/share/applications/lasergrbl.desktop" "$APPDIR/lasergrbl.desktop"

cat >"$APPDIR/usr/bin/lasergrbl" <<'EOF'
#!/bin/sh
HERE=$(dirname "$(readlink -f "$0")")
exec "$HERE/../lib/lasergrbl/run.sh" "$@"
EOF
chmod +x "$APPDIR/usr/bin/lasergrbl"

cat >"$APPDIR/AppRun" <<'EOF'
#!/bin/sh
# AppRun - entry point of the AppImage (works without FUSE/extraction).
HERE=$(dirname "$(readlink -f "$0")")

# bundled wine (relocatable, wine64-only build)
export PATH="$HERE/usr/lib/wine/bin:$PATH"
export WINELOADER="$HERE/usr/lib/wine/bin/wine"
export LD_LIBRARY_PATH="$HERE/usr/lib/wine/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"

# prefix + settings live outside the (read-only) image
export WINEARCH=win64
export WINEPREFIX="${WINEPREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/lasergrbl/prefix}"
export WINEDEBUG="${WINEDEBUG:--all}"

exec "$HERE/usr/lib/lasergrbl/run.sh" "$@"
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

# --- Windows zip ------------------------------------------------------------
# The same net48/x64 PE runs on Windows with .NET Framework 4.x.  Ship the build
# output, minus the Linux-only helper and debug symbols, with a version marker.
winbuild=$(printf '%s' "$VERSION" | sed 's/+linux\.\([0-9][0-9]*\)$/+net48.\1/')
winzip=$DIST/LaserGRBL-$winbuild-win64.zip
echo ">> packaging $winzip"
rm -f "$winzip"
commit=$(git -C "$HERE/.." rev-parse --short HEAD 2>/dev/null || echo unknown)
python3 - "$HERE/bin/Release/net48" "$winzip" "$VERSION" "$winbuild" "$commit" <<'PY'
import os, sys, zipfile
root, out, version, winbuild, commit = sys.argv[1:6]
skip = {"LaserGRBL.pdb", "SetGraphicMode.exe", "SetGraphicMode.exe.config", "SetGraphicMode.pdb", "VERSION.txt"}
with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED, compresslevel=9) as z:
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames.sort()
        for name in sorted(filenames):
            rel = os.path.relpath(os.path.join(dirpath, name), root).replace(os.sep, "/")
            if rel in skip or rel.endswith(".pdb") or rel.startswith("harness"):
                continue
            z.write(os.path.join(dirpath, name), rel)
    z.writestr("VERSION.txt",
               "LaserGRBL %s (Windows x64, .NET Framework 4.8)\n"
               "Fork build: %s\nSource version: %s\nSource commit: %s\n"
               "Requires .NET Framework 4.8\n"
               % (winbuild.split("+")[0], winbuild, version, commit))
print("wrote", out)
PY
[[ -s $winzip ]] || { echo "error: failed to produce $winzip" >&2; exit 1; }

# --- smoke test -------------------------------------------------------------
echo ">> smoke test"
if timeout -k 5 180 "$out" --appimage-extract-and-run --help >/tmp/lasergrbl-appimage-test.log 2>&1; then
	echo "   ok: launcher answers --help"
else
	echo "   warning: smoke test failed, see /tmp/lasergrbl-appimage-test.log" >&2
fi

echo
echo "done:"
ls -lh "$out" "$winzip"
echo "  $out"
echo "  $winzip"
echo "  first start creates ${XDG_DATA_HOME:-$HOME/.local/share}/lasergrbl/prefix"
