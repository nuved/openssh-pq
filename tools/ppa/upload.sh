#!/bin/sh
# upload.sh: send one signed source upload (a _source.changes and the files it lists) to a Launchpad PPA in a single FTP session, as dput does; for machines that have no dput, such as a Mac.
#
#   tools/ppa/upload.sh artifacts/noble/openssh-pq_*_source.changes
#   PPA=ppa:someone/name tools/ppa/upload.sh <file>_source.changes
#
# FTP carries no secret here: Launchpad accepts the upload on the strength of
# the OpenPGP signatures inside the files, and mails the result to the signer.
set -eu

PPA=${PPA:-ppa:novid/openssh-pq}
die() { printf 'upload.sh: %s\n' "$*" >&2; exit 1; }

[ "$#" -eq 1 ] || die "usage: tools/ppa/upload.sh <package>_source.changes"
case "$1" in *_source.changes) ;; *) die "not a _source.changes file: $1" ;; esac
[ -f "$1" ] || die "no such file: $1"
case "$PPA" in
    ppa:*/*) owner=${PPA#ppa:}; name=${owner#*/}; owner=${owner%%/*} ;;
    *) die "PPA must look like ppa:owner/name" ;;
esac

cd "$(dirname -- "$1")"
changes=$(basename -- "$1")
gpg --batch --verify "$changes" 2>/dev/null || die "$changes has no valid signature from a key in this keyring"

# Every file the upload names, then the .changes itself: Launchpad reads the
# whole session when it closes.
list=
# Debian file names hold no spaces, so words are files.
# shellcheck disable=SC2013
for file in $(awk '/^Files:/ { on = 1; next } /^[^ ]/ { on = 0 } on && NF == 5 { print $5 }' "$changes"); do
    [ -f "$file" ] || die "$changes names $file, which is not next to it"
    list=$list$file,
done
[ -n "$list" ] || die "$changes lists no files"
case "$list$changes" in *[{}]*) die "a file name with braces cannot be uploaded" ;; esac

# --fail-early: without it curl goes on to the next file after one fails and
# reports only the last one, so a session that lost a file looked uploaded
# (10.7p1-1 for jammy, 28 December 2026). A session that broke is sent again
# whole: Launchpad throws away one that does not hold every file.
attempt=1
until curl -fsS --fail-early --user anonymous:upload --ftp-create-dirs \
    -T "{$list$changes}" "ftp://ppa.launchpad.net/~$owner/ubuntu/$name/"; do
    [ "$attempt" -lt 3 ] || die "could not upload $changes in $attempt attempts"
    attempt=$((attempt + 1))
    echo "upload.sh: the upload broke off; sending $changes again (attempt $attempt)" >&2
    sleep 20
done
printf 'Uploaded %s to %s. Launchpad mails the result to the signer.\n' "$changes" "$PPA"
