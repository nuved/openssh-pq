# Install by hand, and who signs what

[Back to the README](../README.md)

The one command in the [README](../README.md#install) picks one of the ways below for you. On Ubuntu it installs from the PPA and on Rocky Linux, AlmaLinux and RHEL from the COPR repository, where that repository already has the current version. Otherwise it downloads the package from the GitHub release and installs it only if it matches the `SHA256SUMS` signed by the packaging key.

## From the PPA (Ubuntu)

Ubuntu 22.04, 24.04, 26.04 and 26.10, amd64 and arm64, from the PPA, which also brings later versions through `apt upgrade`:

```bash
sudo add-apt-repository ppa:novid/openssh-pq
sudo apt install openssh-pq
```

## From the COPR repository (Rocky Linux, AlmaLinux)

Rocky Linux and AlmaLinux 9 and 10, x86_64 and aarch64, from the [COPR repository](https://copr.fedorainfracloud.org/coprs/nuved/openssh-pq/), which also brings later versions through `dnf upgrade`:

```bash
sudo dnf install dnf-plugins-core
sudo dnf copr enable nuved/openssh-pq
sudo dnf install openssh-pq
```

## From the releases page (.deb)

Any Ubuntu or Debian release this package serves, from the [releases page](https://github.com/nuved/openssh-pq/releases). Launchpad builds for Ubuntu only, so this is the way for Debian 12 and 13. Take the `.deb` for your release and architecture and check it against the signed `SHA256SUMS`:

```bash
base=https://github.com/nuved/openssh-pq/releases/download/v10.6p2-6
deb=openssh-pq_10.6p2-6.ubuntu24.04.1_amd64.deb    # or ubuntu22.04, ubuntu26.04, ubuntu26.10, deb12, deb13; amd64 or arm64
curl -fLO "$base/$deb" -O "$base/SHA256SUMS" -O "$base/SHA256SUMS.asc"
gpg --keyserver keyserver.ubuntu.com --recv-keys 0ABD115F2E14E02A3C92AC956FC392034035C167
gpg --verify SHA256SUMS.asc SHA256SUMS && sha256sum --ignore-missing -c SHA256SUMS
sudo apt install "./$deb"
```

## From the releases page (.rpm)

Rocky Linux and AlmaLinux 9 and 10 (RHEL 9 and 10 take the same packages; that hasn't been tried), from the same releases page. Take the `.rpm` for your release and architecture:

```bash
base=https://github.com/nuved/openssh-pq/releases/download/v10.6p2-6
rpm=openssh-pq-10.6p2-6.el9.x86_64.rpm    # or el10; x86_64 or aarch64
curl -fLO "$base/$rpm" -O "$base/SHA256SUMS" -O "$base/SHA256SUMS.asc"
gpg --keyserver keyserver.ubuntu.com --recv-keys 0ABD115F2E14E02A3C92AC956FC392034035C167
gpg --verify SHA256SUMS.asc SHA256SUMS && sha256sum --ignore-missing -c SHA256SUMS
sudo dnf install "./$rpm"
```

## SELinux and firewalls

SELinux stays enforcing: the package gives its sshd, its host keys and port 4422 the types the distribution's sshd has, so a login through `sshd-pq` runs in the same context as one on port 22. No firewall is touched. Where firewalld runs, open the port yourself: `sudo firewall-cmd --permanent --add-port=4422/tcp && sudo firewall-cmd --reload`.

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

## Who signs what

| What | Signed by | Checked by |
| --- | --- | --- |
| the OpenSSH tarball | the OpenSSH release key `7168 B983 815A 5EEF 59A4 ADFD 2A3F 414E 7360 60BA` | `scripts/fetch.sh` on every build, together with a pinned SHA-256; the key also travels in the source package as `debian/upstream/signing-key.asc` |
| each source upload to the PPA | the packaging key `0ABD 115F 2E14 E02A 3C92 AC95 6FC3 9203 4035 C167` (Ed25519) | Launchpad, which refuses an upload not signed by a key of the PPA's owner |
| the PPA's package index | the PPA's own archive key, made and held by Launchpad | apt on your machine; `add-apt-repository` installs that key for this PPA alone |
| the RPMs in the COPR repository | the key COPR makes and holds for this one project | dnf on your machine; `dnf copr enable` writes the repository file that names that key, with `gpgcheck=1` |
| `SHA256SUMS` of the `.deb` and `.rpm` files on the releases page | the packaging key | you, with `gpg --verify`; the RPMs on the releases page carry no signature of their own |

Launchpad compiles the binaries on its own builders from the signed source, without network access, so nothing that reaches your machine through the PPA was built on a private computer. COPR does the same for the RPMs in its repository: a webhook tells it of each release tag, it clones this repository at that tag, makes the source RPM with `.copr/Makefile` (which checks the OpenSSH tarball as every build here does) and compiles it on Fedora's builders without network access.

## Check that it is OpenSSH's own source

The package is built from the tarball OpenSSH publishes, with no patch applied. Four checks anyone can run, none of which needs this repository:

OpenSSH comes in two editions, and the file names differ. `openssh-10.6.tar.gz`, in the top folder of [OpenSSH's download server](https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/), is the edition for OpenBSD itself. The one for Linux and macOS is the portable edition, marked with a `p`: `openssh-10.6p2.tar.gz`, in the [`portable/`](https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/) folder beside it. Ubuntu, Debian and Red Hat build the portable edition (their versions read 9.6p1, 10.0p2 and so on), and so does this package.

```bash
ppa=https://ppa.launchpadcontent.net/novid/openssh-pq/ubuntu/pool/main/o/openssh-pq
openssh=https://cdn.openbsd.org/pub/OpenBSD/OpenSSH

# 1. The tarball Launchpad built the PPA's packages from is the file OpenSSH serves.
curl -fsSLO $ppa/openssh-pq_10.6p2.orig.tar.gz
curl -fsSLO $openssh/portable/openssh-10.6p2.tar.gz
cmp openssh-pq_10.6p2.orig.tar.gz openssh-10.6p2.tar.gz && echo identical

# 2. Its SHA-256 is the one in OpenSSH's release notes, which print it in base64.
openssl dgst -sha256 -binary openssh-10.6p2.tar.gz | base64
curl -fsSL https://www.openssh.com/txt/release-10.6p2 | grep -F 'SHA256 (openssh-10.6p2.tar.gz)'

# 3. It carries a good signature from the OpenSSH release key (7168 B983 ... 7360 60BA).
curl -fsSLO $openssh/portable/openssh-10.6p2.tar.gz.asc
curl -fsSL $openssh/RELEASE_KEY.asc | gpg --import
gpg --verify openssh-10.6p2.tar.gz.asc openssh-10.6p2.tar.gz

# 4. Nothing patches it. A source package is that tarball plus one small archive of
#    packaging files, and a change to OpenSSH's code would have to sit there as a patch.
#    This counts the patches in every such archive the PPA holds: 0 for each.
for f in $(curl -fsSL $ppa/ | grep -o 'openssh-pq_[^"<]*\.debian\.tar\.xz' | sort -u); do
    printf '%s: ' "$f"; curl -fsSL "$ppa/$f" | tar -tJf - | grep -c patches
done
```

Run on 4 December 2026: the two files are identical, the SHA-256 is the `muRIcgkM8vBr...OYrinVs=` of the release notes, the signature is good, and each of the seven archives then in the PPA holds no patch.

The same for the RPM, on a Rocky Linux or AlmaLinux machine that installed from the COPR repository. dnf fetches the source package the installed one was built from; it holds the tarball and the spec, which is where a patch would have to be named:

```bash
sudo dnf install dnf-plugins-core cpio
rpm -qi openssh-pq | grep -E '^(Source RPM|Signature)'     # which source package, and COPR's signature
dnf download --source openssh-pq
rpm -K openssh-pq-*.src.rpm                                # digests signatures OK
mkdir srpm && cd srpm
rpm2cpio ../openssh-pq-*.src.rpm | cpio -id --quiet
curl -fsSL -o upstream.tar.gz https://cdn.openbsd.org/pub/OpenBSD/OpenSSH/portable/openssh-10.6p2.tar.gz
cmp openssh-10.6p2.tar.gz upstream.tar.gz && echo identical
grep -c '^Patch' openssh-pq.spec                           # prints 0
```

Run on 4 December 2026 on a fresh Rocky Linux 9.9 VM (arm64) with 10.6p2-6 from COPR: identical, no `Patch` line, signatures OK. Checks 2 and 3 above then cover that tarball too. COPR keeps the log of each build on [its builds page](https://copr.fedorainfracloud.org/coprs/nuved/openssh-pq/builds/). The source RPM on the releases page carries the same tarball.

What these checks don't prove is that the binaries are exactly what that source compiles to. For the PPA and the COPR repository you rely on Launchpad's and Fedora's builders, which take the signed source and publish their build logs. The files on the releases page are built by GitHub Actions, in the run each release's notes name. Nobody has yet rebuilt the packages independently and compared them bit for bit.
