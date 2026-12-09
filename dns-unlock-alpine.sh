#!/bin/sh
# DNS-Alice-Unlock Alpine Lite | 独立 Alpine/OpenRC 管理脚本
VERSION="1.0.0"
BASE="https://raw.githubusercontent.com/zbklk/DNS-Alice-Unlock/main"
SELF=/root/dns-unlock-alpine.sh
STATE=/var/lib/dns-alice-alpine
CONF=/etc/dnsmasq.conf
RES=/etc/resolv.conf
umask 077
[ "$(id -u)" = 0 ] || { echo "请使用 root 运行"; exit 1; }
grep -qx 'ID=alpine' /etc/os-release || { echo "仅支持 Alpine Linux"; exit 1; }
command -v rc-service >/dev/null && command -v rc-update >/dev/null || { echo "需要 OpenRC"; exit 1; }
for cmd in apk curl; do
    command -v "$cmd" >/dev/null || { echo "缺少 $cmd，请先安装"; exit 1; }
done
mkdir -p /run
LOCK=/run/dns-alice-alpine.lock
mkdir "$LOCK" 2>/dev/null || { echo "另一个管理进程正在运行。若确认无进程，请手动删除 $LOCK"; exit 1; }
WORK=$(mktemp -d /tmp/dns-alice-alpine.XXXXXX) || { rmdir "$LOCK"; exit 1; }
TX=0
err() { printf '[错误] %s\n' "$*" >&2; }
ok() { printf '[OK] %s\n' "$*"; }
fetch() {
    curl -fsSL --proto '=https' --proto-redir '=https' --retry 2 --connect-timeout 10 --max-time 60 "$1" -o "$2"
}
managed() { [ -f "$STATE/ready" ]; }
need() { managed || { err "请先选择 1 安装"; return 1; }; }
active() { rc-service dnsmasq status >/dev/null 2>&1; }
restart_service() { if active; then rc-service dnsmasq restart; else rc-service dnsmasq start; fi; }
enabled() { [ -L /etc/runlevels/default/dnsmasq ]; }
copy_replace() {
    # 保留原始符号链接或文件；在相同目录内替换
    local tmp
    tmp=$(mktemp -d /etc/.dns-alice.XXXXXX) || return 1
    if ! cp -a "$1" "$tmp/item" || ! mv -f "$tmp/item" "$2"; then
        rm -rf "$tmp"; return 1
    fi
    rmdir "$tmp"
}
restore_resolver() {
    [ -e "$STATE/original.resolv" ] || [ -L "$STATE/original.resolv" ] || return 1
    copy_replace "$STATE/original.resolv" "$RES" || return 1
    # 若原始符号链接目标已消失，使用原始内容避免失去 DNS
    [ -s "$RES" ] || copy_replace "$STATE/original.resolv.text" "$RES"
}
set_local() {
    { echo "nameserver 127.0.0.1"; awk '$1!="nameserver"' "$STATE/original.resolv.text"; } > "$WORK/local.resolv" || return 1
    chmod 644 "$WORK/local.resolv"
    copy_replace "$WORK/local.resolv" "$RES"
}
port_check() {
    if command -v ss >/dev/null; then ss -lntu; else netstat -lntu; fi
}
port_busy() {
    port_check | awk '$1 ~ /^(tcp|udp)/ && ($4 ~ /:53$/ || $5 ~ /:53$/) { found=1 } END { exit !found }'
}
valid_ip() {
    # 仅允许数值 IP，可带 #端口；最终由 dnsmasq 语法检查
    local ip
    ip=$(printf '%s\n' "$1" | cut -d '#' -f1)
    printf '%s\n' "$1" | grep -Eq '^[0-9A-Fa-f:.]+(#[0-9]+)?$' || return 1
    case "$ip" in *.*|*:*) ;; *) return 1;; esac
    case "$ip" in 127.*|0.0.0.0|::|::1|::ffff:127.*|0:0:0:0:0:0:0:1) return 1;; esac
    if command -v ip >/dev/null && ip -o addr show 2>/dev/null | awk '{split($4,a,"/");print a[1]}' | grep -Fxq "$ip"; then return 1; fi
    return 0
}
validate_list() {
    local n=0 addr
    for addr in $1; do valid_ip "$addr" || { err "无效或本机 DNS: $addr"; return 1; }; n=$((n+1)); done
    [ "$n" -ge 1 ] && [ "$n" -le 4 ]
}
cloud_name() {
    if grep -Eq '^nameserver[[:space:]]+100\.100\.2\.(136|138)([[:space:]]|$)' "$STATE/original.resolv.text"; then
        echo "阿里云（依据原始 DNS）"
    elif grep -Eq '^nameserver[[:space:]]+183\.60\.(82\.98|83\.19)([[:space:]]|$)' "$STATE/original.resolv.text"; then
        echo "腾讯云（依据原始 DNS）"
    else
        echo "其他/未知（保留原始 DNS）"
    fi
}
query() {
    local host="$1" server="$2" t
    for t in A AAAA; do
        if dig "$server" "$host" "$t" +time=2 +tries=1 +short 2>/dev/null | grep -Eq '^([0-9]+\.){3}[0-9]+$|^[0-9A-Fa-f:]*:[0-9A-Fa-f:]+$'; then return 0; fi
    done
    return 1
}
probe() {
    local server="$1" host
    for host in github.com $(awk '/^[[:space:]]*https?:\/\// {sub(/^[[:space:]]*https?:\/\//,"");sub(/[\/:].*/,"");print}' /etc/apk/repositories | sort -u); do
        query "$host" "$server" || { err "解析失败: $host ($server)"; return 1; }
    done
}
probe_system() {
    local host
    for host in github.com $(awk '/^[[:space:]]*https?:\/\// {sub(/^[[:space:]]*https?:\/\//,"");sub(/[\/:].*/,"");print}' /etc/apk/repositories | sort -u); do
        # 不指定 DNS，检验实际 /etc/resolv.conf
        dig "$host" A +time=2 +tries=1 +short 2>/dev/null | grep -Eq '^([0-9]+\.){3}[0-9]+$' ||
        dig "$host" AAAA +time=2 +tries=1 +short 2>/dev/null | grep -Eq '^[0-9A-Fa-f:]*:[0-9A-Fa-f:]+$' ||
        { err "系统 DNS 解析失败: $host"; return 1; }
    done
}
build() {
    # 只提取域名分流，不接受远程配置中的监听、DHCP、脚本等指令
    local rules="$1" defaults="$2" hk="$3" sg="$4" out="$5" a d
    validate_list "$defaults" && validate_list "$hk" && validate_list "$sg" || return 1
    {
        printf '%s\n' '# DNS-Alice-Alpine managed' no-resolv bind-interfaces 'listen-address=127.0.0.1' 'cache-size=2048' 'local-ttl=60'
        for a in $defaults; do printf 'server=%s\n' "$a"; done
        # 自定义默认 DNS 时，仍将已知云平台域名及其内网解析交给原始 DNS。
        # 未知的私有 DNS 区域请保留原默认上游，或自行明确添加专用规则。
        for a in $(cat "$STATE/cloud"); do
            case "$a" in
                100.100.2.136|100.100.2.138)
                    for d in aliyun.com aliyuncs.com alibabacloud.com ecs.internal; do printf 'server=/%s/%s\n' "$d" "$a"; done;;
                183.60.82.98|183.60.83.19)
                    for d in tencentyun.com qcloud.com cloud.tencent.com; do printf 'server=/%s/%s\n' "$d" "$a"; done;;
            esac
        done
        awk -v hk="$hk" -v sg="$sg" '
            BEGIN {nh=split(hk,h," ");ns=split(sg,s," ")}
            /^server=\// {
                sub(/[[:space:]]+#.*/,""); sub(/\r$/,"")
                n=split($0,p,"/")
                if(n!=3) {bad=1;next}
                d=p[2]; if(d=="spotifycdn.net,Spotify") d="spotifycdn.net"
                if(d !~ /^[a-zA-Z0-9][a-zA-Z0-9.-]*$/ || d !~ /\./) {bad=1;next}
                if(p[3]=="154.12.177.22") {for(i=1;i<=nh;i++) print "server=/" d "/" h[i]}
                else if(p[3]=="157.20.104.47") {for(i=1;i<=ns;i++) print "server=/" d "/" s[i]}
                else {bad=1;next}
                count++
            }
            END {if(bad || count<10) exit 1}
        ' "$rules" || return 1
    } > "$out" || return 1
    dnsmasq --test -C "$out"
}
rollback() {
    local f
    [ "$TX" = 1 ] || return 0
    TX=0
    err "操作失败，正在恢复之前的配置"
    rc-service dnsmasq stop >/dev/null 2>&1 || :
    if ! copy_replace "$WORK/prev.conf" "$CONF"; then err "配置恢复失败，请检查 $STATE/package.conf"; fi
    for f in rules defaults hk sg; do
        if [ -f "$WORK/prev.$f" ]; then cp "$WORK/prev.$f" "$STATE/$f" || err "状态恢复失败: $f"; else rm -f "$STATE/$f"; fi
    done
    if [ "$WAS_ACTIVE" = 1 ]; then
        if ! rc-service dnsmasq start; then
            err "旧 DNS 服务启动失败，改用原始系统 DNS"
            restore_resolver || err "请手工恢复 $STATE/original.resolv.text"
        else
            copy_replace "$WORK/prev.resolv" "$RES" || restore_resolver
        fi
    else
        copy_replace "$WORK/prev.resolv" "$RES" || restore_resolver
    fi
    if [ "$WAS_ENABLED" = 1 ]; then rc-update add dnsmasq default >/dev/null 2>&1 || :; else rc-update del dnsmasq default >/dev/null 2>&1 || :; fi
}
cleanup() { rollback; rm -rf "$WORK"; rmdir "$LOCK" 2>/dev/null || :; }
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
apply() {
    local rules="$1" defaults="$2" hk="$3" sg="$4" f
    build "$rules" "$defaults" "$hk" "$sg" "$WORK/candidate" || { err "配置生成或语法检查失败，未修改 DNS"; return 1; }
    if ! active && port_busy; then err "53 端口已占用，未修改 DNS"; return 1; fi
    rm -f "$WORK/prev.conf" "$WORK/prev.resolv"
    cp -a "$CONF" "$WORK/prev.conf" && cp -a "$RES" "$WORK/prev.resolv" || return 1
    for f in rules defaults hk sg; do
        rm -f "$WORK/prev.$f"
        if [ -f "$STATE/$f" ]; then cp "$STATE/$f" "$WORK/prev.$f" || return 1; fi
    done
    WAS_ACTIVE=0; active && WAS_ACTIVE=1
    WAS_ENABLED=0; enabled && WAS_ENABLED=1
    TX=1
    chmod 644 "$WORK/candidate"
    if ! copy_replace "$WORK/candidate" "$CONF" ||
       ! restart_service ||
       ! probe @127.0.0.1 ||
       ! set_local ||
       ! probe_system ||
       ! rc-update add dnsmasq default; then rollback; return 1; fi
    # 设置存档与已验证的配置一起保留，更新失败不会覆盖自定义上游
    if ! cp "$rules" "$STATE/rules" ||
       ! printf '%s\n' "$defaults" > "$STATE/defaults" ||
       ! printf '%s\n' "$hk" > "$STATE/hk" ||
       ! printf '%s\n' "$sg" > "$STATE/sg"; then
        err "设置存档失败"; rollback; return 1
    fi
    TX=0
    ok "已应用 DNS 分流；系统及软件源域名解析通过"
}
fresh() {
    if [ ! -d "$STATE" ]; then
        if apk info -e dnsmasq >/dev/null 2>&1 || port_busy || [ -e "$CONF" ]; then
            err "发现已有 dnsmasq 配置/软件或 53 端口占用，不自动接管"; return 1
        fi
        mkdir -m 700 "$STATE" || return 1
        if ! cp -a "$RES" "$STATE/original.resolv" || ! cat "$RES" > "$STATE/original.resolv.text"; then
            rm -rf "$STATE"; return 1
        fi
        awk '$1=="nameserver" {print $2}' "$STATE/original.resolv.text" > "$STATE/cloud"
        if ! validate_list "$(tr '\n' ' ' < "$STATE/cloud")"; then
            err "原始 DNS 为空或含本地解析器，请人工处理"; rm -rf "$STATE"; return 1
        fi
        touch "$STATE/prepared"
    fi
    [ -f "$STATE/prepared" ] || { err "状态目录不完整，停止"; return 1; }
    if ! managed; then
        apk add dnsmasq dnsmasq-openrc bind-tools || { err "软件安装失败，可修复后重试"; return 1; }
        [ -f "$CONF" ] || touch "$CONF"
        cp -a "$CONF" "$STATE/package.conf" || return 1
        printf '%s\n' "$(tr '\n' ' ' < "$STATE/cloud" | xargs)" > "$STATE/defaults"
        printf '%s\n' 154.12.177.22 > "$STATE/hk"
        printf '%s\n' 157.20.104.47 > "$STATE/sg"
        touch "$STATE/ready"
    fi
}
install() {
    if managed && [ -s "$STATE/rules" ]; then
        echo "已安装，请使用 2 更新规则或 5 启动"; return 0
    fi
    # 先下载规则，避免联网失败后修改系统
    fetch "$BASE/dnsmasq.conf" "$WORK/new.rules" || { err "规则下载失败"; return 1; }
    fresh || return 1
    apply "$WORK/new.rules" "$(cat "$STATE/defaults")" "$(cat "$STATE/hk")" "$(cat "$STATE/sg")"
}
reapply() {
    need && [ -s "$STATE/rules" ] || { err "请先完成安装"; return 1; }
    cp "$STATE/rules" "$WORK/new.rules" || return 1
    apply "$WORK/new.rules" "$1" "$2" "$3"
}
update_rules() {
    need || return 1
    fetch "$BASE/dnsmasq.conf" "$WORK/new.rules" || { err "规则下载失败"; return 1; }
    apply "$WORK/new.rules" "$(cat "$STATE/defaults")" "$(cat "$STATE/hk")" "$(cat "$STATE/sg")"
}
edit_default() {
    need || return 1
    echo "当前默认 DNS: $(cat "$STATE/defaults")"
    echo "留空保持原值；输入 auto 恢复原始 DNS；多个 IP 用空格隔开"
    echo "提示：自定义默认 DNS 可能影响未知的私有域名。"
    read -r v || return 1
    case "$v" in '') return 0;; auto) v=$(tr '\n' ' ' < "$STATE/cloud" | xargs);; esac
    reapply "$v" "$(cat "$STATE/hk")" "$(cat "$STATE/sg")"
}
edit_groups() {
    need || return 1
    echo "香港/AdGuard Home 上游 [$(cat "$STATE/hk")]，留空不变:"
    read -r h || return 1
    echo "新加坡/AdGuard Home 上游 [$(cat "$STATE/sg")]，留空不变:"
    read -r s || return 1
    [ -n "$h" ] || h=$(cat "$STATE/hk")
    [ -n "$s" ] || s=$(cat "$STATE/sg")
    reapply "$(cat "$STATE/defaults")" "$h" "$s"
}
start_dns() { need && reapply "$(cat "$STATE/defaults")" "$(cat "$STATE/hk")" "$(cat "$STATE/sg")"; }
stop_dns() {
    need || return 1
    restore_resolver || return 1
    if active; then rc-service dnsmasq stop || return 1; fi
    if enabled; then rc-update del dnsmasq default || return 1; fi
    ok "已停止 DNS 分流并恢复原始 DNS"
}
status_dns() {
    echo "版本: $VERSION"
    if managed; then
        echo "环境: $(cloud_name)"
        echo "默认: $(cat "$STATE/defaults") | HK: $(cat "$STATE/hk") | SG: $(cat "$STATE/sg")"
        rc-service dnsmasq status || :
        enabled && echo "开机自启: 开" || echo "开机自启: 关"
        if active; then probe @127.0.0.1 && ok "本机 DNS 正常"; fi
        echo "系统 DNS:"; cat "$RES"
        grep -q '^nameserver 127\.0\.0\.1$' "$RES" || echo "提示：系统当前未使用 dnsmasq，可能已停止或被 DHCP 覆盖"
    else echo "尚未安装"; fi
    port_check | grep ':53 ' || :
}
test_dns() {
    need && active || { err "请先启动 DNS"; return 1; }
    local d
    for d in github.com mirrors.aliyun.com chatgpt.com netflix.com hbo.com; do
        echo "=== $d ==="
        dig @127.0.0.1 "$d" A +time=3 +tries=1 +noall +comments +answer
    done
    echo "以上仅验证 DNS 解析，不能证明应用实际可访问或地区解锁。"
}
uninstall() {
    need || return 1
    echo "卸载本脚本管理的 dnsmasq，恢复安装前的 DNS？[y/N]"
    read -r v || return 1
    case "$v" in y|Y) ;; *) return 0;; esac
    restore_resolver || { err "恢复 DNS 失败，停止卸载"; return 1; }
    if active; then rc-service dnsmasq stop || return 1; fi
    if enabled; then rc-update del dnsmasq default || return 1; fi
    copy_replace "$STATE/package.conf" "$CONF" || return 1
    apk del dnsmasq dnsmasq-openrc || { err "卸载失败，保留备份"; return 1; }
    rm -rf "$STATE"
    ok "已卸载 dnsmasq 并恢复原始 DNS；保留管理脚本及共享依赖"
}
self_update() {
    fetch "$BASE/dns-unlock-alpine.sh" "$WORK/self.new" &&
    grep -q '^#!/bin/sh$' "$WORK/self.new" &&
    sh -n "$WORK/self.new" || { err "下载或语法检查失败"; return 1; }
    chmod 755 "$WORK/self.new" && copy_replace "$WORK/self.new" "$SELF" || return 1
    ok "管理脚本已更新，请重新运行 ddns 或 $SELF"
    exit 0
}
if [ -x "$SELF" ] && [ ! -e /usr/local/bin/ddns ] && [ ! -L /usr/local/bin/ddns ]; then
    mkdir -p /usr/local/bin && ln -s "$SELF" /usr/local/bin/ddns
fi
while :; do
    printf '\nDNS-Alice-Unlock Alpine Lite V%s\n' "$VERSION"
    echo "1. 安装并配置 DNS 分流"
    echo "2. 更新 DNS 分流规则（保留上游）"
    echo "3. 修改默认上游 DNS"
    echo "4. 修改香港 / 新加坡上游 DNS（可填 AdGuard Home IP）"
    echo "5. 启动 DNS 分流"
    echo "6. 停止 DNS 分流并恢复系统 DNS"
    echo "7. 重启 DNS 分流"
    echo "8. 查看运行状态"
    echo "9. DNS 解析测试"
    echo "10. 查看 53 端口占用"
    echo "11. 卸载并恢复原始 DNS"
    echo "12. 更新管理脚本"
    echo "0. 退出"
    printf '请选择 [0-12]: '
    read -r choice || exit 0
    case "$choice" in
        1) install;; 2) update_rules;; 3) edit_default;; 4) edit_groups;;
        5|7) start_dns;; 6) stop_dns;; 8) status_dns;; 9) test_dns;;
        10) port_check;; 11) uninstall;; 12) self_update;; 0) exit 0;;
        *) echo "无效选项";;
    esac
done
