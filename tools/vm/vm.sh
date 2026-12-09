#!/bin/sh
# vm.sh: boot one throwaway Ubuntu, Debian, Rocky Linux or AlmaLinux cloud image under QEMU, build the package inside it and run tests/integration.sh and tests/switch.sh against the release's own sshd.
#
# Written for and run on an Apple Silicon Mac (brew install qemu). arm64
# guests use the hypervisor; amd64 guests are emulated in software, which is
# several times slower but proves the other architecture.
#
#   tools/vm/vm.sh test noble            # arm64: build, test, shut down
#   tools/vm/vm.sh test jammy amd64      # the same, emulated
#   tools/vm/vm.sh test trixie           # Debian 13 (also: bookworm)
#   tools/vm/vm.sh test stonking         # Ubuntu 26.10, the interim release
#   tools/vm/vm.sh test rocky9           # Rocky Linux 9, an RPM (also: rocky10, alma9, alma10)
#   SNAPSHOT=master tools/vm/vm.sh test resolute   # OpenSSH's development tree (Ubuntu and Debian)
#   tools/vm/vm.sh up resolute           # just boot it
#   tools/vm/vm.sh retest                # tests again in the VM a failed run left up
#   tools/vm/vm.sh ssh [command...]      # into the VM that is up
#   tools/vm/vm.sh down                  # stop it and delete its disk
#
# One VM at a time. Images, disks, logs and built packages live in VM_DIR
# (default ~/.cache/openssh-pq-vm). VM_CPUS (4) and VM_MEM (4096 MiB) size it.
# Commands for the guest are single-quoted on purpose: they expand there.
# shellcheck disable=SC2016
set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
VM_DIR=${VM_DIR:-${XDG_CACHE_HOME:-$HOME/.cache}/openssh-pq-vm}
VM_CPUS=${VM_CPUS:-4}
VM_MEM=${VM_MEM:-4096}
SSH_PORT=2201
RUN=$VM_DIR/run
KEY=$VM_DIR/id_ed25519
QEMU_SHARE=${QEMU_SHARE:-$(dirname "$(dirname "$(command -v qemu-img)")")/share/qemu}

die() { printf 'vm.sh: %s\n' "$*" >&2; exit 1; }
say() { printf '\n### %s\n' "$*"; }

host_arch() {
    case "$(uname -m)" in
        arm64 | aarch64) echo arm64 ;;
        x86_64 | amd64) echo amd64 ;;
        *) die "unsupported host: $(uname -m)" ;;
    esac
}

vssh() {
    ssh -F /dev/null -p "$SSH_PORT" -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
        -o ConnectTimeout=10 -o ServerAliveInterval=15 "$(cat "$RUN/user")@127.0.0.1" "$@"
}

# series -> "<login user> <image URL> <checksum file URL> <shasum algorithm>"
image_source() {
    series=$1 arch=$2
    case "$series" in
        jammy | noble | resolute | stonking)
            base=https://cloud-images.ubuntu.com/$series/current
            echo "ubuntu $base/$series-server-cloudimg-$arch.img $base/SHA256SUMS 256"
            ;;
        bookworm | trixie)
            number=12
            [ "$series" = trixie ] && number=13
            base=https://cloud.debian.org/images/cloud/$series/latest
            echo "debian $base/debian-$number-genericcloud-$arch.qcow2 $base/SHA512SUMS 512"
            ;;
        rocky9 | rocky10)
            number=${series#rocky}
            base=https://dl.rockylinux.org/pub/rocky/$number/images/$(rpm_arch "$arch")
            name=Rocky-$number-GenericCloud-Base.latest.$(rpm_arch "$arch").qcow2
            echo "rocky $base/$name $base/$name.CHECKSUM 256"
            ;;
        alma9 | alma10)
            number=${series#alma}
            base=https://repo.almalinux.org/almalinux/$number/cloud/$(rpm_arch "$arch")/images
            echo "almalinux $base/AlmaLinux-$number-GenericCloud-latest.$(rpm_arch "$arch").qcow2 $base/CHECKSUM 256"
            ;;
        *) die "series: jammy, noble, resolute, stonking, bookworm, trixie, rocky9, rocky10, alma9 or alma10" ;;
    esac
}

# Which package the series gets: the Red Hat family an RPM, the rest a .deb.
package_format() {
    case "$1" in rocky* | alma*) echo rpm ;; *) echo deb ;; esac
}

# What the RPM world calls our two architectures.
rpm_arch() {
    case "$1" in arm64) echo aarch64 ;; amd64) echo x86_64 ;; esac
}

running() {
    [ -f "$RUN/qemu.pid" ] && kill -0 "$(cat "$RUN/qemu.pid")" 2>/dev/null
}

fetch_image() {
    series=$1 arch=$2
    image=$VM_DIR/img/$series-$arch.img
    [ -f "$image" ] && return 0
    mkdir -p "$VM_DIR/img"
    # shellcheck disable=SC2046
    set -- $(image_source "$series" "$arch")
    url=$2 sums=$3 algorithm=$4
    name=${url##*/}
    say "Downloading $name"
    curl -fSL --retry 3 -o "$image.part" "$url"
    want=$(curl -fsSL "$sums" | awk -v f="$name" '$2 == f || $2 == "*" f { print $1 } $1 == "SHA256" && $2 == "(" f ")" { print $4 }')
    have=$(shasum -a "$algorithm" "$image.part" | cut -d' ' -f1)
    [ -n "$want" ] && [ "$want" = "$have" ] || die "checksum mismatch for $name"
    mv "$image.part" "$image"
}

cmd_up() {
    series=${1:-}
    arch=${2:-$(host_arch)}
    case "$arch" in arm64 | amd64) ;; *) die "arch: arm64 or amd64" ;; esac
    source=$(image_source "$series" "$arch")
    login=${source%% *}
    running && die "a VM is already up ($(cat "$RUN/name")); tools/vm/vm.sh down first"
    command -v qemu-img >/dev/null || die "qemu is not installed"
    fetch_image "$series" "$arch"

    rm -rf "$RUN"
    mkdir -p "$RUN/seed"
    [ -f "$KEY" ] || ssh-keygen -q -t ed25519 -N '' -C openssh-pq-vm -f "$KEY"
    echo "$series-$arch" > "$RUN/name"
    echo "$login" > "$RUN/user"
    qemu-img create -q -f qcow2 -F qcow2 -b "$VM_DIR/img/$series-$arch.img" "$RUN/disk.qcow2" 16G

    cat > "$RUN/seed/user-data" <<EOF
#cloud-config
ssh_authorized_keys:
  - $(cat "$KEY.pub")
EOF
    cat > "$RUN/seed/meta-data" <<EOF
instance-id: pq-$series-$arch-$(date +%s)
local-hostname: pq-$series
EOF
    hdiutil makehybrid -quiet -iso -joliet -default-volume-name cidata \
        -o "$RUN/seed.iso" "$RUN/seed"

    if [ "$arch" = arm64 ]; then
        cp "$QEMU_SHARE/edk2-arm-vars.fd" "$RUN/vars.fd"
        set -- qemu-system-aarch64 -machine virt \
            -drive "if=pflash,format=raw,readonly=on,file=$QEMU_SHARE/edk2-aarch64-code.fd" \
            -drive "if=pflash,format=raw,file=$RUN/vars.fd"
    else
        set -- qemu-system-x86_64 -machine q35
    fi
    if [ "$arch" = "$(host_arch)" ] && [ "$(uname -s)" = Darwin ]; then
        set -- "$@" -accel hvf -cpu host
    else
        set -- "$@" -accel tcg,thread=multi -cpu max
    fi
    "$@" -smp "$VM_CPUS" -m "$VM_MEM" \
        -drive "if=virtio,format=qcow2,file=$RUN/disk.qcow2" \
        -drive "if=virtio,format=raw,readonly=on,file=$RUN/seed.iso" \
        -netdev "user,id=net0,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22" \
        -device virtio-net-pci,netdev=net0 -device virtio-rng-pci \
        -display none -serial "file:$RUN/console.log" \
        -pidfile "$RUN/qemu.pid" -daemonize

    say "Booting $series $arch (console: $RUN/console.log)"
    wait_ssh 900
    # First boot: let cloud-init finish before anything touches apt.
    vssh 'sudo cloud-init status --wait >/dev/null 2>&1 || true'
    vssh 'echo "up: $(. /etc/os-release; echo "$PRETTY_NAME") $(uname -m)"'
}

wait_ssh() {
    deadline=$(($(date +%s) + $1))
    until vssh true 2>/dev/null; do
        running || die "QEMU exited; see $RUN/console.log"
        [ "$(date +%s)" -lt "$deadline" ] || die "no SSH after $1 seconds; see $RUN/console.log"
        sleep 3
    done
}

cmd_down() {
    if running; then
        kill "$(cat "$RUN/qemu.pid")"
        while running; do sleep 1; done
    fi
    # Only ever our own run directory under VM_DIR.
    rm -rf "$RUN"
    echo "VM stopped, disk deleted."
}

cmd_reboot() {
    before=$(vssh cat /proc/sys/kernel/random/boot_id)
    vssh 'sudo systemctl reboot' 2>/dev/null || true
    deadline=$(($(date +%s) + 900))
    while :; do
        sleep 3
        after=$(vssh cat /proc/sys/kernel/random/boot_id 2>/dev/null) || after=
        [ -n "$after" ] && [ "$after" != "$before" ] && break
        [ "$(date +%s)" -lt "$deadline" ] || die "the VM did not come back from the reboot"
    done
    echo "rebooted"
}

cmd_test() {
    series=${1:-}
    arch=${2:-$(host_arch)}
    out=$VM_DIR/out/$series-$arch
    cmd_up "$series" "$arch"
    mkdir -p "$out"

    say "Before: what the stock release can do"
    vssh 'ssh -V 2>&1
        echo "post-quantum key exchange in the stock client: $(ssh -Q kex | grep -E "mlkem|sntrup" | paste -sd" " -)"
        if ssh-keygen -q -t mldsa44-ed25519 -N "" -f /tmp/stock-mldsa 2>/tmp/stock.err; then
            echo "stock: ssh-keygen -t mldsa44-ed25519 works"
        else
            echo "stock: ssh-keygen -t mldsa44-ed25519 fails: $(cat /tmp/stock.err)"
        fi'

    say "Build in the VM"
    push_source
    snapshot=${SNAPSHOT:-}
    case "$snapshot" in *[!0-9A-Za-z._-]*) die "SNAPSHOT: a branch name or a commit" ;; esac
    if [ "$(package_format "$series")" = rpm ]; then
        [ -z "$snapshot" ] || die "a snapshot is built as a .deb only"
        # crb: libedit-devel and libfido2-devel live there.
        vssh 'set -e
            sudo dnf -y -q install dnf-plugins-core >/dev/null
            sudo dnf config-manager --set-enabled crb
            sudo dnf -y -q builddep src/rpm/openssh-pq.spec >/dev/null
            sudo dnf -y -q install rpm-build gnupg2 curl tar sshpass >/dev/null
            cd src
            scripts/build-rpm.sh > build.log 2>&1 || { tail -n 60 build.log; exit 1; }
            tail -n 6 build.log'
        vssh 'tar -C src/artifacts -cf - .' | tar -xf - -C "$out"
        run_tests "$series" "$arch"
        say "PASSED: $series $arch. Packages: $out"
        cmd_down
        return 0
    fi
    vssh 'set -e
        export DEBIAN_FRONTEND=noninteractive
        sudo -E apt-get -o DPkg::Lock::Timeout=900 update -q >/dev/null
        sudo -E apt-get -o DPkg::Lock::Timeout=900 install -y -q --no-install-recommends \
            build-essential debhelper devscripts fakeroot pkg-config libssl-dev libpam0g-dev \
            zlib1g-dev libfido2-dev libcbor-dev libcrypt-dev libedit-dev curl ca-certificates \
            gnupg gpgv lintian sshpass git >/dev/null
        cd src
        SNAPSHOT='"$snapshot"' scripts/build.sh > build.log 2>&1 || { tail -n 60 build.log; exit 1; }
        tail -n 12 build.log'
    vssh 'tar -C src/artifacts -cf - .' | tar -xf - -C "$out"
    vssh 'cd src && lintian --fail-on error artifacts/*/*.changes && echo "lintian: no errors"'
    run_tests "$series" "$arch"
    say "PASSED: $series $arch. Packages: $out"
    cmd_down
}

push_source() {
    COPYFILE_DISABLE=1 tar --no-xattrs -C "$ROOT" --exclude .git --exclude ./build --exclude ./artifacts -cf - . |
        vssh 'mkdir -p src && tar -xf - -C src'
}

run_tests() {
    series=$1 arch=$2
    trial=40
    [ "$arch" = "$(host_arch)" ] || trial=180

    if [ "$(package_format "$series")" = rpm ]; then
        # Not the -debuginfo and -debugsource packages beside it.
        package="artifacts/el*/openssh-pq-[0-9]*.$(rpm_arch "$arch").rpm"
    else
        package="artifacts/$series/openssh-pq_*_$arch.deb"
    fi
    say "tests/integration.sh"
    vssh "cd src && sudo tests/integration.sh $package"
    if vssh 'test -f /opt/openssh-pq/SNAPSHOT'; then
        # A snapshot refuses "on", which integration.sh has just checked, so
        # there is no switch to test.
        say "A snapshot: tests/switch.sh does not apply"
        return 0
    fi

    say "tests/switch.sh phase1"
    vssh "cd src && sudo PQ_TEST_TRIAL=$trial tests/switch.sh phase1"
    cmd_reboot
    say "tests/switch.sh phase2"
    vssh "cd src && sudo tests/switch.sh phase2"
    cmd_reboot
    say "tests/switch.sh phase3"
    vssh "cd src && sudo tests/switch.sh phase3"
}

# After a failed run: new test scripts, the package the VM already built.
cmd_retest() {
    name=$(cat "$RUN/name")
    push_source
    vssh 'if command -v apt-get >/dev/null 2>&1; then
            sudo DEBIAN_FRONTEND=noninteractive apt-get purge -y -q openssh-pq >/dev/null 2>&1
        else
            sudo dnf -y -q remove openssh-pq >/dev/null 2>&1
        fi
        sudo userdel -r pqtest-int 2>/dev/null; true'
    run_tests "${name%-*}" "${name#*-}"
    say "PASSED: $name"
}

command=${1:-}
[ "$#" -gt 0 ] && shift
case "$command" in
    up) cmd_up "$@" ;;
    down) cmd_down ;;
    reboot) running || die "no VM is up"; cmd_reboot ;;
    ssh) running || die "no VM is up"; vssh "$@" ;;
    test) cmd_test "$@" ;;
    retest) running || die "no VM is up"; cmd_retest ;;
    *) sed -n '2,/VM_CPUS (4)/p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
