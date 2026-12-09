# DNS-Alice-Unlock Alpine Lite V1.0.0

独立 Alpine Linux / OpenRC / dnsmasq 管理脚本，不修改 Debian/Ubuntu 原版脚本。

## 安装
以 root 登录 Alpine 服务器。需已安装 curl；若缺少，先执行 `apk add curl`。

```sh
curl -fsSL --proto '=https' --proto-redir '=https' https://raw.githubusercontent.com/zbklk/DNS-Alice-Unlock/main/dns-unlock-alpine.sh -o /root/dns-unlock-alpine.sh.new && sh -n /root/dns-unlock-alpine.sh.new && chmod 755 /root/dns-unlock-alpine.sh.new && mv /root/dns-unlock-alpine.sh.new /root/dns-unlock-alpine.sh && /root/dns-unlock-alpine.sh
```

选择 1 安装，8 查看状态，9 查询测试。后续可用 `ddns`（仅在该快捷命令未被占用时创建）。

## 上游与安全
默认使用安装前 /etc/resolv.conf 的 DNS；阿里云通常为 100.100.2.136 和 100.100.2.138。默认仅监听 127.0.0.1:53，不需要开放公网 DNS。共用仓库 dnsmasq.conf 的域名分流规则，并过滤掉非分流指令。选项 4 可把 HK/SG 上游替换为自己的 AdGuard Home 数值 IP（可带 #端口）；确保远端 DNS 已允许本机查询。选项 3 可自定义默认 DNS，但云服务器建议保留原值，未知私有 DNS 区域可能依赖原始 DNS。仅支持普通 DNS 上游，不直接支持 DoH/DoT URL。

## 管理与恢复
选项 2 更新域名规则并保留上游；6 停止服务、恢复原始 DNS 并取消自启；11 卸载；12 更新管理脚本。备份位于 /var/lib/dns-alice-alpine。安装不会接管已有的 dnsmasq 或被占用的 53 端口。系统 DNS 未锁定，DHCP/云平台可能在续租或重启时覆盖，届时用选项 5 重新应用。sing-box 若指定独立 DNS，需要另行配置使用本机解析器；DNS 查询成功不代表应用必然可访问。

首版需在实际 Alpine 实例进行安装与重启验证。若出现解析故障，优先通过控制台/现有 SSH 会话选择 6 恢复。
