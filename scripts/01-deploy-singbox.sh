#!/usr/bin/env bash
set -euo pipefail

# One-click sing-box deployment: Hysteria 2 (primary, UDP 443, masquerade + pinSHA256)
# + VLESS REALITY Vision (backup, TCP 443) + private-IP SSRF protection.
# Tested on Debian 12/13 and Ubuntu 22.04/24.04/26.04.

if [[ $EUID -ne 0 ]]; then
  echo "Please run as root (e.g. sudo bash scripts/01-deploy-singbox.sh)" >&2
  exit 1
fi

NODE_NAME="${NODE_NAME:-My-VPS}"
HY2_SNI="${HY2_SNI:-www.bing.com}"
HY2_MASQUERADE="${HY2_MASQUERADE:-https://www.bing.com}"
REALITY_SNI="${REALITY_SNI:-www.microsoft.com}"
HY2_UP_MBPS="${HY2_UP_MBPS:-}"
HY2_DOWN_MBPS="${HY2_DOWN_MBPS:-}"
OUT_FILE="/root/node-client-info.txt"

export DEBIAN_FRONTEND=noninteractive

echo "=== [1/5] Installing prerequisites & sing-box ==="
apt-get update -qq
apt-get install -y -qq curl ca-certificates openssl jq python3 >/dev/null

if ! command -v sing-box >/dev/null 2>&1; then
  curl -fsSL https://sing-box.app/install.sh | sh
fi
sing-box version | head -n 2

echo "=== [2/5] Creating dedicated sing-box system user & directories ==="
if ! id -u sing-box >/dev/null 2>&1; then
  useradd --system --no-create-home --shell /usr/sbin/nologin sing-box
fi
mkdir -p /etc/sing-box /var/lib/sing-box
chown sing-box:sing-box /var/lib/sing-box

if [[ -f /etc/sing-box/config.json ]]; then
  BAK="/root/sing-box-config.json.bak.$(date +%Y%m%d%H%M%S)"
  cp -a /etc/sing-box/config.json "$BAK"
  echo "Backed up existing config to $BAK"
fi

echo "=== [3/5] Generating fresh credentials & self-signed ECDSA certificate ==="
VLESS_UUID="$(sing-box generate uuid)"
KEYPAIR="$(sing-box generate reality-keypair)"
REALITY_PRIV="$(printf '%s\n' "$KEYPAIR" | awk '/PrivateKey:/ {print $2}')"
REALITY_PUB="$(printf '%s\n' "$KEYPAIR" | awk '/PublicKey:/ {print $2}')"
REALITY_SID="$(openssl rand -hex 8)"
HY2_PASS="$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 24)"

openssl req -x509 -nodes -newkey ec \
  -pkeyopt ec_paramgen_curve:prime256v1 \
  -keyout /etc/sing-box/hy2.key \
  -out /etc/sing-box/hy2.crt \
  -subj "/CN=${HY2_SNI}" \
  -days 3650 2>/dev/null

HY2_FP="$(openssl x509 -in /etc/sing-box/hy2.crt -outform der | openssl dgst -sha256 | awk '{print $NF}')"

echo "=== [4/5] Writing /etc/sing-box/config.json & systemd unit ==="
python3 - <<PY
import json, pathlib

hy2_inbound = {
    "type": "hysteria2",
    "tag": "hy2-in",
    "listen": "::",
    "listen_port": 443,
    "users": [{"name": "default", "password": "${HY2_PASS}"}],
    "tls": {
        "enabled": True,
        "certificate_path": "/etc/sing-box/hy2.crt",
        "key_path": "/etc/sing-box/hy2.key"
    },
    "masquerade": "${HY2_MASQUERADE}"
}

up = "${HY2_UP_MBPS}".strip()
down = "${HY2_DOWN_MBPS}".strip()
if up and down:
    hy2_inbound["up_mbps"] = int(up)
    hy2_inbound["down_mbps"] = int(down)

cfg = {
    "log": {"level": "warn", "timestamp": True},
    "dns": {
        "servers": [{"type": "local", "tag": "local"}],
        "strategy": "ipv4_only"
    },
    "inbounds": [
        {
            "type": "vless",
            "tag": "vless-in",
            "listen": "::",
            "listen_port": 443,
            "users": [
                {
                    "name": "default",
                    "uuid": "${VLESS_UUID}",
                    "flow": "xtls-rprx-vision"
                }
            ],
            "tls": {
                "enabled": True,
                "server_name": "${REALITY_SNI}",
                "reality": {
                    "enabled": True,
                    "handshake": {
                        "server": "${REALITY_SNI}",
                        "server_port": 443
                    },
                    "private_key": "${REALITY_PRIV}",
                    "short_id": ["${REALITY_SID}"]
                }
            }
        },
        hy2_inbound
    ],
    "outbounds": [{"type": "direct", "tag": "direct"}],
    "route": {
        "rules": [
            {"action": "resolve", "strategy": "ipv4_only", "server": "local"},
            {"ip_is_private": True, "action": "reject"}
        ],
        "default_domain_resolver": {"server": "local", "strategy": "ipv4_only"}
    }
}

p = pathlib.Path("/etc/sing-box/config.json")
p.write_text(json.dumps(cfg, indent=2, ensure_ascii=False) + "\n")
PY

chown root:sing-box /etc/sing-box/config.json /etc/sing-box/hy2.crt /etc/sing-box/hy2.key
chmod 640 /etc/sing-box/config.json /etc/sing-box/hy2.key
chmod 644 /etc/sing-box/hy2.crt

SINGBOX_BIN="$(command -v sing-box)"
cat >/etc/systemd/system/sing-box.service <<UNIT
[Unit]
Description=sing-box service
After=network-online.target nss-lookup.target
Wants=network-online.target

[Service]
User=sing-box
Group=sing-box
CapabilityBoundingSet=CAP_NET_BIND_SERVICE CAP_NET_ADMIN
AmbientCapabilities=CAP_NET_BIND_SERVICE
ExecStart=${SINGBOX_BIN} -D /var/lib/sing-box -c /etc/sing-box/config.json run
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=5s
LimitNOFILE=1048576

[Install]
WantedBy=multi-user.target
UNIT

sing-box check -c /etc/sing-box/config.json
systemctl daemon-reload
systemctl enable --now sing-box
systemctl restart sing-box
sleep 1
systemctl is-active --quiet sing-box

echo "=== [5/5] Exporting local client info to ${OUT_FILE} (chmod 600) ==="
PUB_IP="$(curl -4 -fsS --max-time 6 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 6 https://ifconfig.me 2>/dev/null || echo 'YOUR_SERVER_IP')"

HY2_URI="hysteria2://${HY2_PASS}@${PUB_IP}:443?sni=${HY2_SNI}&pinSHA256=${HY2_FP}#${NODE_NAME}-HY2"
VLESS_URI="vless://${VLESS_UUID}@${PUB_IP}:443?encryption=none&security=reality&sni=${REALITY_SNI}&fp=chrome&pbk=${REALITY_PUB}&sid=${REALITY_SID}&type=tcp&flow=xtls-rprx-vision#${NODE_NAME}-VLESS"

cat >"$OUT_FILE" <<INFO
# Generated at $(date -u +"%Y-%m-%dT%H:%M:%SZ")
# KEEP PRIVATE — DO NOT COMMIT TO GIT

Server IP: ${PUB_IP}

=== Shadowrocket / v2rayN URIs ===
HY2 Primary:
${HY2_URI}

VLESS Backup:
${VLESS_URI}

=== FlClash YAML proxies snippet ===
- name: ${NODE_NAME} · HY2 主用
  type: hysteria2
  server: ${PUB_IP}
  port: 443
  password: ${HY2_PASS}
  sni: ${HY2_SNI}
  fingerprint: ${HY2_FP}
  alpn:
  - h3
  udp: true
  up: 30 Mbps
  down: 100 Mbps

- name: ${NODE_NAME} · VLESS 备用
  type: vless
  server: ${PUB_IP}
  port: 443
  uuid: ${VLESS_UUID}
  network: tcp
  tls: true
  udp: true
  flow: xtls-rprx-vision
  servername: ${REALITY_SNI}
  client-fingerprint: chrome
  skip-cert-verify: false
  reality-opts:
    public-key: ${REALITY_PUB}
    short-id: ${REALITY_SID}

=== FlClash DIRECT rule reminder ===
- IP-CIDR,${PUB_IP}/32,DIRECT,no-resolve
INFO

chmod 600 "$OUT_FILE"
echo "Done! sing-box is active on TCP/UDP 443."
echo "Client credentials saved locally at: ${OUT_FILE} (run 'sudo cat ${OUT_FILE}' to view)."
