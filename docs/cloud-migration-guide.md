# 云服务器选型、成本避坑与迁移清单

## 一、云厂商选型与长期成本基线

| 方案 | 参考月费 | 流量额度 | 适用定位 |
| :--- | :--- | :--- | :--- |
| **AWS Lightsail 东京（双栈 IPv4+IPv6）** | \$5.00/月 | 1 TB 双向（≈ 500 GB 实际代理流量） | 亚洲低延迟主力平替；不要选 \$3.50 纯 IPv6 版（无 IPv4 的 Wi-Fi/iPad 易失联） |
| **Google Cloud 美西 `us-west1` `e2-micro`（Always Free）** | ~\$3.60–\$3.72/月（仅公网 IPv4） | Standard Tier 前 200 GiB/月免费 | 长期大流量分流与备用主力 |
| **AWS EC2 东京 `t3.micro`（赠金期结束后）** | ~\$14.35/月起（250 GB 约 \$31.45/月） | 前 100 GB 免费，超额 \$0.114/GB | 仅适合免费赠金期内使用，到期前应迁至 Lightsail 并销毁 EC2 |

---

## 二、开新机必查 5 项红线（防偷跑账单）

1. **云控制台防火墙只开 3 条入站**：`TCP 22`、`TCP 443`、`UDP 443`（切勿误开大段 TCP 端口）。
2. **GCP 网络层级核对**：建机时选 `Standard Tier`（200 GiB/月免费出站）；切勿误选 `Premium Tier`（发往亚太/中国出站单价高数倍）。
3. **GCP Always Free 规格红线**：仅 `us-west1` / `us-central1` / `us-east1` 的 `e2-micro` + `≤ 30 GB pd-standard` 免费；切勿开自动快照或选 Balanced/SSD 盘。
4. **不要留孤立资源**：销毁或换机后，顺手核查是否残留未挂载 EBS 卷、未用弹性 IP、旧快照或测试数据库。
5. **换 IP 后同步更新 FlClash 直连规则**：把新服务器 `IP/32,DIRECT,no-resolve` 写进 `rules:`，避免 SSH 管理绕代理或回环。

---

## 三、速度与安全调优经验总结

- **UDP 缓冲区是高延迟 HY2 速度的生命线**：Linux 默认 208 KB（`212992`）在跨洋 ~200 ms 链路下会严重丢包；拉到 `16 MB`（`16777216`）+ `fq/bbr` + `tcp_mtu_probing=1` 后，实测美西节点可稳定翻倍。
- **小规格共享 CPU 机器上 HY2 优先 BBR 模式**：在 `e2-micro` / Lightsail 512 MB 上，服务端不强写 `up_mbps/down_mbps`（走 BBR）往往比强开 Brutal 峰值更高、更省 CPU。
- **主动探测防护**：HY2 必须配 `masquerade`（例如 `https://www.bing.com`），客户端坚持用证书 SHA-256 指纹钉扎（`fingerprint` / `pinSHA256`），不启用 `skip-cert-verify: true`。
- **防 OOM**：512 MB–1 GB 内存主机开启自动安全更新时，务必配 `512M–1G` Swapfile（`vm.swappiness=10`）。
