#!/bin/sh
# Prints the release version of this build.
#
#   <upstream AssemblyVersion>+linux.<commits of our own>
#
# The assembly version is left untouched (upstream 7.14.1, which is what the app
# shows in its log/splash); the fork identity lives in the package version, so
# the artefact cannot be mistaken for the upstream Windows zip.
#
# "commits of our own" = commits since the upstream tip we forked from
# (merge-base of HEAD and origin/master, i.e. arkypita/LaserGRBL).  Set
# VERSION_OVERRIDE to force a string, e.g. VERSION_OVERRIDE=7.14.1+linux.rc1.
set -e
cd "$(dirname "$0")"

if [ -n "${VERSION_OVERRIDE:-}" ]; then
	echo "$VERSION_OVERRIDE"
	exit 0
fi

base=$(sed -n 's/^\[assembly: AssemblyVersion ("\(.*\)")\].*/\1/p' \
	../LaserGRBL/AssemblyInfo.cs | head -1)
[ -n "$base" ] || base=0.0.0

count=""
if git -C .. rev-parse --git-dir >/dev/null 2>&1; then
	if upstream=$(git -C .. merge-base HEAD origin/master 2>/dev/null); then
		count=$(git -C .. rev-list --count "$upstream"..HEAD)
	else
		# no upstream ref (exported tree): total history, still monotonic
		count=$(git -C .. rev-list --count HEAD)
	fi
fi
[ -n "$count" ] || count=0

echo "$base+linux.$count"
