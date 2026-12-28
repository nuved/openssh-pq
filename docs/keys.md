# Post-quantum keys, strict modes, and what is at risk

[Back to the README](../README.md)

```bash
ssh-keygen-pq -t mldsa44-ed25519
```

Every tool is there with a `-pq` suffix: `ssh-pq`, `scp-pq`, `sftp-pq`, `ssh-keygen-pq`, `ssh-keyscan-pq`, `ssh-add-pq`, `ssh-agent-pq`. To have the plain names run the new versions:

```bash
sudo ssh-pq-switch client on     # ssh, scp, sftp, ssh-keygen ... are now 10.7
ssh-keygen -t mldsa44-ed25519
sudo ssh-pq-switch client off    # the release's tools again
```

OpenSSH 10.7 adds a second hybrid, ML-DSA-87 with ECDSA P-384 (`ssh-keygen-pq -t mldsa87-p384`), for a wider security margin. Both ends need 10.7 for it; `sshd-pq` accepts both kinds and has a host key of each. Give `-t` every time: without it, `ssh-keygen` from 10.7 makes an ECDSA P-384 key, which is classical.

This only adds links in `/usr/local/bin`, which comes before `/usr/bin` in a normal PATH. The release's binaries in `/usr/bin` stay where they are, so anything that calls `/usr/bin/ssh` by its full path keeps the old client.

## Your own machine: keys, and a Mac

The key you log in with today keeps working, before and after the switch and under `strict kex`: `sshd-pq` reads the same `authorized_keys`. Adding one is the usual command, from your machine:

```bash
ssh-copy-id -i ~/.ssh/id_ed25519.pub <user>@<server>
```

An ML-DSA key needs a client from OpenSSH 10.6 on, on the machine you log in from. OpenSSH 10.5 has the key type too, under an earlier name, and later releases don't know that name:

| Made by | First word of the `.pub` file | `sshd-pq` accepts it |
|---|---|---|
| OpenSSH 10.6 and later | `ssh-mldsa44-ed25519` | yes |
| OpenSSH 10.7 and later | `ssh-mldsa87-p384` | yes |
| OpenSSH 10.5 (what macOS ships at the time of writing) | `ssh-mldsa44-ed25519@openssh.com` | no |

So on a Mac, `ssh-keygen -t mldsa44-ed25519` with Apple's ssh makes a key this server refuses. Homebrew has 10.6p2 or later, and it sits next to Apple's the way `openssh-pq` sits next to the distribution's:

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

`strict kex` still lets in the stock clients of the six Ubuntu and Debian releases; the one of Ubuntu 22.04 (OpenSSH 8.9) then uses sntrup761. So is the stock client of Rocky Linux 10, with ML-KEM. The one of Rocky Linux 9 is refused: its crypto policy offers no post-quantum key exchange, although the client has two built in. `strict full` needs a 10.7 client and an ML-DSA key in `authorized_keys`; it is refused while the user running it has none there. A 10.5 client doesn't count: it has the key type under an earlier name (`ssh-mldsa44-ed25519@openssh.com`, which is what macOS ships at the time of writing), and 10.7 doesn't accept keys of that name.

## What is at risk, and what this changes

Two different things in SSH depend on mathematics a large quantum computer would break.

The key exchange protects the session's contents. Someone who records your traffic today can decrypt it once such a computer exists, so this is the part worth fixing now. A hybrid key exchange (ML-KEM-768 or sntrup761, each combined with X25519) fixes it. An attacker has to break both halves: it stays as strong as X25519 if the newer half turns out to have a flaw, and as strong as the newer half if X25519 does.

Host and user keys prove identity while you connect. The usual reasoning was that forging them needs the quantum computer to exist at that moment, so there was more time. In the first days of December 2026 that got shorter: an NSA advisory told operators to "immediately accelerate the transition to post-quantum cryptography", and its list of algorithms to find and replace names EdDSA, which covers Ed25519. Filippo Valsorda [reads it](https://words.filippo.io/nsa-advisory/) as a sign that 256-bit curves "are likely broken or significantly weaker than we thought". That is his inference, not something the advisory says, and a joint government statement says the advances "do not present an immediate and widespread threat". His advice for SSH is to update OpenSSH to 10.7 and rotate to `ssh-mldsa44-ed25519` keys (ML-DSA-44 combined with Ed25519).

No release this package serves ships 10.7, so that advice is what it is for: `ssh-keygen-pq -t mldsa44-ed25519` for the keys, then `ssh-pq-switch strict full` once every account that must get in has one.

ML-KEM and ML-DSA are the NIST standards FIPS 203 and FIPS 204.
