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

asmver=$(sed -n 's/^\[assembly: AssemblyVersion ("\(.*\)")\].*/\1/p' \
	../LaserGRBL/AssemblyInfo.cs | head -1)
[ -n "$asmver" ] || asmver=0.0.0

count=""
if git -C .. rev-parse --git-dir >/dev/null 2>&1; then
	# the upstream ref can be called origin/master or upstream/master depending
	# on how the clone was set up (this fork is 0xF1o/LaserGRBL-linux now)
	basecommit=""
	for ref in origin/master upstream/master; do
		if git -C .. rev-parse --verify --quiet "$ref" >/dev/null 2>&1; then
			basecommit=$(git -C .. merge-base HEAD "$ref" 2>/dev/null) || basecommit=""
			[ -n "$basecommit" ] && break
		fi
	done
	if [ -n "$basecommit" ]; then
		count=$(git -C .. rev-list --count "$basecommit"..HEAD)
	else
		# no upstream ref (exported tree): total history, still monotonic
		count=$(git -C .. rev-list --count HEAD)
	fi
fi
[ -n "$count" ] || count=0

echo "$asmver+linux.$count"
