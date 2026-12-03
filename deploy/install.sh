#!/bin/sh
# install.sh: add the openssh-pq PPA and install the package on Ubuntu 22.04, 24.04 or 26.04; run it by hand with sudo, or paste it as the "user data" script of a new server.
#
# Port 22 stays as it is; sshd-pq answers on port 4422 with the same logins.
# Nothing here switches the server over: that is "sudo ssh-pq-switch on",
# run by a person who can test the new login (see the README).
set -eu

[ "$(id -u)" -eq 0 ] || { echo "install.sh: run this as root (sudo)." >&2; exit 1; }
# shellcheck source=/dev/null
. /etc/os-release
if [ "${ID:-}" != ubuntu ]; then
    echo "install.sh: the PPA serves Ubuntu only. On Debian, install the .deb from" >&2
    echo "https://github.com/nuved/openssh-pq/releases (see the README)." >&2
    exit 1
fi

export DEBIAN_FRONTEND=noninteractive
apt-get -o DPkg::Lock::Timeout=300 update -q
apt-get -o DPkg::Lock::Timeout=300 install -y -q software-properties-common
add-apt-repository -y ppa:novid/openssh-pq
apt-get -o DPkg::Lock::Timeout=300 update -q
apt-get -o DPkg::Lock::Timeout=300 install -y -q openssh-pq
ssh-pq-switch status
