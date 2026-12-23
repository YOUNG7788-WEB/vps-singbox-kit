#!/usr/bin/env bash
set -euo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

echo "================ VPS HEALTH & SECURITY AUDIT ================"
echo "Host: $(hostname) | OS: $(grep '^PRETTY_NAME=' /etc/os-release | cut -d= -f2 | tr -d '"')"
echo "Uptime: $(uptime -p)"

echo ""
echo "--- 1. Services ---"
for s in sing-box hy2-port-hop ufw fail2ban unattended-upgrades; do
  printf "  %-22s %s\n" "$s:" "$(systemctl is-active "$s" 2>/dev/null || echo inactive)"
done

echo ""
echo "--- 2. Public Listeners (443, 24433 & 22) ---"
ss -tulnp | grep -E ':443 |:24433 |:22 ' || true

echo ""
echo "--- 3. UDP Port-Hopping NAT (PREROUTING) ---"
iptables -t nat -S PREROUTING 2>/dev/null || echo "iptables unavailable"
iptables -t nat -L PREROUTING -v -n 2>/dev/null || true

echo ""
echo "--- 4. Kernel Network & Memory ---"
sysctl net.ipv4.tcp_congestion_control net.core.default_qdisc net.core.rmem_max net.core.wmem_max net.ipv4.tcp_mtu_probing net.ipv4.tcp_fastopen vm.swappiness
free -m
df -h /

echo ""
echo "--- 5. Firewall (UFW) ---"
ufw status numbered 2>/dev/null || echo "ufw unavailable"

echo ""
echo "--- 6. fail2ban (sshd) ---"
fail2ban-client status sshd 2>/dev/null || echo "fail2ban unavailable"

echo ""
echo "--- 7. SSH Hardening ---"
sshd -T 2>/dev/null | grep -E '^(port|permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication) ' || true

echo ""
echo "--- 8. sing-box Check & Cert Expiry ---"
if [[ -f /etc/sing-box/config.json ]]; then
  sing-box check -c /etc/sing-box/config.json && echo "sing-box config: OK"
fi
for c in /etc/sing-box/*.crt /etc/sing-box/*.pem; do
  [[ -f "$c" ]] && echo "Cert: $c" && openssl x509 -in "$c" -noout -subject -dates 2>/dev/null || true
done

echo "============================================================="
