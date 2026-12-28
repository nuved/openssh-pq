# Switching a server over, and back

[Back to the README](../README.md)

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

## What it puts on your system

| Path | What |
| --- | --- |
| `/opt/openssh-pq/` | the OpenSSH 10.7p1 build |
| `/usr/bin/*-pq`, `/usr/sbin/sshd-pq`, `/usr/sbin/ssh-pq-switch` | commands |
| `/etc/ssh-pq/sshd_config`, `ssh_config` | configuration; your own server settings go in `/etc/ssh-pq/sshd_config.d/*.conf` and win over everything else |
| `/etc/ssh-pq/generated/` | written by `ssh-pq-switch`: host key list, strict mode, the Include of `/etc/ssh/sshd_config`; on the Red Hat family also copies of the settings files without what OpenSSH 10.7 can't read (see [Limits](#limits)) |
| `/etc/ssh-pq/ssh_host_mldsa44_ed25519_key`, `ssh_host_mldsa87_p384_key` | the new host keys |
| `sshd-pq.service` | the server; `journalctl -u sshd-pq` |
| Red Hat family only: three SELinux rules and two unit drop-ins | `sshd_exec_t` for `/opt/openssh-pq/sbin/sshd`, `sshd_key_t` for the host keys in `/etc/ssh-pq`, `ssh_port_t` for TCP 4422 (`semanage fcontext -l -C`, `semanage port -l -C`); `sshd.service.d/50-openssh-pq.conf` and the same for `sshd.socket`, which make Red Hat's units honour `/etc/ssh/sshd_not_to_be_run` as Debian's do. Removing the package removes all five |

It never edits a file in `/etc/ssh`. `ssh-pq-switch on` stops `ssh.service` and `ssh.socket` (`sshd.service` and `sshd.socket` on the Red Hat family). `confirm` disables them and adds the empty marker `/etc/ssh/sshd_not_to_be_run`, the distribution's own off switch for its sshd; without it, cloud-init on Ubuntu 26.04 starts `ssh.service` at boot even though it's disabled. `off` removes the marker and restores the units as they were.

After changing `/etc/ssh/sshd_config` or a file in `/etc/ssh/sshd_config.d`, or after `update-crypto-policies` on the Red Hat family, run `sudo ssh-pq-switch reload`: both servers read the settings again, each checked first. Until then nothing has changed for logins, and `ssh-pq-switch status` says so, naming the file and the command. It also says when the last `on` went back unconfirmed. The side port and the length of the trial can be set in `/etc/ssh-pq/switch.conf` (`SIDE_PORT=4422`, `TRIAL_SECONDS=300`).

## Limits

- No Kerberos in the Debian and Ubuntu packages: that build has no GSSAPI, and `ssh-pq-switch on` refuses to switch a server that has `GSSAPIAuthentication yes`. The RPM is built with Kerberos, as Red Hat's sshd is, but no Kerberos login has been tested, and Red Hat's GSSAPI key exchange is a patch of theirs that upstream OpenSSH doesn't have.
- Settings that only the distribution's own OpenSSH understands. Where the distribution's sshd accepts its settings and 10.7 stops at a keyword or at a name in an algorithm list, `sshd-pq` follows a copy of the settings without that keyword or name, and `ssh-pq-switch status` and `on` say which. On Rocky Linux that is `GSSAPIKexAlgorithms` and, on 10, the key exchange `mlkem1024nistp384-sha384`, both from the crypto policy. Leaving a name out of a list of allowed algorithms loosens nothing; leaving out a keyword can, if the keyword was a restriction, so read that line of `status` before you switch. Where the distribution's sshd can't vouch for its settings (it rejects them, or it is stopped on Debian, where `sshd -t` then fails), nothing is left out: `sshd-pq` runs with its own rules (public keys only), says so at install and in `status`, and `on` refuses until that is fixed.
- Red Hat's crypto policy names its own algorithm lists, without ML-DSA and on release 9 without any post-quantum key exchange. `sshd-pq` and `ssh-pq` put the post-quantum ones in front of those lists (key exchange, host keys, user keys and, from 10.6p2-6, what a certificate authority may sign with) and keep the rest of the policy (ciphers, MACs, the minimum RSA size). A policy that is meant to forbid them, FIPS for one, is therefore not followed to the letter; that case hasn't been tested.
- A file that sits under `/etc/ssh` without being named in the configuration (`sshrc`, `shosts.equiv`) is looked for under `/etc/ssh-pq` instead.
- `ssh-pq-switch on` needs systemd. The package installs and runs without it, for example in a container.
