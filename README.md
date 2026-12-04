# openssh-pq

[![build](https://github.com/nuved/openssh-pq/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/nuved/openssh-pq/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/nuved/openssh-pq)](https://github.com/nuved/openssh-pq/releases/latest)
[![licence](https://img.shields.io/github/license/nuved/openssh-pq)](LICENSE)

OpenSSH 10.6p2 for Ubuntu 22.04, 24.04, 26.04 and 26.10, Debian 12 and 13, and Rocky Linux and AlmaLinux 9 and 10, installed next to the release's own OpenSSH, with one command to switch a server over to it and back.

The releases ship older OpenSSH versions and keep them for their whole life. This package gives all of them the same current one, with ML-KEM key exchange and ML-DSA keys, and leaves the system's `openssh-server` and `openssh-client` packages alone.

<img src="docs/img/side-by-side.svg" alt="After install the distribution's sshd keeps port 22 and sshd-pq answers on port 4422 with the same logins; after ssh-pq-switch on and confirm, sshd-pq serves port 22 and the distribution's sshd is stopped but still installed" width="880">

What the releases have on their own, measured in fresh cloud images in December 2026:

| Release | Its OpenSSH | ML-KEM key exchange | sntrup761 key exchange | `ssh-keygen -t mldsa44-ed25519` |
| --- | --- | --- | --- | --- |
| Ubuntu 22.04 | 8.9p1 | no | there, but the client prefers curve25519 | unknown key type |
| Ubuntu 24.04 | 9.6p1 | no | yes, preferred | unknown key type |
| Ubuntu 26.04 | 10.2p1 | yes, preferred | yes | unknown key type |
| Ubuntu 26.10 | 10.5p1 | yes, preferred | yes | makes a key named `ssh-mldsa44-ed25519@openssh.com`, which 10.6 refuses |
| Debian 12 | 9.2p1 | no | yes, preferred | unknown key type |
| Debian 13 | 10.0p2 | yes, preferred | yes | unknown key type |
| Rocky Linux 9 | 9.9p1 | built in, but the crypto policy leaves it out | built in, but the crypto policy leaves it out | unknown key type |
| Rocky Linux 10 | 9.9p1 | yes, preferred | built in, but the crypto policy leaves it out | unknown key type |
| any of them with openssh-pq | 10.6p2 | yes, preferred | yes | works |

## Install

One command, on any of the releases above, amd64 or arm64:

```bash
curl -fsSL https://raw.githubusercontent.com/nuved/openssh-pq/main/deploy/install.sh | sudo sh
```

On Ubuntu it installs from the PPA and on Rocky Linux, AlmaLinux and RHEL from the COPR repository, where that repository already has the current version. Otherwise it downloads the package from the GitHub release and installs it only if it matches the `SHA256SUMS` signed by the packaging key. The same ways by hand:

Ubuntu 22.04, 24.04, 26.04 and 26.10, amd64 and arm64, from the PPA, which also brings later versions through `apt upgrade`:

```bash
sudo add-apt-repository ppa:novid/openssh-pq
sudo apt install openssh-pq
```

Rocky Linux and AlmaLinux 9 and 10, x86_64 and aarch64, from the [COPR repository](https://copr.fedorainfracloud.org/coprs/nuved/openssh-pq/), which also brings later versions through `dnf upgrade`:

```bash
sudo dnf install dnf-plugins-core
sudo dnf copr enable nuved/openssh-pq
sudo dnf install openssh-pq
```

Any Ubuntu or Debian release above, from the [releases page](https://github.com/nuved/openssh-pq/releases). Launchpad builds for Ubuntu only, so this is the way for Debian 12 and 13. Take the `.deb` for your release and architecture and check it against the signed `SHA256SUMS`:

```bash
base=https://github.com/nuved/openssh-pq/releases/download/v10.6p2-5
deb=openssh-pq_10.6p2-5.ubuntu24.04.1_amd64.deb    # or ubuntu22.04, ubuntu26.04, ubuntu26.10, deb12, deb13; amd64 or arm64
curl -fLO "$base/$deb" -O "$base/SHA256SUMS" -O "$base/SHA256SUMS.asc"
gpg --keyserver keyserver.ubuntu.com --recv-keys 0ABD115F2E14E02A3C92AC956FC392034035C167
gpg --verify SHA256SUMS.asc SHA256SUMS && sha256sum --ignore-missing -c SHA256SUMS
sudo apt install "./$deb"
```

Rocky Linux and AlmaLinux 9 and 10 (RHEL 9 and 10 take the same packages; that hasn't been tried), from the same releases page. Take the `.rpm` for your release and architecture:

```bash
base=https://github.com/nuved/openssh-pq/releases/download/v10.6p2-5
rpm=openssh-pq-10.6p2-5.el9.x86_64.rpm    # or el10; x86_64 or aarch64
curl -fLO "$base/$rpm" -O "$base/SHA256SUMS" -O "$base/SHA256SUMS.asc"
gpg --keyserver keyserver.ubuntu.com --recv-keys 0ABD115F2E14E02A3C92AC956FC392034035C167
gpg --verify SHA256SUMS.asc SHA256SUMS && sha256sum --ignore-missing -c SHA256SUMS
sudo dnf install "./$rpm"
```

SELinux stays enforcing: the package gives its sshd, its host keys and port 4422 the types the distribution's sshd has, so a login through `sshd-pq` runs in the same context as one on port 22. No firewall is touched. Where firewalld runs, open the port yourself: `sudo firewall-cmd --permanent --add-port=4422/tcp && sudo firewall-cmd --reload`.

Nothing changes on port 22. A second server, `sshd-pq`, starts on port 4422 with the same logins as your normal one: it reads `/etc/ssh/sshd_config`, uses the same PAM rules and `authorized_keys`, and presents the host keys the machine is already known by, plus a new ML-DSA one. Try it from another machine:

```bash
ssh -p 4422 you@server
```

`ssh-pq-switch status` shows what serves which port.

## See it work

On the server, the release's own tool can't make the new key type and the new one can:

```bash
ssh-keygen -t mldsa44-ed25519 -N '' -f /tmp/stock-key      # unknown key type mldsa44-ed25519
ssh-keygen-pq -t mldsa44-ed25519 -N '' -f /tmp/pq-key      # works
sudo ssh-pq-switch status
```

From your own machine, log in through port 4422 and look at what was negotiated:

```bash
ssh -v -p 4422 <user>@<server> true 2>&1 | grep -E 'remote software version|kex: algorithm'
```

With a client from OpenSSH 10.0 on, that prints `OpenSSH_10.6` and `mlkem768x25519-sha256`. An OpenSSH 9.x client prints `sntrup761x25519-sha512`, which is post-quantum too.

On a real server, 3 December 2026: a new Hetzner Cloud machine with Ubuntu 26.04 (amd64) took the one-command install, and `ssh-pq-switch status` reported `sshd-pq.service is active` beside the distribution's sshd. After `ssh-pq-switch on`, port 22 answered `SSH-2.0-OpenSSH_10.6` from outside where it had said `OpenSSH_10.2p1 Ubuntu`; the trial wasn't confirmed, and after its 300 seconds port 22 was the distribution's again with `sshd-pq` back on 4422.

## Switch the server over

```bash
sudo ssh-pq-switch on
```

`sshd-pq` takes port 22 (or whatever ports `/etc/ssh/sshd_config` names) and the release's sshd is stopped. Your current session stays connected. Now open a second terminal, log in the way you always do, and in that new login run:

```bash
sudo ssh-pq-switch confirm
```

If you don't, because the login failed or you got cut off, a systemd timer puts everything back after five minutes. A reboot puts it back too. After `confirm`, if `sshd-pq` ever fails to start (a bad line in a config file, say), systemd runs `ssh-pq-switch off` by itself and the release's sshd takes the ports again. `confirm` is refused from a session that came in through the old server, since that session proves nothing about the new one.

The new login has to be a new connection from your own machine: a new terminal window there, then `ssh` to the server again. A second shell inside the session you already had doesn't count, and `confirm` says so:

```
ssh-pq-switch: this login came in through the old sshd, so it proves nothing about the new one. Log in again in a new terminal and confirm there (or pass --force).
```

Five minutes too short? `sudo ssh-pq-switch on --timeout 900` gives fifteen.

Going back is one command at any time, and removing the package does it for you first:

```bash
sudo ssh-pq-switch off
```

Clients notice nothing except better cryptography: same port, same host keys, same passwords and keys. Which key exchange a client ends up with is the client's choice among what both sides have. Measured against `sshd-pq`: the stock clients of Ubuntu 26.04 and Debian 13 negotiate ML-KEM, those of Ubuntu 24.04 and Debian 12 sntrup761, and the one of Ubuntu 22.04 classical curve25519, because that's what it asks for first. Rocky Linux 10's negotiates ML-KEM; Rocky Linux 9's gets curve25519, because its crypto policy offers nothing post-quantum.

## Post-quantum keys

```bash
ssh-keygen-pq -t mldsa44-ed25519
```

Every tool is there with a `-pq` suffix: `ssh-pq`, `scp-pq`, `sftp-pq`, `ssh-keygen-pq`, `ssh-keyscan-pq`, `ssh-add-pq`, `ssh-agent-pq`. To have the plain names run the new versions:

```bash
sudo ssh-pq-switch client on     # ssh, scp, sftp, ssh-keygen ... are now 10.6
ssh-keygen -t mldsa44-ed25519
sudo ssh-pq-switch client off    # the release's tools again
```

This only adds links in `/usr/local/bin`, which comes before `/usr/bin` in a normal PATH. The release's binaries in `/usr/bin` stay where they are, so anything that calls `/usr/bin/ssh` by its full path keeps the old client.

## Your own machine: keys, and a Mac

The key you log in with today keeps working, before and after the switch and under `strict kex`: `sshd-pq` reads the same `authorized_keys`. Adding one is the usual command, from your machine:

```bash
ssh-copy-id -i ~/.ssh/id_ed25519.pub <user>@<server>
```

An ML-DSA key needs a 10.6 client on the machine you log in from. OpenSSH 10.5 has the key type too, under an earlier name, and 10.6 doesn't know that name:

| Made by | First word of the `.pub` file | `sshd-pq` accepts it |
|---|---|---|
| OpenSSH 10.6 | `ssh-mldsa44-ed25519` | yes |
| OpenSSH 10.5 (what macOS ships at the time of writing) | `ssh-mldsa44-ed25519@openssh.com` | no |

So on a Mac, `ssh-keygen -t mldsa44-ed25519` with Apple's ssh makes a key this server refuses. Homebrew has 10.6p2, and it sits next to Apple's the way `openssh-pq` sits next to the distribution's:

```bash
brew install openssh
/opt/homebrew/bin/ssh-keygen -t mldsa44-ed25519 -f ~/.ssh/id_mldsa44_ed25519_pq
ssh-copy-id -i ~/.ssh/id_mldsa44_ed25519_pq.pub <user>@<server>     # Apple's script; Homebrew ships none
/opt/homebrew/bin/ssh -i ~/.ssh/id_mldsa44_ed25519_pq <user>@<server>
```

Apple's stays at `/usr/bin/ssh`. Homebrew's `bin` usually comes first in PATH, so after the install a plain `ssh` is the Homebrew one; `ssh -V` says which you have, and `brew uninstall openssh` takes it away again. Homebrew's build has no Keychain support (`UseKeychain` in `~/.ssh/config` is Apple's), and the `ssh-agent` macOS starts is Apple's 10.5, so name the ML-DSA key with `-i` or `IdentityFile`.

Checked on 3 December 2026: Homebrew's 10.6p2 bottle makes keys named `ssh-mldsa44-ed25519`, and the 10.6 source has no other name for the type. A login from a Mac with a key made by Homebrew's 10.6p2 got in to `sshd-pq` on the Hetzner server the same day, with no password.

## Refuse everything that is not post-quantum

By default `sshd-pq` prefers post-quantum key exchange and still accepts classical clients, so nobody is shut out. Two stricter settings:

```bash
sudo ssh-pq-switch strict kex    # only mlkem768x25519-sha256 and sntrup761x25519-sha512
sudo ssh-pq-switch strict full   # that, and only ML-DSA hybrid host and user keys, and certificates only from an ML-DSA CA
sudo ssh-pq-switch strict off
```

`strict kex` still lets in the stock clients of the six Ubuntu and Debian releases; the one of Ubuntu 22.04 (OpenSSH 8.9) then uses sntrup761. So is the stock client of Rocky Linux 10, with ML-KEM. The one of Rocky Linux 9 is refused: its crypto policy offers no post-quantum key exchange, although the client has two built in. `strict full` needs a 10.6 client and an ML-DSA key in `authorized_keys`; it is refused while the user running it has none there. A 10.5 client doesn't count: it has the key type under an earlier name (`ssh-mldsa44-ed25519@openssh.com`, which is what macOS ships at the time of writing), and 10.6 doesn't accept keys of that name.

## What is at risk, and what this changes

Two different things in SSH depend on mathematics a large quantum computer would break.

The key exchange protects the session's contents. Someone who records your traffic today can decrypt it once such a computer exists, so this is the part worth fixing now. A hybrid key exchange (ML-KEM-768 or sntrup761, each combined with X25519) fixes it. An attacker has to break both halves: it stays as strong as X25519 if the newer half turns out to have a flaw, and as strong as the newer half if X25519 does.

Host and user keys prove identity while you connect. The usual reasoning was that forging them needs the quantum computer to exist at that moment, so there was more time. In the first days of December 2026 that got shorter: an NSA advisory told operators to "immediately accelerate the transition to post-quantum cryptography", and its list of algorithms to find and replace names EdDSA, which covers Ed25519. Filippo Valsorda [reads it](https://words.filippo.io/nsa-advisory/) as a sign that 256-bit curves "are likely broken or significantly weaker than we thought". That is his inference, not something the advisory says, and a joint government statement says the advances "do not present an immediate and widespread threat". His advice for SSH is to update OpenSSH to 10.6 and rotate to `ssh-mldsa44-ed25519` keys (ML-DSA-44 combined with Ed25519).

No release this package serves ships 10.6, so that advice is what it is for: `ssh-keygen-pq -t mldsa44-ed25519` for the keys, then `ssh-pq-switch strict full` once every account that must get in has one.

ML-KEM and ML-DSA are the NIST standards FIPS 203 and FIPS 204.

## What it puts on your system

| Path | What |
| --- | --- |
| `/opt/openssh-pq/` | the OpenSSH 10.6p2 build |
| `/usr/bin/*-pq`, `/usr/sbin/sshd-pq`, `/usr/sbin/ssh-pq-switch` | commands |
| `/etc/ssh-pq/sshd_config`, `ssh_config` | configuration; your own server settings go in `/etc/ssh-pq/sshd_config.d/*.conf` and win over everything else |
| `/etc/ssh-pq/generated/` | written by `ssh-pq-switch`: host key list, strict mode, the Include of `/etc/ssh/sshd_config`; on the Red Hat family also copies of the settings files without what OpenSSH 10.6 can't read (see [Limits](#limits)) |
| `/etc/ssh-pq/ssh_host_mldsa44_ed25519_key` | the new host key |
| `sshd-pq.service` | the server; `journalctl -u sshd-pq` |
| Red Hat family only: three SELinux rules and two unit drop-ins | `sshd_exec_t` for `/opt/openssh-pq/sbin/sshd`, `sshd_key_t` for the host keys in `/etc/ssh-pq`, `ssh_port_t` for TCP 4422 (`semanage fcontext -l -C`, `semanage port -l -C`); `sshd.service.d/50-openssh-pq.conf` and the same for `sshd.socket`, which make Red Hat's units honour `/etc/ssh/sshd_not_to_be_run` as Debian's do. Removing the package removes all five |

It never edits a file in `/etc/ssh`. `ssh-pq-switch on` stops `ssh.service` and `ssh.socket` (`sshd.service` and `sshd.socket` on the Red Hat family). `confirm` disables them and adds the empty marker `/etc/ssh/sshd_not_to_be_run`, the distribution's own off switch for its sshd; without it, cloud-init on Ubuntu 26.04 starts `ssh.service` at boot even though it's disabled. `off` removes the marker and restores the units as they were.

After changing `/etc/ssh/sshd_config` or a file in `/etc/ssh/sshd_config.d`, or after `update-crypto-policies` on the Red Hat family, run `sudo ssh-pq-switch reload`: both servers read the settings again, each checked first. Until then nothing has changed for logins, and `ssh-pq-switch status` says so, naming the file and the command. It also says when the last `on` went back unconfirmed. The side port and the length of the trial can be set in `/etc/ssh-pq/switch.conf` (`SIDE_PORT=4422`, `TRIAL_SECONDS=300`).

## Limits

- No Kerberos in the Debian and Ubuntu packages: that build has no GSSAPI, and `ssh-pq-switch on` refuses to switch a server that has `GSSAPIAuthentication yes`. The RPM is built with Kerberos, as Red Hat's sshd is, but no Kerberos login has been tested, and Red Hat's GSSAPI key exchange is a patch of theirs that upstream OpenSSH doesn't have.
- Settings that only the distribution's own OpenSSH understands. Where the distribution's sshd accepts its settings and 10.6 stops at a keyword or at a name in an algorithm list, `sshd-pq` follows a copy of the settings without that keyword or name, and `ssh-pq-switch status` and `on` say which. On Rocky Linux that is `GSSAPIKexAlgorithms` and, on 10, the key exchange `mlkem1024nistp384-sha384`, both from the crypto policy. Leaving a name out of a list of allowed algorithms loosens nothing; leaving out a keyword can, if the keyword was a restriction, so read that line of `status` before you switch. Where the distribution's sshd can't vouch for its settings (it rejects them, or it is stopped on Debian, where `sshd -t` then fails), nothing is left out: `sshd-pq` runs with its own rules (public keys only), says so at install and in `status`, and `on` refuses until that is fixed.
- Red Hat's crypto policy names its own algorithm lists, without ML-DSA and on release 9 without any post-quantum key exchange. `sshd-pq` and `ssh-pq` put the post-quantum ones in front of those lists (key exchange, host keys, user keys and, from 10.6p2-6, what a certificate authority may sign with) and keep the rest of the policy (ciphers, MACs, the minimum RSA size). A policy that is meant to forbid them, FIPS for one, is therefore not followed to the letter; that case hasn't been tested.
- A file that sits under `/etc/ssh` without being named in the configuration (`sshrc`, `shosts.equiv`) is looked for under `/etc/ssh-pq` instead.
- `ssh-pq-switch on` needs systemd. The package installs and runs without it, for example in a container.

## Build and test

```bash
sudo apt install build-essential debhelper devscripts fakeroot pkg-config \
  libssl-dev libpam0g-dev zlib1g-dev libfido2-dev libcbor-dev libcrypt-dev \
  libedit-dev curl ca-certificates gnupg gpgv
scripts/build.sh                  # for the release you are on
sudo apt install ./artifacts/*/openssh-pq_*_$(dpkg --print-architecture).deb
```

On Rocky Linux or AlmaLinux:

```bash
sudo dnf install dnf-plugins-core rpm-build gnupg2 && sudo dnf config-manager --set-enabled crb
sudo dnf builddep rpm/openssh-pq.spec
scripts/build-rpm.sh              # writes artifacts/el9 or artifacts/el10
sudo dnf install ./artifacts/el*/openssh-pq-[0-9]*.$(uname -m).rpm
```

The RPM takes `ssh-pq-switch`, its man page, `sshd_config` and the units from `debian/`, so both formats ship the same files; `rpm/` holds only what differs.

`scripts/build-rpm.sh --source` writes only the source RPM, on any machine with `rpmbuild`. `.copr/Makefile` calls it, which is how the [COPR project](https://copr.fedorainfracloud.org/coprs/nuved/openssh-pq/) builds this repository with its "make srpm" method.

`scripts/fetch.sh` downloads the upstream tarball once and checks it against the SHA-256 pinned in `upstream.sha256` and the OpenSSH release-signing key. The source is built unmodified.

`tests/integration.sh` installs a built package and checks the algorithms, logins with old and new keys and clients, both strict modes and the client switch. `tests/switch.sh` runs the switch against the release's real sshd: the timed rollback, the rollback by reboot, `confirm`, an upgrade of `openssh-server` while switched, `off`, and removal of the package while switched. Both change the machine they run on, so `tools/vm/vm.sh` boots a throwaway Ubuntu, Debian, Rocky Linux or AlmaLinux cloud image under QEMU for them:

```bash
tools/vm/vm.sh test noble          # 24.04 on the host's architecture
tools/vm/vm.sh test jammy amd64    # 22.04, emulated on an Apple Silicon Mac
tools/vm/vm.sh test trixie         # Debian 13
tools/vm/vm.sh test rocky9         # Rocky Linux 9, SELinux enforcing (also rocky10, alma9, alma10)
```

What has passed, each release in a fresh VM with its own sshd on port 22. A run of the tests as they are now is 90 checks on Ubuntu and Debian and 93 on Rocky Linux and AlmaLinux, where SELinux is enforcing and three more checks look at it:

<img src="docs/img/test-run.svg" alt="Excerpt of a test run on Ubuntu 24.04: the stock release cannot make an ML-DSA key; with openssh-pq, logins use ML-KEM, sftp and scp carry files unchanged, the switch moves port 22 and back, and /etc/ssh stays byte for byte the same; 70 checks passed" width="880">

The picture is drawn from the log of a real run by `tools/readme-images/test-run.py`; every line in it is copied from that log.

| Release | arm64 VM, all tests | amd64 VM (emulated), all tests |
| --- | --- | --- |
| Ubuntu 22.04 | passed | passed |
| Ubuntu 24.04 | passed | passed |
| Ubuntu 26.04 | passed | passed |
| Ubuntu 26.10 | passed | not run |
| Debian 12 | passed | passed |
| Debian 13 | passed | passed |
| Rocky Linux 9 | passed | passed |
| Rocky Linux 10 | passed | not run |
| AlmaLinux 9 | passed | not run |
| AlmaLinux 10 | passed | not run |

Every arm64 row and Rocky Linux 9 on amd64 are runs of 10.6p2-5 on 4 December 2026. The other amd64 rows are from 3 December 2026 with earlier 10.6p2 packages, before `ssh-pq-switch` learned the Red Hat family.

CI builds every release on both architectures in a container, the RPMs in the Rocky Linux and AlmaLinux images, and runs `tests/integration.sh`. A container has no systemd and no SELinux, so the switch itself is proven by the VM runs in the table.

## Who signs what

| What | Signed by | Checked by |
| --- | --- | --- |
| the OpenSSH tarball | the OpenSSH release key `7168 B983 815A 5EEF 59A4 ADFD 2A3F 414E 7360 60BA` | `scripts/fetch.sh` on every build, together with a pinned SHA-256; the key also travels in the source package as `debian/upstream/signing-key.asc` |
| each source upload to the PPA | the packaging key `0ABD 115F 2E14 E02A 3C92 AC95 6FC3 9203 4035 C167` (Ed25519) | Launchpad, which refuses an upload not signed by a key of the PPA's owner |
| the PPA's package index | the PPA's own archive key, made and held by Launchpad | apt on your machine; `add-apt-repository` installs that key for this PPA alone |
| the RPMs in the COPR repository | the key COPR makes and holds for this one project | dnf on your machine; `dnf copr enable` writes the repository file that names that key, with `gpgcheck=1` |
| `SHA256SUMS` of the `.deb` and `.rpm` files on the releases page | the packaging key | you, with `gpg --verify`; the RPMs on the releases page carry no signature of their own |

Launchpad compiles the binaries on its own builders from the signed source, without network access, so nothing that reaches your machine through the PPA was built on a private computer. COPR does the same for the RPMs in its repository: a webhook tells it of each release tag, it clones this repository at that tag, makes the source RPM with `.copr/Makefile` (which checks the OpenSSH tarball as every build here does) and compiles it on Fedora's builders without network access.

## Publishing to the PPA

With the secret half of the packaging key, on Ubuntu or Debian:

```bash
sudo apt install dpkg-dev dput gnupg curl
PPA_KEY=<fingerprint> scripts/ppa-upload.sh           # jammy, noble, resolute, stonking
```

On a Mac, `brew install dpkg gnupg` is enough. `tools/ppa/gpg-keychain` lets gpg take the key's passphrase from the login Keychain, and `tools/ppa/upload.sh` stands in for dput:

```bash
PPA_KEY=<fingerprint> PPA_SIGN_COMMAND=$PWD/tools/ppa/gpg-keychain scripts/ppa-upload.sh
```

The packaging key stays on the maintainer's machine; no copy of it sits in GitHub secrets, so no workflow can sign an upload. To upload the same OpenSSH again after a packaging change, raise `PPA_REV`.

## Installing on many servers

`deploy/` holds the install in the forms people roll servers out with. All of them only install: port 22 stays with the distribution's sshd and `sshd-pq` answers on port 4422.

`install.sh` runs in CI in the six Ubuntu and Debian releases and in the Rocky Linux and AlmaLinux 9 and 10 images. The Ansible and Puppet recipes install from the PPA, so they're for Ubuntu. Both ran on a fresh Ubuntu 24.04 VM on 4 December 2026 (Ansible core 2.16, Puppet 8.4 with puppetlabs-apt 11.5): the first run installed 10.6p2-5 and started `sshd-pq`, the second changed nothing. `switch.yml` below has run for real too.

| You use | Take | How |
|---|---|---|
| a cloud provider's "user data" or "cloud config" box (Hetzner, AWS, DigitalOcean, Azure, Google Cloud and others that run cloud-init) | `deploy/cloud-init/user-data.yaml` | paste it when you create the server |
| a provider that only takes a start-up script, or your own shell | `deploy/install.sh` | paste it as the script, or run the one command from [Install](#install) |
| Ansible | `deploy/ansible/install.yml` | `ansible-playbook -i <inventory> deploy/ansible/install.yml` |
| Puppet | `deploy/puppet/openssh_pq.pp` | needs the `puppetlabs-apt` module; `puppet apply` or include it in a profile |

If the provider has a firewall in front of the server, open TCP 4422 there, then log in with `ssh -p 4422 <user>@<server>`.

Switching is left out of the install recipes on purpose: it should happen when someone is there to see the new login work. For a fleet, `deploy/ansible/switch.yml` does it one server at a time. It starts the trial, drops Ansible's old connection, logs in again through `sshd-pq` and only then runs `ssh-pq-switch confirm`. If that login fails the play stops there, and the server returns to the distribution's sshd by itself when the trial runs out.

### Ansible over sshd-pq

Ansible has no SSH of its own. It runs the `ssh` of the machine you start it on, and `sftp` or `scp` to copy its modules, so it works over `sshd-pq` like any other login. What it negotiates depends on that client: OpenSSH 9.9 and newer has ML-KEM (the default from 10.0), 9.0 and newer uses sntrup761, anything older gets a classical key exchange.

To put Ansible itself on the new client, on a control machine that has openssh-pq installed, set three variables:

```ini
[all:vars]
ansible_ssh_executable=/usr/bin/ssh-pq
ansible_sftp_executable=/usr/bin/sftp-pq
ansible_scp_executable=/usr/bin/scp-pq
```

You need that for an ML-DSA key and for servers in `strict full`, which the stock clients can't talk to at all.

Run `switch.yml` with the inventory pointing at the port the distribution's sshd serves (22 unless you changed it), since that's the port `sshd-pq` takes over. Don't shortcut the playbook by confirming in the same connection: `ssh-pq-switch confirm` refuses a login that came in through the old sshd.

## When OpenSSH publishes a new release

Every Monday the `upstream` workflow compares `VERSION` with the newest portable release on cdn.openbsd.org. When there is a newer one it runs `scripts/bump-upstream.sh`, which downloads the tarball, verifies its signature by the OpenSSH release key, pins its SHA-256 in `upstream.sha256`, adds a `debian/changelog` entry and updates the version wherever it's written out. The result arrives as a pull request with the build workflow already running on it.

From there a person takes over, on purpose. This package replaces the program people log in through, so nothing reaches the PPA without someone reading the release notes, merging, and signing the upload with a key that isn't stored on GitHub:

```bash
git pull
PPA_KEY=<fingerprint> scripts/ppa-upload.sh
```

## Credits and licence

The idea and the first shape of the packaging come from [johannestaas/openssh-pq](https://github.com/johannestaas/openssh-pq), which packages the same OpenSSH as a post-quantum-only server on its own port. This one aims at a different job: carrying an existing server and its users over without anyone noticing.

Everything in this repository is under the 2-clause BSD licence (`LICENSE`), the same licence OpenSSH's own `LICENCE` file names for most of its code; Johan Nestaas holds copyright on the parts that started in his repository. OpenSSH itself isn't copied here: the build downloads the release tarball, and the package installs its complete licence notices as `/usr/share/doc/openssh-pq/LICENCE.OpenSSH`.
