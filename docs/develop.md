# Building, testing and publishing

[Back to the README](../README.md)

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

What has passed, each release in a fresh VM with its own sshd on port 22. A run of the tests as they are now is 99 checks on Ubuntu and Debian and 102 on Rocky Linux and AlmaLinux, where SELinux is enforcing and three more checks look at it:

<img src="img/test-run.svg" alt="Excerpt of a test run on Ubuntu 24.04: the stock release cannot make an ML-DSA key; with openssh-pq, logins use ML-KEM, sftp and scp carry files unchanged, the switch moves port 22 and back, and /etc/ssh stays byte for byte the same; 99 checks passed" width="880">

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

Every arm64 row and Rocky Linux 9 on amd64 are runs of 10.6p2-5 on 4 December 2026; 10.6p2-6, with the certificate checks, ran that day on Ubuntu 24.04 and Rocky Linux 9, arm64. The other amd64 rows are from 3 December 2026 with earlier 10.6p2 packages, before `ssh-pq-switch` learned the Red Hat family. 10.7p1-1 ran on 28 December 2026 on Ubuntu 24.04 and Rocky Linux 9, arm64; the other rows have not been run again with it.

CI builds every release on both architectures in a container, the RPMs in the Rocky Linux and AlmaLinux images, and runs `tests/integration.sh`. A container has no systemd and no SELinux, so the switch itself is proven by the VM runs in the table.

## Changing the README or these pages

A change that touches only `README.md` or files under `docs/` needs no new version of the package: no changelog entry, no tag, no upload. It goes in by pull request like everything else, and CI sees that nothing a package is built from has changed, skips the builds and passes in under a minute (`tools/ci/what-changed.sh`).

## The snapshot

`SNAPSHOT=master scripts/build.sh` builds the newest commit of OpenSSH's development tree instead of the release; `scripts/fetch-snapshot.sh` fetches it and checks its signature. The `snapshot` workflow does that every Monday and publishes the result by itself. [What it is and how it differs](snapshot.md).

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

## When OpenSSH publishes a new release

Every Monday the `upstream` workflow compares `VERSION` with the newest portable release on cdn.openbsd.org. When there is a newer one it runs `scripts/bump-upstream.sh`, which downloads the tarball, verifies its signature by the OpenSSH release key, pins its SHA-256 in `upstream.sha256`, adds a `debian/changelog` entry and updates the version wherever it's written out. The result arrives as a pull request with the build workflow already running on it.

From there a person takes over, on purpose. This package replaces the program people log in through, so nothing reaches the PPA without someone reading the release notes, merging, and signing the upload with a key that isn't stored on GitHub:

```bash
git pull
PPA_KEY=<fingerprint> scripts/ppa-upload.sh
```

The bump leaves three things for that person, because they are only true once the new packages are out: `PQ_VERSION` in `deploy/install.sh` and the download names in `docs/install.md`, which name the newest published release (CI installs from it, so it has to exist); the sentences with a date in them, which say what was measured with the old version; and the repository's description on GitHub.
