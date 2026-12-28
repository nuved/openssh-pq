#!/bin/sh
# handshake.sh: in the build tree, before a package is made: the sshd and the ssh just built complete a handshake with every key exchange and with each ML-DSA hybrid host key.
#
#   debian/handshake.sh <build directory>
#
# Run by debian/rules and the RPM spec as the build's own check. It needs no
# root, no account and no network beyond 127.0.0.1: the login is refused on
# purpose, and a handshake counts as complete when it got as far as that
# refusal. A build whose two ends compute different secrets stops earlier,
# with "incorrect signature"; OpenSSH 10.7p1 built with link-time optimisation
# by GCC 11 on amd64 (Ubuntu 22.04) did exactly that for mlkem768x25519-sha256.
set -eu

BUILD=$(CDPATH='' cd -- "${1:-.}" && pwd)
for program in ssh sshd sshd-session sshd-auth ssh-keygen; do
    [ -x "$BUILD/$program" ] || { echo "handshake.sh: no $program in $BUILD" >&2; exit 1; }
done
WORK=$(mktemp -d)
SSHD_PID=
cleanup() {
    [ -z "$SSHD_PID" ] || kill "$SSHD_PID" 2>/dev/null || true
    rm -rf "$WORK"
}
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

HOST_KEYS="mldsa44-ed25519 mldsa87-p384 ed25519"
for type in $HOST_KEYS; do
    "$BUILD/ssh-keygen" -q -t "$type" -N '' -f "$WORK/host_$type"
done
{
    echo "ListenAddress 127.0.0.1"
    echo "PidFile none"
    echo "UsePAM no"
    echo "SshdSessionPath $BUILD/sshd-session"
    echo "SshdAuthPath $BUILD/sshd-auth"
    echo "AuthorizedKeysFile none"
    echo "PasswordAuthentication no"
    echo "KbdInteractiveAuthentication no"
    # Every handshake here ends in a refused login, from one address.
    echo "PerSourcePenalties no"
    echo "MaxStartups 100"
    # Every key exchange this build has, also those sshd leaves out by default.
    echo "KexAlgorithms $("$BUILD/ssh" -Q kex | paste -sd, -)"
    for type in $HOST_KEYS; do
        echo "HostKey $WORK/host_$type"
    done
} > "$WORK/sshd_config"

# As root (a build in a container), sshd would ask for the package's own
# account and its empty directory, which exist only once the package is
# installed; it runs as "nobody" instead, as any builder's own user would.
# The server's three programs go there as copies, because "nobody" cannot
# reach a build tree under /root, where rpmbuild puts it.
AS_USER=
SERVER=$BUILD
if [ "$(id -u)" -eq 0 ]; then
    command -v runuser >/dev/null 2>&1 ||
        { echo "handshake.sh: as root this needs runuser (util-linux)" >&2; exit 1; }
    SERVER=$WORK/server
    mkdir "$SERVER"
    cp "$BUILD/sshd" "$BUILD/sshd-session" "$BUILD/sshd-auth" "$SERVER/"
    sed -i "s|^SshdSessionPath .*|SshdSessionPath $SERVER/sshd-session|; s|^SshdAuthPath .*|SshdAuthPath $SERVER/sshd-auth|" \
        "$WORK/sshd_config"
    chmod 0755 "$WORK"
    chown -R nobody "$WORK"
    AS_USER="runuser -u nobody --"
fi

# A free port: sshd says so itself by staying up.
PORT=
for try in 1 2 3 4 5 6 7 8; do
    candidate=$((20000 + ($$ * 7 + try * 1009) % 20000))
    # shellcheck disable=SC2086  # AS_USER is a command and its arguments, or empty
    $AS_USER "$SERVER/sshd" -D -e -f "$WORK/sshd_config" -p "$candidate" 2> "$WORK/sshd.log" &
    SSHD_PID=$!
    for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
        if grep -q 'Server listening' "$WORK/sshd.log"; then
            PORT=$candidate
            break 2
        fi
        kill -0 "$SSHD_PID" 2>/dev/null || break
        sleep 0.25
    done
    kill "$SSHD_PID" 2>/dev/null || true
    SSHD_PID=
done
[ -n "$PORT" ] || { cat "$WORK/sshd.log" >&2; echo "handshake.sh: sshd did not start" >&2; exit 1; }

failed=0
# handshake <key exchange> <host key algorithm>
handshake() {
    if "$BUILD/ssh" -F /dev/null -p "$PORT" -o BatchMode=yes -o ConnectTimeout=20 \
        -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        -o PreferredAuthentications=none -o IdentityAgent=none \
        -o "KexAlgorithms=$1" -o "HostKeyAlgorithms=$2" \
        handshake@127.0.0.1 true > "$WORK/client.log" 2>&1; then
        echo "FAIL $1 with $2: a login without a key was accepted"
        failed=1
    elif grep -q 'Permission denied' "$WORK/client.log"; then
        echo "ok   $1 with $2"
    else
        echo "FAIL $1 with $2: $(grep -v '^Warning: Permanently added' "$WORK/client.log" | tail -n 1)"
        failed=1
    fi
}
for kex in $("$BUILD/ssh" -Q kex); do
    handshake "$kex" ssh-ed25519
done
for algorithm in ssh-mldsa44-ed25519 ssh-mldsa87-p384; do
    handshake mlkem768x25519-sha256 "$algorithm"
done
[ "$failed" -eq 0 ] || { echo "handshake.sh: this build must not be packaged" >&2; exit 1; }
