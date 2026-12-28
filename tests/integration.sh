#!/bin/bash
# integration.sh: install the package in a disposable machine or container and prove the algorithms, the logins and the strict and client switches.
#
# Run as root, never on a machine you care about: it installs the package,
# creates an account and changes the sshd-pq configuration.
#
#   tests/integration.sh path/to/openssh-pq_VERSION_ARCH.deb
#   tests/integration.sh path/to/openssh-pq-VERSION.ARCH.rpm
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Run as root in a disposable environment." >&2; exit 1; }
[ "$#" -eq 1 ] || { echo "Usage: $0 path/to/the openssh-pq .deb or .rpm" >&2; exit 2; }
PACKAGE=$(realpath "$1")
[ -f "$PACKAGE" ] || { echo "Package not found: $PACKAGE" >&2; exit 1; }
case "$PACKAGE" in
    *.deb) FORMAT=deb ;;
    *.rpm) FORMAT=rpm ;;
    *) echo "Neither a .deb nor an .rpm: $PACKAGE" >&2; exit 2 ;;
esac
if [ "$FORMAT" = deb ]; then
    already=$(dpkg-query -W -f='${Status}' openssh-pq 2>/dev/null | grep -c 'ok installed' || true)
else
    already=$(rpm -q openssh-pq 2>/dev/null | grep -c '^openssh-pq-' || true)
fi
if [ "$already" -ne 0 ]; then
    echo "openssh-pq is already installed; use a clean test environment." >&2
    exit 1
fi

TEST_USER=pqtest-int
DRAFT_USER=pqtest-draft
PORT=4422
WORK=$(mktemp -d)
DAEMON_PID=
CREATED_POLICY=0
SYSTEMD=0
[ -d /run/systemd/system ] && SYSTEMD=1

step() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

cleanup() {
    status=$?
    trap - EXIT
    set +e
    [ -n "$DAEMON_PID" ] && kill "$DAEMON_PID" 2>/dev/null
    ssh-pq-switch strict off >/dev/null 2>&1
    ssh-pq-switch client off >/dev/null 2>&1
    userdel --remove "$TEST_USER" >/dev/null 2>&1
    userdel --remove "$DRAFT_USER" >/dev/null 2>&1
    [ "$CREATED_POLICY" -eq 1 ] && rm -f /usr/sbin/policy-rc.d
    rm -rf "$WORK"
    exit "$status"
}
trap cleanup EXIT

# Without systemd (a container) keep the package from starting services and
# run the daemon by hand. An RPM's scriptlets find no systemd and start nothing.
if [ "$FORMAT" = deb ] && [ "$SYSTEMD" -eq 0 ] && [ ! -e /usr/sbin/policy-rc.d ]; then
    printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d
    chmod 0755 /usr/sbin/policy-rc.d
    CREATED_POLICY=1
fi
export DEBIAN_FRONTEND=noninteractive

start_daemon() {
    [ "$SYSTEMD" -eq 1 ] && return 0
    /usr/sbin/sshd-pq -D -e -f /etc/ssh-pq/sshd_config -p "$PORT" \
        -o "PidFile=$WORK/sshd.pid" >> "$WORK/sshd.log" 2>&1 &
    DAEMON_PID=$!
}
# ssh-pq-switch reloads the service under systemd; by hand, restart ours.
apply_config() {
    if [ "$SYSTEMD" -eq 0 ]; then
        kill "$DAEMON_PID" 2>/dev/null || true
        wait "$DAEMON_PID" 2>/dev/null || true
        start_daemon
    fi
    wait_port
}
wait_port() {
    for _ in $(seq 1 40); do
        if (exec 3<>"/dev/tcp/127.0.0.1/$PORT") 2>/dev/null; then return 0; fi
        sleep 0.5
    done
    [ -f "$WORK/sshd.log" ] && cat "$WORK/sshd.log" >&2
    fail "nothing listens on port $PORT"
}

# login <client> <key> [ssh options...] : run "echo ok" as the test user and
# leave the client's debug log in $WORK/log.
login() {
    client=$1 key=$2
    shift 2
    "$client" -vv -p "$PORT" -i "$key" \
        -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 \
        -o StrictHostKeyChecking=no -o "UserKnownHostsFile=$WORK/known_hosts.$RANDOM" \
        "$@" "$TEST_USER@127.0.0.1" 'echo ok' > "$WORK/out" 2> "$WORK/log"
}
# ssh ends its debug lines with a carriage return.
negotiated() { awk -F"kex: $1: " 'NF > 1 { sub(/\r$/, "", $2); print $2; exit }' "$WORK/log"; }
kex_of() { negotiated algorithm; }
hostkey_of() { negotiated 'host key algorithm'; }
expect_login() {
    what=$1
    shift
    if ! login "$@"; then
        tail -n 25 "$WORK/log" >&2
        fail "$what: login failed"
    fi
    grep -Fxq ok "$WORK/out" || fail "$what: no output"
    printf 'ok   %-58s kex=%s hostkey=%s\n' "$what" "$(kex_of)" "$(hostkey_of)"
}
expect_refused() {
    what=$1
    shift
    if login "$@"; then
        fail "$what: login succeeded and should not have"
    fi
    printf 'ok   %-58s refused\n' "$what"
}

HOST_KEY=/etc/ssh-pq/ssh_host_mldsa44_ed25519_key
if [ "$FORMAT" = deb ]; then
    step "Install, then upgrade over a lower version of the same package"
    VERSION=$(dpkg-deb -f "$PACKAGE" Version)
    dpkg-deb -R "$PACKAGE" "$WORK/base"
    sed -i "s/^Version: .*/Version: ${VERSION}~ci0/" "$WORK/base/DEBIAN/control"
    dpkg-deb -b "$WORK/base" "$WORK/base.deb" >/dev/null
    apt-get install -y "$WORK/base.deb" >/dev/null
    before=$(sha256sum "$HOST_KEY")
    apt-get install -y "$PACKAGE" >/dev/null
    [ "$(dpkg-query -W -f='${Version}' openssh-pq)" = "$VERSION" ] || fail "upgrade did not land"
    how="the upgrade"
else
    # An RPM cannot be repacked under a lower version the way a .deb can.
    # Installing it over itself runs its scriptlets as an upgrade does.
    step "Install, then install the same package over itself"
    VERSION=$(rpm -qp --qf '%{VERSION}-%{RELEASE}' "$PACKAGE")
    dnf -y install "$PACKAGE" >/dev/null
    before=$(sha256sum "$HOST_KEY")
    dnf -y reinstall "$PACKAGE" >/dev/null
    [ "$(rpm -q --qf '%{VERSION}-%{RELEASE}' openssh-pq)" = "$VERSION" ] || fail "the reinstall did not land"
    how="the reinstall"
fi
[ "$before" = "$(sha256sum "$HOST_KEY")" ] || fail "the host key changed on $how"
[ "$(stat -c '%a' "$HOST_KEY")" = 600 ] || fail "host key mode"
echo "ok   installed $VERSION, host key kept across $how"

step "What the build offers"
ssh-pq -V 2>&1
ssh-pq -Q kex | grep -Fx mlkem768x25519-sha256
ssh-pq -Q kex | grep -Fx sntrup761x25519-sha512
ssh-pq -Q key | grep -Fx ssh-mldsa44-ed25519
ssh-pq -Q key | grep -Fx ssh-mldsa87-p384
/usr/sbin/sshd-pq -t -f /etc/ssh-pq/sshd_config
# Keywords in lowercase, whichever way this sshd prints them.
/usr/sbin/sshd-pq -T -f /etc/ssh-pq/sshd_config -p "$PORT" |
    awk '{ $1 = tolower($1); print }' > "$WORK/server.conf"
grep -E '^kexalgorithms mlkem768x25519-sha256,' "$WORK/server.conf" ||
    fail "post-quantum key exchange is not the server's first choice"
grep -Fx "hostkey $HOST_KEY" "$WORK/server.conf"
grep -Fx "hostkey /etc/ssh-pq/ssh_host_mldsa87_p384_key" "$WORK/server.conf"
if [ -s /etc/ssh/ssh_host_ed25519_key ]; then
    grep -Fx 'hostkey /etc/ssh/ssh_host_ed25519_key' "$WORK/server.conf" ||
        fail "the machine's existing host key is not offered"
    [ "$(grep -c '^hostkey /etc/ssh/ssh_host_ed25519_key$' "$WORK/server.conf")" -eq 1 ] ||
        fail "a host key is listed twice"
fi
status=$(ssh-pq-switch status)
printf '%s\n' "$status"
if [ -r /etc/ssh/sshd_config ]; then
    case "$status" in
        *'as in /etc/ssh/sshd_config'*) ;;
        *) fail "sshd-pq does not follow /etc/ssh/sshd_config" ;;
    esac
fi
UNIT=/usr/lib/systemd/system/sshd-pq.service
[ -f "$UNIT" ] || UNIT=/lib/systemd/system/sshd-pq.service
[ -f "$UNIT" ] || fail "no systemd unit"
if [ "$SYSTEMD" -eq 1 ]; then
    systemctl is-active --quiet sshd-pq || fail "sshd-pq.service is not running after install"
fi

step "Accounts and keys"
useradd --create-home --shell /bin/sh "$TEST_USER"
HOME_DIR=$(getent passwd "$TEST_USER" | cut -d: -f6)
# A key as an existing user has it: made by the distribution's own tool
# where there is one.
DISTRO_SSH=
if [ -x /usr/bin/ssh ] && [ -x /usr/bin/ssh-keygen ]; then
    DISTRO_SSH=/usr/bin/ssh
    /usr/bin/ssh-keygen -q -t ed25519 -N '' -f "$WORK/id_ed25519"
    echo "distribution client: $(/usr/bin/ssh -V 2>&1)"
else
    ssh-keygen-pq -q -t ed25519 -N '' -f "$WORK/id_ed25519"
fi
ssh-keygen-pq -q -t mldsa44-ed25519 -N '' -f "$WORK/id_mldsa"
ssh-keygen-pq -q -t mldsa87-p384 -N '' -f "$WORK/id_mldsa87"
install -d -o "$TEST_USER" -g "$TEST_USER" -m 0700 "$HOME_DIR/.ssh"
cat "$WORK/id_ed25519.pub" "$WORK/id_mldsa.pub" "$WORK/id_mldsa87.pub" > "$HOME_DIR/.ssh/authorized_keys"
chown "$TEST_USER:$TEST_USER" "$HOME_DIR/.ssh/authorized_keys"
chmod 0600 "$HOME_DIR/.ssh/authorized_keys"
start_daemon
wait_port

step "Default mode: post-quantum where the client can, nobody shut out"
expect_login "new client, ML-DSA key" ssh-pq "$WORK/id_mldsa"
[ "$(kex_of)" = mlkem768x25519-sha256 ] || fail "new client did not get ML-KEM"
expect_login "new client, ML-DSA-87 with P-384 key, and that host key" ssh-pq "$WORK/id_mldsa87" \
    -o HostKeyAlgorithms=ssh-mldsa87-p384
[ "$(hostkey_of)" = ssh-mldsa87-p384 ] || fail "host key algorithm is $(hostkey_of)"
expect_login "new client, existing Ed25519 key" ssh-pq "$WORK/id_ed25519"
[ "$(kex_of)" = mlkem768x25519-sha256 ] || fail "new client did not get ML-KEM"
expect_login "new client told to use a classical key exchange" ssh-pq "$WORK/id_ed25519" \
    -o KexAlgorithms=curve25519-sha256
if [ -n "$DISTRO_SSH" ]; then
    expect_login "distribution client, existing Ed25519 key" "$DISTRO_SSH" "$WORK/id_ed25519"
fi

step "Certificates from an ML-DSA hybrid CA: a person's, and the machine's own"
# The key is in no authorized_keys file, so only the certificate gets it in.
# Red Hat's crypto policy names the signature algorithms a CA may use, for
# the server and for the client, in a list made for an older OpenSSH.
ssh-keygen-pq -q -t mldsa44-ed25519 -N '' -f "$WORK/ca"
ssh-keygen-pq -q -t mldsa44-ed25519 -N '' -f "$WORK/id_cert"
expect_refused "a key no file and no certificate vouches for" ssh-pq "$WORK/id_cert"
ssh-keygen-pq -q -s "$WORK/ca" -I integration-person -n "$TEST_USER" -V +1h "$WORK/id_cert.pub"
# And an ML-DSA key a classical CA vouches for, as a site with an older CA has.
ssh-keygen-pq -q -t ed25519 -N '' -f "$WORK/ca_classical"
ssh-keygen-pq -q -t mldsa44-ed25519 -N '' -f "$WORK/id_cert_classical"
ssh-keygen-pq -q -s "$WORK/ca_classical" -I integration-classical -n "$TEST_USER" -V +1h "$WORK/id_cert_classical.pub"
cp "$HOST_KEY.pub" "$WORK/host.pub"
ssh-keygen-pq -q -s "$WORK/ca" -h -I integration-machine -n 127.0.0.1 -V +1h "$WORK/host.pub"
cat "$WORK/ca.pub" "$WORK/ca_classical.pub" > "$WORK/cas.pub"
# trust_cas on|off: sshd-pq trusts both CAs and shows the machine's certificate, or neither.
trust_cas() {
    if [ "$1" = on ]; then
        install -m 0644 "$WORK/cas.pub" /etc/ssh-pq/integration_ca.pub
        install -m 0644 "$WORK/host-cert.pub" /etc/ssh-pq/integration_host-cert.pub
        printf '%s\n' 'TrustedUserCAKeys /etc/ssh-pq/integration_ca.pub' \
            'HostCertificate /etc/ssh-pq/integration_host-cert.pub' > /etc/ssh-pq/sshd_config.d/50-integration-ca.conf
        /usr/sbin/sshd-pq -t -f /etc/ssh-pq/sshd_config || fail "sshd-pq does not take a CA and a host certificate"
    else
        rm -f /etc/ssh-pq/sshd_config.d/50-integration-ca.conf /etc/ssh-pq/integration_ca.pub \
            /etc/ssh-pq/integration_host-cert.pub
    fi
    [ "$SYSTEMD" -eq 0 ] || systemctl reload sshd-pq
    apply_config
}
trust_cas on
expect_login "new client, certificate from the hybrid CA" ssh-pq "$WORK/id_cert"
grep -q 'Server accepts key: .*-CERT' "$WORK/log" || fail "the login was not by certificate"
expect_login "new client, ML-DSA key with a classical CA's certificate" ssh-pq "$WORK/id_cert_classical"
# The client's side: it takes the machine's certificate on the CA's word,
# with no host key accepted by hand.
echo "@cert-authority [127.0.0.1]:$PORT $(cat "$WORK/ca.pub")" > "$WORK/known_hosts.ca"
if ! ssh-pq -vv -p "$PORT" -i "$WORK/id_cert" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10 \
    -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$WORK/known_hosts.ca" -o GlobalKnownHostsFile=/dev/null \
    "$TEST_USER@127.0.0.1" 'echo ok' > "$WORK/out" 2> "$WORK/log"; then
    tail -n 25 "$WORK/log" >&2
    fail "the client does not take a host certificate from the hybrid CA"
fi
[ "$(hostkey_of)" = ssh-mldsa44-ed25519-cert ] || fail "the machine was not proved by its certificate: $(hostkey_of)"
printf 'ok   %-58s kex=%s hostkey=%s\n' "new client, the machine's certificate on the CA's word" "$(kex_of)" "$(hostkey_of)"
trust_cas off

step "File transfer: sftp and scp, which Ansible, rsync and backups ride on"
# transfer <what> <sftp client> <scp client> <key>: a file goes up and comes
# back through sshd-pq with each tool, and must come back unchanged.
transfer() {
    what=$1 sftp=$2 scp=$3 key=$4
    opts=(-P "$PORT" -i "$key" -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=10
        -o StrictHostKeyChecking=no -o "UserKnownHostsFile=$WORK/known_hosts.$RANDOM")
    head -c 300000 /dev/urandom > "$WORK/payload"
    rm -f "$WORK/back.sftp" "$WORK/back.scp"
    printf 'put %s up.sftp\nget up.sftp %s\n' "$WORK/payload" "$WORK/back.sftp" > "$WORK/batch"
    if ! "$sftp" "${opts[@]}" -b "$WORK/batch" "$TEST_USER@127.0.0.1" > "$WORK/transfer.log" 2>&1; then
        cat "$WORK/transfer.log" >&2
        fail "$what: sftp failed"
    fi
    cmp -s "$WORK/payload" "$WORK/back.sftp" || fail "$what: the file came back changed over sftp"
    if ! { "$scp" "${opts[@]}" "$WORK/payload" "$TEST_USER@127.0.0.1:up.scp" &&
        "$scp" "${opts[@]}" "$TEST_USER@127.0.0.1:up.scp" "$WORK/back.scp"; } > "$WORK/transfer.log" 2>&1; then
        cat "$WORK/transfer.log" >&2
        fail "$what: scp failed"
    fi
    cmp -s "$WORK/payload" "$WORK/back.scp" || fail "$what: the file came back changed over scp"
    printf 'ok   %-58s sftp and scp, both ways, unchanged\n' "$what"
}
transfer "new client, ML-DSA key" sftp-pq scp-pq "$WORK/id_mldsa"
if [ -n "$DISTRO_SSH" ] && [ -x /usr/bin/sftp ] && [ -x /usr/bin/scp ]; then
    transfer "distribution client, existing Ed25519 key" /usr/bin/sftp /usr/bin/scp "$WORK/id_ed25519"
fi

step "strict kex: only post-quantum key exchange"
ssh-pq-switch strict kex
apply_config
expect_login "new client" ssh-pq "$WORK/id_ed25519"
expect_refused "classical key exchange" ssh-pq "$WORK/id_ed25519" -o KexAlgorithms=curve25519-sha256
if [ -n "$DISTRO_SSH" ]; then
    # What the client offers, not what it was built with: Red Hat's crypto
    # policy leaves sntrup761 out of a client that has it.
    distro_kex=$("$DISTRO_SSH" -G 127.0.0.1 2>/dev/null | awk 'tolower($1) == "kexalgorithms" { print $2 }')
    [ -n "$distro_kex" ] || fail "could not read the distribution client's key exchange list"
    if [[ "$distro_kex" == *sntrup761x25519* || "$distro_kex" == *mlkem768x25519-sha256* ]]; then
        expect_login "distribution client (it offers a post-quantum one)" "$DISTRO_SSH" "$WORK/id_ed25519"
        case "$(kex_of)" in mlkem* | sntrup*) ;; *) fail "not a post-quantum key exchange: $(kex_of)" ;; esac
    else
        expect_refused "distribution client without a post-quantum key exchange" "$DISTRO_SSH" "$WORK/id_ed25519"
    fi
fi

step "strict full: ML-DSA hybrid keys only"
if SUDO_USER=$TEST_USER ssh-pq-switch strict full 2>/dev/null; then :; else fail "strict full refused although the user has an ML-DSA key"; fi
apply_config
expect_login "new client, ML-DSA key" ssh-pq "$WORK/id_mldsa"
[ "$(hostkey_of)" = ssh-mldsa44-ed25519 ] || fail "host key algorithm is $(hostkey_of)"
expect_login "new client, ML-DSA-87 with P-384 key" ssh-pq "$WORK/id_mldsa87"
expect_refused "existing Ed25519 key" ssh-pq "$WORK/id_ed25519"
trust_cas on
expect_login "new client, certificate from the hybrid CA" ssh-pq "$WORK/id_cert"
expect_refused "ML-DSA key with a classical CA's certificate" ssh-pq "$WORK/id_cert_classical"
trust_cas off
ssh-pq-switch strict off
apply_config
if SUDO_USER=root ssh-pq-switch strict full 2>/dev/null; then
    fail "strict full accepted for a user without an ML-DSA key"
fi
echo "ok   strict full is refused for a user who has no ML-DSA key"
# OpenSSH 10.5 called the key type ssh-mldsa44-ed25519@openssh.com; a key with
# that name does not log in here, so it must not count.
useradd --create-home --shell /bin/sh "$DRAFT_USER"
DRAFT_HOME=$(getent passwd "$DRAFT_USER" | cut -d: -f6)
install -d -o "$DRAFT_USER" -g "$DRAFT_USER" -m 0700 "$DRAFT_HOME/.ssh"
echo "ssh-mldsa44-ed25519@openssh.com AAAAdraftname made-by-10.5" > "$DRAFT_HOME/.ssh/authorized_keys"
if SUDO_USER=$DRAFT_USER ssh-pq-switch strict full 2>/dev/null; then
    fail "strict full accepted for a user whose only ML-DSA key has the 10.5 name"
fi
echo "ok   strict full is refused when the only ML-DSA key has the name OpenSSH 10.5 gave it"
# The other hybrid, ML-DSA-87 with P-384, logs in under strict full, so it counts.
cat "$WORK/id_mldsa87.pub" > "$DRAFT_HOME/.ssh/authorized_keys"
if SUDO_USER=$DRAFT_USER ssh-pq-switch strict full >/dev/null 2>&1; then :; else
    fail "strict full refused for a user whose ML-DSA key is an ML-DSA-87 with P-384 one"
fi
ssh-pq-switch strict off
apply_config
userdel --remove "$DRAFT_USER" >/dev/null 2>&1
echo "ok   strict full is accepted when the user's ML-DSA key is an ML-DSA-87 with P-384 one"
expect_login "back to default: existing Ed25519 key" ssh-pq "$WORK/id_ed25519"

step "client switch: plain ssh and ssh-keygen become the new ones"
# Asked in a login shell of the test user: that is the PATH a person has. (This
# script may run under sudo, whose PATH on the Red Hat family has no
# /usr/local/bin.)
as_user() { su - "$TEST_USER" -c "$1"; }
ssh-pq-switch client on
# Compared with what the package's own client says, not with a version
# written here: a snapshot of OpenSSH's development tree carries the next one.
[ "$(as_user 'ssh -V' 2>&1)" = "$(ssh-pq -V 2>&1)" ] ||
    fail "ssh is not the new client: $(as_user 'ssh -V' 2>&1), and ssh-pq is $(ssh-pq -V 2>&1)"
[ -z "$DISTRO_SSH" ] || [ "$(as_user 'ssh -V' 2>&1)" != "$("$DISTRO_SSH" -V 2>&1)" ] ||
    fail "ssh is still the distribution's client: $(as_user 'ssh -V' 2>&1)"
as_user 'ssh-keygen -q -t mldsa44-ed25519 -N "" -f plain_name_key && ssh-keygen -l -f plain_name_key.pub'
ssh-pq-switch client off
if [ -n "$DISTRO_SSH" ]; then
    [ "$(as_user 'command -v ssh')" = /usr/bin/ssh ] || fail "ssh did not go back to the distribution's"
fi
echo "ok   client on and off"

if [ -f /opt/openssh-pq/SNAPSHOT ]; then
    step "a snapshot of the development tree stays on the side port"
    commit=$(head -n 1 /opt/openssh-pq/SNAPSHOT)
    [[ "$commit" =~ ^[0-9a-f]{40}$ ]] || fail "/opt/openssh-pq/SNAPSHOT does not hold a commit: $commit"
    ssh-pq-switch status | grep -F "not a release: commit $commit" || fail "status does not name the snapshot"
    if refusal=$(ssh-pq-switch on 2>&1); then
        fail "ssh-pq-switch on went ahead with a snapshot"
    fi
    [[ "$refusal" == *"not a release"* ]] || fail "ssh-pq-switch on failed for another reason: $refusal"
    echo "ok   status names commit $commit and \"on\" is refused"
    # As on a machine where the released package serves port 22.
    cp /var/lib/openssh-pq/state "$WORK/state.saved"
    echo server=main >> /var/lib/openssh-pq/state
    if dpkg -i "$PACKAGE" >"$WORK/preinst.out" 2>&1; then
        fail "the snapshot installed over an sshd-pq that serves the distribution's ports"
    fi
    grep -qF 'ssh-pq-switch off' "$WORK/preinst.out" || fail "the install failed for another reason: $(cat "$WORK/preinst.out")"
    cp "$WORK/state.saved" /var/lib/openssh-pq/state
    dpkg -i "$PACKAGE" >/dev/null 2>&1 || fail "the snapshot does not install again after the state is back"
    echo "ok   the snapshot refuses to replace an sshd-pq that serves the distribution's ports"
    echo "key types this snapshot knows: $(ssh-pq -Q key | paste -sd' ' -)"
fi

printf '\nIntegration test passed.\n'
