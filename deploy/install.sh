#!/bin/sh
# install.sh: install openssh-pq on Ubuntu 22.04, 24.04, 26.04, 26.10, Debian 12, 13 or Rocky Linux, AlmaLinux, RHEL 9, 10 (amd64, arm64): from the PPA or the COPR repository where that already has this version, otherwise the signed package from the GitHub release.
#
#   curl -fsSL https://raw.githubusercontent.com/nuved/openssh-pq/main/deploy/install.sh | sudo sh
#   sudo sh install.sh release      # insist on the GitHub release
#   sudo sh install.sh ppa          # insist on the PPA (Ubuntu only)
#   sudo sh install.sh copr         # insist on the COPR repository (Rocky Linux, AlmaLinux, RHEL)
#   sudo sh install.sh snapshot     # OpenSSH's development tree, not a release (docs/snapshot.md)
#
# Left to itself it takes the PPA or the COPR repository, which also bring
# later versions through apt or dnf, where that repository already has the
# version named below, and the GitHub release otherwise.
#
# Port 22 stays as it is; sshd-pq answers on port 4422 with the same logins.
# Nothing here switches the server over: that is "sudo ssh-pq-switch on",
# run by a person who can test the new login (see the README).
set -eu

# Named apart from what /etc/os-release sets (VERSION, ID and others).
PQ_VERSION=10.6p2-6
PQ_REVISION=1
# The packaging key that signs SHA256SUMS in the release.
KEY=0ABD115F2E14E02A3C92AC956FC392034035C167
RELEASES=https://github.com/nuved/openssh-pq/releases/download
PPA_URL=https://ppa.launchpadcontent.net/novid/openssh-pq/ubuntu
COPR=nuved/openssh-pq
COPR_URL=https://download.copr.fedorainfracloud.org/results/$COPR

die() { echo "install.sh: $*" >&2; exit 1; }
apt_get() { apt-get -o DPkg::Lock::Timeout=300 "$@"; }

from_ppa() {
    [ "$ID" = ubuntu ] || die "the PPA serves Ubuntu only; use: install.sh release"
    apt_get install -y -q software-properties-common
    add-apt-repository -y ppa:novid/openssh-pq
    apt_get update -q
    apt_get install -y -q openssh-pq
}

# COPR builds the package from this repository at each release tag and
# signs it with the key it keeps for this one project; "dnf copr enable"
# writes the repository file that names that key.
from_copr() {
    [ "$format" = rpm ] || die "the COPR repository serves Rocky Linux, AlmaLinux and RHEL only; use: install.sh release"
    dnf -y -q install dnf-plugins-core
    dnf -y -q copr enable "$COPR"
    dnf -y -q install openssh-pq
}

# The version a repository holds, against the one this script names.
older_than_named() {
    [ "$1" != "$PQ_VERSION" ] &&
        [ "$(printf '%s\n%s\n' "$1" "$PQ_VERSION" | sort -V | head -n 1)" = "$1" ]
}

# Download $package from the GitHub release into $work, and stop unless it
# matches the SHA256SUMS that the packaging key signed.
fetch_verified() {
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    for file in "$package" SHA256SUMS SHA256SUMS.asc; do
        curl -fsSL -o "$work/$file" "$RELEASES/v$PQ_VERSION/$file" ||
            die "could not download $file of release v$PQ_VERSION"
    done
    # Whatever the keyserver answers, only a signature by the key pinned
    # above is accepted.
    curl -fsSL -o "$work/key.asc" "https://keyserver.ubuntu.com/pks/lookup?op=get&search=0x$KEY"
    mkdir -m 700 "$work/gnupg"
    gpg --batch --homedir "$work/gnupg" --import "$work/key.asc" 2>/dev/null
    gpg --batch --homedir "$work/gnupg" --status-fd 1 \
        --verify "$work/SHA256SUMS.asc" "$work/SHA256SUMS" 2>/dev/null |
        grep -q "^\[GNUPG:\] VALIDSIG $KEY " ||
        die "SHA256SUMS is not signed by the openssh-pq packaging key; nothing was installed"
    (cd "$work" && grep " $package\$" SHA256SUMS | sha256sum -c - >/dev/null) ||
        die "$package does not match the signed SHA256SUMS; nothing was installed"
    echo "install.sh: $package matches SHA256SUMS, signed by $KEY"
}

from_release() {
    if [ "$format" = rpm ]; then
        command -v gpg >/dev/null 2>&1 || dnf -y -q install gnupg2
        package=openssh-pq-$PQ_VERSION.$target.$arch.rpm
        fetch_verified
        dnf -y -q install "$work/$package"
    else
        apt_get install -y -q gnupg
        package=openssh-pq_$PQ_VERSION.$target.${PQ_REVISION}_$arch.deb
        fetch_verified
        apt_get install -y -q "$work/$package"
    fi
}

# The newest build of OpenSSH's development tree, from the "snapshot"
# pre-release that CI replaces each week. Its SHA256SUMS names the files; no
# key of ours signs it, GitHub attests the build (docs/snapshot.md).
from_snapshot() {
    [ "$format" = deb ] || die "the snapshot is built as a .deb only (Ubuntu, Debian)"
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    curl -fsSL -o "$work/SHA256SUMS" "$RELEASES/snapshot/SHA256SUMS" ||
        die "could not download the snapshot's SHA256SUMS"
    package=$(awk -v target=".$target." -v arch="_$arch.deb" \
        'index($2, "openssh-pq_") == 1 && index($2, target) && index($2, arch) { print $2; exit }' \
        "$work/SHA256SUMS")
    [ -n "$package" ] || die "the snapshot has no package for $target on $arch yet"
    case "$package" in *[!A-Za-z0-9._-]*) die "unexpected file name in the snapshot's SHA256SUMS" ;; esac
    curl -fsSL -o "$work/$package" "$RELEASES/snapshot/$package" ||
        die "could not download $package"
    (cd "$work" && grep " $package\$" SHA256SUMS | sha256sum -c - >/dev/null) ||
        die "$package does not match the snapshot's SHA256SUMS; nothing was installed"
    echo "install.sh: $package matches the snapshot's SHA256SUMS"
    apt_get install -y -q "$work/$package"
}

# Says plainly whether it worked, and fails when it did not.
report() {
    if [ "$format" = rpm ]; then
        state=$(rpm -q --qf 'ii %{VERSION}-%{RELEASE}' openssh-pq 2>/dev/null) || state=
    else
        state=$(dpkg-query -W -f '${db:Status-Abbrev}${Version}' openssh-pq 2>/dev/null) || state=
    fi
    case "$state" in
        "ii "*) ;;
        *) die "openssh-pq is NOT installed; the messages above say why" ;;
    esac
    echo
    echo "ok   openssh-pq ${state#ii } is installed"
    echo "ok   $(ssh-pq -V 2>&1)"
    if [ -d /run/systemd/system ]; then
        systemctl is-active --quiet sshd-pq.service ||
            die "installed, but sshd-pq.service is NOT running; see: journalctl -u sshd-pq.service"
        echo "ok   sshd-pq.service is running"
    else
        echo "--   systemd is not running here, so sshd-pq was not started"
    fi
    echo
    ssh-pq-switch status || true
    echo
    echo "Port 22 is as it was. To try the new server, from your own machine:"
    echo "    ssh -p 4422 <user>@<this server>"
    if [ -f /opt/openssh-pq/SNAPSHOT ]; then
        echo "This is a snapshot of OpenSSH's development tree: it stays on port 4422."
        echo "To go back to the release, run this script again without \"snapshot\"."
    else
        echo "To move port 22 over to it (it goes back by itself unless you confirm):"
        echo "    sudo ssh-pq-switch on"
    fi
}

# Everything runs from here, so a download cut short runs nothing.
main() {
    [ "$(id -u)" -eq 0 ] || die "run this as root (sudo)"
    # shellcheck source=/dev/null
    . /etc/os-release
    format=deb
    # Rocky Linux and AlmaLinux say 9.7 or 10.1; one package serves a whole major release.
    case "${ID:-}-${VERSION_ID:-}" in
        ubuntu-22.04 | ubuntu-24.04 | ubuntu-26.04 | ubuntu-26.10) target=ubuntu$VERSION_ID ;;
        debian-12 | debian-13) target=deb$VERSION_ID ;;
        rocky-9 | rocky-9.* | almalinux-9 | almalinux-9.* | rhel-9 | rhel-9.*) format=rpm target=el9 ;;
        rocky-10 | rocky-10.* | almalinux-10 | almalinux-10.* | rhel-10 | rhel-10.*) format=rpm target=el10 ;;
        *) die "no package for ${PRETTY_NAME:-this system} (Ubuntu 22.04, 24.04, 26.04, 26.10; Debian 12, 13; Rocky Linux, AlmaLinux, RHEL 9, 10)" ;;
    esac
    if [ "$format" = rpm ]; then
        arch=$(uname -m)
        case "$arch" in
            x86_64 | aarch64) ;;
            *) die "no package for $arch (x86_64, aarch64)" ;;
        esac
        echo "install.sh: ${PRETTY_NAME:-$ID $VERSION_ID}, $arch"
        # Only what is missing: a minimal image has curl-minimal, and asking
        # for curl beside it is a conflict.
        command -v curl >/dev/null 2>&1 || dnf -y -q install curl
    else
        arch=$(dpkg --print-architecture)
        case "$arch" in
            amd64 | arm64) ;;
            *) die "no package for $arch (amd64, arm64)" ;;
        esac
        echo "install.sh: ${PRETTY_NAME:-$ID $VERSION_ID}, $arch"
        export DEBIAN_FRONTEND=noninteractive
        apt_get update -q
        apt_get install -y -q curl ca-certificates
    fi

    source=${1:-auto}
    auto=0
    if [ "$source" = auto ]; then
        auto=1
        source=release
        if [ "$ID" = ubuntu ]; then
            # The PPA only once it holds this version: Launchpad's builders
            # can be hours behind a release.
            in_ppa=$(curl -fsSL --retry 2 "$PPA_URL/dists/$VERSION_CODENAME/main/binary-$arch/Packages.gz" 2>/dev/null |
                gzip -dc 2>/dev/null |
                awk '/^Package: openssh-pq$/ { on = 1 } on && /^Version:/ { print $2; exit }') || in_ppa=
            if [ -n "$in_ppa" ] && dpkg --compare-versions "$in_ppa" ge "$PQ_VERSION~"; then
                source=ppa
            elif [ -n "$in_ppa" ]; then
                echo "install.sh: the PPA still has $in_ppa"
            fi
        elif [ "$format" = rpm ] &&
            curl -fsSL --retry 2 -o /dev/null "$COPR_URL/epel-${target#el}-$arch/repodata/repomd.xml" 2>/dev/null; then
            source=copr
        fi
    fi
    # A snapshot carries a higher version than the release it grew from, and
    # apt does not go down by itself.
    if [ "$source" != snapshot ] && [ -f /opt/openssh-pq/SNAPSHOT ]; then
        echo "install.sh: removing the snapshot first; its settings and host keys stay"
        apt_get remove -y -q openssh-pq
    fi
    case "$source" in
        ppa) echo "install.sh: installing from ppa:novid/openssh-pq"; from_ppa ;;
        copr)
            echo "install.sh: installing from the COPR repository $COPR"
            from_copr
            # The repository stays enabled, so dnf brings later versions; a
            # release COPR has not built yet comes from GitHub this once.
            in_copr=$(rpm -q --qf '%{VERSION}-%{RELEASE}' openssh-pq)
            if [ "$auto" -eq 1 ] && older_than_named "${in_copr%.el*}"; then
                echo "install.sh: COPR still has ${in_copr%.el*}; taking v$PQ_VERSION from the GitHub release"
                from_release
            fi
            ;;
        release) echo "install.sh: installing from the GitHub release v$PQ_VERSION"; from_release ;;
        snapshot) echo "install.sh: installing the snapshot of OpenSSH's development tree"; from_snapshot ;;
        *) die "usage: install.sh [ppa|copr|release|snapshot]" ;;
    esac

    report
}

main "$@"
