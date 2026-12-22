# VPS `sing-box` 一键部署与安全速度优化套件

面向个人自建双协议节点（**Hysteria 2 主用 + VLESS REALITY 备用**，共用 `443` 端口）的可复用部署与优化脚本集，适用于 **Debian 12/13** 与 **Ubuntu 22.04/24.04/26.04**（已实测适配 AWS EC2 / AWS Lightsail / Google Cloud）。

> **安全原则**：本仓库**不含任何真实 IP、密码、UUID、私钥、证书或云账号信息**。每次在新服务器部署时，脚本会自动在目标机现场生成全新随机凭据与证书。

---

## 目录结构

```text
vps-singbox-kit/
├── scripts/
│   ├── 01-deploy-singbox.sh     # 一键安装 sing-box、生成随机凭据/证书、部署 HY2(带伪装) + VLESS REALITY
│   ├── 02-optimize-server.sh    # 一键内核调优(BBR+fq+16MB缓冲+MTU探测)、自动Swap、UFW、fail2ban、自动安全更新
│   └── 03-verify.sh             # 一键体检验收脚本
├── templates/
│   ├── singbox-server.example.json      # 服务端参考配置（占位符版）
│   └── flclash-dual-cloud.example.yaml  # FlClash 双云合并模板（占位符版）
└── docs/
    └── cloud-migration-guide.md         # AWS / Lightsail / GCP 迁移、计费避坑与维护清单
```

---

## 新服务器一键上手（3 步）

SSH 登录全新的 Debian/Ubuntu 服务器后执行：

```bash
# 1. 拉取本仓库
git clone https://github.com/YOUNG7788-WEB/vps-singbox-kit.git
cd vps-singbox-kit
chmod +x scripts/*.sh

# 2. 一键部署 sing-box（HY2 主用 + VLESS REALITY 备用，均走 443）
sudo NODE_NAME="Tokyo-Lightsail" bash scripts/01-deploy-singbox.sh

# 3. 一键执行速度与安全优化（BBR+fq、16MB缓冲、Swap、UFW、fail2ban）
sudo bash scripts/02-optimize-server.sh

# 4. 验收体检
sudo bash scripts/03-verify.sh
```

> 若只想在**已部署好 `sing-box` 的老机器**上做速度和安全加固，直接只运行 `02-optimize-server.sh` 和 `03-verify.sh` 即可，不会改动现有 `sing-box` 凭据。

---

## 常用自定义环境变量

| 变量名 | 默认值 | 说明 |
| :--- | :--- | :--- |
| `NODE_NAME` | `My-VPS` | 输出给 FlClash / 小火箭的节点前缀名 |
| `HY2_SNI` | `www.bing.com` | HY2 自签证书 CN 与伪装 SNI |
| `HY2_MASQUERADE` | `https://www.bing.com` | HY2 主动探测回落伪装地址 |
| `REALITY_SNI` | `www.microsoft.com` | VLESS REALITY 借用握手目标域名 |
| `HY2_UP_MBPS` / `HY2_DOWN_MBPS` | 留空（推荐 BBR 模式） | 如需强制 Brutal 模式再同时设置（例如 `200`）；实测小规格机留空走 BBR 峰值更高、更省 CPU |
| `UDP_BUF_BYTES` | `16777216`（16 MB） | 内核 UDP/TCP 最大缓冲区；1 GB 以上内存也可设为 `33554432`（32 MB） |
| `SWAP_SIZE` | 自动（盘余 `<10G` 用 `512M`，否则 `1G`） | 可手动指定如 `SWAP_SIZE=512M` |

---

## 部署后交付物位置

`01-deploy-singbox.sh` 会在目标服务器本机生成 `/root/node-client-info.txt`（权限 `600`，**请勿上传到任何 Git 仓库**），包含：
- 可直接粘贴进 FlClash 的 `proxies:` 片段（含 `fingerprint` 证书 SHA-256 指纹钉扎，不使用 `skip-cert-verify`）
- 可直接导入 Shadowrocket / v2rayN 的 `hysteria2://` 与 `vless://` 链接

更多迁移与云账单避坑细节见 [docs/cloud-migration-guide.md](docs/cloud-migration-guide.md)。
