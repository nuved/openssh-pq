#!/bin/sh
# install.sh: install openssh-pq on Ubuntu 22.04, 24.04, 26.04, 26.10, Debian 12, 13 or Rocky Linux, AlmaLinux, RHEL 9, 10 (amd64, arm64): from the PPA where it already serves this release, otherwise the signed package from the GitHub release.
#
#   curl -fsSL https://raw.githubusercontent.com/nuved/openssh-pq/main/deploy/install.sh | sudo sh
#   sudo sh install.sh release      # insist on the GitHub release
#   sudo sh install.sh ppa          # insist on the PPA (Ubuntu only)
#
# Port 22 stays as it is; sshd-pq answers on port 4422 with the same logins.
# Nothing here switches the server over: that is "sudo ssh-pq-switch on",
# run by a person who can test the new login (see the README).
set -eu

# Named apart from what /etc/os-release sets (VERSION, ID and others).
PQ_VERSION=10.6p2-4
PQ_REVISION=1
# The packaging key that signs SHA256SUMS in the release.
KEY=0ABD115F2E14E02A3C92AC956FC392034035C167
RELEASES=https://github.com/nuved/openssh-pq/releases/download
PPA_URL=https://ppa.launchpadcontent.net/novid/openssh-pq/ubuntu

die() { echo "install.sh: $*" >&2; exit 1; }
apt_get() { apt-get -o DPkg::Lock::Timeout=300 "$@"; }

from_ppa() {
    [ "$ID" = ubuntu ] || die "the PPA serves Ubuntu only; use: install.sh release"
    apt_get install -y -q software-properties-common
    add-apt-repository -y ppa:novid/openssh-pq
    apt_get update -q
    apt_get install -y -q openssh-pq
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
        # Only what is missing: a minimal image has curl-minimal, and asking
        # for curl beside it is a conflict.
        command -v curl >/dev/null 2>&1 || dnf -y -q install curl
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
    echo "To move port 22 over to it (it goes back by itself unless you confirm):"
    echo "    sudo ssh-pq-switch on"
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
    if [ "$source" = auto ]; then
        source=release
        if [ "$ID" = ubuntu ] &&
            curl -fsSL "$PPA_URL/dists/$VERSION_CODENAME/main/binary-$arch/Packages.gz" 2>/dev/null |
            gzip -dc 2>/dev/null | grep -qx 'Package: openssh-pq'; then
            source=ppa
        fi
    fi
    case "$source" in
        ppa) echo "install.sh: installing from ppa:novid/openssh-pq"; from_ppa ;;
        release) echo "install.sh: installing from the GitHub release v$PQ_VERSION"; from_release ;;
        *) die "usage: install.sh [ppa|release]" ;;
    esac

    report
}

main "$@"
