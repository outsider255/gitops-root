#!/bin/sh
# Ubuntu 26.04 fresh-host setup. Review version pin before running.
INSTALL_K3S_VERSION="v1.36.7+k3s1" # checked 2026-12-16: newest k3s minor that cert-manager v1.21 supports

exec 2>&1

if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="$INSTALL_K3S_VERSION" sh -
else
  echo "k3s already installed: $(k3s --version | head -n 1)"
fi

sudo -n ufw allow 22/tcp
sudo -n ufw allow 80/tcp
sudo -n ufw allow 443/tcp
sudo -n ufw --force enable
