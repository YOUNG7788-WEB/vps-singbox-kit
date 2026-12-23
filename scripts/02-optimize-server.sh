#!/usr/bin/env bash
set -euo pipefail

# One-click network & security hardening for proxy VPS (Debian 12/13 & Ubuntu 22/24/26):
# - BBR + fq + 16MB/32MB UDP/TCP buffers + MTU probing + TFO
# - Automatic 512M/1G swapfile (vm.swappiness=10) to prevent OOM on 512MB-1GB RAM VPS
# - UFW firewall allowing ONLY 22/tcp, 443/tcp, 443/udp, and optional UDP port-hopping range
# - fail2ban (systemd backend for sshd)
# - unattended-upgrades automatic security patching

if [[ $EUID -ne 0 ]]; then
  echo "Please run as root (e.g. sudo bash scripts/02-optimize-server.sh)" >&2
  exit 1
fi

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
export DEBIAN_FRONTEND=noninteractive

UDP_BUF_BYTES="${UDP_BUF_BYTES:-16777216}"
SSH_PORT="${SSH_PORT:-22}"
SWAP_SIZE="${SWAP_SIZE:-}"
HY2_HOP_RANGE="${HY2_HOP_RANGE:-20000:40000}"

echo "=== [1/5] Tuning kernel network stack (BBR + fq + UDP/TCP buffers + MTU probing) ==="
modprobe tcp_bbr 2>/dev/null || true

cat >/etc/sysctl.d/99-vps-opt.conf <<SYS
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.core.rmem_max = ${UDP_BUF_BYTES}
net.core.wmem_max = ${UDP_BUF_BYTES}
net.core.rmem_default = 262144
net.core.wmem_default = 262144
net.ipv4.tcp_rmem = 4096 131072 ${UDP_BUF_BYTES}
net.ipv4.tcp_wmem = 4096 65536 ${UDP_BUF_BYTES}
net.ipv4.tcp_mtu_probing = 1
net.ipv4.tcp_fastopen = 3
vm.swappiness = 10
SYS

sysctl --system >/dev/null
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc net.core.rmem_max net.core.wmem_max net.ipv4.tcp_mtu_probing net.ipv4.tcp_fastopen vm.swappiness

echo "=== [2/5] Configuring swapfile to prevent OOM ==="
if ! swapon --show | grep -q '/swapfile'; then
  if [[ -z "$SWAP_SIZE" ]]; then
    AVAIL_GB="$(df -BG --output=avail / | tail -n 1 | tr -dc '0-9')"
    if [[ "${AVAIL_GB:-0}" -ge 10 ]]; then
      SWAP_SIZE="1G"
    else
      SWAP_SIZE="512M"
    fi
  fi
  echo "Creating ${SWAP_SIZE} /swapfile..."
  fallocate -l "$SWAP_SIZE" /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=512 status=none
  chmod 600 /swapfile
  mkswap /swapfile >/dev/null
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
else
  echo "Swapfile already active, skipping."
fi
free -m

echo "=== [3/5] Installing ufw, fail2ban, and unattended-upgrades ==="
apt-get update -qq
apt-get install -y -qq ufw fail2ban unattended-upgrades >/dev/null

echo "=== [4/5] Enabling UFW firewall (${SSH_PORT}/tcp, 443/tcp, 443/udp, and optional UDP hop range) ==="
ufw default deny incoming >/dev/null
ufw default allow outgoing >/dev/null
ufw allow "${SSH_PORT}/tcp" >/dev/null
ufw allow 443/tcp >/dev/null
ufw allow 443/udp >/dev/null
if [[ -n "${HY2_HOP_RANGE}" ]]; then
  ufw allow "${HY2_HOP_RANGE}/udp" comment 'hy2-port-hopping' >/dev/null
fi
ufw --force enable
ufw status numbered

echo "=== [5/5] Configuring fail2ban (sshd systemd backend) & unattended-upgrades ==="
cat >/etc/fail2ban/jail.local <<JAIL
[DEFAULT]
bantime = 1h
findtime = 10m
maxretry = 5
backend = systemd

[sshd]
enabled = true
port = ${SSH_PORT}
JAIL

systemctl enable --now fail2ban >/dev/null 2>&1
systemctl restart fail2ban
systemctl enable --now unattended-upgrades >/dev/null 2>&1 || true
sleep 1
fail2ban-client status sshd

echo "All server optimizations completed cleanly."
