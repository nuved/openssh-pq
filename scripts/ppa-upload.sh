#!/bin/sh
# ppa-upload.sh: build the signed source package for each Ubuntu series and upload it to a Launchpad PPA, which then builds the binaries.
set -eu

# Run on Ubuntu or Debian with: dpkg-dev dput gnupg curl, or on a Mac with
# "brew install dpkg gnupg"; and the secret GPG key that Launchpad knows for
# the PPA's owner.
#
#   PPA_KEY=<fingerprint> scripts/ppa-upload.sh              # all three series
#   PPA_KEY=<fingerprint> scripts/ppa-upload.sh noble        # one
#   PPA=ppa:novid/openssh-pq PPA_REV=2 PPA_KEY=... scripts/ppa-upload.sh
#
# Launchpad refuses a version it has already seen: raise PPA_REV to upload
# the same OpenSSH again after a packaging change.

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
PPA=${PPA:-ppa:novid/openssh-pq}
: "${PPA_KEY:?set PPA_KEY to the fingerprint of the GPG key registered on Launchpad}"
export PPA_KEY

if ! command -v gpg >/dev/null 2>&1; then
    echo "Required command not found: gpg" >&2
    exit 1
fi
if ! gpg --list-secret-keys "$PPA_KEY" >/dev/null 2>&1; then
    echo "No secret key $PPA_KEY in this GnuPG keyring." >&2
    exit 1
fi

[ "$#" -gt 0 ] || set -- jammy noble resolute stonking
for series in "$@"; do
    "$ROOT/scripts/build.sh" --source "$series"
    if command -v dput >/dev/null 2>&1; then
        dput "$PPA" "$ROOT"/artifacts/"$series"/openssh-pq_*_source.changes
    else
        PPA=$PPA "$ROOT/tools/ppa/upload.sh" "$ROOT"/artifacts/"$series"/openssh-pq_*_source.changes
    fi
done
