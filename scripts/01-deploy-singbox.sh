#!/usr/bin/env bash
set -euo pipefail

# One-click sing-box v2 deployment:
# - VLESS REALITY (TCP 443): dual users (desktop Vision + mobile non-Vision to prevent Shadowrocket flow mismatch)
# - Hysteria 2 Standard (UDP 443): masquerade + BBR (universal Shadowrocket fallback)
# - Hysteria 2 Port-Hopping (UDP 20000:40000 -> 24433): Salamander obfs + masquerade + persistent systemd NAT
# - Private-IP SSRF protection
# Tested on Debian 12/13 and Ubuntu 22.04/24.04/26.04.

if [[ $EUID -ne 0 ]]; then
  echo "Please run as root (e.g. sudo bash scripts/01-deploy-singbox.sh)" >&2
  exit 1
fi

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"
export DEBIAN_FRONTEND=noninteractive

NODE_NAME="${NODE_NAME:-My-VPS}"
HY2_SNI="${HY2_SNI:-www.bing.com}"
HY2_MASQUERADE="${HY2_MASQUERADE:-https://www.bing.com}"
REALITY_SNI="${REALITY_SNI:-www.microsoft.com}"
HY2_UP_MBPS="${HY2_UP_MBPS:-}"
HY2_DOWN_MBPS="${HY2_DOWN_MBPS:-}"
ENABLE_HOP="${ENABLE_HOP:-1}"
HY2_HOP_PORT="${HY2_HOP_PORT:-24433}"
HY2_HOP_RANGE="${HY2_HOP_RANGE:-20000:40000}"
HY2_HOP_RANGE_DASH="${HY2_HOP_RANGE/:/-}"
OUT_FILE="/root/node-client-info.txt"

echo "=== [1/6] Installing prerequisites & sing-box ==="
apt-get update -qq
apt-get install -y -qq curl ca-certificates openssl jq python3 iptables >/dev/null

if ! command -v sing-box >/dev/null 2>&1; then
  curl -fsSL https://sing-box.app/install.sh | sh
fi
sing-box version | head -n 2

echo "=== [2/6] Creating dedicated sing-box system user & directories ==="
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

echo "=== [3/6] Generating fresh credentials & self-signed ECDSA certificate ==="
VLESS_UUID="$(sing-box generate uuid)"
VLESS_MOBILE_UUID="$(sing-box generate uuid)"
KEYPAIR="$(sing-box generate reality-keypair)"
REALITY_PRIV="$(printf '%s\n' "$KEYPAIR" | awk '/PrivateKey:/ {print $2}')"
REALITY_PUB="$(printf '%s\n' "$KEYPAIR" | awk '/PublicKey:/ {print $2}')"
REALITY_SID="$(openssl rand -hex 8)"
HY2_PASS="$(openssl rand -base64 32 | tr -dc 'A-Za-z0-9' | head -c 24)"
HY2_OBFS_PASS="$(openssl rand -hex 12)"

openssl req -x509 -nodes -newkey ec \
  -pkeyopt ec_paramgen_curve:prime256v1 \
  -keyout /etc/sing-box/hy2.key \
  -out /etc/sing-box/hy2.crt \
  -subj "/CN=${HY2_SNI}" \
  -days 3650 2>/dev/null

HY2_FP="$(openssl x509 -in /etc/sing-box/hy2.crt -outform der | openssl dgst -sha256 | awk '{print $NF}')"

echo "=== [4/6] Writing /etc/sing-box/config.json & systemd unit ==="
python3 - <<PY
import json, pathlib

inbounds = [
    {
        "type": "vless",
        "tag": "vless-in",
        "listen": "::",
        "listen_port": 443,
        "users": [
            {
                "name": "desktop",
                "uuid": "${VLESS_UUID}",
                "flow": "xtls-rprx-vision"
            },
            {
                "name": "mobile-compat",
                "uuid": "${VLESS_MOBILE_UUID}"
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
    }
]

hy2_std = {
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
    hy2_std["up_mbps"] = int(up)
    hy2_std["down_mbps"] = int(down)

inbounds.append(hy2_std)

if "${ENABLE_HOP}" == "1":
    hy2_hop = {
        "type": "hysteria2",
        "tag": "hy2-hop-in",
        "listen": "::",
        "listen_port": int("${HY2_HOP_PORT}"),
        "users": [{"name": "default", "password": "${HY2_PASS}"}],
        "obfs": {
            "type": "salamander",
            "password": "${HY2_OBFS_PASS}"
        },
        "tls": {
            "enabled": True,
            "certificate_path": "/etc/sing-box/hy2.crt",
            "key_path": "/etc/sing-box/hy2.key"
        },
        "masquerade": "${HY2_MASQUERADE}"
    }
    if up and down:
        hy2_hop["up_mbps"] = int(up)
        hy2_hop["down_mbps"] = int(down)
    inbounds.append(hy2_hop)

cfg = {
    "log": {"level": "warn", "timestamp": True},
    "dns": {
        "servers": [{"type": "local", "tag": "local"}],
        "strategy": "ipv4_only"
    },
    "inbounds": inbounds,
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

echo "=== [5/6] Configuring persistent UDP port-hopping NAT ==="
if [[ "${ENABLE_HOP}" == "1" ]]; then
  WAN_IFACE="$(ip route get 1.1.1.1 | awk '{for(i=1;i<=NF;i++) if($i=="dev") print $(i+1); exit}')"
  IPT_BIN="$(command -v iptables)"
  cat >/etc/systemd/system/hy2-port-hop.service <<UNIT
[Unit]
Description=Hysteria2 UDP Port Hopping NAT (${HY2_HOP_RANGE} -> ${HY2_HOP_PORT})
After=network-online.target ufw.service
Wants=network-online.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/bin/sh -c '${IPT_BIN} -t nat -C PREROUTING -i ${WAN_IFACE} -p udp --dport ${HY2_HOP_RANGE} -j REDIRECT --to-ports ${HY2_HOP_PORT} 2>/dev/null || ${IPT_BIN} -t nat -A PREROUTING -i ${WAN_IFACE} -p udp --dport ${HY2_HOP_RANGE} -j REDIRECT --to-ports ${HY2_HOP_PORT}'
ExecStop=/bin/sh -c '${IPT_BIN} -t nat -D PREROUTING -i ${WAN_IFACE} -p udp --dport ${HY2_HOP_RANGE} -j REDIRECT --to-ports ${HY2_HOP_PORT} 2>/dev/null || true'

[Install]
WantedBy=multi-user.target
UNIT
  systemctl daemon-reload
  systemctl enable --now hy2-port-hop.service
  echo "Port-hopping active on ${WAN_IFACE}: UDP ${HY2_HOP_RANGE} -> ${HY2_HOP_PORT}"
fi

echo "=== [6/6] Exporting local client info to ${OUT_FILE} (chmod 600) ==="
PUB_IP="$(curl -4 -fsS --max-time 6 https://api.ipify.org 2>/dev/null || curl -4 -fsS --max-time 6 https://ifconfig.me 2>/dev/null || echo 'YOUR_SERVER_IP')"

HY2_HOP_URI="hysteria2://${HY2_PASS}@${PUB_IP}:${HY2_HOP_PORT}/?peer=${HY2_SNI}&sni=${HY2_SNI}&insecure=1&mport=${HY2_HOP_RANGE_DASH}&obfs=salamander&obfs-password=${HY2_OBFS_PASS}&pinSHA256=${HY2_FP}#${NODE_NAME}-HY2-Hop"
HY2_443_URI="hysteria2://${HY2_PASS}@${PUB_IP}:443/?peer=${HY2_SNI}&sni=${HY2_SNI}&insecure=1#${NODE_NAME}-HY2-443"
VLESS_MOBILE_URI="vless://${VLESS_MOBILE_UUID}@${PUB_IP}:443?encryption=none&security=reality&peer=${REALITY_SNI}&sni=${REALITY_SNI}&fp=chrome&pbk=${REALITY_PUB}&sid=${REALITY_SID}&type=tcp#${NODE_NAME}-VLESS-Mobile"
VLESS_DESKTOP_URI="vless://${VLESS_UUID}@${PUB_IP}:443?encryption=none&security=reality&sni=${REALITY_SNI}&fp=chrome&pbk=${REALITY_PUB}&sid=${REALITY_SID}&type=tcp&flow=xtls-rprx-vision#${NODE_NAME}-VLESS-Vision"

cat >"$OUT_FILE" <<INFO
# Generated at $(date -u +"%Y-%m-%dT%H:%M:%SZ")
# KEEP PRIVATE — DO NOT COMMIT TO GIT

Server IP: ${PUB_IP}

=== Shadowrocket (iOS / iPadOS) URIs ===
# Tip: Set Shadowrocket -> Settings -> Latency Test Method -> CONNECT

1. HY2 Port-Hopping + Salamander (Primary):
${HY2_HOP_URI}

2. HY2 Standard 443 (All-version Shadowrocket fallback):
${HY2_443_URI}

3. VLESS Mobile (No Vision, prevents flow mismatch):
${VLESS_MOBILE_URI}

4. VLESS Desktop (Vision):
${VLESS_DESKTOP_URI}

=== FlClash YAML proxies snippet (BBR mode, no up/down cap) ===
- name: ${NODE_NAME} · HY2 跳跃
  type: hysteria2
  server: ${PUB_IP}
  port: ${HY2_HOP_PORT}
  ports: ${HY2_HOP_RANGE_DASH}
  hop-interval: 30
  password: ${HY2_PASS}
  obfs: salamander
  obfs-password: ${HY2_OBFS_PASS}
  sni: ${HY2_SNI}
  fingerprint: ${HY2_FP}
  alpn:
    - h3
  udp: true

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

=== Cloud Firewall Reminder (AWS SG / GCP VPC / Lightsail) ===
Allow Inbound:
  - TCP 22 (SSH)
  - TCP 443 (VLESS REALITY)
  - UDP 443 (HY2 Standard)
  - UDP ${HY2_HOP_RANGE_DASH} (HY2 Port-Hopping; do NOT open TCP ${HY2_HOP_RANGE_DASH})
INFO

chmod 600 "$OUT_FILE"
echo "Done! sing-box is active on TCP/UDP 443 and UDP ${HY2_HOP_PORT} (hop ${HY2_HOP_RANGE})."
echo "Client credentials saved locally at: ${OUT_FILE} (run 'sudo cat ${OUT_FILE}' to view)."
