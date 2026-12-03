#!/bin/sh
# build-rpm.sh: build the RPM (source and binary) on the Red Hat family release this machine runs, Rocky Linux, AlmaLinux or RHEL 9 or 10, into artifacts/el<N>.
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)

for command in rpmbuild rpm tar awk; do
    if ! command -v "$command" >/dev/null 2>&1; then
        echo "Required command not found: $command" >&2
        exit 1
    fi
done
EL=$(rpm -E '%{?rhel}')
case "$EL" in
    9 | 10) ;;
    *)
        echo "This builds on Rocky Linux, AlmaLinux or RHEL 9 or 10; this machine says: ${EL:-not one of that family}" >&2
        exit 2
        ;;
esac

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

BUILD_DIR=${BUILD_DIR:-$ROOT/build}/el$EL
ARTIFACT_DIR=${ARTIFACT_DIR:-$ROOT/artifacts}/el$EL
# Both end in /el<N>, checked above.
rm -rf "$BUILD_DIR" "$ARTIFACT_DIR"
mkdir -p "$BUILD_DIR/SOURCES" "$BUILD_DIR/SPECS" "$ARTIFACT_DIR"
BUILD_DIR=$(CDPATH='' cd -- "$BUILD_DIR" && pwd)
ARTIFACT_DIR=$(CDPATH='' cd -- "$ARTIFACT_DIR" && pwd)

cp "$UPSTREAM_DIR/openssh-$VERSION.tar.gz" "$UPSTREAM_DIR/openssh-$VERSION.tar.gz.asc" \
    "$BUILD_DIR/SOURCES/"
# The files both package formats share live under debian/.
cp "$ROOT/debian/ssh-pq-switch" "$ROOT/debian/ssh-pq-switch.8" \
    "$ROOT/debian/config/sshd_config" "$ROOT/rpm/sshd-pq.pam" \
    "$ROOT/rpm/sshd-not-to-be-run.conf" "$BUILD_DIR/SOURCES/"
# Red Hat's client settings include its crypto policy, which OpenSSH 10.6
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
rpmbuild -ba \
    --define "_topdir $BUILD_DIR" \
    --define "source_date_epoch_from_changelog 1" \
    --define "clamp_mtime_to_source_date_epoch 1" \
    "$BUILD_DIR/SPECS/openssh-pq.spec"

find "$BUILD_DIR/RPMS" "$BUILD_DIR/SRPMS" -name '*.rpm' -exec cp {} "$ARTIFACT_DIR/" \;
printf 'Written to %s:\n' "$ARTIFACT_DIR"
ls -1 "$ARTIFACT_DIR"
