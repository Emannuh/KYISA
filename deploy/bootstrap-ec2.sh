#!/usr/bin/env bash
# One-time setup for a fresh Ubuntu 24.04 EC2 instance (ARM or x86).
# Run as the default 'ubuntu' user:
#   sudo bash bootstrap-ec2.sh "<CI public key, e.g. ssh-ed25519 AAAA... github-actions>"
set -euo pipefail

CI_PUBKEY="${1:?Pass the GitHub Actions deploy public key as the first argument}"
KYISA_HOME=/opt/kyisa

echo "==> System updates + security packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get -y upgrade
apt-get install -y docker.io docker-compose-v2 fail2ban unattended-upgrades
systemctl enable --now docker fail2ban
dpkg-reconfigure -f noninteractive unattended-upgrades

echo "==> 2 GB swap (lets a 1 GB instance build images safely)"
if ! swapon --show | grep -q /swapfile; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
  echo 'vm.swappiness=10' > /etc/sysctl.d/99-swap.conf
  sysctl -p /etc/sysctl.d/99-swap.conf
fi

echo "==> Docker log rotation"
cat > /etc/docker/daemon.json <<'JSON'
{ "log-driver": "json-file", "log-opts": { "max-size": "10m", "max-file": "3" } }
JSON
systemctl restart docker

echo "==> 'deploy' user for CI"
id deploy >/dev/null 2>&1 || useradd --create-home --shell /bin/bash deploy
usermod -aG docker deploy
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
echo "$CI_PUBKEY" > /home/deploy/.ssh/authorized_keys
chown deploy:deploy /home/deploy/.ssh/authorized_keys
chmod 600 /home/deploy/.ssh/authorized_keys

echo "==> SSH hardening (keys only, no root)"
cat > /etc/ssh/sshd_config.d/99-kyisa.conf <<'CONF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
MaxAuthTries 3
CONF
systemctl reload ssh

echo "==> App directories"
install -d -m 750 -o deploy -g deploy "$KYISA_HOME" "$KYISA_HOME/releases" "$KYISA_HOME/backups"
if [ ! -f "$KYISA_HOME/.env" ]; then
  install -m 600 -o deploy -g deploy /dev/null "$KYISA_HOME/.env"
  echo "Created empty $KYISA_HOME/.env - fill it in before the first deploy."
fi

echo "==> Nightly database backup at 02:30 EAT (23:30 UTC)"
cat > /etc/cron.d/kyisa-backup <<'CRON'
30 23 * * * deploy /opt/kyisa/current/deploy/backup.sh >> /opt/kyisa/backups/backup.log 2>&1
CRON

echo "==> Done. Next: fill in $KYISA_HOME/.env, then push to main."
