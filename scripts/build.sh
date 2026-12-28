#!/bin/sh
# build.sh: assemble the Debian source tree for one Ubuntu or Debian release and build it: source and binary packages, or with --source the signed source package a PPA takes; with SNAPSHOT set, from a commit of OpenSSH's development tree instead of the release.
set -eu

usage() {
    cat >&2 <<USAGE
Usage: scripts/build.sh [--source] [series]

  series    Ubuntu: jammy (22.04), noble (24.04), resolute (26.04),
                    stonking (26.10)
            Debian: bookworm (12), trixie (13)
            default: the release this machine runs
  --source  only the source package, for Launchpad (Ubuntu). Signed with the
            GPG key named in PPA_KEY, unsigned without it. This also runs on
            macOS (brew install dpkg); PPA_SIGN_COMMAND names a gpg wrapper,
            such as tools/ppa/gpg-keychain.

PPA_REV (default 1) is the upload counter at the end of the version:
10.6p2-1~ubuntu24.04.<PPA_REV>, 10.6p2-1~deb13.<PPA_REV>

SNAPSHOT=master (or a 40-character commit) builds that commit of OpenSSH's
development tree, not the release: scripts/fetch-snapshot.sh. The package
says so, and its ssh-pq-switch keeps it off the distribution's ports.
USAGE
    exit 2
}

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SOURCE_ONLY=0
SERIES=
for argument in "$@"; do
    case "$argument" in
        --source) SOURCE_ONLY=1 ;;
        -h | --help) usage ;;
        -*) usage ;;
        *) SERIES=$argument ;;
    esac
done
if [ -z "$SERIES" ]; then
    # shellcheck disable=SC1091
    SERIES=$(. /etc/os-release && printf '%s' "${VERSION_CODENAME:-}")
fi
case "$SERIES" in
    jammy) TARGET=ubuntu22.04 ;;
    noble) TARGET=ubuntu24.04 ;;
    resolute) TARGET=ubuntu26.04 ;;
    stonking) TARGET=ubuntu26.10 ;;
    bookworm) TARGET=deb12 ;;
    trixie) TARGET=deb13 ;;
    *)
        echo "Unsupported series: ${SERIES:-unknown} (jammy, noble, resolute, stonking, bookworm, trixie)" >&2
        exit 2
        ;;
esac
PPA_REV=${PPA_REV:-1}
case "$PPA_REV" in '' | *[!0-9]*) echo "PPA_REV must be a number" >&2; exit 2 ;; esac

SNAPSHOT=${SNAPSHOT:-}

for command in dpkg-buildpackage dpkg-parsechangelog tar; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Required command not found: $command" >&2
        exit 1
    fi
done

VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
BASE_DEB_VERSION=$(dpkg-parsechangelog -l "$ROOT/debian/changelog" -S Version)
SOURCE_DATE_EPOCH=$(dpkg-parsechangelog -l "$ROOT/debian/changelog" -S Timestamp)
if [ "${BASE_DEB_VERSION%%-*}" != "$VERSION" ]; then
    echo "VERSION ($VERSION) and debian/changelog ($BASE_DEB_VERSION) disagree." >&2
    exit 1
fi
# ubuntu22.04 < ubuntu24.04 < ubuntu26.04 < ubuntu26.10 and deb12 < deb13, so a release
# upgrade also upgrades this package.
DEB_VERSION=${BASE_DEB_VERSION}~${TARGET}.${PPA_REV}

UPSTREAM_DIR=${UPSTREAM_DIR:-$ROOT/upstream}
export UPSTREAM_DIR
if [ -n "$SNAPSHOT" ]; then
    # Three words: the version, the commit and the commit's time.
    # shellcheck disable=SC2046
    set -- $("$ROOT/scripts/fetch-snapshot.sh" "$SNAPSHOT")
    [ "$#" -eq 3 ] || { echo "scripts/fetch-snapshot.sh gave no snapshot." >&2; exit 1; }
    SOURCE_VERSION=$1
    SNAPSHOT_COMMIT=$2
    # The commit's time, so the same commit builds the same package; or a
    # second after the newest changelog entry where the packaging is newer
    # than the commit, since a changelog's entries must not go back in time.
    if [ "$3" -gt "$SOURCE_DATE_EPOCH" ]; then
        SOURCE_DATE_EPOCH=$3
    else
        SOURCE_DATE_EPOCH=$((SOURCE_DATE_EPOCH + 1))
    fi
    DEB_VERSION=$SOURCE_VERSION-1~$TARGET.$PPA_REV
else
    "$ROOT/scripts/fetch.sh"
    SOURCE_VERSION=$VERSION
fi

BUILD_DIR=${BUILD_DIR:-$ROOT/build}/$SERIES
ARTIFACT_DIR=${ARTIFACT_DIR:-$ROOT/artifacts}/$SERIES
# Both end in /<series>, checked above; old uploads must not linger for dput.
rm -rf "$BUILD_DIR" "$ARTIFACT_DIR"
mkdir -p "$BUILD_DIR" "$ARTIFACT_DIR"
BUILD_DIR=$(CDPATH='' cd -- "$BUILD_DIR" && pwd)
ARTIFACT_DIR=$(CDPATH='' cd -- "$ARTIFACT_DIR" && pwd)
SOURCE_DIR=$BUILD_DIR/openssh-pq-$SOURCE_VERSION

# The upstream tarball, untouched, is the .orig of the source package; a
# Launchpad builder has no network and builds from exactly these files.
cp "$UPSTREAM_DIR/openssh-$SOURCE_VERSION.tar.gz" \
    "$BUILD_DIR/openssh-pq_$SOURCE_VERSION.orig.tar.gz"
[ -n "$SNAPSHOT" ] || cp "$UPSTREAM_DIR/openssh-$VERSION.tar.gz.asc" \
    "$BUILD_DIR/openssh-pq_$VERSION.orig.tar.gz.asc"
tar -xzf "$UPSTREAM_DIR/openssh-$SOURCE_VERSION.tar.gz" -C "$BUILD_DIR"
mv "$BUILD_DIR/openssh-$SOURCE_VERSION" "$SOURCE_DIR"
cp -R "$ROOT/debian" "$SOURCE_DIR/"
find "$SOURCE_DIR/debian" -name .DS_Store -exec rm -f {} +
if [ -n "$SNAPSHOT" ]; then
    # debian/rules installs this file as /opt/openssh-pq/SNAPSHOT, which is
    # how ssh-pq-switch and a person tell a snapshot from a release.
    printf '%s\n' "$SNAPSHOT_COMMIT" > "$SOURCE_DIR/debian/snapshot"
    # A released sshd-pq that serves port 22 is not to be replaced by a
    # snapshot through an upgrade either.
    cat > "$SOURCE_DIR/debian/openssh-pq.preinst" <<'PREINST'
#!/bin/sh
set -e

if [ "${1:-}" = install ] || [ "${1:-}" = upgrade ]; then
    state=$(sed -n 's/^server=//p' /var/lib/openssh-pq/state 2>/dev/null | head -n 1)
    if [ "$state" = main ] || { [ "$state" = trial ] && [ -e /run/sshd-pq/trial.env ]; }; then
        echo "openssh-pq: sshd-pq serves the distribution's ports on this machine, and a snapshot of OpenSSH's development tree stays on the side port. Run \"sudo ssh-pq-switch off\" first, then install the snapshot again." >&2
        exit 1
    fi
fi

#DEBHELPER#

exit 0
PREINST
    sed 's/^Description: .*/Description: development snapshot of OpenSSH, beside the system one/' \
        "$ROOT/debian/control" > "$SOURCE_DIR/debian/control"
    {
        printf 'openssh-pq (%s) %s; urgency=medium\n\n' "$DEB_VERSION" "$SERIES"
        printf '  * A snapshot of the development tree of OpenSSH, not a release: commit\n'
        printf '    %s\n' "$SNAPSHOT_COMMIT"
        printf '    of github.com/openssh/openssh-portable, in the packaging of %s.\n\n' "$BASE_DEB_VERSION"
        printf ' -- %s  %s\n\n' \
            "$(dpkg-parsechangelog -l "$ROOT/debian/changelog" -S Maintainer)" \
            "$(date -u -d "@$SOURCE_DATE_EPOCH" '+%a, %d %b %Y %H:%M:%S +0000' 2>/dev/null ||
                date -u -r "$SOURCE_DATE_EPOCH" '+%a, %d %b %Y %H:%M:%S +0000')"
        cat "$ROOT/debian/changelog"
    } > "$SOURCE_DIR/debian/changelog"
else
    sed "1s|^openssh-pq ([^)]*) [^;]*;|openssh-pq ($DEB_VERSION) $SERIES;|" \
        "$ROOT/debian/changelog" > "$SOURCE_DIR/debian/changelog"
fi

export SOURCE_DATE_EPOCH
export LC_ALL=C
export TZ=UTC
if [ -z "${DEB_BUILD_OPTIONS:-}" ]; then
    JOBS=$(getconf _NPROCESSORS_ONLN 2>/dev/null || printf '1\n')
    export DEB_BUILD_OPTIONS="parallel=$JOBS"
fi

(
    cd "$SOURCE_DIR"
    if [ "$SOURCE_ONLY" -eq 1 ]; then
        # -nc: the tree was put together a moment ago, and cleaning it would
        # need debhelper, which a Mac that only signs and uploads has not.
        set -- -S -sa -d -nc
        if [ ! -e /var/lib/dpkg/status ]; then
            # Not a Debian system: dpkg-genbuildinfo still wants to read a
            # package database, so it gets an empty one.
            mkdir -p "$BUILD_DIR/dpkg-admin"
            : > "$BUILD_DIR/dpkg-admin/status"
            set -- "$@" "--admindir=$BUILD_DIR/dpkg-admin"
        fi
        if [ -n "${PPA_KEY:-}" ]; then
            # A wrapper is spoken to as gpg whatever its name is (dpkg 1.21.10
            # or newer picks the command line by the program's name otherwise).
            dpkg-buildpackage "$@" "-k$PPA_KEY" \
                ${PPA_SIGN_COMMAND:+--sign-backend=gpg "--sign-command=$PPA_SIGN_COMMAND"}
        else
            dpkg-buildpackage "$@" -us -uc
        fi
    else
        dpkg-buildpackage -us -uc -sa
    fi
)

find "$BUILD_DIR" -maxdepth 1 -type f -exec cp {} "$ARTIFACT_DIR/" \;
printf 'Written to %s:\n' "$ARTIFACT_DIR"
ls -1 "$ARTIFACT_DIR"
