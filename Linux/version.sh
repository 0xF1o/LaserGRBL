#!/bin/sh
# Prints the release version of this build.
#
#   <upstream AssemblyVersion>+linux.<commits of our own>
#
# The assembly version is left untouched (upstream 7.14.1, which is what the app
# shows in its log/splash); the fork identity lives in the package version, so
# the artefact cannot be mistaken for the upstream Windows zip.
#
# The suffix continues the counter of the last release tag (v7.14.1-linux.17
# -> 17 + commits since that tag), so it keeps growing even when origin/master
# is this fork's own branch. Falls back to the upstream tip or total history
# for trees without tags/remotes. Set VERSION_OVERRIDE to force a string, e.g.
# VERSION_OVERRIDE=7.14.1+linux.rc1.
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
	# Prefer the last release tag: origin/master may be this fork's own branch,
	# which advances with every commit and would reset the counter.
	basecommit=""
	lasttag=$(git -C .. describe --tags --abbrev=0 2>/dev/null || true)
	if [ -n "$lasttag" ]; then
		basecommit=$(git -C .. rev-parse --verify --quiet "$lasttag^{commit}") || basecommit=""
	fi
	if [ -z "$basecommit" ]; then
		for ref in upstream/master origin/master; do
			if git -C .. rev-parse --verify --quiet "$ref" >/dev/null 2>&1; then
				basecommit=$(git -C .. merge-base HEAD "$ref" 2>/dev/null) || basecommit=""
				[ -n "$basecommit" ] && break
			fi
		done
	fi
	if [ -n "$basecommit" ]; then
		# continue the counter from the last release tag, if it has one
		basecount=0
		case "$lasttag" in
			*-linux.*) basecount=${lasttag##*-linux.} ;;
			*+linux.*) basecount=${lasttag##*+linux.} ;;
		esac
		case "$basecount" in
			''|*[!0-9]*) basecount=0 ;;
		esac
		count=$((basecount + $(git -C .. rev-list --count "$basecommit"..HEAD)))
	else
		# no tags/upstream ref (exported tree): total history, still monotonic
		count=$(git -C .. rev-list --count HEAD)
	fi
fi
[ -n "$count" ] || count=0

echo "$asmver+linux.$count"
