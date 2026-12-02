# DNS 流媒体一键分流脚本

**支持操作系统**: Debian & Ubuntu

## 项目简介

该脚本旨在帮助用户通过 **解锁 DNS** 实现快速的 DNS 分流与全局 DNS 替换。只需简单的几个步骤，即可轻松配置与解锁  VPS 流媒体。适用于 VPS 用户，支持一键配置，无需复杂设置。

## 使用指南

### 步骤 1: 注册 Alice 账号 (适用于没有解锁DNS IP的用户)
1. 访问 [Alice DNS 官网](https://app.alice.ws) 进行注册。
2. 在注册后，将您的 VPS IP 地址添加至 Alice 白名单。
   > **注意**：此过程可能需要 3-5 分钟生效。

### 步骤 2: 运行一键分流脚本
1. 下载并运行以下脚本：

   ```bash
   wget -O /root/dns-unlock.sh https://raw.githubusercontent.com/zbklk/DNS-Alice-Unlock/main/dns-unlock.sh && chmod +x /root/dns-unlock.sh && /root/dns-unlock.sh
   ```

安装完成后，可以直接运行 `ddns` 再次进入管理菜单。

### 使用其他 Fork 或分支

本版本默认从 `zbklk/DNS-Alice-Unlock` 下载配置和更新脚本。如需临时使用其他 Fork 或分支，可以这样运行：

```bash
DNS_UNLOCK_REPO="其他用户名/DNS-Alice-Unlock" DNS_UNLOCK_BRANCH="main" /root/dns-unlock.sh
```

菜单 `2-1` 将从指定仓库下载 `smartdns.conf`，菜单 `7` 也会从同一仓库更新脚本。

---

### 解锁方式 1-1：DNS 分流模式(dnsmasq)
1. 在脚本菜单中选择 `1-1`。
2. 在安装过程中，支持使用个人解锁DNS。
3. 脚本将自动安装并配置 `dnsmasq`，实现多媒体流量的智能分流。
   - **适用场景**：优化流媒体（如 Netflix、Disney等）访问体验，确保内容加载更快，解锁区域内容。
  
### 选择分流区域（SG / HK）
1. 在脚本菜单中选择 `1-3`，进入分流区域选择界面。
2. 脚本支持自助选择 **SG（新加坡）** 或 **HK（香港）** 区域进行分流优化。
   - **SG（新加坡）**：适用于连接东南亚地区的用户，提供更优的路由和速度。
   - **HK（香港）**：适用于连接香港及周边地区的用户，提供稳定且快速的网络连接。
   - 选择完毕后，脚本将根据选择的区域配置合适的分流策略。

---

### 解锁方式 1-2：DNS 分流模式（smartdns）
1. 在脚本菜单中选择 `2-1`。
2. 按照提示选择是否替换 HK、SG 解锁 DNS；两者可填写同一个有效 IPv4 地址。
3. 脚本会根据 VPS 架构安装 SmartDNS 官方最新稳定版本，并在替换配置前自动备份。
4. 只有 SmartDNS 成功启动并监听 53 端口后，脚本才会把系统 DNS 指向 `127.0.0.1`。
   - **适用场景**：优化流媒体（如 Netflix、Disney等）访问体验，确保内容加载更快，解锁区域内容。

---

### 解锁方式 2：全局 DNS 替换模式
1. 在脚本菜单中选择 `3-3`。
2. 填写解锁DNS IP ；
3. 系统 DNS 将被替换为 解锁 DNS，全局启用。
   - **适用场景**：需要整体优化网络解析速度，提升所有已解锁自媒体请求。

---

### 流媒体解锁检测

主菜单选择 `4` 后，脚本会从 `https://unlock.icmp.ing/scripts/test.sh` 下载并运行快速检测工具。该工具会在 VPS 的 `/usr/bin/unlock-test` 安装检测程序。

---


## V1.5.0（2026-12-02）SmartDNS 升级

- 默认精简配置：186 个独立域名，保留原 HK/SG 分组，新补充 AI 等 11 条规则。
- 全量配置：596 个独立域名，覆盖新版 SNIProxy 的 589 个域名，并保留 SmartDNS 其他原有规则（新增 33 条）。现有配置中的分组优先，不强制切换到 SG。
- 新安装模板仅监听本机 IPv4/IPv6 的 TCP/UDP 53；现有安装保留原监听设置。若确实需要远程解析，请手动配置监听并仅允许授权客户端访问，禁止公网开放递归。
- 菜单 2-1：安装并配置；2-4：补齐全量域名（保留现有配置和上游）；2-5：只修改指定的 HK/SG 上游（保留分流规则）；2-6：更新官方 SmartDNS 核心；2-7：查看状态及本机解析验证。
- HK、SG 均接受 IPv4、IPv6 或多个以逗号/空格分隔的 IP，留空保留现有组（首次安装留空使用原默认 Alice 地址）。输入应为真实 DNS 上游而不是仅运行 SNIProxy 的服务器；IPv6 地址不用加 CIDR 或端口。
- 配置更新先下载、校验模板及输入，再备份和重启；本机 example.com A 查询失败将尝试恢复配置、原服务和 resolv.conf。配置备份保存在 /etc/smartdns/smartdns.conf.bak.*；升级核心保留配置，并在官方发布提供摘要时校验 SHA-256，但不承诺自动降级软件包。
- 更新管理脚本使用主菜单 7，完整下载、HTTPS 限制、bash -n 校验及备份后再替换。旧版脚本也可使用下方命令安全更新。

```bash
curl -fsSL --proto '=https' --proto-redir '=https' https://raw.githubusercontent.com/zbklk/DNS-Alice-Unlock/main/dns-unlock.sh -o /root/dns-unlock.sh.new && bash -n /root/dns-unlock.sh.new && chmod 755 /root/dns-unlock.sh.new && mv /root/dns-unlock.sh.new /root/dns-unlock.sh && /root/dns-unlock.sh
```

域名更新不保证第三方 DNS 或目标平台实际可用。dnsmasq 和全局 resolv.conf 旧菜单未在本次重构范围内。

### 离线检查（不启动服务、不修改系统 DNS）

```bash
bash -n dns-unlock.sh
python3 -m unittest discover -s tests -v
```

## V1.5.1（2026-12-02）

修复官方 SmartDNS DEB 使用 `Architecture: all` 导致 amd64 等系统误判的问题。保留官方 SHA-256（若提供）、包名、架构标签检查，并额外检查包中的实际 SmartDNS ELF（直接安装路径或官方 bundled launcher 对应的 `/usr/local/lib/smartdns/smartdns`） 类别、字节序及机器类型，拒绝实际架构不匹配的程序。无需修改现有分流配置。
