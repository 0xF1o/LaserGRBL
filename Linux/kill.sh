#!/usr/bin/env bash
# Kill a stuck LaserGRBL (it occasionally spins and its window stops reacting).
#
#   ./kill.sh                    # AppImage prefix: ~/.local/share/lasergrbl/prefix
#   ./kill.sh --prefix DIR       # or the dev prefix ~/.wine-lasergrbl64
#
# Uses `wineserver -k` (terminates every Windows process of that prefix) with
# the wineserver binary of the running instance - a wineserver from a different
# Wine version cannot talk to that server.  Falls back to signals on the PE
# process itself, matched by argv[0] so that shells/scripts mentioning
# "LaserGRBL.exe" are never touched.
set -euo pipefail

WINEPREFIX=${WINEPREFIX:-${XDG_DATA_HOME:-$HOME/.local/share}/lasergrbl/prefix}
while [[ $# -gt 0 ]]; do
	case $1 in
	--prefix)
		WINEPREFIX=$2
		shift
		;;
	-h | --help)
		sed -n '2,9p' "$0"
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

# lists the pids whose argv[0] is the PE image (wine rewrites argv[0] to the
# Windows path, e.g. "Z:\\...\\net48\\LaserGRBL.exe")
app_pids() {
	python3 - <<'PY'
import os
for pid in os.listdir("/proc"):
    if not pid.isdigit():
        continue
    try:
        with open(f"/proc/{pid}/cmdline", "rb") as f:
            argv0 = f.read().split(b"\0", 1)[0]
    except OSError:
        continue
    if argv0.endswith(b"LaserGRBL.exe") or argv0.endswith(b"LaserGRBL.EXE"):
        print(pid)
PY
}

if [[ -z $(app_pids) ]]; then
	echo "no LaserGRBL.exe running"
	exit 0
fi

server=$(pgrep -af wineserver | awk '{print $2}' | grep -E '/\.mount_|appimage_extracted_' | head -1 || true)
if [[ -n $server ]]; then
	echo ">> $server -k (WINEPREFIX=$WINEPREFIX)"
	"$server" -k 2>/dev/null || true
else
	echo ">> no AppImage wineserver found, sending signals"
fi

for _ in $(seq 1 20); do
	[[ -z $(app_pids) ]] && break
	sleep 0.5
done

if [[ -n $(app_pids) ]]; then
	echo ">> still alive, killing"
	for pid in $(app_pids); do kill -TERM "$pid" 2>/dev/null || true; done
	sleep 2
	for pid in $(app_pids); do kill -9 "$pid" 2>/dev/null || true; done
	sleep 1
fi

if [[ -n $(app_pids) ]]; then
	echo "error: could not kill LaserGRBL.exe (pids: $(app_pids | tr '\n' ' '))" >&2
	exit 1
fi
echo "killed"
