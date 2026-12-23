# VPS `sing-box` 一键部署与双协议容灾优化套件（v2）

面向个人自建双云节点的全场景部署与优化脚本集，适用于 **Debian 12/13** 与 **Ubuntu 22.04/24.04/26.04**（已实测适配 AWS EC2 / AWS Lightsail / Google Cloud）：

- **Hysteria 2 端口跳跃 + Salamander 混淆（UDP `20000-40000 -> 24433`，BBR 模式）**：绕开单端口限速与 QUIC 特征识别，宽带 / 非晚高峰拉满速度；
- **Hysteria 2 标准直连（UDP `443`）**：兼容所有版本 Shadowrocket（小火箭）；
- **VLESS REALITY 双用户（TCP `443`）**：桌面端 `xtls-rprx-vision` + 手机端免 Vision 兼容 UUID（彻底消除小火箭 `flow mismatch`），在运营商晚高峰限 UDP 时自动保底不断网；
- **FlClash 自动容灾模板**：内置 `lazy: false` 主动探活的 `智能优选` / `东京自动` / `美国自动` 策略组。

> **安全原则**：本仓库**不含任何真实 IP、密码、UUID、私钥、证书或云账号信息**。每次在新服务器部署时，脚本会自动在目标机现场生成全新随机凭据与证书。

---

## 目录结构

```text
vps-singbox-kit/
├── scripts/
│   ├── 01-deploy-singbox.sh     # 一键安装 sing-box、生成随机凭据/证书、部署 HY2(443+跳跃混淆) + VLESS双用户 + 持久化NAT
│   ├── 02-optimize-server.sh    # 一键内核调优(BBR+fq+16MB缓冲+MTU探测)、自动Swap、UFW(含UDP跳跃段)、fail2ban、自动更新
│   └── 03-verify.sh             # 一键体检验收脚本（含 NAT 端口跳跃计数与服务状态）
├── templates/
│   ├── singbox-server.example.json      # 服务端参考配置（v2 占位符版）
│   └── flclash-dual-cloud.example.yaml  # FlClash 双云自动容灾模板（含 DNS + 智能优选）
└── docs/
    └── cloud-migration-guide.md         # AWS / Lightsail / GCP 迁移、计费避坑与小火箭兼容清单
```

---

## 新服务器一键上手（4 步）

先在云厂商控制台防火墙放行入站规则：**`TCP 22`、`TCP 443`、`UDP 443`、`UDP 20000-40000`**（注意不要误开 `TCP 20000-40000`），再 SSH 登录全新的 Debian/Ubuntu 服务器执行：

```bash
# 1. 拉取本仓库
git clone https://github.com/YOUNG7788-WEB/vps-singbox-kit.git
cd vps-singbox-kit
chmod +x scripts/*.sh

# 2. 一键部署 sing-box（HY2 端口跳跃混淆 + HY2 443 + VLESS 桌面/手机双用户 + systemd 持久化 NAT）
sudo NODE_NAME="Tokyo-Lightsail" bash scripts/01-deploy-singbox.sh

# 3. 一键执行速度与安全优化（BBR+fq、16MB缓冲、Swap、UFW 含 UDP 20000-40000、fail2ban）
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
| `ENABLE_HOP` | `1` | 是否启用 HY2 高位端口跳跃 + Salamander 混淆（设为 `0` 可关闭） |
| `HY2_HOP_PORT` | `24433` | 端口跳跃后端实际监听 UDP 端口 |
| `HY2_HOP_RANGE` | `20000:40000` | 对外开放并做 NAT 重定向的 UDP 端口段 |
| `HY2_UP_MBPS` / `HY2_DOWN_MBPS` | 留空（推荐 BBR 模式） | 小规格机和波动移动网络下留空走 BBR 更稳更省 CPU |
| `UDP_BUF_BYTES` | `16777216`（16 MB） | 内核 UDP/TCP 最大缓冲区；1 GB 以上内存也可设为 `33554432`（32 MB） |
| `SWAP_SIZE` | 自动（盘余 `<10G` 用 `512M`，否则 `1G`） | 可手动指定如 `SWAP_SIZE=512M` |

---

## 部署后交付物与小火箭避坑

`01-deploy-singbox.sh` 会在目标服务器本机生成 `/root/node-client-info.txt`（权限 `600`，**请勿上传到任何 Git 仓库**），包含：
- **Shadowrocket（小火箭）4 条原生兼容链接**（已自带 `/?peer=...&sni=...&insecure=1`，含 HY2 跳跃、HY2 443 兼容版、VLESS 手机免 Vision 版、VLESS 桌面版）
- **FlClash YAML `proxies:` 片段**（含 `ports: 20000-40000`、`obfs: salamander` 与 `fingerprint` 指纹钉扎，不设 `up`/`down` 走 BBR）

> **小火箭实测必做项**：进入小火箭 **设置 → 延迟测试方法 → 改为 `CONNECT`**（HY2 是纯 UDP 协议，默认 `TCP` 测速打 `24433` 端口必测不出延迟）。

更多云账单避坑、移动晚高峰 UDP 限速对策与迁移细节见 [docs/cloud-migration-guide.md](docs/cloud-migration-guide.md)。
