#!/bin/sh
# fetch.sh: download the upstream OpenSSH tarball once and check it against the SHA-256 pinned in upstream.sha256 and the pinned OpenSSH release-signing key; with --pin, write that pin for a new VERSION after the signature has been verified.
set -eu

PIN=0
[ "${1:-}" = "--pin" ] && PIN=1

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
UPSTREAM_DIR=${UPSTREAM_DIR:-$ROOT/upstream}
BASE_URL=https://cdn.openbsd.org/pub/OpenBSD/OpenSSH
TARBALL=$UPSTREAM_DIR/openssh-$VERSION.tar.gz
SIGNATURE=$TARBALL.asc
RELEASE_KEY=$UPSTREAM_DIR/RELEASE_KEY.asc

PIN_FILE=$ROOT/upstream.sha256
EXPECTED_SHA256=$(awk -v f="openssh-$VERSION.tar.gz" '$2 == f { print $1 }' "$PIN_FILE")
if [ "$PIN" -eq 0 ] && [ -z "$EXPECTED_SHA256" ]; then
    echo "upstream.sha256 has no checksum for OpenSSH $VERSION; scripts/bump-upstream.sh writes one." >&2
    exit 1
fi

for command in curl sha256sum gpg gpgv; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Required command not found: $command" >&2
        exit 1
    fi
done

mkdir -p "$UPSTREAM_DIR"

download() {
    url=$1
    destination=$2
    if [ ! -f "$destination" ]; then
        curl --proto '=https' --tlsv1.2 --fail --location --retry 3 \
            --output "$destination.tmp" "$url"
        mv "$destination.tmp" "$destination"
    fi
}

download "$BASE_URL/portable/openssh-$VERSION.tar.gz" "$TARBALL"
download "$BASE_URL/portable/openssh-$VERSION.tar.gz.asc" "$SIGNATURE"
download "$BASE_URL/RELEASE_KEY.asc" "$RELEASE_KEY"

ACTUAL_SHA256=$(sha256sum "$TARBALL")
ACTUAL_SHA256=${ACTUAL_SHA256%% *}
if [ "$PIN" -eq 0 ] && [ "$ACTUAL_SHA256" != "$EXPECTED_SHA256" ]; then
    echo "Checksum mismatch for $TARBALL" >&2
    echo "Expected: $EXPECTED_SHA256" >&2
    echo "Actual:   $ACTUAL_SHA256" >&2
    exit 1
fi

VERIFY_DIR=$(mktemp -d "$UPSTREAM_DIR/.verify.XXXXXX")
trap 'rm -rf "$VERIFY_DIR"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -m 700 "$VERIFY_DIR/gnupg-home"
gpg --batch --homedir "$VERIFY_DIR/gnupg-home" \
    --dearmor --output "$VERIFY_DIR/keyring.gpg" "$RELEASE_KEY"
gpgv --status-fd=1 --keyring "$VERIFY_DIR/keyring.gpg" \
    "$SIGNATURE" "$TARBALL" > "$VERIFY_DIR/status"

# Pin Damien Miller's current OpenSSH release-signing key as well as the
# tarball hash, rather than accepting any key present in RELEASE_KEY.asc.
if ! grep -q '^\[GNUPG:\] VALIDSIG 7168B983815A5EEF59A4ADFD2A3F414E736060BA ' \
    "$VERIFY_DIR/status"; then
    echo "The tarball was not signed by the expected OpenSSH release key." >&2
    exit 1
fi

if [ "$PIN" -eq 1 ]; then
    # Only a tarball the release key has signed gets pinned.
    printf '%s  openssh-%s.tar.gz\n' "$ACTUAL_SHA256" "$VERSION" > "$PIN_FILE"
    printf 'Pinned %s in upstream.sha256\n' "$ACTUAL_SHA256"
fi
printf 'Verified %s\n' "$TARBALL"
