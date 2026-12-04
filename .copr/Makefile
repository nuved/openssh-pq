# Makefile: how COPR turns this repository into a source RPM (its "make srpm" source method).
#
# COPR clones the repository and runs, as root in a throwaway Fedora chroot
# that has network:
#
#   make -f .copr/Makefile srpm outdir=<directory> spec=<path, not used here>
#
# and then builds the source RPM it finds in <directory> for every release
# the COPR project names. scripts/fetch.sh downloads the OpenSSH tarball and
# checks it against the pinned checksum and release key, as everywhere else.
ROOT := $(abspath $(dir $(lastword $(MAKEFILE_LIST)))/..)

.PHONY: srpm
srpm:
	test -n "$(outdir)"
	command -v curl >/dev/null 2>&1 || dnf -y install curl
	dnf -y install rpm-build gnupg2 gawk tar
	"$(ROOT)/scripts/build-rpm.sh" --source "$(outdir)"
