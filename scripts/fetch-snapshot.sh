#!/bin/sh
# fetch-snapshot.sh: take one commit of OpenSSH's portable development tree from its git repository and write it as a tarball, for a snapshot build; prints "<version> <commit> <commit time>".
#
#   scripts/fetch-snapshot.sh master                 # the newest commit
#   scripts/fetch-snapshot.sh <40-character commit>  # exactly that one
#
# A snapshot has no signed tarball, but OpenSSH's developers sign their
# commits, and the list of their keys (.git_allowed_signers in the tree) is
# signed by the same release key that signs the tarballs. Both are checked
# here: the list against the pinned release key, the commit against the list.
# git names a commit by the hash of everything in it, so a commit with a good
# signature is the tree its developer signed.
# The version is <VERSION>+git<date>.<time>.<commit, 8 characters>, which
# sorts above the release in VERSION and below the next one.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
UPSTREAM_DIR=${UPSTREAM_DIR:-$ROOT/upstream}
REPOSITORY=${SNAPSHOT_REPOSITORY:-https://github.com/openssh/openssh-portable.git}
WANT=${1:?usage: scripts/fetch-snapshot.sh master|<commit>}

for command in git gzip curl gpg gpgv ssh-keygen; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Required command not found: $command" >&2
        exit 1
    fi
done

case "$WANT" in
    *[!0-9a-f]* | '') COMMIT= ;;
    *) [ "${#WANT}" -eq 40 ] && COMMIT=$WANT || COMMIT= ;;
esac
if [ -z "$COMMIT" ]; then
    COMMIT=$(git ls-remote "$REPOSITORY" "refs/heads/$WANT" | cut -f1)
    case "$COMMIT" in
        *[!0-9a-f]* | '') echo "No branch $WANT in $REPOSITORY (or give all 40 characters of a commit)." >&2; exit 1 ;;
    esac
fi

mkdir -p "$UPSTREAM_DIR"
GIT_DIR=$UPSTREAM_DIR/openssh-portable.git
export GIT_DIR
[ -d "$GIT_DIR" ] || git init --quiet --bare "$GIT_DIR"
if ! git cat-file -e "$COMMIT^{commit}" 2>/dev/null; then
    git fetch --quiet --depth 1 "$REPOSITORY" "$COMMIT" >&2
fi
[ "$(git rev-parse --verify --quiet "$COMMIT^{commit}")" = "$COMMIT" ] || {
    echo "$REPOSITORY did not give commit $COMMIT." >&2
    exit 1
}

RELEASE_KEY=$UPSTREAM_DIR/RELEASE_KEY.asc
if [ ! -f "$RELEASE_KEY" ]; then
    curl --proto '=https' --tlsv1.2 --fail --silent --show-error --location --retry 3 \
        --output "$RELEASE_KEY.tmp" https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/RELEASE_KEY.asc
    mv "$RELEASE_KEY.tmp" "$RELEASE_KEY"
fi
VERIFY_DIR=$(mktemp -d "$UPSTREAM_DIR/.verify.XXXXXX")
trap 'rm -rf "$VERIFY_DIR"' EXIT
trap 'exit 1' HUP INT TERM
mkdir -m 700 "$VERIFY_DIR/gnupg-home"
if ! git show "$COMMIT:.git_allowed_signers" > "$VERIFY_DIR/allowed_signers" 2>/dev/null ||
    ! git show "$COMMIT:.git_allowed_signers.asc" > "$VERIFY_DIR/allowed_signers.asc" 2>/dev/null; then
    echo "Commit $COMMIT has no signed list of commit-signing keys; it is not OpenSSH's tree." >&2
    exit 1
fi
gpg --batch --homedir "$VERIFY_DIR/gnupg-home" \
    --dearmor --output "$VERIFY_DIR/keyring.gpg" "$RELEASE_KEY"
gpgv --status-fd=1 --keyring "$VERIFY_DIR/keyring.gpg" \
    "$VERIFY_DIR/allowed_signers.asc" "$VERIFY_DIR/allowed_signers" > "$VERIFY_DIR/status" 2>/dev/null || true
# The same key scripts/fetch.sh pins for the release tarballs.
if ! grep -q '^\[GNUPG:\] VALIDSIG 7168B983815A5EEF59A4ADFD2A3F414E736060BA ' \
    "$VERIFY_DIR/status"; then
    echo "The list of commit-signing keys in $COMMIT is not signed by the expected OpenSSH release key." >&2
    exit 1
fi
# G: a good signature by a key on that list. Anything else stops here.
SIGNED=$(git -c gpg.ssh.allowedSignersFile="$VERIFY_DIR/allowed_signers" \
    log -1 --format='%G? %GS' "$COMMIT" 2>/dev/null)
case "$SIGNED" in
    'G '*) printf 'Commit %s is signed by %s\n' "$COMMIT" "${SIGNED#G }" >&2 ;;
    *) echo "Commit $COMMIT has no good signature by an OpenSSH developer (git says: ${SIGNED:-nothing})." >&2; exit 1 ;;
esac

EPOCH=$(git show --no-patch --format=%ct "$COMMIT")
STAMP=$(TZ=UTC git show --no-patch --date=format-local:%Y%m%d.%H%M --format=%cd "$COMMIT")
SNAPSHOT_VERSION=$VERSION+git$STAMP.$(printf '%.8s' "$COMMIT")
TARBALL=$UPSTREAM_DIR/openssh-$SNAPSHOT_VERSION.tar.gz

# Written once: every later build of this commit takes the same bytes.
if [ ! -f "$TARBALL" ]; then
    git archive --format=tar --prefix="openssh-$SNAPSHOT_VERSION/" "$COMMIT" |
        gzip -n > "$TARBALL.tmp"
    mv "$TARBALL.tmp" "$TARBALL"
fi

printf 'Snapshot %s: commit %s of %s\n' "$SNAPSHOT_VERSION" "$COMMIT" "$REPOSITORY" >&2
printf '%s %s %s\n' "$SNAPSHOT_VERSION" "$COMMIT" "$EPOCH"
