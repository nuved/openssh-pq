#!/bin/sh
# check-upstream.sh: compare VERSION with the newest portable OpenSSH release upstream publishes; exit 1 when upstream is ahead. With --latest, only print the newest release.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
OURS=$(tr -d '[:space:]' < "$ROOT/VERSION")
LATEST=$(curl --proto '=https' --tlsv1.2 -fsS \
    https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/ |
    grep -oE 'openssh-[0-9]+\.[0-9]+p[0-9]+\.tar\.gz' |
    sed 's/^openssh-//; s/\.tar\.gz$//' | sort -uV | tail -n 1)
[ -n "$LATEST" ] || { echo "Could not read the upstream release list." >&2; exit 2; }
if [ "${1:-}" = "--latest" ]; then
    echo "$LATEST"
    exit 0
fi

if [ "$OURS" = "$LATEST" ]; then
    echo "openssh-pq packages OpenSSH $OURS, the newest upstream release."
else
    echo "Upstream has OpenSSH $LATEST; this repository packages $OURS."
    echo "To move: scripts/bump-upstream.sh"
    exit 1
fi
