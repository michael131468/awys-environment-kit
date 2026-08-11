#!/bin/sh
# Build helper for AWYS container images.
#
# Builds the container definitions under containers/. With no NAME arguments,
# every definition found there is built.
set -eu

REPO_ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
CONTAINERS_DIR="$REPO_ROOT/containers"

TAG=latest
ENGINE=
CACHE_FLAG=
LIST_ONLY=0

die() {
	echo "build.sh: $*" >&2
	exit 1
}

usage() {
	cat <<EOF
Usage: build.sh [OPTIONS] [NAME...]

Build the container definitions in containers/. NAME is a directory name under
containers/ (e.g. awys-base-image). With no NAME, all definitions are built.

Options:
  -t, --tag TAG        tag to apply (default: latest)
  -e, --engine ENGINE  container engine to use (default: podman, else docker)
      --no-cache       build without using cached layers
  -l, --list           list the available definitions, one per line, and exit
  -h, --help           show this help

Examples:
  ./build.sh                              # build everything, tagged :latest
  ./build.sh awys-base-image              # build just the base image
  ./build.sh -t 1.0.0 awys-base-image     # tag it 1.0.0
  ./build.sh --list                       # what would be built
EOF
}

# Names of every directory under containers/ that holds a Containerfile.
discover() {
	for dir in "$CONTAINERS_DIR"/*/; do
		[ -f "$dir/Containerfile" ] || continue
		basename "$dir"
	done
}

build_one() {
	name=$1
	dir="$CONTAINERS_DIR/$name"

	[ -d "$dir" ] || die "no such container definition: $name"
	[ -f "$dir/Containerfile" ] || die "no Containerfile in containers/$name/"

	echo "==> Building $name:$TAG ($ENGINE)"
	# CACHE_FLAG is deliberately unquoted: empty means "pass no flag".
	# shellcheck disable=SC2086
	"$ENGINE" build $CACHE_FLAG -t "$name:$TAG" "$dir"
}

names=
while [ $# -gt 0 ]; do
	case $1 in
	-h | --help)
		usage
		exit 0
		;;
	-t | --tag)
		[ $# -ge 2 ] || die "$1 requires a value"
		TAG=$2
		shift
		;;
	-e | --engine)
		[ $# -ge 2 ] || die "$1 requires a value"
		ENGINE=$2
		shift
		;;
	--no-cache)
		CACHE_FLAG=--no-cache
		;;
	-l | --list)
		LIST_ONLY=1
		;;
	-*)
		die "unknown option: $1 (try --help)"
		;;
	*)
		names="$names $1"
		;;
	esac
	shift
done

[ -d "$CONTAINERS_DIR" ] || die "containers/ not found at $CONTAINERS_DIR"

# Listing is pure discovery, so it needs no container engine.
if [ "$LIST_ONLY" -eq 1 ]; then
	discover
	exit 0
fi

if [ -n "$ENGINE" ]; then
	command -v "$ENGINE" >/dev/null 2>&1 || die "engine not found: $ENGINE"
else
	for candidate in podman docker; do
		if command -v "$candidate" >/dev/null 2>&1; then
			ENGINE=$candidate
			break
		fi
	done
	[ -n "$ENGINE" ] || die "no container engine found; install podman or docker"
fi

[ -n "$names" ] || names=$(discover)
[ -n "$names" ] || die "no container definitions found in containers/"

# Word splitting on $names is intended: names are one per word.
# shellcheck disable=SC2086
for name in $names; do
	build_one "$name"
done

echo "==> Done"
