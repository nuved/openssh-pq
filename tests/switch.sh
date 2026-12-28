#!/bin/bash
# switch.sh: prove "ssh-pq-switch on/confirm/off" against the distribution's real sshd under systemd, across two reboots.
#
# Only in a throwaway VM that has openssh-server and openssh-pq installed
# (tools/vm/vm.sh runs it): it stops and starts the machine's sshd, adds an
# account with a password and sudo, and at the end removes openssh-pq.
# Ubuntu, Debian (apt, ssh.service) and the Red Hat family (dnf, sshd.service).
#
#   switch.sh phase1    side by side, a trial that times out, a trial left open
#   (reboot)
#   switch.sh phase2    the reboot ended the trial; switch, confirm, upgrade of openssh-server
#   (reboot)
#   switch.sh phase3    the switch survived the reboot; off; removing the package while switched
set -euo pipefail

[ "$(id -u)" -eq 0 ] || { echo "Run as root in a throwaway VM." >&2; exit 1; }
[ -d /run/systemd/system ] || { echo "This test needs systemd." >&2; exit 1; }
PHASE=${1:-}

TEST_USER=pqtest
PASSWORD='pq-Test-2026!'
DIR=/var/tmp/pq-switch-test
KEY=$DIR/id_ed25519
KNOWN=$DIR/known_hosts
NATIVE_BANNER=$DIR/native_banner
# Seconds a trial lasts in this test; an emulated machine needs more.
TRIAL=${PQ_TEST_TRIAL:-40}
mkdir -p "$DIR"
# The distribution's sshd: ssh.service on Debian and Ubuntu, sshd.service on
# the Red Hat family.
NATIVE=ssh
systemctl cat ssh.service >/dev/null 2>&1 || NATIVE=sshd

step() { printf '\n== %s\n' "$*"; }
fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

# The version string a port greets with, e.g. SSH-2.0-OpenSSH_9.6p1 Ubuntu-3ubuntu13.
banner() {
    local line=
    for _ in $(seq 1 40); do
        # In braces: a redirection on a bare exec would silence this script's
        # own stderr for good.
        if { exec 3<>"/dev/tcp/127.0.0.1/$1"; } 2>/dev/null; then
            IFS= read -r -t 5 line <&3 || true
            exec 3<&- 3>&-
            [ -n "$line" ] && { printf '%s\n' "${line%$'\r'}"; return 0; }
        fi
        sleep 0.5
    done
    echo none
}
expect_banner() {
    local got
    got=$(banner "$1")
    case "$got" in
        *"$2"*) printf 'ok   port %-5s %s\n' "$1" "$got" ;;
        *) fail "port $1 answers \"$got\", expected $2" ;;
    esac
}
native_version() { cat "$NATIVE_BANNER"; }
# What sshd-pq greets with, e.g. OpenSSH_10.7: read from the installed
# program, so a snapshot of the development tree is tested against itself.
PQ_BANNER=$(/usr/sbin/sshd-pq -V 2>&1 | sed -n 's/^\(OpenSSH_[0-9]*\.[0-9]*\).*/\1/p')
[ -n "$PQ_BANNER" ] || fail "sshd-pq does not say which OpenSSH it is"

# The distribution's client, the account's old key, and the host keys
# learned from the distribution's sshd BEFORE any switch, checked strictly:
# a changed host key or a refused key fails the login.
key_login() {
    /usr/bin/ssh -vv -p "$1" -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes \
        -o ConnectTimeout=10 -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$KNOWN" \
        "$TEST_USER@127.0.0.1" "${2:-echo ok}" 2> "$DIR/log"
}
password_login() {
    sshpass -p "$PASSWORD" /usr/bin/ssh -p "$1" -o PubkeyAuthentication=no \
        -o PreferredAuthentications=password,keyboard-interactive -o ConnectTimeout=10 \
        -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$KNOWN" \
        "$TEST_USER@127.0.0.1" 'echo ok' 2> "$DIR/log"
}
expect_logins() {
    local port=$1 what=$2 out
    out=$(key_login "$port") || { tail -n 20 "$DIR/log" >&2; fail "$what: key login on port $port"; }
    [ "$out" = ok ] || fail "$what: key login gave no output"
    printf 'ok   %-46s key login, known host key, kex=%s\n' "$what" \
        "$(awk -F'kex: algorithm: ' 'NF > 1 { sub(/\r$/, "", $2); print $2; exit }' "$DIR/log")"
    out=$(password_login "$port") || { tail -n 20 "$DIR/log" >&2; fail "$what: password login on port $port"; }
    [ "$out" = ok ] || fail "$what: password login gave no output"
    printf 'ok   %-46s password login through PAM\n' "$what"
}
state() { ssh-pq-switch status | sed -n 's/^server: *\([a-z ]*\)\..*/\1/p'; }
# How many times status prints a line matching $1.
status_says() { ssh-pq-switch status | grep -c -- "$1" || true; }
# A reload is a signal: give the server ten seconds to act on it.
until_ok() {
    for _ in $(seq 1 20); do
        "$@" >/dev/null && return 0
        sleep 0.5
    done
    return 1
}
password_refused() { ! password_login "$1"; }
expect_state() {
    [ "$(state)" = "$1" ] || { ssh-pq-switch status; fail "state is \"$(state)\", expected \"$1\""; }
    echo "ok   state: $1"
}
units() {
    for unit in "$NATIVE.socket" "$NATIVE.service"; do
        printf '%s=%s/%s ' "$unit" "$(systemctl is-enabled "$unit" 2>/dev/null || true)" \
            "$(systemctl is-active "$unit" 2>/dev/null || true)"
    done
    echo
}

selinux_enforcing() {
    command -v getenforce >/dev/null 2>&1 && [ "$(getenforce)" = Enforcing ]
}
# Denials in the audit log that name one of the two servers or our tools.
# (ausearch reads its standard input unless told where the logs are.)
selinux_denials() {
    ausearch --input-logs -m avc </dev/null 2>/dev/null |
        grep '^type=AVC' | grep -E 'sshd|ssh-pq|openssh-pq|ssh-keygen' || true
}

# Every file under /etc/ssh with its mode, owner and content hash. The switch
# must leave all of it alone; its one addition, the marker that confirm sets,
# is checked on its own. Left out are the copies dpkg, ucf and rpm put next to
# a configuration file when a package of the distribution is upgraded: phase2
# reinstalls openssh-server, and where the image's sshd_config differs from
# the packaged one (Debian 13 amd64 cloud image) that writes
# sshd_config.ucf-dist. sshd_config itself is still compared.
etc_ssh() {
    find /etc/ssh -type f ! -name sshd_not_to_be_run \
        ! -name '*.ucf-dist' ! -name '*.ucf-old' ! -name '*.ucf-new' \
        ! -name '*.dpkg-dist' ! -name '*.dpkg-old' ! -name '*.dpkg-new' \
        ! -name '*.rpmnew' ! -name '*.rpmsave' ! -name '*.rpmorig' |
        sort | while IFS= read -r file; do
        printf '%s %s\n' "$(stat -c '%a %U:%G' "$file")" "$(sha256sum "$file")"
    done
}
expect_etc_ssh_untouched() {
    if ! etc_ssh | diff "$DIR/etc_ssh_before" - > "$DIR/etc_ssh.diff"; then
        cat "$DIR/etc_ssh.diff" >&2
        fail "/etc/ssh changed ($1)"
    fi
    echo "ok   /etc/ssh is byte for byte as at the start ($1, $(wc -l < "$DIR/etc_ssh_before") files)"
}

case "$PHASE" in
phase1)
    step "Prepare: an account as it would exist already, password logins allowed"
    command -v sshpass >/dev/null || fail "install sshpass first"
    id "$TEST_USER" >/dev/null 2>&1 || useradd --create-home --shell /bin/bash "$TEST_USER"
    echo "$TEST_USER:$PASSWORD" | chpasswd
    echo "$TEST_USER ALL=(ALL) NOPASSWD:ALL" > /etc/sudoers.d/pqtest
    chmod 0440 /etc/sudoers.d/pqtest
    [ -f "$KEY" ] || /usr/bin/ssh-keygen -q -t ed25519 -N '' -f "$KEY"
    install -d -o "$TEST_USER" -g "$TEST_USER" -m 0700 "/home/$TEST_USER/.ssh"
    install -o "$TEST_USER" -g "$TEST_USER" -m 0600 "$KEY.pub" "/home/$TEST_USER/.ssh/authorized_keys"
    # First value wins in sshd_config, so this beats the cloud image's "no".
    echo 'PasswordAuthentication yes' > /etc/ssh/sshd_config.d/00-pqtest.conf
    systemctl reload "$NATIVE.service" 2>/dev/null || systemctl restart "$NATIVE.service"
    ssh-pq-switch refresh
    banner 22 > "$NATIVE_BANNER"
    case "$(native_version)" in *"$PQ_BANNER"*) fail "port 22 is already $PQ_BANNER" ;; esac
    /usr/bin/ssh-keyscan -p 22 127.0.0.1 2>/dev/null | sed 's/^127.0.0.1 /127.0.0.1,[127.0.0.1]:4422 /' > "$KNOWN"
    [ -s "$KNOWN" ] || fail "could not read the distribution sshd's host keys"
    echo "distribution sshd: $(native_version)"
    echo "units before:      $(units)"
    units > "$DIR/units_before"
    etc_ssh > "$DIR/etc_ssh_before"
    [ -s "$DIR/etc_ssh_before" ] || fail "found no files under /etc/ssh"

    step "Side by side"
    expect_state "side by side"
    expect_banner 22 "$(native_version)"
    expect_banner 4422 "$PQ_BANNER"
    expect_logins 22 "distribution sshd, port 22"
    expect_logins 4422 "sshd-pq, port 4422"
    if selinux_enforcing; then
        native_context=$(key_login 22 'id -Z')
        [ -n "$native_context" ] || fail "could not read the SELinux context of a login on port 22"
        [ "$(key_login 4422 'id -Z')" = "$native_context" ] ||
            fail "a login through sshd-pq gets another SELinux context than one through the distribution's sshd"
        echo "ok   SELinux enforcing: a login on port 4422 runs as $native_context, as on port 22"
    fi

    step "A changed setting: status says so, one reload tells both servers"
    [ "$(status_says 'to apply: sudo ssh-pq-switch reload')" = 0 ] ||
        { ssh-pq-switch status; fail "status reports changed settings before any change"; }
    # Sorts before 00-pqtest.conf, and the first value wins.
    echo 'PasswordAuthentication no' > /etc/ssh/sshd_config.d/00-a-pqtest.conf
    [ "$(status_says '00-a-pqtest.conf')" = 1 ] && [ "$(status_says 'to apply: sudo ssh-pq-switch reload')" = 1 ] ||
        { ssh-pq-switch status; fail "status does not name the changed file and the command"; }
    echo "ok   status names the changed file and the command"
    for port in 22 4422; do
        password_login "$port" >/dev/null || fail "port $port dropped passwords before any reload"
    done
    echo "ok   until a reload both servers keep the settings they started with"
    ssh-pq-switch reload
    for port in 22 4422; do
        [ "$(banner "$port")" != none ] || fail "port $port does not answer after reload"
        until_ok password_refused "$port" || fail "port $port still takes a password after reload"
        [ "$(key_login "$port")" = ok ] || { tail -n 20 "$DIR/log" >&2; fail "key login on port $port after reload"; }
    done
    echo "ok   after one reload ports 22 and 4422 refuse a password and take the key"
    [ "$(status_says 'to apply: sudo ssh-pq-switch reload')" = 0 ] ||
        { ssh-pq-switch status; fail "status still reports changed settings after reload"; }
    rm /etc/ssh/sshd_config.d/00-a-pqtest.conf
    [ "$(status_says 'to apply: sudo ssh-pq-switch reload')" = 1 ] ||
        { ssh-pq-switch status; fail "status does not notice a removed settings file"; }
    ssh-pq-switch reload
    for port in 22 4422; do
        until_ok password_login "$port" || fail "port $port takes no password after the setting was taken back"
    done
    expect_logins 22 "distribution sshd, setting taken back"
    expect_logins 4422 "sshd-pq, setting taken back"
    [ "$(status_says 'to apply: sudo ssh-pq-switch reload')" = 0 ] || fail "status reports changed settings after the second reload"
    echo "ok   status is quiet again once both servers read the settings"
    echo 'Bogus yes' > /etc/ssh/sshd_config.d/00-a-pqtest.conf
    if ssh-pq-switch reload 2>"$DIR/reload.err"; then
        fail "reload reported success with a settings file no sshd accepts"
    fi
    grep -q 'nothing was reloaded' "$DIR/reload.err" || { cat "$DIR/reload.err"; fail "reload failed for another reason"; }
    expect_logins 22 "distribution sshd, a broken setting refused"
    expect_logins 4422 "sshd-pq, a broken setting refused"
    rm /etc/ssh/sshd_config.d/00-a-pqtest.conf
    ssh-pq-switch reload
    expect_state "side by side"

    step "on: sshd-pq takes port 22, sessions survive"
    ssh-pq-switch on --timeout "$TRIAL"
    armed=$(date +%s)
    expect_state trial
    expect_banner 22 "$PQ_BANNER"
    expect_logins 22 "sshd-pq on port 22 (trial)"
    [ "$(ssh-pq-switch on 2>&1 || true)" != "" ] || fail "a second on said nothing"
    if ssh-pq-switch confirm 2>"$DIR/confirm.err"; then
        fail "confirm was accepted from a login that came through the old sshd"
    fi
    grep -q 'old sshd' "$DIR/confirm.err" || { cat "$DIR/confirm.err"; fail "confirm failed for another reason"; }
    echo "ok   confirm refused from a session of the old sshd"

    [ $(($(date +%s) - armed)) -lt "$TRIAL" ] || fail "the checks outran the trial; raise PQ_TEST_TRIAL"

    step "Not confirmed: it goes back by itself"
    for _ in $(seq 1 $((TRIAL + 60))); do
        [ "$(state)" = "side by side" ] && break
        sleep 1
    done
    echo "went back $(($(date +%s) - armed))s after the switch (trial: ${TRIAL}s)"
    [ $(($(date +%s) - armed)) -ge "$TRIAL" ] || fail "went back before the trial ended"
    expect_state "side by side"
    expect_banner 22 "$(native_version)"
    expect_banner 4422 "$PQ_BANNER"
    expect_logins 22 "distribution sshd again"
    [ "$(units)" = "$(cat "$DIR/units_before")" ] || fail "units changed: $(units)"
    echo "ok   units as before: $(units)"
    [ "$(status_says 'was not confirmed and went back at')" = 1 ] ||
        { ssh-pq-switch status; fail "status does not say the trial went back unconfirmed"; }
    if ssh-pq-switch confirm 2>"$DIR/confirm.err"; then
        fail "confirm was accepted with no trial running"
    fi
    grep -q 'the trial ran out' "$DIR/confirm.err" || { cat "$DIR/confirm.err"; fail "confirm does not say the trial ran out"; }
    echo "ok   status and confirm both say the trial ran out unconfirmed"

    step "on again, left unconfirmed for the reboot"
    ssh-pq-switch on --timeout 3600
    expect_state trial
    [ "$(status_says 'was not confirmed')" = 0 ] || fail "status still shows the earlier rollback during a new trial"
    expect_banner 22 "$PQ_BANNER"
    echo "phase1 passed; reboot now"
    ;;

phase2)
    step "A reboot ends an unconfirmed trial"
    expect_state "side by side"
    [ "$(status_says 'was not confirmed; a reboot ended it')" = 1 ] ||
        { ssh-pq-switch status; fail "status does not say a reboot ended the trial"; }
    echo "ok   status says a reboot ended the unconfirmed trial"
    expect_banner 22 "$(native_version)"
    expect_banner 4422 "$PQ_BANNER"
    expect_logins 22 "distribution sshd after reboot"

    step "on, then confirm from a login through sshd-pq"
    ssh-pq-switch on --timeout 600
    expect_banner 22 "$PQ_BANNER"
    key_login 22 'sudo ssh-pq-switch confirm' || { tail -n 20 "$DIR/log" >&2; fail "confirm through sshd-pq"; }
    expect_state switched
    [ "$(status_says 'was not confirmed')" = 0 ] || fail "status still mentions an unconfirmed trial after confirm"
    [ -e /etc/ssh/sshd_not_to_be_run ] || fail "confirm left no sshd_not_to_be_run marker"
    timers=$(systemctl list-timers --all)
    [[ "$timers" != *ssh-pq-switch-rollback* ]] || fail "the rollback timer is still armed"
    echo "units now:         $(units)"
    for unit in "$NATIVE.socket" "$NATIVE.service"; do
        [ "$(systemctl is-enabled "$unit" 2>/dev/null || true)" != enabled ] || fail "$unit is still enabled"
    done
    expect_logins 22 "sshd-pq on port 22 (confirmed)"

    step "An upgrade of the distribution's openssh-server leaves the switch alone"
    if command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get install -y --reinstall openssh-server >/dev/null
        dpkg --audit
    else
        dnf -y reinstall openssh-server >/dev/null
    fi
    [ "$(systemctl is-active "$NATIVE.service" || true)" != active ] || fail "the reinstall started the distribution's sshd"
    expect_banner 22 "$PQ_BANNER"
    expect_state switched
    echo "phase2 passed; reboot now"
    ;;

phase3)
    step "The confirmed switch survives a reboot"
    expect_state switched
    expect_etc_ssh_untouched "while sshd-pq serves port 22"
    expect_banner 22 "$PQ_BANNER"
    expect_logins 22 "sshd-pq on port 22 after reboot"
    ssh-pq-switch reload
    until_ok key_login 22 || fail "sshd-pq does not answer after a reload while switched"
    expect_banner 22 "$PQ_BANNER"
    [ "$(systemctl is-active "$NATIVE.service" || true)" != active ] || fail "reload started the distribution's sshd"
    # With the distribution's sshd stopped, sshd-pq must still follow its
    # settings and not drop to its own rules, which take no password.
    expect_logins 22 "sshd-pq after a reload while switched"
    echo "ok   reload while switched: sshd-pq read the settings, the distribution's sshd stays stopped"

    step "strict kex on the main port"
    ssh-pq-switch strict kex
    sleep 1
    if /usr/bin/ssh -p 22 -i "$KEY" -o IdentitiesOnly=yes -o BatchMode=yes -o KexAlgorithms=curve25519-sha256 \
        -o StrictHostKeyChecking=yes -o "UserKnownHostsFile=$KNOWN" "$TEST_USER@127.0.0.1" true 2>/dev/null; then
        fail "a classical key exchange was accepted in strict mode"
    fi
    echo "ok   classical key exchange refused"
    ssh-pq-switch strict off
    sleep 1

    step "A configuration that sshd-pq rejects: systemd hands port 22 back"
    echo 'NoSuchKeyword yes' > /etc/ssh-pq/sshd_config.d/zz-broken.conf
    systemctl restart sshd-pq 2>/dev/null || true
    for _ in $(seq 1 120); do
        [ "$(state)" = "side by side" ] && break
        sleep 1
    done
    expect_state "side by side"
    expect_banner 22 "$(native_version)"
    expect_logins 22 "distribution sshd after the fallback"
    rm -f /etc/ssh-pq/sshd_config.d/zz-broken.conf
    systemctl reset-failed sshd-pq
    systemctl restart sshd-pq
    expect_banner 4422 "$PQ_BANNER"

    step "off: the distribution's sshd is back"
    ssh-pq-switch on --timeout 600
    ssh-pq-switch confirm --force
    expect_banner 22 "$PQ_BANNER"
    ssh-pq-switch off
    expect_state "side by side"
    expect_banner 22 "$(native_version)"
    expect_banner 4422 "$PQ_BANNER"
    expect_logins 22 "distribution sshd, port 22"
    [ "$(units)" = "$(cat "$DIR/units_before")" ] || fail "units differ from the start: $(units)"
    echo "ok   units as at the start: $(units)"
    [ ! -e /etc/ssh/sshd_not_to_be_run ] || fail "off left the sshd_not_to_be_run marker behind"
    expect_etc_ssh_untouched "after trial, rollbacks, confirm, reboots, fallback and off"

    step "Removing the package while switched hands port 22 back first"
    ssh-pq-switch on --timeout 600
    ssh-pq-switch confirm --force
    expect_banner 22 "$PQ_BANNER"
    if command -v apt-get >/dev/null 2>&1; then
        DEBIAN_FRONTEND=noninteractive apt-get remove -y openssh-pq >/dev/null
    else
        dnf -y remove openssh-pq >/dev/null
    fi
    expect_banner 22 "$(native_version)"
    expect_logins 22 "distribution sshd after removal"
    [ "$(units)" = "$(cat "$DIR/units_before")" ] || fail "units differ from the start: $(units)"
    [ ! -e /usr/local/bin/ssh ] || fail "/usr/local/bin/ssh was left behind"
    [ ! -e /etc/ssh/sshd_not_to_be_run ] || fail "removal left the sshd_not_to_be_run marker behind"
    expect_etc_ssh_untouched "after removing the package"
    if selinux_enforcing; then
        denials=$(selinux_denials)
        [ -z "$denials" ] || { printf '%s\n' "$denials" >&2; fail "SELinux denied something to an sshd or to our tools"; }
        echo "ok   SELinux enforcing through all three phases: no denial names an sshd or our tools"
        rules=$(semanage port -l | grep -E '^ssh_port_t .*[ ,]4422(,|$)' || true)
        rules=$rules$(semanage fcontext -l -C | grep -E 'openssh-pq|ssh-pq' || true)
        [ -z "$rules" ] || { printf '%s\n' "$rules" >&2; fail "removal left SELinux rules behind"; }
        echo "ok   removing the package removed its SELinux rules"
    fi

    rm -f /etc/ssh/sshd_config.d/00-pqtest.conf /etc/sudoers.d/pqtest
    echo "phase3 passed"
    ;;
*)
    echo "Usage: $0 phase1|phase2|phase3" >&2
    exit 2
    ;;
esac
