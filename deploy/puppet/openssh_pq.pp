# Install openssh-pq next to the distribution's sshd on Ubuntu 22.04, 24.04,
# 26.04 and 26.10. Port 22 stays as it is; sshd-pq answers on port 4422.
# Needs the puppetlabs-apt module:
#     puppet module install puppetlabs-apt
#     puppet apply deploy/puppet/openssh_pq.pp
include apt

apt::ppa { 'ppa:novid/openssh-pq': }

package { 'openssh-pq':
  ensure  => installed,
  require => [Apt::Ppa['ppa:novid/openssh-pq'], Class['apt::update']],
}

service { 'sshd-pq':
  ensure  => running,
  enable  => true,
  require => Package['openssh-pq'],
}
