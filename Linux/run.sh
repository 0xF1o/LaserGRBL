#!/usr/bin/env bash
# Build (if needed) and launch the 64-bit LaserGRBL under Wine.
#
#   ./run.sh                          # map all USB serial devices and start
#   ./run.sh --list-ports             # show the /dev -> COM mapping and exit
#   ./run.sh --port /dev/ttyUSB0      # map one device to COM10
#   ./run.sh --port /dev/ttyUSB0:COM5 # ... or to a specific port
#   ./run.sh --no-port                # leave the COM mapping alone
#   ./run.sh nogl                     # extra args go to LaserGRBL
#
# Wine's serial layer only knows COM ports, so /dev/ttyUSB* must be exposed as
# com* symlinks in the prefix.  Without --port every detected ttyUSB/ttyACM
# device (by-id preferred) is mapped to COM10, COM11, ... and LaserGRBL lists
# them normally; pick the one belonging to your laser.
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

  --port DEVICE[:COMn]   expose one serial device (e.g. /dev/ttyUSB0) as COM10,
                         or as the given COM port
  --no-port              do not map or filter COM ports
  --list-ports           print the detected /dev -> COM mapping and exit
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
list_ports=0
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
	--list-ports)
		list_ports=1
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

# explicit --port: COM10 by default (LaserGRBL preselects the last used one)
[[ -n $PORT_DEV ]] && PORT_NAME=${PORT_NAME:-com10}

# --- serial ports -----------------------------------------------------------
# Wine exposes serial devices as dosdevices/comN symlinks and builds
# HKLM\HARDWARE\DEVICEMAP\SERIALCOMM (what System.IO.Ports reports) from them.
# A native /dev path cannot be used by the Wine-hosted app, so detect host
# devices here and expose each one as its own COM port.

# Detect USB serial devices, preferring stable by-id names, de-duplicated.
find_usb_devices() {
	local d real seen=" "
	for d in /dev/serial/by-id/*; do
		[[ -e $d ]] || continue
		real=$(readlink -f "$d") || continue
		case $real in /dev/ttyUSB* | /dev/ttyACM*) ;; *) continue ;; esac
		case "$seen" in *" $real "*) continue ;; esac
		seen="$seen$real "
		echo "$real"
	done
	for d in /dev/ttyUSB* /dev/ttyACM*; do
		[[ -e $d ]] || continue
		real=$(readlink -f "$d") || continue
		case "$seen" in *" $real "*) continue ;; esac
		seen="$seen$real "
		echo "$real"
	done
}

PORTS_DEV=()
PORTS_COM=()

build_mapping() {
	PORTS_DEV=()
	PORTS_COM=()
	if [[ -n $PORT_DEV ]]; then
		PORTS_DEV=("$PORT_DEV")
		PORTS_COM=("$PORT_NAME")
		return 0
	fi
	[[ $no_port == 0 || $list_ports == 1 ]] || return 0

	local dev n=10
	while IFS= read -r dev; do
		[[ -n $dev ]] || continue
		PORTS_DEV+=("$dev")
		PORTS_COM+=("com$n")
		n=$((n + 1))
	done < <(find_usb_devices)
}

map_ports() {
	[[ ${#PORTS_DEV[@]} -gt 0 ]] || return 0
	mkdir -p "$WINEPREFIX/dosdevices"

	local i dev com l
	for i in "${!PORTS_DEV[@]}"; do
		dev=${PORTS_DEV[$i]}
		com=${PORTS_COM[$i]}
		# drop links to this device left over from an earlier assignment
		for l in "$WINEPREFIX"/dosdevices/com*; do
			[[ -L $l ]] || continue
			[[ $(readlink "$l") == "$dev" ]] && rm -f "$l"
		done
		rm -f "$WINEPREFIX/dosdevices/$com"
		ln -s "$dev" "$WINEPREFIX/dosdevices/$com"
	done
}

print_mapping() {
	local i
	for i in "${!PORTS_DEV[@]}"; do
		echo ">> ${PORTS_COM[$i]^^} -> ${PORTS_DEV[$i]} (select ${PORTS_COM[$i]^^} in LaserGRBL)"
	done
}

if [[ -n $PORT_DEV && ! -e $PORT_DEV ]]; then
	echo "error: $PORT_DEV does not exist" >&2
	exit 1
fi

build_mapping

if [[ $list_ports == 1 ]]; then
	if [[ ${#PORTS_DEV[@]} -eq 0 ]]; then
		echo "no /dev/ttyUSB* or /dev/ttyACM* device found"
	else
		print_mapping
	fi
	exit 0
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

if [[ ${#PORTS_DEV[@]} -eq 0 && $no_port == 0 ]]; then
	echo "warning: no USB serial device found; use --port DEVICE if needed" >&2
fi

map_ports
print_mapping

# Keep Wine's default COM entries out of LaserGRBL's pickers. A nonempty
# sentinel represents an empty list (Wine may drop empty environment values).
if [[ $no_port == 0 ]]; then
	export LASERGRBL_COM_PORTS="-"
	for com in "${PORTS_COM[@]}"; do
		LASERGRBL_COM_PORTS+=";${com^^}"
	done
else
	unset LASERGRBL_COM_PORTS
fi

echo ">> $APP ${APP_ARGS[*]-}"
cd "$(dirname "$APP")"
wine "$(basename "$APP")" "${APP_ARGS[@]}" &
app_pid=$!

# Re-apply once the app is up: a prefix update rewrites the com* links, and
# COMx is resolved when LaserGRBL opens the port, not at startup.
if [[ ${#PORTS_DEV[@]} -gt 0 ]]; then
	for _ in $(seq 1 120); do
		# wine rewrites argv[0] to the Windows path, so match on that
		pgrep -f 'net48[\\/]LaserGRBL\.exe' >/dev/null 2>&1 && break
		sleep 0.5
	done
	map_ports
fi

wait $app_pid
