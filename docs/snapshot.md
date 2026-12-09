# The snapshot: OpenSSH's development tree

[Back to the README](../README.md)

The package on the [releases page](https://github.com/nuved/openssh-pq/releases/latest), in the PPA and in COPR is a release of OpenSSH. The snapshot is what OpenSSH's developers have committed since: the same package, built from the newest commit of [openssh/openssh-portable](https://github.com/openssh/openssh-portable). It's for trying what the next release will bring, on a machine you can afford to break.

```bash
curl -fsSL https://raw.githubusercontent.com/nuved/openssh-pq/main/deploy/install.sh | sudo sh -s -- snapshot
```

For now it's built for Ubuntu 26.04, amd64 and arm64. Run the same command again to get a newer one; apt doesn't bring it by itself. To go back to the release, run the installer without `snapshot`; it removes the snapshot first and keeps the settings and host keys.

## What is different from the release

| | Release | Snapshot |
| --- | --- | --- |
| Built from | OpenSSH's signed tarball | one signed commit of the development tree |
| `sudo ssh-pq-switch on` (take port 22) | yes | refused, it stays on port 4422 |
| Comes through apt or dnf | yes | no |
| Signed by the packaging key | yes | no, GitHub attests the build |
| Tested in VMs, with the switch | yes | no, the integration test in a container |

A key or an option that exists only in the snapshot can still change before the release. Ubuntu 26.10 shows what that means: its OpenSSH 10.5 makes ML-DSA keys under a draft name that 10.6 refuses.

`ssh-pq -V` prints the version of the last release, because that's what the development tree still calls itself. The commit is in `/opt/openssh-pq/SNAPSHOT`, in the package's version (`10.6p2+git<date>.<time>.<commit>`) and in `ssh-pq-switch status`.

## How a new one gets there

Every Monday the `snapshot` workflow takes the newest commit, builds it, runs `tests/integration.sh` and replaces the files of the [snapshot pre-release](https://github.com/nuved/openssh-pq/releases/tag/snapshot). When that commit doesn't build or fails a test, nothing is published and last week's snapshot stays. Nobody has to do anything, and there is no pull request for it.

## Check it

The files were built by that workflow and by nothing else:

```bash
gh attestation verify openssh-pq_*.deb --repo nuved/openssh-pq
```

The source is OpenSSH's own. Its developers sign their commits, and the list of their keys is itself signed by the OpenSSH release key. The build checks both before it compiles anything (`scripts/fetch-snapshot.sh`), and so can you:

```bash
git clone https://github.com/openssh/openssh-portable && cd openssh-portable
git -c gpg.ssh.allowedSignersFile=.git_allowed_signers verify-commit "$(cat /opt/openssh-pq/SNAPSHOT)"
```

## Build one yourself

```bash
sudo apt install git        # besides what docs/develop.md lists
SNAPSHOT=master scripts/build.sh            # or SNAPSHOT=<40-character commit>
SNAPSHOT=master tools/vm/vm.sh test resolute
```
