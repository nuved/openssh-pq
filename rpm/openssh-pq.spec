# openssh-pq.spec: OpenSSH under /opt/openssh-pq beside the distribution's own, for the Red Hat family (Rocky Linux, AlmaLinux, RHEL 9 and 10). Built by scripts/build-rpm.sh, which puts pq_version and pq_release in front and the changelog behind, so the source package it writes stands on its own.
%global pq_prefix /opt/openssh-pq
%global pq_etc /etc/ssh-pq
%global pq_commands scp sftp ssh ssh-add ssh-agent ssh-keygen ssh-keyscan
# No link-time optimisation, as in debian/rules: with it, GCC 11 on amd64
# (Ubuntu 22.04) built an sshd from OpenSSH 10.7p1 that fails every
# mlkem768x25519-sha256 key exchange. The Red Hat builds passed with it; the
# cause is not known well enough to rely on that.
%global _lto_cflags %{nil}

Name:           openssh-pq
Version:        %{?pq_version}%{!?pq_version:0}
Release:        %{?pq_release}%{!?pq_release:0}%{?dist}
Summary:        Current OpenSSH with post-quantum algorithms, beside the system one
License:        SSH-OpenSSH AND BSD-2-Clause AND BSD-3-Clause AND ISC AND MIT
URL:            https://github.com/nuved/openssh-pq
# The upstream tarball, untouched; scripts/fetch.sh checks its pinned
# SHA-256 and the OpenSSH release key's signature before a build starts.
Source0:        https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-%{version}.tar.gz
Source1:        https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-%{version}.tar.gz.asc
Source10:       ssh-pq-switch
Source11:       ssh-pq-switch.8
Source12:       sshd_config
Source13:       ssh_config
Source14:       sshd-pq.pam
Source15:       sshd-pq.service
Source16:       ssh-pq-switch-fallback.service
Source17:       sshd-not-to-be-run.conf
Source18:       handshake.sh

BuildRequires:  gcc
BuildRequires:  make
BuildRequires:  openssl-devel
BuildRequires:  pam-devel
BuildRequires:  zlib-devel
BuildRequires:  libedit-devel
BuildRequires:  libfido2-devel
BuildRequires:  libselinux-devel
BuildRequires:  krb5-devel
BuildRequires:  audit-libs-devel
BuildRequires:  systemd-rpm-macros
# runuser, for the handshake check where the build itself runs as root.
BuildRequires:  util-linux

Requires:       pam
# What ssh-pq-switch calls; a minimal container image lacks some of them.
Requires:       coreutils
Requires:       findutils
Requires:       gawk
Requires:       grep
Requires:       procps-ng
Requires:       sed
Requires(pre):  shadow-utils
# semanage and restorecon: the server's SELinux labels and its side port.
Requires(post): policycoreutils
Requires(post): policycoreutils-python-utils
Requires(postun): policycoreutils-python-utils
%{?systemd_requires}

%description
OpenSSH %{version} installed under %{pq_prefix}, so that a release whose own
OpenSSH is older gets ML-KEM-768 with X25519 key exchange and ML-DSA-44 with
Ed25519 keys without replacing the distribution's openssh packages.

The server runs as sshd-pq.service on TCP port 4422, follows the access
rules of /etc/ssh/sshd_config and presents the machine's existing host keys
as well as a new hybrid one. The commands carry a -pq suffix: ssh-pq,
ssh-keygen-pq, scp-pq, sftp-pq and so on.

ssh-pq-switch moves sshd-pq onto the distribution's ports and back, undoing
the move by itself when it is not confirmed, and can put the client tools
first in PATH.

%prep
%setup -q -n openssh-%{version}

%build
%set_build_flags
# The search paths are those the distribution's sshd gives a session, read
# from a login on Rocky Linux 9.9, so a command run over sshd-pq finds what
# it found before. The man pages are installed as they are written (mdoc):
# left to itself, configure picks preformatted ones where the build machine
# has no nroff, as a minimal container has not.
./configure \
    --prefix=%{pq_prefix} \
    --sysconfdir=%{pq_etc} \
    --with-pid-dir=/run \
    --with-privsep-path=/var/lib/sshd-pq/empty \
    --with-privsep-user=sshd-pq \
    --with-pam \
    --with-pam-service=sshd-pq \
    --with-selinux \
    --with-kerberos5 \
    --with-audit=linux \
    --with-security-key-builtin \
    --with-libedit \
    --with-xauth=/usr/bin/xauth \
    --with-mantype=doc \
    --with-default-path=/usr/local/bin:/usr/bin:/usr/local/sbin:/usr/sbin \
    --with-superuser-path=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin \
    --disable-strip
%make_build

%check
# The build must have the algorithms this package exists for, and its sshd
# and ssh must complete a handshake with each of them: a compiler can break
# that and still hand over a build.
./ssh -Q kex | grep -Fx 'mlkem768x25519-sha256'
./ssh -Q kex | grep -Fx 'sntrup761x25519-sha512'
./ssh -Q key | grep -Fx 'ssh-mldsa44-ed25519'
./ssh -Q key | grep -Fx 'ssh-mldsa87-p384'
sh %{SOURCE18} .
sh -n %{SOURCE10}

%install
make install-nokeys DESTDIR=%{buildroot}
# Upstream's sample files give way to ours.
rm -f %{buildroot}%{pq_etc}/sshd_config %{buildroot}%{pq_etc}/ssh_config
install -D -m 644 %{SOURCE12} %{buildroot}%{pq_etc}/sshd_config
install -D -m 644 %{SOURCE13} %{buildroot}%{pq_etc}/ssh_config
install -d -m 755 %{buildroot}%{pq_etc}/sshd_config.d \
    %{buildroot}%{pq_etc}/ssh_config.d %{buildroot}%{pq_etc}/generated
install -D -m 644 %{SOURCE14} %{buildroot}/etc/pam.d/sshd-pq
install -d %{buildroot}%{_bindir} %{buildroot}%{_sbindir} \
    %{buildroot}%{_mandir}/man1 %{buildroot}%{_mandir}/man8
for command in %{pq_commands}; do
    ln -s %{pq_prefix}/bin/$command %{buildroot}%{_bindir}/$command-pq
    install -m 644 %{buildroot}%{pq_prefix}/share/man/man1/$command.1 \
        %{buildroot}%{_mandir}/man1/$command-pq.1
done
ln -s %{pq_prefix}/sbin/sshd %{buildroot}%{_sbindir}/sshd-pq
install -m 755 %{SOURCE10} %{buildroot}%{_sbindir}/ssh-pq-switch
install -m 644 %{buildroot}%{pq_prefix}/share/man/man8/sshd.8 \
    %{buildroot}%{_mandir}/man8/sshd-pq.8
install -m 644 %{SOURCE11} %{buildroot}%{_mandir}/man8/ssh-pq-switch.8
install -D -m 644 %{SOURCE15} %{buildroot}%{_unitdir}/sshd-pq.service
install -D -m 644 %{SOURCE16} %{buildroot}%{_unitdir}/ssh-pq-switch-fallback.service
# Debian's sshd units stay down while /etc/ssh/sshd_not_to_be_run exists, and
# "ssh-pq-switch confirm" relies on that. Red Hat's units get the condition here.
install -D -m 644 %{SOURCE17} %{buildroot}%{_unitdir}/sshd.service.d/50-openssh-pq.conf
install -D -m 644 %{SOURCE17} %{buildroot}%{_unitdir}/sshd.socket.d/50-openssh-pq.conf
install -d -m 755 %{buildroot}/var/lib/sshd-pq/empty %{buildroot}/var/lib/openssh-pq

%pre
getent group sshd-pq >/dev/null || groupadd -r sshd-pq
getent passwd sshd-pq >/dev/null ||
    useradd -r -g sshd-pq -M -d /var/lib/sshd-pq/empty -s /sbin/nologin \
        -c "sshd-pq privilege separation" sshd-pq
exit 0

%post
# SELinux: the server binary gets the type of the distribution's sshd, the
# host keys the type of its keys, and the side port joins the SSH ports.
# Without these a login ends in "/bin/bash: Permission denied".
if command -v semanage >/dev/null 2>&1; then
    semanage fcontext -a -t sshd_exec_t '%{pq_prefix}/sbin/sshd' 2>/dev/null ||
        semanage fcontext -m -t sshd_exec_t '%{pq_prefix}/sbin/sshd' 2>/dev/null || :
    semanage fcontext -a -t sshd_key_t '%{pq_etc}/ssh_host.*_key' 2>/dev/null ||
        semanage fcontext -m -t sshd_key_t '%{pq_etc}/ssh_host.*_key' 2>/dev/null || :
    semanage port -a -t ssh_port_t -p tcp 4422 2>/dev/null || :
fi
# Host keys, and the link to the distribution's sshd rules.
%{_sbindir}/ssh-pq-switch refresh ||
    echo "openssh-pq: \"ssh-pq-switch refresh\" failed; sshd-pq will not start until it passes" >&2
if command -v restorecon >/dev/null 2>&1; then
    restorecon -R %{pq_prefix} %{pq_etc} /var/lib/sshd-pq /var/lib/openssh-pq 2>/dev/null || :
fi
systemctl daemon-reload >/dev/null 2>&1 || :
if [ "$1" -eq 1 ]; then
    # Like the Debian package: the side server answers once the package is in.
    systemctl enable --now sshd-pq.service >/dev/null 2>&1 || :
else
    systemctl try-restart sshd-pq.service >/dev/null 2>&1 || :
fi

%preun
if [ "$1" -eq 0 ]; then
    # Never leave a machine without an sshd: hand the ports back to the
    # distribution's server before this one goes away.
    if [ -d /run/systemd/system ]; then
        %{_sbindir}/ssh-pq-switch off || :
    fi
    %{_sbindir}/ssh-pq-switch client off || :
    systemctl disable --now sshd-pq.service >/dev/null 2>&1 || :
fi

%postun
if [ "$1" -eq 0 ]; then
    # Should "ssh-pq-switch off" have been skipped, the marker that keeps the
    # distribution's sshd from starting must not outlive the package.
    if grep -qs 'ssh-pq-switch' /etc/ssh/sshd_not_to_be_run; then
        rm -f /etc/ssh/sshd_not_to_be_run
    fi
    # What ssh-pq-switch wrote. The hybrid host key stays, so a later
    # install is the same host to its clients.
    rm -rf %{pq_etc}/generated /var/lib/openssh-pq /run/sshd-pq
    rm -f %{pq_etc}/sshd-pq.env /run/sshd-pq.pid
    if command -v semanage >/dev/null 2>&1; then
        semanage fcontext -d '%{pq_prefix}/sbin/sshd' 2>/dev/null || :
        semanage fcontext -d '%{pq_etc}/ssh_host.*_key' 2>/dev/null || :
        semanage port -d -t ssh_port_t -p tcp 4422 2>/dev/null || :
    fi
fi
systemctl daemon-reload >/dev/null 2>&1 || :

%files
%license LICENCE
%{pq_prefix}
%dir %{pq_etc}
%dir %{pq_etc}/sshd_config.d
%dir %{pq_etc}/ssh_config.d
%dir %{pq_etc}/generated
%config(noreplace) %{pq_etc}/sshd_config
%config(noreplace) %{pq_etc}/ssh_config
%config(noreplace) %{pq_etc}/moduli
%config(noreplace) /etc/pam.d/sshd-pq
%{_bindir}/*-pq
%{_sbindir}/sshd-pq
%{_sbindir}/ssh-pq-switch
%{_mandir}/man1/*-pq.1*
%{_mandir}/man8/sshd-pq.8*
%{_mandir}/man8/ssh-pq-switch.8*
%{_unitdir}/sshd-pq.service
%{_unitdir}/ssh-pq-switch-fallback.service
%{_unitdir}/sshd.service.d/50-openssh-pq.conf
%{_unitdir}/sshd.socket.d/50-openssh-pq.conf
%dir /var/lib/sshd-pq
%dir /var/lib/sshd-pq/empty
%dir /var/lib/openssh-pq
