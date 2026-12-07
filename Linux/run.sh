#!/usr/bin/env bash
# Build (if needed) and launch the 64-bit LaserGRBL under Wine.
#
#   ./run.sh                          # start the app
#   ./run.sh --port /dev/ttyUSB0      # map a USB serial adapter to COM10
#   ./run.sh --port /dev/ttyUSB0:COM5 # ... or to a specific port
#   ./run.sh --no-port                # leave the COM mapping alone
#   ./run.sh nogl                     # extra args go to LaserGRBL
#
# Env: WINEPREFIX (default ~/.wine-lasergrbl64), WINEDEBUG (e.g. +comm).
set -euo pipefail

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
CONFIG=${CONFIG:-Release}
APP=${LASERGRBL_APP:-$HERE/bin/$CONFIG/net48/LaserGRBL.exe}

export WINEPREFIX=${WINEPREFIX:-$HOME/.wine-lasergrbl64}
export WINEARCH=win64
export WINEDEBUG=${WINEDEBUG:--all}

usage() {
	cat <<EOF
usage: $(basename "$0") [options] [lasergrbl args...]

  --port DEVICE[:COMn]   expose a serial device (e.g. /dev/ttyUSB0) as COM10,
                         or as the given COM port
  --no-port              do not touch the COM port mapping
  --setup                (re)create the Wine prefix and exit
  --graphics MODE        renderer: auto | gdi (nogl) | dib (swgl) | fbo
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
	--port=*)
		PORT_DEV=${1#*=}
		shift
		;;
	--no-port)
		no_port=1
		shift
		;;
	--prefix)
		export WINEPREFIX=$2
		shift 2
		;;
	--setup)
		exec "$HERE/setup-prefix.sh"
		;;
	--graphics)
		case ${2:-} in
		auto) GRAPHICS=0 ;;
		gdi | nogl) GRAPHICS=1 ;;
		dib | swgl) GRAPHICS=2 ;;
		fbo) GRAPHICS=3 ;;
		*)
			echo "error: --graphics expects auto|gdi|dib|fbo" >&2
			exit 2
			;;
		esac
		shift 2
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

if [[ -n $PORT_DEV && $PORT_DEV == *:* ]]; then
	PORT_NAME=${PORT_DEV##*:}
	PORT_DEV=${PORT_DEV%%:*}
	PORT_NAME=${PORT_NAME,,}      # com5
	PORT_NAME=${PORT_NAME#/dev/}  # tolerate /dev/com5
fi

# COM10 by default: LaserGRBL preselects the last used port on start and this
# is the one it remembers.
PORT_NAME=${PORT_NAME:-com10}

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
	"$HERE/setup-prefix.sh"
fi

if [[ -n ${GRAPHICS:-} ]]; then
	helper=""
	for cand in "$HERE"/bin/*/net48/SetGraphicMode.exe "$HERE/SetGraphicMode.exe"; do
		[[ -f $cand ]] && helper=$cand && break
	done
	if [[ -n $helper ]]; then
		echo ">> graphic mode -> $GRAPHICS"
		wine "$helper" "$GRAPHICS" >/dev/null 2>&1 || true
	else
		echo "warning: SetGraphicMode.exe not found, ignoring --graphics" >&2
	fi
fi

# --- serial port ------------------------------------------------------------
# Wine exposes serial devices as dosdevices/comN symlinks and builds
# HKLM\HARDWARE\DEVICEMAP\SERIALCOMM (what System.IO.Ports reports) from them.
map_port() {
	[[ -n $PORT_DEV && -n $PORT_NAME ]] || return 0
	local dev l
	dev=$(readlink -f "$PORT_DEV")
	mkdir -p "$WINEPREFIX/dosdevices"
	# drop stale links to the same device so re-plugging does not pile up
	for l in "$WINEPREFIX"/dosdevices/com*; do
		[[ -L $l && $(readlink -f "$l") == "$dev" ]] && rm -f "$l"
	done
	rm -f "$WINEPREFIX/dosdevices/${PORT_NAME,,}"
	ln -s "$dev" "$WINEPREFIX/dosdevices/${PORT_NAME,,}"
}

# No --port given: look for the usual USB<->serial bridges of laser boards.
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

if [[ -n $PORT_DEV && ! -e $PORT_DEV ]]; then
	echo "error: $PORT_DEV does not exist" >&2
	exit 1
fi

map_port

echo ">> $APP ${APP_ARGS[*]-}"
cd "$(dirname "$APP")"
wine "$(basename "$APP")" "${APP_ARGS[@]}" &
app_pid=$!

# Re-apply once the app is up: a prefix update rewrites the com* links, and
# COMx is resolved when LaserGRBL opens the port, not at startup.
if [[ -n $PORT_DEV ]]; then
	for _ in $(seq 1 120); do
		# wine rewrites argv[0] to the Windows path, so match on that
		pgrep -f 'net48[\\/]LaserGRBL\.exe' >/dev/null 2>&1 && break
		sleep 0.5
	done
	map_port
	echo ">> ${PORT_NAME^^} -> $PORT_DEV (select ${PORT_NAME^^} in LaserGRBL)"
fi

wait $app_pid
