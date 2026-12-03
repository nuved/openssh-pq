#!/bin/sh
# bump-upstream.sh: move the repository to a newer OpenSSH release: verify the new tarball's signature, pin its SHA-256, set VERSION, add a debian/changelog entry and update the version wherever it is written out.
#
#   scripts/bump-upstream.sh            # to the newest release upstream publishes
#   scripts/bump-upstream.sh 10.7p1     # to this one
#
# It changes files and nothing else: review the diff, let CI and
# tools/vm/vm.sh test it, then commit.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
cd "$ROOT"
OLD=$(tr -d '[:space:]' < VERSION)
NEW=${1:-$(scripts/check-upstream.sh --latest)}
case "$NEW" in
    [0-9]*.[0-9]*p[0-9]*) ;;
    *) echo "Not an OpenSSH portable version: $NEW" >&2; exit 2 ;;
esac
if [ "$NEW" = "$OLD" ]; then
    echo "Already at OpenSSH $OLD."
    exit 0
fi

# The signature check comes first; a tarball that fails it changes nothing
# but VERSION, which is put back.
printf '%s\n' "$NEW" > VERSION
if ! scripts/fetch.sh --pin; then
    printf '%s\n' "$OLD" > VERSION
    echo "OpenSSH $NEW did not verify; nothing was changed." >&2
    exit 1
fi

MAINTAINER=$(sed -n 's/^Maintainer: //p' debian/control)
{
    printf 'openssh-pq (%s-1) unstable; urgency=medium\n\n' "$NEW"
    printf '  * New upstream release %s.\n\n' "$NEW"
    printf ' -- %s  %s\n\n' "$MAINTAINER" "$(LC_ALL=C date -R)"
    cat debian/changelog
} > debian/changelog.new
mv debian/changelog.new debian/changelog

# The version as written in documentation, descriptions, messages and tests:
# the full form (10.6p1) everywhere, the short form (10.6) when it changes.
OLD_SHORT=${OLD%p*}
NEW_SHORT=${NEW%p*}
# The perl program reads the versions from its environment.
# shellcheck disable=SC2016
git ls-files -z -- . ':!debian/changelog' ':!upstream.sha256' ':!VERSION' ':!debian/upstream' |
    OLD=$OLD NEW=$NEW OLD_SHORT=$OLD_SHORT NEW_SHORT=$NEW_SHORT xargs -0 perl -pi -e '
        s/(?<![0-9.])\Q$ENV{OLD}\E(?![0-9])/$ENV{NEW}/g;
        s/(?<![0-9.])\Q$ENV{OLD_SHORT}\E(?![0-9p]|\.[0-9])/$ENV{NEW_SHORT}/g if $ENV{OLD_SHORT} ne $ENV{NEW_SHORT};
    '

echo "Moved from OpenSSH $OLD to $NEW. Changed files:"
git status --short
