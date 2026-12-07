#!/usr/bin/env bash
# Build a portable, self-contained directory tree and tar.xz for distribution.
#
#   ./package.sh                 # tarball in dist/ (bundles wine-mono if cached)
#   ./package.sh --no-mono       # smaller tarball, wine-mono fetched on 1st run
#   ./package.sh --mono FILE.msi # bundle a specific wine-mono installer
#
# The result needs a system Wine with the 32-bit loader (wine32:i386) - see
# README.md, "Packaging".  Extract anywhere and run ./run.sh, or run install.sh
# to put it in ~/.local/share/lasergrbl with a menu entry.
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
cd "$HERE"

VERSION=$(sed -n 's/^\[assembly: AssemblyVersion ("\(.*\)")\]/\1/p' ../LaserGRBL/AssemblyInfo.cs | head -1)
VERSION=${VERSION:-0.0.0}
NAME=LaserGRBL-$VERSION-linux-x86_64
DIST=$HERE/dist
STAGE=$DIST/$NAME

mono_msi=""
while [[ $# -gt 0 ]]; do
	case $1 in
	--no-mono) mono_msi="-" ;;
	--mono)
		mono_msi=$2
		shift
		;;
	-h | --help)
		sed -n '2,12p' "$0"
		exit 0
		;;
	*)
		echo "error: unknown option $1" >&2
		exit 2
		;;
	esac
	shift
done

if [[ -z $mono_msi ]]; then
	mono_msi=$(ls "${TMPDIR:-/tmp}"/wine-mono-*-x86.msi "$HOME"/.cache/lasergrbl/wine-mono-*-x86.msi 2>/dev/null | sort -V | tail -1 || true)
	[[ -n $mono_msi ]] || echo "note: no wine-mono .msi found, it will be downloaded on first run"
fi

echo ">> building"
make -s build >/dev/null

echo ">> staging $STAGE"
rm -rf "$STAGE"
mkdir -p "$STAGE/bin/$([ -d bin/Release ] && echo Release || echo Debug)" "$STAGE/icons"

# application (same relative layout as this directory, so run.sh works as-is)
cp -a bin/* "$STAGE/bin/"
cp run.sh setup-prefix.sh README.md "$STAGE/"
chmod +x "$STAGE/run.sh" "$STAGE/setup-prefix.sh"

if [[ -n $mono_msi && $mono_msi != "-" ]]; then
	echo ">> bundling $(basename "$mono_msi")"
	cp "$mono_msi" "$STAGE/"
fi

# icon: .ico -> png (desktop environments want png/svg)
python3 - "$HERE/../LaserGRBL/Grafica/LaserGrbl.ico" "$STAGE/icons" <<'PY'
import sys, os
from PIL import Image
src, out = sys.argv[1], sys.argv[2]
img = Image.open(src)
for size in (16, 24, 32, 48, 64, 128, 256):
    d = os.path.join(out, f"{size}x{size}")
    os.makedirs(d, exist_ok=True)
    img.size = (256, 256) if size > img.size[0] else img.size
    img.resize((size, size), Image.LANCZOS).save(os.path.join(d, "lasergrbl.png"))
print("icons written")
PY

cat >"$STAGE/lasergrbl.desktop" <<'EOF'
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
EOF

cat >"$STAGE/install.sh" <<'EOF'
#!/usr/bin/env bash
# Install this unpacked LaserGRBL into ~/.local (no root needed).
#
#   ./install.sh                 # ~/.local/share/lasergrbl
#   ./install.sh --prefix DIR    # somewhere else
#   ./install.sh --no-desktop    # skip menu entry / icons
set -euo pipefail
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)

PREFIX_BASE=${PREFIX_BASE:-$HOME/.local}
desktop=1
while [[ $# -gt 0 ]]; do
	case $1 in
	--prefix)
		PREFIX_BASE=$2
		shift
		;;
	--no-desktop) desktop=0 ;;
	-h | --help)
		sed -n '2,7p' "$0"
		exit 0
		;;
	*)
		echo "error: unknown option $1" >&2
		exit 2
		;;
	esac
	shift
done

target=$PREFIX_BASE/share/lasergrbl
echo ">> installing to $target"
mkdir -p "$PREFIX_BASE/bin" "$PREFIX_BASE/share/applications"
rm -rf "$target"
cp -a "$HERE" "$target"
rm -rf "$target/dist"

cat >"$PREFIX_BASE/bin/lasergrbl" <<WRAP
#!/bin/sh
exec "$target/run.sh" "\$@"
WRAP
chmod +x "$PREFIX_BASE/bin/lasergrbl"

if [[ $desktop == 1 ]]; then
	for size in "$target"/icons/*x*; do
		[[ -d $size ]] || continue
		d=$PREFIX_BASE/share/icons/hicolor/$(basename "$size")/apps
		mkdir -p "$d"
		cp "$size/lasergrbl.png" "$d/lasergrbl.png"
	done
	sed 's|^Exec=.*|Exec='"$PREFIX_BASE"'/bin/lasergrbl %f|' \
		"$HERE/lasergrbl.desktop" >"$PREFIX_BASE/share/applications/lasergrbl.desktop"
	command -v update-desktop-database >/dev/null 2>&1 &&
		update-desktop-database "$PREFIX_BASE/share/applications" >/dev/null 2>&1 || true
	command -v gtk-update-icon-cache >/dev/null 2>&1 &&
		gtk-update-icon-cache -q "$PREFIX_BASE/share/icons/hicolor" >/dev/null 2>&1 || true
fi

echo
echo "installed. start it with:"
echo "  $PREFIX_BASE/bin/lasergrbl            # or from the application menu"
echo
echo "First start creates the Wine prefix (wine-mono, native gdiplus)."
EOF
chmod +x "$STAGE/install.sh"

tar -C "$DIST" -cJf "$DIST/$NAME.tar.xz" "$NAME"

echo
echo "done:"
ls -lh "$DIST/$NAME.tar.xz"
echo "  tar -xf $NAME.tar.xz && cd $NAME && ./install.sh"
