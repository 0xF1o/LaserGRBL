#!/usr/bin/env bash
# Build (if needed) and launch LaserGRBL under Wine.
#
#   ./run.sh                          # start the app
#   ./run.sh --port /dev/ttyUSB0      # map a USB serial adapter to COM10
#   ./run.sh --port /dev/ttyUSB0:COM5 # ... or to a specific port
#   ./run.sh --win64                  # 64-bit prefix + PE32+ build (needed for
#                                     # centerline tracing)
#   ./run.sh nogl                     # extra args go to LaserGRBL
#
# Env: WINEPREFIX (default ~/.wine-lasergrbl), WINE_MONO_VERSION,
#      WINEDEBUG (set to e.g. +comm to debug serial access).
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CONFIG=${CONFIG:-Release}
ART=${ART:-$( [ "${LASERGRBL_ARCH:-32}" = 64 ] && echo x64 || echo x86 )}

export WINEDEBUG=${WINEDEBUG:--all}

usage() {
	cat <<EOF
usage: $(basename "$0") [options] [lasergrbl args...]

  --port DEVICE[:COMn]   expose a serial device (e.g. /dev/ttyUSB0) as COM10,
                         or as the given COM port
  --no-port              do not touch the COM port mapping
  --win64                use the 64-bit prefix and the PE32+ build (default:
                         the 32-bit one; env LASERGRBL_ARCH=64 also works)
  --setup                (re)create the Wine prefix and exit
  --prefix DIR           use another WINEPREFIX
  -h, --help             this text

LaserGRBL args: 'nogl' / 'swgl' force the GDI / DIB renderer instead of the
OpenGL preview.
EOF
}

PORT_DEV=""
PORT_NAME=""
no_port=0
APP_ARGS=()
while [[ $# -gt 0 ]]; do
	case $1 in
	--port)
		[[ $# -ge 2 ]] || { echo "error: --port needs a device" >&2; exit 2; }
		PORT_DEV=$2
		shift 2
		;;
	--no-port)
		no_port=1
		shift
		;;
	--win64)
		LASERGRBL_ARCH=64
		shift
		;;
	--win32)
		LASERGRBL_ARCH=32
		shift
		;;
	--port=*)
		PORT_DEV=${1#*=}
		shift
		;;
	--prefix)
		export WINEPREFIX=$2
		shift 2
		;;
	--setup)
		exec "$HERE/setup-prefix.sh" "--win${LASERGRBL_ARCH:-32}"
		;;
	-h | --help)
		usage
		exit 0
		;;
	*)
		APP_ARGS+=("$1")
		shift
		;;
	esac
done

# No --port given: look for the usual USB<->serial bridges of laser boards and
# map the first one, so a fresh install can just be started from the menu.
if [[ -z $PORT_DEV && $no_port == 0 ]]; then
	for cand in /dev/serial/by-id/*CH340* /dev/serial/by-id/*ch340* \
		/dev/serial/by-id/*CP210* /dev/serial/by-id/*FTDI* \
		/dev/serial/by-id/* /dev/ttyUSB0 /dev/ttyACM0; do
		if [[ -e $cand ]]; then
			PORT_DEV=$(readlink -f "$cand")
			echo ">> auto-detected serial device $PORT_DEV"
			break
		fi
	done
fi

export LASERGRBL_ARCH=${LASERGRBL_ARCH:-32}
if [[ $LASERGRBL_ARCH == 64 ]]; then
	WINEARCH=win64
	ART=x64
	export WINEPREFIX=${WINEPREFIX:-$HOME/.wine-lasergrbl64}
else
	WINEARCH=win32
	ART=x86
	export WINEPREFIX=${WINEPREFIX:-$HOME/.wine-lasergrbl}
fi
export WINEARCH
APP=${LASERGRBL_APP:-$HERE/bin/$ART/$CONFIG/net48/LaserGRBL.exe}

if [[ -n $PORT_DEV && $PORT_DEV == *:* ]]; then
	PORT_NAME=${PORT_DEV##*:}
	PORT_DEV=${PORT_DEV%%:*}
	PORT_NAME=${PORT_NAME,,}      # com5
	PORT_NAME=${PORT_NAME#/dev/}  # tolerate /dev/com5
fi

if [[ ! -f $APP ]]; then
	if [[ -f $HERE/Makefile ]]; then
		echo ">> building (first run)"
		make -C "$HERE" build
	else
		echo "error: $APP not found (incomplete install)" >&2
		exit 1
	fi
fi

if [[ ! -d $WINEPREFIX/drive_c/windows ]]; then
	"$HERE/setup-prefix.sh" "--win$LASERGRBL_ARCH"
fi

# --- serial port ------------------------------------------------------------
# Wine exposes serial devices as dosdevices/comN symlinks and builds
# HKLM\HARDWARE\DEVICEMAP\SERIALCOMM (what System.IO.Ports reports) from them.
map_port() {
	[[ -n $PORT_DEV && -n $PORT_NAME ]] || return 0
	local dev
	dev=$(readlink -f "$PORT_DEV")
	mkdir -p "$WINEPREFIX/dosdevices"
	# drop stale links to the same device so re-plugging does not pile up
	local l
	for l in "$WINEPREFIX"/dosdevices/com*; do
		[[ -L $l && $(readlink -f "$l") == "$dev" ]] && rm -f "$l"
	done
	# rm first: a previous copy/regular file would make ln -sf fail
	rm -f "$WINEPREFIX/dosdevices/${PORT_NAME,,}"
	ln -s "$dev" "$WINEPREFIX/dosdevices/${PORT_NAME,,}"
}

if [[ -n $PORT_DEV ]]; then
	if [[ ! -e $PORT_DEV ]]; then
		echo "error: $PORT_DEV does not exist" >&2
		exit 1
	fi
	# COM10 by default: LaserGRBL preselects the last used port on start, and
	# this is the one it remembers.  Wine pre-creates com1..com32 -> /dev/ttyS*
	# placeholders, so this just repoints com10 at the device.
	PORT_NAME=${PORT_NAME:-com10}
fi

map_port

echo ">> $APP ${APP_ARGS[*]-}"
cd "$(dirname "$APP")"
wine "$(basename "$APP")" "${APP_ARGS[@]}" &
app_pid=$!

# Re-apply once the app is up: a prefix update (first start after an upgrade)
# rewrites the com* links, and the COMx name is resolved at connect time, not
# at startup, so remapping while LaserGRBL runs is effective.
if [[ -n $PORT_DEV ]]; then
	for _ in $(seq 1 120); do
		pgrep -x "$(basename "$APP")" >/dev/null 2>&1 && break
		sleep 0.5
	done
	map_port
	echo ">> ${PORT_NAME^^} -> $PORT_DEV (select ${PORT_NAME^^} in LaserGRBL)"
fi

wait $app_pid
