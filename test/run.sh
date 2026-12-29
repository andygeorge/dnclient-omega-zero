#!/bin/sh
# Runs each case of cases.sh in a new container, or only the cases named as arguments. JOBS of
# them run at a time. Needs podman (or ENGINE=docker) and a kernel with TUN.
set -eu

HERE="$(cd "$(dirname "$0")" && pwd)"
ENGINE="${ENGINE:-podman}"
IMAGE=dnclient-omega-zero-test
export HERE ENGINE IMAGE

"$ENGINE" build -q -t "$IMAGE" -f "$HERE/Containerfile" "$HERE" > /dev/null
# shellcheck disable=SC2046 # one word for each case
[ $# -gt 0 ] || set -- $(sed -n 's/^\([a-z0-9-]*\))$/\1/p' "$HERE/cases.sh")

# /data is a volume, so that it is a disk and not part of the container's root
# shellcheck disable=SC2016 # the inner shell expands these
printf '%s\n' "$@" | xargs -P "${JOBS:-8}" -n 1 sh -c '
	if out="$("$ENGINE" run --rm --init --cap-add NET_ADMIN --device /dev/net/tun -v /data \
		--security-opt label=disable \
		-v "$HERE/../boot.sh:/boot.sh:ro" -v "$HERE/cases.sh:/cases.sh:ro" \
		"$IMAGE" timeout 240 sh /cases.sh "$1" 2>&1)"; then
		echo "$1: ok"
	else
		printf "%s: FAILED\n%s\n" "$1" "$out"
		exit 1
	fi
' sh || { echo "some failed"; exit 1; }
echo "all ok"
