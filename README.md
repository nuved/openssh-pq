# openssh-pq

[![build](https://github.com/nuved/openssh-pq/actions/workflows/build.yml/badge.svg?branch=main)](https://github.com/nuved/openssh-pq/actions/workflows/build.yml)
[![release](https://img.shields.io/github/v/release/nuved/openssh-pq)](https://github.com/nuved/openssh-pq/releases/latest)
[![licence](https://img.shields.io/github/license/nuved/openssh-pq)](LICENSE)

OpenSSH 10.6p2 for Ubuntu 22.04, 24.04, 26.04 and 26.10, Debian 12 and 13, and Rocky Linux and AlmaLinux 9 and 10. It installs next to the release's own OpenSSH, and one command switches a server over to it and back.

OpenSSH 10.6 has both halves of post-quantum SSH: a key exchange that keeps today's sessions from being decrypted later (ML-KEM), and keys designed to withstand a quantum computer (ML-DSA). None of these releases ships it, and each keeps the OpenSSH it came with for its whole life. The package is OpenSSH's own source, unpatched, and [you can check that yourself](docs/install.md#check-that-it-is-opensshs-own-source).

<img src="docs/img/side-by-side.svg" alt="After install the distribution's sshd keeps port 22 and sshd-pq answers on port 4422 with the same logins; after ssh-pq-switch on and confirm, sshd-pq serves port 22 and the distribution's sshd is stopped but still installed" width="880">

## What your release can do without it

| Release | OpenSSH it ships | Post-quantum key exchange, out of the box | Post-quantum keys (ML-DSA) |
| --- | --- | --- | --- |
| Ubuntu 22.04 | 8.9 | no | no |
| Ubuntu 24.04 | 9.6 | yes (sntrup761) | no |
| Ubuntu 26.04 | 10.2 | yes (ML-KEM) | no |
| Ubuntu 26.10 | 10.5 | yes (ML-KEM) | no |
| Debian 12 | 9.2 | yes (sntrup761) | no |
| Debian 13 | 10.0 | yes (ML-KEM) | no |
| Rocky Linux 9 | 9.9 | no | no |
| Rocky Linux 10 | 9.9 | yes (ML-KEM) | no |
| **any of them with openssh-pq** | **10.6** | **yes (ML-KEM)** | **yes** |

Measured in fresh cloud images in December 2026. Three of the "no" answers have a story: Ubuntu 22.04 has sntrup761 but its client asks for classical curve25519 first; Rocky Linux 9 has both key exchanges built in and its crypto policy turns them off; Ubuntu 26.10 makes ML-DSA keys under a draft name (`ssh-mldsa44-ed25519@openssh.com`) that 10.6 refuses.

## Install

One command, on any release in the table, amd64 or arm64:

```bash
curl -fsSL https://raw.githubusercontent.com/nuved/openssh-pq/main/deploy/install.sh | sudo sh
```

Nothing changes on port 22. A second server, `sshd-pq`, starts on port 4422 with the same logins as your normal one: same `sshd_config`, same PAM rules, same `authorized_keys`, same host keys plus a new ML-DSA one. Try it from another machine:

```bash
ssh -p 4422 you@server
```

The command takes the package from the PPA (Ubuntu), the COPR repository (Rocky Linux, AlmaLinux, RHEL) or the signed GitHub release. No firewall is touched, so open TCP 4422 where one is in the way. [Install by hand, check the signatures, see it work](docs/install.md).

## Switch the server over

```bash
sudo ssh-pq-switch on        # sshd-pq takes port 22; your session stays connected
sudo ssh-pq-switch confirm   # run this from a NEW login, to keep it
sudo ssh-pq-switch off       # back to the release's sshd, at any time
```

Without `confirm`, because the new login failed or you got cut off, everything goes back by itself after five minutes, and after a reboot. Clients notice nothing: same port, same host keys, same passwords and keys. `ssh-pq-switch status` shows what serves which port. [The switch in detail, what the package puts on your system, and its limits](docs/switch.md).

## Post-quantum keys

```bash
ssh-keygen-pq -t mldsa44-ed25519
```

Every tool is there with a `-pq` suffix (`ssh-pq`, `scp-pq`, `sftp-pq`, `ssh-keygen-pq` and the rest), and `sudo ssh-pq-switch client on` makes the plain names run the new versions. The keys you log in with today keep working. Once every account that must get in has an ML-DSA key, the server can refuse everything else:

```bash
sudo ssh-pq-switch strict kex    # only post-quantum key exchange
sudo ssh-pq-switch strict full   # that, and only ML-DSA keys and ML-DSA certificate authorities
sudo ssh-pq-switch strict off    # the default: post-quantum preferred, nobody shut out
```

[Keys from a Mac, the strict modes, and what a quantum computer puts at risk](docs/keys.md).

## More

- [Many servers: cloud-init, Ansible, Puppet](docs/fleet.md)
- [Build it yourself, the tests and where they have passed, publishing](docs/develop.md)
- [The snapshot: OpenSSH's development tree, rebuilt every week, for trying what comes next](docs/snapshot.md)
- [Who signs what, and how to check it is OpenSSH's own source](docs/install.md#who-signs-what)

## Credits and licence

The idea and the first shape of the packaging come from [johannestaas/openssh-pq](https://github.com/johannestaas/openssh-pq), which packages the same OpenSSH as a post-quantum-only server on its own port. This one aims at a different job: carrying an existing server and its users over without anyone noticing.

Everything in this repository is under the 2-clause BSD licence (`LICENSE`), the same licence OpenSSH's own `LICENCE` file names for most of its code; Johan Nestaas holds copyright on the parts that started in his repository. OpenSSH itself isn't copied here: the build downloads the release tarball, and the package installs its complete licence notices as `/usr/share/doc/openssh-pq/LICENCE.OpenSSH`.
