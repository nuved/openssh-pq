# Installing on many servers

[Back to the README](../README.md)

`deploy/` holds the install in the forms people roll servers out with. All of them only install: port 22 stays with the distribution's sshd and `sshd-pq` answers on port 4422.

`install.sh` runs in CI in the six Ubuntu and Debian releases and in the Rocky Linux and AlmaLinux 9 and 10 images. The Ansible and Puppet recipes install from the PPA, so they're for Ubuntu. Both ran on a fresh Ubuntu 24.04 VM on 4 December 2026 (Ansible core 2.16, Puppet 8.4 with puppetlabs-apt 11.5): the first run installed 10.6p2-5 and started `sshd-pq`, the second changed nothing. `switch.yml` below has run for real too.

| You use | Take | How |
|---|---|---|
| a cloud provider's "user data" or "cloud config" box (Hetzner, AWS, DigitalOcean, Azure, Google Cloud and others that run cloud-init) | `deploy/cloud-init/user-data.yaml` | paste it when you create the server |
| a provider that only takes a start-up script, or your own shell | `deploy/install.sh` | paste it as the script, or run the one command from [Install](../README.md#install) |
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
