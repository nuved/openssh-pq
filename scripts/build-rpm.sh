#!/bin/sh
# build-rpm.sh: build the RPM (source and binary) on the Red Hat family release this machine runs, Rocky Linux, AlmaLinux or RHEL 9 or 10, into artifacts/el<N>; or with --source only the source RPM, on any machine that has rpmbuild.
#
#   scripts/build-rpm.sh                      # artifacts/el9 or artifacts/el10
#   scripts/build-rpm.sh --source [directory] # openssh-pq-<version>.src.rpm, into artifacts/srpm or the directory
#
# The source RPM is what a build service such as COPR starts from
# (.copr/Makefile); it carries no release in its name and builds on 9 and 10.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)

SOURCE_ONLY=0
SOURCE_OUT=
if [ "${1:-}" = --source ]; then
    SOURCE_ONLY=1
    SOURCE_OUT=${2:-}
elif [ "$#" -gt 0 ]; then
    echo "usage: scripts/build-rpm.sh [--source [directory]]" >&2
    exit 2
fi

for command in rpmbuild rpm awk; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Required command not found: $command" >&2
        exit 1
    fi
done
if [ "$SOURCE_ONLY" -eq 1 ]; then
    TARGET=srpm
else
    EL=$(rpm -E '%{?rhel}')
    case "$EL" in
        9 | 10) ;;
        *)
            echo "This builds on Rocky Linux, AlmaLinux or RHEL 9 or 10; this machine says: ${EL:-not one of that family}" >&2
            exit 2
            ;;
    esac
    TARGET=el$EL
fi

VERSION=$(tr -d '[:space:]' < "$ROOT/VERSION")
# One version for every package format: debian/changelog carries it.
PACKAGE_VERSION=$(sed -n '1s/^openssh-pq (\([^)]*\)).*/\1/p' "$ROOT/debian/changelog")
if [ "${PACKAGE_VERSION%%-*}" != "$VERSION" ] || [ "$PACKAGE_VERSION" = "$VERSION" ]; then
    echo "VERSION ($VERSION) and debian/changelog ($PACKAGE_VERSION) disagree." >&2
    exit 1
fi
RELEASE=${PACKAGE_VERSION#*-}

UPSTREAM_DIR=${UPSTREAM_DIR:-$ROOT/upstream}
export UPSTREAM_DIR
"$ROOT/scripts/fetch.sh"

BUILD_DIR=${BUILD_DIR:-$ROOT/build}/$TARGET
ARTIFACT_DIR=${ARTIFACT_DIR:-$ROOT/artifacts}/$TARGET
# Both end in /el<N> or /srpm, set above. A directory named after --source
# is somebody else's: the source RPM is added to it and nothing is removed.
rm -rf "$BUILD_DIR"
if [ -n "$SOURCE_OUT" ]; then
    ARTIFACT_DIR=$SOURCE_OUT
else
    rm -rf "$ARTIFACT_DIR"
fi
mkdir -p "$BUILD_DIR/SOURCES" "$BUILD_DIR/SPECS" "$ARTIFACT_DIR"
BUILD_DIR=$(CDPATH='' cd -- "$BUILD_DIR" && pwd)
ARTIFACT_DIR=$(CDPATH='' cd -- "$ARTIFACT_DIR" && pwd)

cp "$UPSTREAM_DIR/openssh-$VERSION.tar.gz" "$UPSTREAM_DIR/openssh-$VERSION.tar.gz.asc" \
    "$BUILD_DIR/SOURCES/"
# The files both package formats share live under debian/.
cp "$ROOT/debian/ssh-pq-switch" "$ROOT/debian/ssh-pq-switch.8" "$ROOT/debian/handshake.sh" \
    "$ROOT/debian/config/sshd_config" "$ROOT/rpm/sshd-pq.pam" \
    "$ROOT/rpm/sshd-not-to-be-run.conf" "$BUILD_DIR/SOURCES/"
# Red Hat's client settings include its crypto policy, which OpenSSH 10.7
# cannot read as it is; ssh-pq-switch hands them over through a file of its own.
sed 's|^Include /etc/ssh/ssh_config.d/\*\.conf$|Include /etc/ssh-pq/generated/client/ssh_config|' \
    "$ROOT/debian/config/ssh_config" > "$BUILD_DIR/SOURCES/ssh_config"
grep -qx 'Include /etc/ssh-pq/generated/client/ssh_config' "$BUILD_DIR/SOURCES/ssh_config" || {
    echo "debian/config/ssh_config no longer has the Include line this script replaces." >&2
    exit 1
}
cp "$ROOT/debian/openssh-pq.sshd-pq.service" "$BUILD_DIR/SOURCES/sshd-pq.service"
cp "$ROOT/debian/openssh-pq.ssh-pq-switch-fallback.service" \
    "$BUILD_DIR/SOURCES/ssh-pq-switch-fallback.service"

# The spec, with debian/changelog as its %changelog:
#   openssh-pq (10.6p2-4) unstable; urgency=medium      * Thu Dec 03 2026 Novid <mail> - 10.6p2-4
#     * Text                                        ->  - Text
#    -- Novid <mail>  Thu, 03 Dec 2026 21:49:09 +0100
{
    printf '%%global pq_version %s\n%%global pq_release %s\n' "$VERSION" "$RELEASE"
    cat "$ROOT/rpm/openssh-pq.spec"
    printf '\n%%changelog\n'
    awk '
        /^openssh-pq \(/ { version = $2; gsub(/[()]/, "", version); body = ""; next }
        /^ -- / {
            who = $0
            sub(/^ -- /, "", who)
            when = who
            sub(/  .*$/, "", who)
            sub(/^.*>  /, "", when)
            split(when, d, /[ ,]+/)
            printf "* %s %s %s %s %s - %s\n%s\n", d[1], d[3], d[2], d[4], who, version, body
            next
        }
        /^  \* / { sub(/^  \* /, "- "); gsub(/%/, "%%"); body = body $0 "\n"; next }
        /^    [^ ]/ { sub(/^    /, "  "); gsub(/%/, "%%"); body = body $0 "\n"; next }
    ' "$ROOT/debian/changelog"
} > "$BUILD_DIR/SPECS/openssh-pq.spec"

export LC_ALL=C
export TZ=UTC
if [ "$SOURCE_ONLY" -eq 1 ]; then
    # No release tag in the name: the service that builds it adds its own.
    rpmbuild -bs \
        --define "_topdir $BUILD_DIR" \
        --define "dist %{nil}" \
        --define "source_date_epoch_from_changelog 1" \
        --define "clamp_mtime_to_source_date_epoch 1" \
        "$BUILD_DIR/SPECS/openssh-pq.spec"
    cp "$BUILD_DIR/SRPMS/openssh-pq-$VERSION-$RELEASE.src.rpm" "$ARTIFACT_DIR/"
    printf 'Written: %s\n' "$ARTIFACT_DIR/openssh-pq-$VERSION-$RELEASE.src.rpm"
    exit 0
fi

rpmbuild -ba \
    --define "_topdir $BUILD_DIR" \
    --define "source_date_epoch_from_changelog 1" \
    --define "clamp_mtime_to_source_date_epoch 1" \
    "$BUILD_DIR/SPECS/openssh-pq.spec"

find "$BUILD_DIR/RPMS" "$BUILD_DIR/SRPMS" -name '*.rpm' -exec cp {} "$ARTIFACT_DIR/" \;
printf 'Written to %s:\n' "$ARTIFACT_DIR"
ls -1 "$ARTIFACT_DIR"
