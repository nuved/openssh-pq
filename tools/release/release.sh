#!/bin/sh
# release.sh: take the packages one green CI run built for every release (Ubuntu, Debian and the Red Hat family, amd64 and arm64), write SHA256SUMS, sign it with the packaging key and put them up as a draft GitHub release.
#
#   PPA_KEY=<fingerprint> tools/release/release.sh <run-id> <tag>
#
# Run it where the secret key lives. On a Mac, GPG=$PWD/tools/ppa/gpg-keychain
# takes the passphrase from the login Keychain. The release stays a draft, and
# the tag does not exist, until someone publishes it on GitHub.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
: "${PPA_KEY:?set PPA_KEY to the fingerprint of the packaging key}"
GPG=${GPG:-gpg}
die() { printf 'release.sh: %s\n' "$*" >&2; exit 1; }
[ "$#" -eq 2 ] || die "usage: tools/release/release.sh <run-id> <tag>"
run=$1 tag=$2

cd "$ROOT"
[ "$(gh run view "$run" --json conclusion --jq .conclusion)" = success ] ||
    die "run $run did not succeed"
commit=$(gh run view "$run" --json headSha --jq .headSha)

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gh run download "$run" --dir "$work/ci" --pattern 'openssh-pq-*'
mkdir "$work/out"
# GitHub rewrites "~" in the name of a release file, so the names are made
# safe here and SHA256SUMS lists what a download is really called.
find "$work/ci" -name 'openssh-pq_*.deb' | while read -r deb; do
    cp "$deb" "$work/out/$(basename "$deb" | tr '~' '.')"
done

# One RPM serves a whole major release of the Red Hat family. CI builds it in
# the Rocky Linux and in the AlmaLinux image; the one built on Rocky Linux is
# released, with its source package (from the amd64 run; both runs name it
# the same).
find "$work"/ci/openssh-pq-rocky* -name 'openssh-pq-[0-9]*.rpm' ! -name '*.src.rpm' \
    -exec cp {} "$work/out/" \;
find "$work"/ci/openssh-pq-rocky*-amd64 -name 'openssh-pq-[0-9]*.src.rpm' \
    -exec cp {} "$work/out/" \;

cd "$work/out"
set -- openssh-pq_*.deb
[ "$#" -eq 12 ] || die "expected 12 .deb packages (six releases, amd64 and arm64), found $#"
set -- openssh-pq-*.rpm
[ "$#" -eq 6 ] || die "expected 6 .rpm files (el9 and el10: x86_64, aarch64 and source), found $#"
set -- openssh-pq_*.deb openssh-pq-*.rpm
if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$@" > SHA256SUMS
else
    shasum -a 256 "$@" > SHA256SUMS
fi
"$GPG" --local-user "$PPA_KEY" --armor --detach-sign --output SHA256SUMS.asc SHA256SUMS
gpg --batch --verify SHA256SUMS.asc SHA256SUMS

cd "$ROOT"
gh release create "$tag" --draft --target "$commit" --title "openssh-pq $tag" \
    --notes "Packages for Ubuntu 22.04, 24.04, 26.04 and 26.10, Debian 12 and 13 (.deb) and Rocky Linux and AlmaLinux 9 and 10 (.rpm, el9 and el10), amd64 and arm64, built by CI run $run from commit $commit. Check them with: gpg --verify SHA256SUMS.asc SHA256SUMS && sha256sum --ignore-missing -c SHA256SUMS. Then: sudo apt install ./openssh-pq_<version>_<arch>.deb, or sudo dnf install ./openssh-pq-<version>.<el>.<arch>.rpm. On Ubuntu, ppa:novid/openssh-pq carries the same version and brings updates by itself." \
    "$work"/out/openssh-pq_*.deb "$work"/out/openssh-pq-*.rpm "$work/out/SHA256SUMS" "$work/out/SHA256SUMS.asc"
