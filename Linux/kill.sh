#!/usr/bin/env bash
# Kill a stuck LaserGRBL (it occasionally spins and its window stops reacting).
#
#   ./kill.sh                    # AppImage prefix: ~/.local/share/lasergrbl/prefix
#   ./kill.sh --prefix DIR       # or the dev prefix ~/.wine-lasergrbl64
#   ./kill.sh --hard             # skip the polite TERM first
#
# The clean way is `wineserver -k`, which terminates every Windows process of
# that prefix (app, services, winedevice).  The wineserver binary must match the
# prefix version, so we reuse the one that is actually running (e.g. the copy
# inside the AppImage mount) and fall back to plain signals.
set -euo pipefail

WINEPREFIX=${WINEPREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/lasergrbl/prefix}
hard=0
while [[ $# -gt 0 ]]; do
	case $1 in
	--prefix)
		WINEPREFIX=$2
		shift
		;;
	--hard) hard=1 ;;
	-h | --help)
		sed -n '2,10p' "$0"
		exit 0
		;;
	*)
		echo "error: unknown option $1" >&2
		exit 2
		;;
	esac
	shift
done
export WINEPREFIX

if ! pgrep -f 'LaserGRBL\.exe' >/dev/null 2>&1; then
	echo "no LaserGRBL.exe running"
	exit 0
fi

# prefer the wineserver that belongs to the running instance (AppImage mount)
server=$(pgrep -af 'wineserver' | awk '{print $2}' | grep -E '/\.mount_|appimage_extracted_' | head -1 || true)
if [[ -z $server && -x /usr/lib/wine/wineserver64 ]]; then
	server=/usr/lib/wine/wineserver64
fi

if [[ -n $server ]]; then
	echo ">> $server -k (WINEPREFIX=$WINEPREFIX)"
	"$server" -k 2>/dev/null || true
fi

for _ in $(seq 1 20); do
	pgrep -f 'LaserGRBL\.exe' >/dev/null 2>&1 || break
	sleep 0.5
done

if pgrep -f 'LaserGRBL\.exe' >/dev/null 2>&1; then
	echo ">> still alive, sending signals"
	pkill -f 'LaserGRBL\.exe' 2>/dev/null || true
	sleep 2
	pkill -9 -f 'LaserGRBL\.exe' 2>/dev/null || true
	sleep 1
fi

if pgrep -f 'LaserGRBL\.exe' >/dev/null 2>&1; then
	echo "error: could not kill LaserGRBL.exe" >&2
	exit 1
fi
echo "killed"
