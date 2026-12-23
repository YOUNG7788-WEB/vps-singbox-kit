# 云服务器选型、成本避坑与多端实战清单

## 一、云厂商选型与长期成本基线

| 方案 | 参考月费 | 流量额度 | 适用定位 |
| :--- | :--- | :--- | :--- |
| **AWS Lightsail 东京（双栈 IPv4+IPv6）** | \$5.00/月 | 1 TB 双向（≈ 500 GB 实际代理流量） | 亚洲低延迟主力平替；不要选 \$3.50 纯 IPv6 版（无 IPv4 的 Wi-Fi/iPad 易失联） |
| **Google Cloud 美西 `us-west1` `e2-micro`（Always Free）** | ~\$3.60–\$3.72/月（仅公网 IPv4） | Standard Tier 前 200 GiB/月免费 | 长期大流量分流与 ChatGPT/美区备用主力 |
| **AWS EC2 东京 `t3.micro`（赠金期结束后）** | ~\$14.35/月起（250 GB 约 \$31.45/月） | 前 100 GB 免费，超额 \$0.114/GB | 仅适合免费赠金期内使用，到期前应迁至 Lightsail 并销毁 EC2 |

---

## 二、开新机必查 5 项红线（防偷跑账单与安全隐患）

1. **云控制台防火墙只开 4 条入站**：`TCP 22`、`TCP 443`、`UDP 443`、`UDP 20000-40000`（切勿误开 `TCP 20000-40000`）。
2. **GCP 网络层级核对**：建机时选 `Standard Tier`（200 GiB/月免费出站）；切勿误选 `Premium Tier`（发往亚太/中国出站单价高数倍）。
3. **GCP Always Free 规格红线**：仅 `us-west1` / `us-central1` / `us-east1` 的 `e2-micro` + `≤ 30 GB pd-standard` 免费；切勿开自动快照或选 Balanced/SSD 盘。
4. **不要留孤立资源**：销毁或换机后，顺手核查是否残留未挂载 EBS 卷、未用弹性 IP、旧快照或测试数据库。
5. **换 IP 后同步更新 FlClash 直连规则**：把新服务器 `IP/32,DIRECT,no-resolve` 写进 `rules:`，避免 SSH 管理绕代理或回环。

---

## 三、速度、抗限速与安全调优经验总结

- **UDP 缓冲区是高延迟 HY2 速度的生命线**：Linux 默认 208 KB（`212992`）在跨洋 ~200 ms 链路下会严重丢包；拉到 `16 MB`（`16777216`）+ `fq/bbr` + `tcp_mtu_probing=1` 后，实测美西节点可稳定翻倍。
- **小规格机与移动热点优先 BBR 模式**：服务端与客户端都不强写 `up`/`down` 限速值，让 HY2 走自适应 BBR，避免蜂窝网络带宽波动时 Brutal 强发包引发严重丢包卡顿。
- **移动蜂窝晚高峰 UDP 限速对策（双协议热备）**：部分地区移动蜂窝网络在晚高峰会对所有持续大包（≥1200B）国际 UDP 流触发 5 包后断流（即使开启高位端口跳跃 + Salamander 混淆）。因此必须把 **VLESS REALITY（TCP 443）** 纳入 FlClash `lazy: false` 的 `智能优选` / `fallback` 策略组——UDP 受限时自动无感切 VLESS，切回宽带 Wi-Fi 或非晚高峰时再自动升回 HY2 跳跃。
- **主动探测防护**：HY2 必须配 `masquerade`（例如 `https://www.bing.com`）；桌面端 FlClash 坚持使用证书 SHA-256 指纹钉扎（`fingerprint`），不开启 `skip-cert-verify`。
- **防 OOM**：512 MB–1 GB 内存主机开启自动安全更新时，务必配 `512M–1G` Swapfile（`vm.swappiness=10`）。

---

## 四、Shadowrocket（iPhone / iPad 小火箭）避坑清单

1. **延迟测试方法必须改为 `CONNECT`**：小火箭默认是 `TCP` 测速；HY2 跳跃端口（`24433`）只监听 UDP 未开 TCP，默认 TCP 测速必然空白/超时。进小火箭 **设置 → 延迟测试方法 → 改为 `CONNECT`** 即可测出真实延迟。
2. **自签证书链接必须带 `insecure=1` 与 `peer=`**：小火箭不会仅凭 `pinSHA256` 跳过自签证书校验，标准分享链接应写成 `hysteria2://PASS@IP:24433/?peer=SNI&sni=SNI&insecure=1&mport=20000-40000&obfs=salamander&obfs-password=OBFS&pinSHA256=FP#Name`。
3. **保留一条免 Vision 的手机专用 VLESS UUID**：部分移动端客户端导入带 `xtls-rprx-vision` 的链接后仍可能不带流控握手，导致服务端报 `flow mismatch: expected xtls-rprx-vision, but got none`。在服务端 `vless-in` 中额外放一个不设 `flow` 的 `mobile-compat` UUID 专门给手机扫码，即可彻底杜绝该报错。
4. **旧版小火箭兜底**：服务端同时保留标准 `UDP 443` 无混淆 HY2 端口，若旧版小火箭不识别 `mport` / `obfs-password`，直接扫 443 标准链接即可秒连。
