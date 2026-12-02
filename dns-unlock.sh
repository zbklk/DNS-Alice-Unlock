#!/bin/bash

# 一键管理和配置 dnsmasq 脚本
# 请确保使用 root 权限运行此脚本

# 脚本版本和更新时间
VERSION="V_1.5.1"
LAST_UPDATED="2026-12-02"

# Fork 后只需修改下面的默认仓库，或在运行时设置 DNS_UNLOCK_REPO/DNS_UNLOCK_BRANCH。
REPO_SLUG="${DNS_UNLOCK_REPO:-zbklk/DNS-Alice-Unlock}"
REPO_BRANCH="${DNS_UNLOCK_BRANCH:-main}"
RAW_BASE_URL="https://raw.githubusercontent.com/${REPO_SLUG}/${REPO_BRANCH}"
SMARTDNS_CONFIG_FILE="/etc/smartdns/smartdns.conf"
SMARTDNS_STATE_DIR="/var/lib/dns-alice-unlock"
UNLOCK_TEST_URL="https://unlock.icmp.ing/scripts/test.sh"

# 检查是否以 root 身份运行6
if [ "$EUID" -ne 0 ]; then
  echo -e "\033[31m[错误] 请以 root 权限运行此脚本！\033[0m"
  exit 1
fi

# 检查系统是否为 Debian/Ubuntu
if ! grep -Ei 'debian|ubuntu' /etc/os-release > /dev/null; then
  echo -e "\033[31m[错误] 此脚本仅适用于 Debian 和 Ubuntu 系统！\033[0m"
  exit 1
fi

# 检查 curl 和 jq 是否安装，未安装则自动安装
if ! command -v curl &> /dev/null; then
    echo -e "\033[31mcurl 未安装，正在安装...\033[0m"
    apt-get update && apt-get install -y curl
fi

if ! command -v jq &> /dev/null; then
    echo -e "\033[31mjq 未安装，正在安装...\033[0m"
    apt-get update && apt-get install -y jq
fi

# 指定配置文件的下载地址
CONFIG_URL="${RAW_BASE_URL}/dnsmasq.conf"
CONFIG_FILE="/etc/dnsmasq.conf"
SCRIPT_NAME="dns-unlock.sh"
SCRIPT_PATH="/root/$SCRIPT_NAME"
SYMLINK_PATH="/usr/local/bin/ddns"
AUTHOR="Jimmydada"

# 检查并创建 ddns 快捷命令（符号链接）
create_symlink() {
  if [ ! -f "$SYMLINK_PATH" ]; then
    echo -e "\033[1;32m首次运行，创建快捷命令 ddns...\033[0m"
    ln -sf "$SCRIPT_PATH" "$SYMLINK_PATH"
    chmod +x "$SYMLINK_PATH"
    echo -e "\033[1;32m快捷命令 ddns 创建成功！\033[0m"
  else
    echo -e "\033[1;33m快捷指令 ddns 快速进入设置\033[0m"
  fi
}

# 获取当前外部IP地址和所属地区
IP_INFO=$(curl -fsSL --proto '=https' --proto-redir '=https' --connect-timeout 5 --max-time 10 https://ipinfo.io/json 2>/dev/null || printf '{}')
IP_ADDRESS=$(echo $IP_INFO | jq -r '.ip')
REGION=$(echo $IP_INFO | jq -r '.region')


# 执行检查和创建符号链接的操作
create_symlink

run_unlock_test() {
  local installer exit_code

  installer=$(mktemp /tmp/unlock-test.XXXXXX.sh) || {
    echo -e "\033[31m[错误] 无法创建流媒体检测临时文件。\033[0m"
    return 1
  }

  echo -e "\033[1;34m正在下载快速流媒体检测脚本...\033[0m"
  if ! curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --retry 3 \
    --connect-timeout 10 --max-time 60 "$UNLOCK_TEST_URL" -o "$installer"; then
    echo -e "\033[31m[错误] 检测脚本下载失败，请检查网络或脚本地址。\033[0m"
    rm -f "$installer"
    return 1
  fi

  if [ ! -s "$installer" ] || ! head -n 1 "$installer" | grep -q '^#!'; then
    echo -e "\033[31m[错误] 下载内容不是有效的 Shell 脚本，已停止执行。\033[0m"
    rm -f "$installer"
    return 1
  fi

  bash "$installer"
  exit_code=$?
  rm -f "$installer"
  return "$exit_code"
}

ensure_lsof() {
  if command -v lsof >/dev/null 2>&1; then
    return 0
  fi

  echo -e "\033[1;33m检测到 lsof 未安装，正在自动安装...\033[0m"
  if ! apt-get update || ! DEBIAN_FRONTEND=noninteractive apt-get install -y lsof; then
    echo -e "\033[31m[错误] lsof 安装失败，请检查网络或系统软件源。\033[0m"
    return 1
  fi

  if ! command -v lsof >/dev/null 2>&1; then
    echo -e "\033[31m[错误] lsof 安装完成后仍无法调用，请手动检查。\033[0m"
    return 1
  fi

  echo -e "\033[1;32mlsof 安装成功，正在重新检查端口...\033[0m"
}

# 只报告端口占用情况，不停止服务或终止进程。
check_port_usage() {
  local port="$1"
  local tcp_output udp_output

  ensure_lsof || return 1
  echo -e "\033[1;34m检查端口 $port 的占用情况...\033[0m"

  tcp_output=$(lsof -nP -iTCP:"$port" -sTCP:LISTEN 2>/dev/null || true)
  udp_output=$(lsof -nP -iUDP:"$port" 2>/dev/null | \
    awk -v port="$port" 'NR == 1 {header=$0; next} $9 !~ /->/ && $9 ~ (":" port "$") {if (!shown) {print header; shown=1}; print}' || true)

  if [ -z "$tcp_output" ] && [ -z "$udp_output" ]; then
    echo -e "\033[1;32m端口 $port 未被占用。\033[0m"
    return 0
  fi

  echo -e "\033[1;33m端口 $port 被以下进程占用：\033[0m"
  if [ -n "$tcp_output" ]; then
    echo -e "\033[1;36m[TCP 监听]\033[0m"
    printf '%s\n' "$tcp_output"
  fi
  if [ -n "$udp_output" ]; then
    echo -e "\033[1;36m[UDP 监听]\033[0m"
    printf '%s\n' "$udp_output"
  fi
}

# 公共函数：检查端口占用并释放
check_and_release_port() {
  local port=$1
  ensure_lsof || return 1
  echo -e "\033[1;34m检查端口 $port 的占用情况...\033[0m"

  # 检查端口是否被占用
  if lsof -i :$port | grep -q LISTEN; then
    echo -e "\033[31m端口 $port 被以下进程占用：\033[0m"
    lsof -i :$port

    # 检查是否是由 smartdns 占用
    if lsof -i :$port | grep -q 'smartdns'; then
      echo -e "\033[33msmartdns 服务正在占用端口 $port，尝试停止服务...\033[0m"
      systemctl stop smartdns && systemctl disable smartdns
      if [ $? -eq 0 ]; then
        echo -e "\033[1;32msmartdns 服务已成功停止。\033[0m"
      else
        echo -e "\033[31m[错误] 无法停止 smartdns 服务，请手动检查。\033[0m"
      fi
    fi

    # 检查是否是由 dnsmasq 占用
    if lsof -i :$port | grep -q 'dnsmasq'; then
      echo -e "\033[33mdnsmasq 服务正在占用端口 $port，尝试停止服务...\033[0m"
      systemctl stop dnsmasq && systemctl disable dnsmasq
      if [ $? -eq 0 ]; then
        echo -e "\033[1;32mdnsmasq 服务已成功停止。\033[0m"
      else
        echo -e "\033[31m[错误] 无法停止 dnsmasq 服务，请手动检查。\033[0m"
      fi
    fi

    # 检测并处理 systemd-resolved 服务
    if systemctl is-active --quiet systemd-resolved; then
        echo -e "\033[33m检测到 systemd-resolved 正在运行，占用端口 $port。\033[0m"
        echo -e "\033[33m尝试停止 systemd-resolved 服务...\033[0m"
        systemctl stop systemd-resolved
        systemctl disable systemd-resolved
        echo -e "\033[1;32m[成功] systemd-resolved 服务已停止并禁用。\033[0m"
    else
        echo -e "\033[1;32msystemd-resolved 服务未运行。\033[0m"
    fi

    # 检测其他未知进程并尝试终止
    echo -e "\033[33m尝试关闭端口 $port 的其他占用进程...\033[0m"
    lsof -i :$port | awk 'NR>1 {print $2}' | xargs -r kill -9
    echo -e "\033[1;32m端口 $port 已释放。\033[0m"
  else
    echo -e "\033[1;32m端口 $port 未被占用。\033[0m"
  fi
}

# 记录被 SmartDNS 替代的系统服务状态，卸载时按原状态恢复。
record_service_state() {
  local service="$1"
  mkdir -p "$SMARTDNS_STATE_DIR"
  if [ ! -f "$SMARTDNS_STATE_DIR/${service}.state" ]; then
    {
      systemctl is-enabled "$service" 2>/dev/null || true
      systemctl is-active "$service" 2>/dev/null || true
    } > "$SMARTDNS_STATE_DIR/${service}.state"
  fi
}

stop_known_dns_service() {
  local service="$1"
  record_service_state "$service"
  echo -e "\033[1;33m停止占用 53 端口的 $service 服务...\033[0m"
  systemctl stop "$service" || return 1
  systemctl disable "$service" >/dev/null 2>&1 || true
}

port_53_listener_pids() {
  {
    lsof -t -nP -iTCP:53 -sTCP:LISTEN 2>/dev/null
    lsof -nP -iUDP:53 2>/dev/null | awk 'NR > 1 && $9 !~ /->/ && $9 ~ /:53$/ {print $2}'
  } | sort -u
}

show_port_53_listeners() {
  lsof -nP -iTCP:53 -sTCP:LISTEN 2>/dev/null || true
  lsof -nP -iUDP:53 2>/dev/null | awk 'NR == 1 || ($9 !~ /->/ && $9 ~ /:53$/)' || true
}

check_port_53_is_manageable() {
  local pid process pids

  pids=$(port_53_listener_pids)
  for pid in $pids; do
    process=$(ps -p "$pid" -o comm= 2>/dev/null | xargs)
    case "$process" in
      smartdns|dnsmasq|systemd-resolve|systemd-resolved) ;;
      *)
        echo -e "\033[31m[错误] 端口 53 被未知进程占用，现有配置未改动：\033[0m"
        show_port_53_listeners
        return 1
        ;;
    esac
  done
}

# 仅停止已知 DNS 服务。遇到未知进程时中止，避免误杀业务进程。
stop_services_using_port_53() {
  local pid process pids

  pids=$(port_53_listener_pids)
  if [ -z "$pids" ]; then
    echo -e "\033[1;32m端口 53 未被占用，可以继续配置。\033[0m"
    return 0
  fi

  for pid in $pids; do
    process=$(ps -p "$pid" -o comm= 2>/dev/null | xargs)
    case "$process" in
      smartdns)
        systemctl stop smartdns || return 1
        ;;
      dnsmasq)
        stop_known_dns_service dnsmasq || return 1
        ;;
      systemd-resolve|systemd-resolved)
        stop_known_dns_service systemd-resolved || return 1
        ;;
      *)
        echo -e "\033[31m[错误] 端口 53 被未知进程占用，已停止安装以避免误杀：\033[0m"
        show_port_53_listeners
        echo -e "\033[1;33m请先确认并手动处理该服务，然后重新运行。\033[0m"
        return 1
        ;;
    esac
  done

  if [ -n "$(port_53_listener_pids)" ]; then
    echo -e "\033[31m[错误] 端口 53 仍被占用，未继续安装。\033[0m"
    show_port_53_listeners
    return 1
  fi
}

backup_resolv_conf_once() {
  mkdir -p "$SMARTDNS_STATE_DIR"
  if [ -e "$SMARTDNS_STATE_DIR/resolv.conf" ] || [ -L "$SMARTDNS_STATE_DIR/resolv.conf" ]; then
    return 0
  fi

  chattr -i /etc/resolv.conf >/dev/null 2>&1 || true
  if [ -L /etc/resolv.conf ]; then
    readlink /etc/resolv.conf > "$SMARTDNS_STATE_DIR/resolv.conf.link"
    cp -L /etc/resolv.conf "$SMARTDNS_STATE_DIR/resolv.conf"
  else
    cp -a /etc/resolv.conf "$SMARTDNS_STATE_DIR/resolv.conf"
  fi
}

use_smartdns_as_system_resolver() {
  backup_resolv_conf_once || return 1
  chattr -i /etc/resolv.conf >/dev/null 2>&1 || true
  rm -f /etc/resolv.conf
  printf 'nameserver 127.0.0.1\noptions timeout:2 attempts:2\n' > /etc/resolv.conf || return 1

  echo -e "\033[1;34m是否锁定 /etc/resolv.conf，防止云平台或网络服务覆盖？[y/N]\033[0m"
  read -r lock_resolv
  if [[ "$lock_resolv" =~ ^[Yy]$ ]]; then
    chattr +i /etc/resolv.conf || return 1
    echo -e "\033[1;32m/etc/resolv.conf 已锁定。\033[0m"
  fi
}

restore_resolv_conf() {
  local link_target
  chattr -i /etc/resolv.conf >/dev/null 2>&1 || true
  rm -f /etc/resolv.conf

  if [ -f "$SMARTDNS_STATE_DIR/resolv.conf.link" ]; then
    link_target=$(cat "$SMARTDNS_STATE_DIR/resolv.conf.link")
    ln -s "$link_target" /etc/resolv.conf
  elif [ -f "$SMARTDNS_STATE_DIR/resolv.conf" ]; then
    cp -a "$SMARTDNS_STATE_DIR/resolv.conf" /etc/resolv.conf
  else
    printf 'nameserver 1.1.1.1\nnameserver 8.8.8.8\n' > /etc/resolv.conf
  fi
}

restore_recorded_service() {
  local service="$1"
  local state_file="$SMARTDNS_STATE_DIR/${service}.state"
  [ -f "$state_file" ] || return 0

  if grep -qx 'enabled' "$state_file"; then
    systemctl enable "$service" >/dev/null 2>&1 || true
  fi
  if grep -qx 'active' "$state_file"; then
    systemctl start "$service" >/dev/null 2>&1 || true
  fi
}


# 公共函数：设置 resolv.conf 并锁定
set_and_lock_resolv_conf() {
  local nameserver=$1
  echo -e "\033[1;34m备份 /etc/resolv.conf 文件...\033[0m"
  cp /etc/resolv.conf /etc/resolv.conf.bak 2>/dev/null
  echo -e "\033[1;34m删除旧的 /etc/resolv.conf 并创建新文件...\033[0m"
  rm -f /etc/resolv.conf
  echo "nameserver $nameserver" > /etc/resolv.conf
  echo -e "\033[1;34m锁定 /etc/resolv.conf 文件...\033[0m"
  chattr +i /etc/resolv.conf
  echo -e "\033[1;32m操作成功！当前 nameserver 已设置为 $nameserver 并已锁定。\033[0m"
}

# 公共函数 - 更新系统和包管理器
update_system() {
    echo -e "\033[1;33m正在更新系统和包管理器...\033[0m"
    apt-get update -y && apt-get upgrade -y
    if [ $? -eq 0 ]; then
        echo -e "\033[1;32m系统和包管理器已更新至最新版本！\033[0m"
    else
        echo -e "\033[31m更新系统和包管理器失败，请检查网络或权限。\033[0m"
        exit 1
    fi
}

# 公共函数 - 检测并安装必要软件
check_and_install_software() {
    for software in curl lsof; do
        if ! command -v $software &> /dev/null; then
            echo -e "\033[1;33m检测到 $software 未安装，正在安装...\033[0m"
            apt-get update && apt-get install -y "$software"
            if [ $? -eq 0 ]; then
                echo -e "\033[1;32m$software 安装成功！\033[0m"
            else
                echo -e "\033[31m安装 $software 失败，请检查网络或权限。\033[0m"
                exit 1
            fi
        else
            echo -e "\033[1;32m$software 已安装。\033[0m"
        fi
    done
}

# Official release packages use Architecture: all even for arch-specific ELF binaries.
validate_smartdns_deb() (
  local deb="$1" expected="$2" pkg arch work
  pkg=$(dpkg-deb -f "$deb" Package) || return 1
  arch=$(dpkg-deb -f "$deb" Architecture) || return 1
  echo "[INFO] DEB Package=$pkg Architecture=$arch，系统架构=$expected"
  [ "$pkg" = smartdns ] || return 1
  [ "$arch" = "$expected" ] || [ "$arch" = all ] || return 1
  work=$(mktemp -d /tmp/smartdns-verify.XXXXXXXX) || return 1
  trap 'rm -rf -- "$work"' EXIT
  dpkg-deb -x "$deb" "$work" || return 1
  local binary="$work/usr/sbin/smartdns"
  # Upstream bundled releases link /usr/sbin/smartdns to a launcher; verify the bundled ELF instead.
  if [ -L "$binary" ]; then
    [ "$(readlink "$binary")" = /usr/local/lib/smartdns/run-smartdns ] || return 1
    binary="$work/usr/local/lib/smartdns/smartdns"
  fi
  [ -f "$binary" ] && [ ! -L "$binary" ] || return 1
  python3 - "$binary" "$expected" <<'PY'
import sys, struct
expected = {
    "amd64": (2,1,62), "arm64": (2,1,183), "armhf": (1,1,40),
    "i386": (1,1,3), "mips": (1,2,8), "mipsel": (1,1,8)
}
with open(sys.argv[1], "rb") as f:
    header = f.read(64)
if len(header) < 20 or header[:4] != b"\x7fELF" or header[5] not in (1,2):
    sys.exit("Invalid ELF header")
actual = (header[4], header[5], struct.unpack_from("<H" if header[5]==1 else ">H", header, 18)[0])
if actual != expected.get(sys.argv[2]):
    sys.exit(f"ELF architecture mismatch: {actual}, expected {expected.get(sys.argv[2])}")
print("[OK] SmartDNS ELF architecture matches " + sys.argv[2])
PY
)

install_smartdns() {
  local dpkg_arch release_arch metadata deb_url temp_deb old_version new_version asset_digest rc=0
  local mode="${1:-install}"

  if [ "$mode" != upgrade ] && command -v smartdns >/dev/null 2>&1; then
    echo -e "\033[1;32mSmartDNS 已安装：$(smartdns -v 2>/dev/null | head -n 1)\033[0m"
    return 0
  fi

  dpkg_arch=$(dpkg --print-architecture)
  case "$dpkg_arch" in
    amd64) release_arch="x86_64" ;;
    arm64) release_arch="aarch64" ;;
    armhf) release_arch="arm" ;;
    i386) release_arch="x86" ;;
    mips) release_arch="mips" ;;
    mipsel) release_arch="mipsel" ;;
    *)
      echo -e "\033[31m[错误] 暂不支持当前架构：$dpkg_arch\033[0m"
      return 1
      ;;
  esac

  metadata=$(mktemp /tmp/smartdns-release.XXXXXX.json) || return 1
  temp_deb=$(mktemp /tmp/smartdns.XXXXXX.deb) || {
    rm -f "$metadata"
    return 1
  }

  echo -e "\033[1;34m正在查询 SmartDNS 官方最新稳定版本（架构：$dpkg_arch）...\033[0m"
  if curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --retry 3 \
    --connect-timeout 10 --max-time 60 \
    "https://api.github.com/repos/pymumu/smartdns/releases/latest" -o "$metadata"; then
    deb_url=$(jq -r --arg arch "$release_arch" \
      '.assets[] | select(.name | endswith("." + $arch + "-debian-all.deb")) | .browser_download_url' \
      "$metadata" | head -n 1)
  fi

  if [ -n "$deb_url" ] && [ "$deb_url" != "null" ] && \
    curl --proto '=https' --proto-redir '=https' --fail --location --show-error --retry 3 \
      --connect-timeout 10 --max-time 300 "$deb_url" -o "$temp_deb" && \
    dpkg-deb --info "$temp_deb" >/dev/null 2>&1; then
    asset_digest=$(jq -r --arg url "$deb_url" '.assets[] | select(.browser_download_url == $url) | .digest // empty' "$metadata" | head -n 1)
    if [ -n "$asset_digest" ]; then
      if [[ ! "$asset_digest" =~ ^sha256:[0-9a-fA-F]{64}$ ]] || ! printf '%s  %s\n' "${asset_digest#sha256:}" "$temp_deb" | sha256sum -c -; then
        echo "[ERROR] 官方安装包摘要校验失败。"
        rm -f "$metadata" "$temp_deb"; return 1
      fi
    else
      echo "[INFO] 官方发布未提供摘要，已执行 HTTPS 和软件包元数据检查。"
    fi
    if ! validate_smartdns_deb "$temp_deb" "$dpkg_arch"; then
      echo "[ERROR] 安装包名称、DEB 架构或实际 ELF 架构校验失败。"
      rm -f "$metadata" "$temp_deb"; return 1
    fi
    old_version=$(dpkg-query -W -f='${Version}' smartdns 2>/dev/null || true)
    new_version=$(dpkg-deb -f "$temp_deb" Version)
    if [ -n "$old_version" ] && ! dpkg --compare-versions "$new_version" gt "$old_version"; then
      echo "[INFO] 当前软件包 $old_version 不低于官方包 $new_version，未降级。"
      rm -f "$metadata" "$temp_deb"; return 0
    fi
    echo "[INFO] 正在安装官方 SmartDNS 软件包 $new_version ..."
    DEBIAN_FRONTEND=noninteractive apt-get install --no-remove -y -o Dpkg::Options::=--force-confold "$temp_deb" || rc=$?
  elif [ "$mode" = upgrade ]; then
    echo "[ERROR] 无法下载匹配的官方包，未尝试降级或替换。"
    rc=1
  else
    echo "[INFO] 未能获取匹配的官方安装包，改用系统软件源。"
    (apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y smartdns) || rc=$?
  fi

  rm -f "$metadata" "$temp_deb"
  [ "$rc" -eq 0 ] || return "$rc"

  if ! command -v smartdns >/dev/null 2>&1; then
    echo -e "\033[31m[错误] SmartDNS 安装失败，请检查网络和系统软件源。\033[0m"
    return 1
  fi

  echo -e "\033[1;32mSmartDNS 安装成功：$(smartdns -v 2>/dev/null | head -n 1)\033[0m"
}

is_valid_ipv4() {
  local ip="$1" octet old_ifs

  [[ "$ip" =~ ^[0-9]{1,3}(\.[0-9]{1,3}){3}$ ]] || return 1
  old_ifs="$IFS"
  IFS='.'
  set -- $ip
  IFS="$old_ifs"
  [ "$#" -eq 4 ] || return 1
  for octet in "$@"; do
    [[ "$octet" =~ ^[0-9]{1,3}$ ]] || return 1
    [ "$octet" -ge 0 ] && [ "$octet" -le 255 ] || return 1
  done
}

# SmartDNS V1.5.0: configuration downloads, address validation and transactional updates.
smartdns_requirements() {
  local missing=() cmd pkg
  for cmd in python3 dig flock lsof; do
    command -v "$cmd" >/dev/null 2>&1 && continue
    case "$cmd" in dig) pkg=dnsutils;; flock) pkg=util-linux;; *) pkg="$cmd";; esac
    missing+=("$pkg")
  done
  if (("${#missing[@]}")); then
    apt-get update && DEBIAN_FRONTEND=noninteractive apt-get install -y "${missing[@]}" || return 1
  fi
  for cmd in python3 dig flock lsof; do command -v "$cmd" >/dev/null || return 1; done
}

smartdns_download() {
  local file="$1" destination="$2"
  case "$file" in smartdns.conf|smartdns.conf.sg) ;; *) return 1;; esac
  curl --proto '=https' --proto-redir '=https' --fail --location --silent --show-error --retry 3 \
    --connect-timeout 10 --max-time 60 "$RAW_BASE_URL/$file" -o "$destination" &&
    [ -s "$destination" ]
}

# Use the existing config as the base on updates: keep local bind, custom rules and upstreams.
# New domains are appended; existing nameserver decisions are never silently changed.
smartdns_prepare() {
  python3 - "$@" <<'PY'
import sys, re, ipaddress, pathlib
template, existing, output, hk, sg, mode = sys.argv[1:]
def read(p):
    return pathlib.Path(p).read_text(encoding='utf-8').splitlines()
incoming=read(template)
def tokens(line):
    return line.split('#',1)[0].split()
def rule(line):
    t=tokens(line)
    if len(t)==2 and t[0]=='nameserver':
        m=re.fullmatch(r'/([^/]+)/([^/\s]+)',t[1])
        if m: return m.groups()
def groups(line):
    t=tokens(line)
    if t and t[0] in ('server','server-tcp','server-tls','server-https','server-quic','server-http3','server-h3'):
        return [t[i+1] for i,v in enumerate(t[:-1]) if v in ('-group','-g')]
    return []
if not any(tokens(l)[:1]==['bind'] for l in incoming):
    sys.exit('Invalid template: missing bind')
new_rules=[rule(l) for l in incoming if rule(l)]
if len({d for d,g in new_rules})<150 or not all(g in ('hk','sg') and re.fullmatch(r'[A-Za-z0-9.-]+',d) for d,g in new_rules):
    sys.exit('Invalid template: incomplete or unexpected DNS rules')
if not all(any(g in groups(l) for l in incoming) for g in ('hk','sg')):
    sys.exit('Invalid template: missing upstream groups')
base=read(existing) if existing!='-' else incoming[:]
if existing!='-':
    known={d.lower() for l in base if rule(l) for d,g in [rule(l)]}
    extra=[]
    for d,g in (new_rules if mode!='upstream' else []):
        if d.lower() not in known:
            extra.append(f'nameserver /{d}/{g}')
            known.add(d.lower())
    if extra: base+=['','# Synced DNS rules (existing choices retained)']+extra
    for g in ('hk','sg'):
        if not any(g in groups(l) for l in base):
            if (hk if g=='hk' else sg).strip()=='':
                sys.exit(f'Existing config has no {g} upstream; explicitly supply its address')
for group,raw in (('hk',hk),('sg',sg)):
    if not raw.strip(): continue
    addresses=[]
    for value in re.split(r'[\s,]+',raw.strip()):
        ip=ipaddress.ip_address(value)
        if ip.is_unspecified or ip.is_loopback or ip.is_multicast or getattr(ip,'scope_id',None):
            sys.exit('Invalid or local upstream: '+value)
        endpoint=f'[{ip}]:53' if ip.version==6 else str(ip)
        if endpoint not in addresses: addresses.append(endpoint)
    if not addresses or len(addresses)>8: sys.exit('Supply 1-8 upstream IPs per group')
    for l in base:
        gs=groups(l)
        if group in gs and len(set(gs))>1:
            sys.exit('Multi-group custom server must be edited manually')
    base=[l for l in base if group not in groups(l)]
    base.extend(f'server {addr} -group {group} -exclude-default-group' for addr in addresses)
pathlib.Path(output).write_text('\n'.join(base)+'\n',encoding='utf-8')
PY
}

smartdns_probe() {
  local result
  systemctl is-active --quiet smartdns || return 1
  result=$(dig @127.0.0.1 example.com A +time=3 +tries=2 +noall +comments +answer 2>/dev/null) || return 1
  grep -q 'status: NOERROR' <<< "$result" && grep -Eq '[[:space:]]IN[[:space:]]+A[[:space:]]' <<< "$result"
}

# Snapshot all touched service/resolver state; restore it on a configuration failure.
configure_smartdns() (
  local mode="${1:-install}" template="smartdns.conf" work prior="-"
  local hk sg svc attr="" committed=0 mutated=0 resolv_touched=0 staging=""
  local config="$SMARTDNS_CONFIG_FILE" resolver="/etc/resolv.conf"
  [ "$mode" != full ] || template="smartdns.conf.sg"
  smartdns_requirements || return 1
  mkdir -p /etc/smartdns/cache "$SMARTDNS_STATE_DIR" || return 1
  exec 8>/run/lock/dns-alice-smartdns.lock || return 1
  flock -n 8 || { echo "[ERROR] 另一个 SmartDNS 操作正在运行。"; return 1; }
  work=$(mktemp -d /tmp/dns-alice-smartdns.XXXXXX) || return 1
  chmod 700 "$work"
  restore_transaction() {
    local rc=$? s
    trap - EXIT INT TERM
    if (( mutated && ! committed )); then
      echo "[ERROR] 配置失败，尝试恢复原配置、解析器和服务状态。"
      systemctl stop smartdns >/dev/null 2>&1 || true
      if [ -f "$work/old.conf" ]; then cp -a "$work/old.conf" "$config" || echo "[ERROR] 配置恢复失败"; else rm -f "$config"; fi
      if (( resolv_touched )) && { [ -e "$work/resolv" ] || [ -L "$work/resolv" ]; }; then
        chattr -i "$resolver" >/dev/null 2>&1 || true
        rm -f "$resolver" && cp -a "$work/resolv" "$resolver" || echo "[ERROR] resolv.conf 恢复失败"
        if [[ "$attr" == *i* ]]; then chattr +i "$resolver" || true; fi
      fi
      for s in smartdns dnsmasq systemd-resolved; do
        if grep -qx enabled "$work/$s.state"; then systemctl enable "$s" >/dev/null 2>&1 || true
        elif grep -qx disabled "$work/$s.state"; then systemctl disable "$s" >/dev/null 2>&1 || true; fi
        if grep -qx active "$work/$s.state"; then systemctl start "$s" || echo "[ERROR] $s 未恢复启动"; fi
      done
    fi
    [ -z "$staging" ] || rm -f "$staging"
    rm -rf "$work"
    exit "$rc"
  }
  trap restore_transaction EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  if [ -L "$config" ]; then echo "[ERROR] 配置为符号链接，请人工处理。"; return 1; fi
  if [ -f "$config" ] && [ "$mode" != install ]; then prior="$config"
  elif [ -f "$config" ] && grep -qE '^[[:space:]]*nameserver[[:space:]]' "$config"; then prior="$config"; fi
  if [ "$mode" != install ] && [ "$prior" = "-" ]; then echo "[ERROR] 未发现现有配置，请先安装。"; return 1; fi
  if [ "$mode" = upstream ]; then
    # Only change upstreams: the template is downloaded for structure validation.
    template="smartdns.conf"
  fi
  smartdns_download "$template" "$work/template" || { echo "[ERROR] 下载失败，现有配置未修改。"; return 1; }
  if [ "$mode" = upstream ]; then
    echo "[INFO] 此操作仅修改指定组的上游地址，保留现有分流规则及监听设置。"
  fi
  echo "[INFO] HK/SG 可填写 IPv4、IPv6 或多个以空格/逗号分隔的 IP；留空保留现有上游（新安装使用默认值）。"
  read -r -p "HK DNS: " hk || return 1
  read -r -p "SG DNS: " sg || return 1
  smartdns_prepare "$work/template" "$prior" "$work/candidate" "$hk" "$sg" "$mode" || { echo "[ERROR] 配置验证失败，未修改系统。"; return 1; }
  check_port_53_is_manageable || return 1
  [ "$mode" = install ] || systemctl is-active --quiet smartdns || { echo "[ERROR] SmartDNS 未运行，请先启动或重新安装。"; return 1; }
  if [ -f "$config" ]; then
    cp -a "$config" "$work/old.conf" || return 1
    cp -a "$config" "$(mktemp "$config.bak.XXXXXXXX")" || return 1
  fi
  if [ -e "$resolver" ] || [ -L "$resolver" ]; then cp -a "$resolver" "$work/resolv" || return 1; else echo "[ERROR] 缺少 resolv.conf"; return 1; fi
  if [ ! -L "$resolver" ]; then attr=$(lsattr -d "$resolver" 2>/dev/null | awk '{print $1}'); fi
  for svc in smartdns dnsmasq systemd-resolved; do
    { systemctl is-enabled "$svc" 2>/dev/null || true; systemctl is-active "$svc" 2>/dev/null || true; } > "$work/$svc.state"
  done
  staging=$(mktemp "$config.new.XXXXXXXX") || return 1
  install -m 0644 "$work/candidate" "$staging" || return 1
  mutated=1
  if [ "$mode" = install ]; then
    resolv_touched=1
    backup_resolv_conf_once || return 1
    stop_services_using_port_53 || return 1
  fi
  mv -f "$staging" "$config" || return 1
  staging=""
  systemctl restart smartdns || { journalctl -u smartdns -n 20 --no-pager || true; return 1; }
  sleep 2
  smartdns_probe || { echo "[ERROR] 本机 DNS 查询验证失败。"; return 1; }
  if [ "$mode" = install ]; then
    systemctl enable smartdns || return 1
    use_smartdns_as_system_resolver || return 1
  fi
  committed=1
  echo "[OK] SmartDNS 配置完成。原有上游、规则及自定义设置已尽量保留。"
  echo "[INFO] 如提供远程 DNS，请限制防火墙来源；不要开放公共递归解析。"
)

upgrade_smartdns_core() (
  local backup rc=0
  command -v smartdns >/dev/null || { echo "[ERROR] 请先安装 SmartDNS。"; return 1; }
  systemctl is-active --quiet smartdns || { echo "[ERROR] 请先确认 SmartDNS 正常运行。"; return 1; }
  smartdns_requirements || return 1
  exec 8>/run/lock/dns-alice-smartdns.lock || return 1
  flock -n 8 || return 1
  backup=$(mktemp "$SMARTDNS_CONFIG_FILE.core-backup.XXXXXXXX") || return 1
  cp -a "$SMARTDNS_CONFIG_FILE" "$backup" || return 1
  echo "[INFO] 当前核心：$(smartdns -v 2>&1 | head -n 1)"
  install_smartdns upgrade || rc=$?
  cp -a "$backup" "$SMARTDNS_CONFIG_FILE" || { echo "[ERROR] 请从 $backup 手动恢复"; return 1; }
  if ! systemctl restart smartdns || ! smartdns_probe; then
    echo "[ERROR] 核心升级后服务验证失败，配置已恢复：$backup；软件包版本未自动回滚。"
    journalctl -u smartdns -n 30 --no-pager || true
    return 1
  fi
  [ "$rc" -eq 0 ] || { echo "[ERROR] 软件包更新未成功，原配置仍保留。"; return "$rc"; }
  echo "[OK] 核心：$(smartdns -v 2>&1 | head -n 1)"
)

update_management_script() {
  local candidate remote
  candidate=$(mktemp /root/.dns-unlock.XXXXXX) || return 1
  if ! curl --proto '=https' --proto-redir '=https' -fsSL --retry 3 --connect-timeout 10 --max-time 60 \
    "$RAW_BASE_URL/dns-unlock.sh" -o "$candidate" || ! bash -n "$candidate"; then
    rm -f "$candidate"; echo "[ERROR] 下载或语法校验失败，原脚本未修改。"; return 1
  fi
  remote=$(sed -n 's/^VERSIO[N]="\(V_[0-9][0-9.]*\)"$/\1/p' "$candidate")
  if [[ ! "$remote" =~ ^V_[0-9]+\.[0-9]+\.[0-9]+$ ]]; then rm -f "$candidate"; return 1; fi
  if [ "$remote" = "$VERSION" ] || [ "$(printf '%s\n' "$remote" "$VERSION" | sort -V | tail -1)" != "$remote" ]; then
    rm -f "$candidate"; echo "[INFO] 当前版本不低于远端。"; return 0
  fi
  cp -a "$SCRIPT_PATH" "$SCRIPT_PATH.bak" && chmod 755 "$candidate" && mv -f "$candidate" "$SCRIPT_PATH" || { rm -f "$candidate"; return 1; }
  echo "[OK] 已更新至 $remote"; exec bash "$SCRIPT_PATH"
}

# 显示标题和备注
echo -e "\033[1;34m======================================\033[0m"
echo -e "\033[1;32m       一键配置 dnsmasq 分流脚本       \033[0m"
echo -e "\033[1;36m       版本：  $VERSION       \033[0m"
echo -e "\033[1;36m       更新时间：$LAST_UPDATED        \033[0m"
echo -e "\033[1;36m       本脚本由 $AUTHOR 维护          \033[0m"
echo -e "\033[1;36m    VPS IP： $IP_ADDRESS  $REGION     \033[0m"
echo -e "\033[1;34m======================================\033[0m"
echo -e "\n"

# 显示主菜单
echo -e "\033[1;33m请选择要执行的操作：\033[0m"
echo -e "\033[1;36m1.\033[0m \033[1;32mdnsmasq 分流配置\033[0m"
echo -e "\033[1;36m2.\033[0m \033[1;32msmartdns 分流配置\033[0m"
echo -e "\033[1;36m3.\033[0m \033[1;32mresolv 分流配置（全局代理）\033[0m"
echo -e "\033[1;36m4.\033[0m \033[1;32m检测流媒体解锁支持情况\033[0m"
echo -e "\033[1;36m5.\033[0m \033[1;32m检查系统端口 53 占用情况\033[0m"
echo -e "\033[1;36m6.\033[0m \033[1;32m删除脚本\033[0m"
echo -e "\033[1;36m7.\033[0m \033[1;32m更新脚本\033[0m"
echo -e "\033[1;36m0.\033[0m \033[1;31m退出\033[0m"
echo -e "\n\033[1;33m请输入数字 (0-7):\033[0m"
read main_choice

case $main_choice in
1)
  # dnsmasq 分流配置子菜单
  while true; do
  echo -e "\033[1;33m请选择要执行的操作：\033[0m"
  echo -e "\033[1;36m1.\033[0m \033[1;32m安装并配置 dnsmasq 分流\033[0m"
  echo -e "\033[1;36m2.\033[0m \033[1;32m卸载 dnsmasq 并恢复默认配置\033[0m"
  echo -e "\033[1;36m3.\033[0m \033[1;32m更新 dnsmasq 配置文件\033[0m"
  echo -e "\033[1;36m4.\033[0m \033[1;32m重启 dnsmasq 服务\033[0m"
  echo -e "\033[1;36m0.\033[0m \033[1;31m退出脚本\033[0m"
  echo -e "\n\033[1;33m请输入数字 (0-4):\033[0m"
  read dnsmasq_choice
  
  case $dnsmasq_choice in
    1)
    # 检测并安装必要软件
    check_and_install_software
    
    # 安装并配置 dnsmasq
    echo "执行安装 dnsmasq 的相关操作..."
    
    # 安装 dnsmasq
    apt update && apt install -y dnsmasq
    if [ $? -ne 0 ]; then
      echo -e "\033[31m[错误] dnsmasq 安装失败，请检查系统环境！\033[0m"
      exit 1
    fi

    # 检查是否成功安装
    if ! command -v dnsmasq >/dev/null 2>&1; then
        echo -e "\033[31m[错误] dnsmasq 安装失败，请检查！\033[0m"
        exit 1
    fi
    echo -e "\033[1;32m[dnsmasq] 安装完成。\033[0m"

    # 检查是否安装 lsof
    if ! command -v lsof >/dev/null 2>&1; then
        echo -e "\033[33m检测到系统未安装 lsof 工具，正在安装...\033[0m"
        apt update && apt install -y lsof
        if ! command -v lsof >/dev/null 2>&1; then
            echo -e "\033[31m[错误] lsof 安装失败，请手动安装后重试！\033[0m"
            exit 1
        fi
        echo -e "\033[1;32m[lsof] 工具安装完成。\033[0m"
    fi

     # 下载并更新配置文件
    echo -e "\033[1;34m下载并覆盖 dnsmasq 配置文件...\033[0m"
    curl -o $CONFIG_FILE $CONFIG_URL
    if [ $? -ne 0 ]; then
        echo -e "\033[31m[错误] 配置文件下载失败，请检查网络连接！\033[0m"
        exit 1
    fi
    echo -e "\033[1;32m配置文件已更新：$CONFIG_FILE\033[0m"

# 提示用户是否调整配置文件中的 IP
    read -p "配置文件中 IP 为 154.12.177.22 和 157.20.104.47，是否调整？(回车默认Alice DNS，输入y调整自己的解锁IP): " adjust
    if [[ "$adjust" == "y" || "$adjust" == "Y" ]]; then
        read -p "请输入您的解锁IP: " unlock_ip
        # 修改配置文件中的 IP 地址
        echo -e "\033[1;34m正在修改配置文件中的 IP 地址...\033[0m"
        sed -i "s/154.12.177.22/$unlock_ip/g" $CONFIG_FILE
        sed -i "s/157.20.104.47/$unlock_ip/g" $CONFIG_FILE
        echo -e "\033[1;32m配置文件中的 IP 已更新为新的解锁IP：$unlock_ip\033[0m"
    else
        echo -e "\033[1;32m未调整配置文件中的 IP。\033[0m"
    fi

    # 检查端口 53 占用情况
    check_and_release_port 53

    # 备份并更新 /etc/resolv.conf
    set_and_lock_resolv_conf "127.0.0.1"

    # 重启 dnsmasq 服务
    echo -e "\033[1;34m重启 dnsmasq 服务...\033[0m"
    systemctl restart dnsmasq && systemctl enable dnsmasq
    if [ $? -eq 0 ]; then
        echo -e "\033[1;32mdnsmasq 服务已成功启动并启用开机自启！\033[0m"
    else
        echo -e "\033[31m[错误] dnsmasq 服务启动失败，请检查配置！\033[0m"
    fi
    ;;
    
  2)
    # 卸载 dnsmasq 并恢复默认配置
    echo -e "\033[1;33m正在卸载 dnsmasq 并恢复系统默认配置...\033[0m"

    # 卸载 dnsmasq
    apt-get purge -y dnsmasq
    if [ $? -eq 0 ]; then
        echo -e "\033[1;32mdnsmasq 已成功卸载！\033[0m"
    else
        echo -e "\033[31m卸载 dnsmasq 失败，请检查权限或网络。\033[0m"
        exit 1
    fi

    # 禁用 dnsmasq 服务
    systemctl disable --now dnsmasq &> /dev/null
    echo -e "\033[1;32mdnsmasq 服务已停止并禁用。\033[0m"

    # 删除残留配置文件
    CONFIG_FILE="/etc/dnsmasq.conf"
    if [ -f "$CONFIG_FILE" ]; then
        rm -f "$CONFIG_FILE"
        echo -e "\033[1;32m残留配置文件已清理：$CONFIG_FILE\033[0m"
    fi

    # 恢复系统 DNS 配置
    echo -e "\033[1;33m正在恢复系统 DNS 配置到 8.8.8.8...\033[0m"
    RESOLV_FILE="/etc/resolv.conf"
    if [ -f "$RESOLV_FILE" ]; then
        chattr -i "$RESOLV_FILE" &> /dev/null  # 解除锁定
        echo -e "nameserver 8.8.8.8" | tee "$RESOLV_FILE" > /dev/null
        chattr +i "$RESOLV_FILE" &> /dev/null  # 锁定配置
        echo -e "\033[1;32m系统 DNS 已恢复为 8.8.8.8。\033[0m"
    else
        echo -e "\033[31m未找到 $RESOLV_FILE 文件，请手动检查。\033[0m"
    fi

    # 重启网络服务
    echo -e "\033[1;33m正在重启网络服务...\033[0m"
    systemctl restart systemd-resolved
    if [ $? -eq 0 ]; then
        echo -e "\033[1;32m网络服务已成功重启。\033[0m"
    else
        echo -e "\033[31m重启网络服务失败，请检查日志。\033[0m"
    fi

    echo -e "\033[1;32mdnsmasq 已成功卸载，系统 DNS 恢复完成！\033[0m"
    ;;

3)
    # 更新 dnsmasq 配置文件
    echo -e "\033[1;34m进入 dnsmasq 配置文件更新菜单...\033[0m"
    echo -e "\033[1;33m请选择要更新的配置：\033[0m"
    echo -e "\033[1;36m1.\033[0m \033[1;32m更新为 HK 配置\033[0m"
    echo -e "\033[1;36m2.\033[0m \033[1;32m更新为 SG 配置\033[0m"
    echo -e "\033[1;36m3.\033[0m \033[1;32m更新为全量配置\033[0m"
    echo -e "\033[1;36m0.\033[0m \033[1;31m退出脚本\033[0m"
    read update_choice

    # 根据选择进入下一步操作
    case $update_choice in
  1)
    # 更新为 HK 配置
    CONFIG_URL="${RAW_BASE_URL}/dnsmasq.conf.hk"
    TARGET_FILE="dnsmasq.conf.hk"
    REGION="HK"
    ;;
  2)
    # 更新为 SG 配置
    CONFIG_URL="${RAW_BASE_URL}/dnsmasq.conf.sg"
    TARGET_FILE="dnsmasq.conf.sg"
    REGION="SG"
    ;;
  3)
    # 更新为全量配置
    CONFIG_URL="${RAW_BASE_URL}/dnsmasq.conf.allsg"
    TARGET_FILE="dnsmasq.conf.allsg"
    REGION="AllSG"
    ;;
  *)
    echo -e "\033[31m无效选择，请输入0-3！\033[0m"
    exit 1
    ;;
  esac

  echo -e "\033[1;34m开始更新为 $REGION 配置...\033[0m"

  # 备份旧的配置文件
  if [ -f /etc/dnsmasq.conf ]; then
    echo -e "\033[1;33m备份原有配置文件为 /etc/dnsmasq.conf.bak...\033[0m"
    mv /etc/dnsmasq.conf /etc/dnsmasq.conf.bak
  fi

  # 下载新的配置文件
  echo -e "\033[1;33m下载新的 $REGION 配置文件...\033[0m"
  curl -o "/etc/$TARGET_FILE" "$CONFIG_URL"
  if [ $? -eq 0 ]; then
    echo -e "\033[1;32m$REGION 配置文件下载成功！\033[0m"
    
    # 提示用户是否更换 IP
    if [ "$REGION" == "AllSG" ]; then
      echo -e "\033[1;33m配置文件中包含 IP 地址 157.20.104.47，是否需要替换为自己的 IP 地址？(回车默认不修改，输入 y 修改)\033[0m"
      read use_own_ip

      if [ "$use_own_ip" == "y" ]; then
        echo -e "\033[1;33m请输入您的 IP 地址：\033[0m"
        read user_ip
        # 替换文件中的 IP 地址
        sed -i "s/157.20.104.47/$user_ip/g" /etc/$TARGET_FILE
        echo -e "\033[1;32mIP 地址已替换为 $user_ip\033[0m"
      else
        echo -e "\033[1;32m保留原有 IP 地址！\033[0m"
      fi
    fi

    # 将新的配置文件替换为 dnsmasq 的默认配置文件
    mv "/etc/$TARGET_FILE" /etc/dnsmasq.conf
    echo -e "\033[1;32m$REGION 配置文件更新成功！\033[0m"

    # 重启 dnsmasq 服务
    echo -e "\033[1;33m重启 dnsmasq 服务...\033[0m"
    systemctl restart dnsmasq
    if [ $? -eq 0 ]; then
      echo -e "\033[1;32mdnsmasq 服务重启成功！\033[0m"
    else
      echo -e "\033[31m重启 dnsmasq 服务失败，请检查日志！\033[0m"
    fi
  else
    echo -e "\033[31m$REGION 配置文件下载失败，请检查网络连接！\033[0m"
    # 恢复原始配置（如果有备份）
    if [ -f /etc/dnsmasq.conf.bak ]; then
      echo -e "\033[1;33m恢复原始配置文件...\033[0m"
      mv /etc/dnsmasq.conf.bak /etc/dnsmasq.conf
    fi
  fi
  ;;
  
  4)
    # 重启 dnsmasq 服务
    echo -e "\033[1;34m重启 dnsmasq 服务...\033[0m"
    systemctl restart dnsmasq
    if [ $? -eq 0 ]; then
      echo -e "\033[1;32mdnsmasq 服务已成功重启！\033[0m"
    else
      echo -e "\033[31m[错误] dnsmasq 服务重启失败！\033[0m"
    fi
    ;;

    0)
      break
      ;;
    
    *)
      echo -e "\033[31m无效选择，请重新输入！\033[0m"
      ;;
    esac
  done
  ;;

2)
  # smartdns 分流配置子菜单
  while true; do
  echo -e "\033[1;33m请选择要执行的操作：\033[0m"
  echo -e "\033[1;36m1.\033[0m \033[1;32m安装并配置 smartdns 分流\033[0m"
  echo -e "\033[1;36m2.\033[0m \033[1;32m重启 smartdns 服务\033[0m"
  echo -e "\033[1;36m3.\033[0m \033[1;32m卸载 smartdns 并恢复默认 resolv.conf 配置\033[0m"
  echo -e "\033[1;36m4.\033[0m \033[1;32m一键更新全量配置（保留上游）\033[0m"
  echo "5. 修改 HK/SG 上游 DNS（IPv4 / IPv6 / 双栈）"
  echo "6. 更新 SmartDNS 核心"
  echo "7. 查看运行状态及本机 DNS 测试"
  echo -e "\033[1;36m0.\033[0m \033[1;31m退出脚本\033[0m"
  echo -e "\n\033[1;33m请输入数字 (0-7):\033[0m"
  read -r smartdns_choice || break

  case $smartdns_choice in
  1)
    check_and_install_software || continue
    smartdns_requirements || continue
    check_port_53_is_manageable || continue
    install_smartdns || continue
    configure_smartdns install || continue
;;

  2)
    # 重启 smartdns 服务
    echo -e "\033[1;34m重启 smartdns 服务...\033[0m"
    systemctl restart smartdns
    if [ $? -eq 0 ]; then
      echo -e "\033[1;32msmartdns 服务已成功重启！\033[0m"
    else
      echo -e "\033[31m[错误] smartdns 服务重启失败！\033[0m"
    fi
    ;;

 3)
    # 卸载 smartdns 并恢复默认 resolv.conf 配置
    echo -e "\033[1;34m正在卸载 smartdns 并恢复默认 resolv.conf 配置...\033[0m"

    # 卸载 smartdns
    systemctl disable --now smartdns >/dev/null 2>&1 || true
    DEBIAN_FRONTEND=noninteractive apt-get purge -y smartdns
    if [ $? -eq 0 ]; then
        echo -e "\033[1;32msmartdns 已成功卸载！\033[0m"
    else
        echo -e "\033[31m[错误] 卸载 smartdns 失败，请检查权限或网络连接！\033[0m"
        exit 1
    fi

    echo -e "\033[1;34m正在恢复安装前的 resolv.conf 和 DNS 服务状态...\033[0m"
    restore_resolv_conf
    restore_recorded_service systemd-resolved
    restore_recorded_service dnsmasq

    echo -e "\033[1;32msmartdns 卸载完成，系统 DNS 恢复完成！\033[0m"
    ;;

    4)
      configure_smartdns full || continue
      ;;
    5)
      configure_smartdns upstream || continue
      ;;
    6)
      upgrade_smartdns_core || continue
      ;;
    7)
      systemctl status smartdns --no-pager || true
      if smartdns_requirements && smartdns_probe; then echo "[OK] 本机 DNS 查询成功"; else echo "[ERROR] 本机 DNS 查询失败"; fi
      ;;

    0)
      break
      ;;
    *)
      echo -e "\033[31m无效选择，请重新输入！\033[0m"
      ;;
    esac
  done
  ;;

3)
  # resolv 文件分流配置子菜单
  while true; do
  echo -e "\033[1;33m请选择要执行的操作：\033[0m"
  echo -e "\033[1;36m1.\033[0m \033[1;32m解锁 /etc/resolv.conf 文件\033[0m"
  echo -e "\033[1;36m2.\033[0m \033[1;32m锁定 /etc/resolv.conf 文件\033[0m"
  echo -e "\033[1;36m3.\033[0m \033[1;32m一键全局代理（修改系统 DNS 配置）\033[0m"
  echo -e "\033[1;36m4.\033[0m \033[1;32m恢复原始 /etc/resolv.conf 配置\033[0m"
  echo -e "\033[1;36m5.\033[0m \033[1;32m一键恢复 8.8.8.8 并重启系统 DNS\033[0m"
  echo -e "\033[1;36m0.\033[0m \033[1;31m退出脚本\033[0m"
  echo -e "\n\033[1;33m请输入数字 (0-5):\033[0m"
  read resolv_choice
  
  case $resolv_choice in
  1)
    # 解锁 resolv.conf 文件
    echo -e "\033[1;34m解锁 /etc/resolv.conf 文件...\033[0m"
    chattr -i /etc/resolv.conf
    echo -e "\033[1;32m文件解锁成功！\033[0m"
    ;;

  2)
    # 锁定 resolv.conf 文件
    echo -e "\033[1;34m锁定 /etc/resolv.conf 文件...\033[0m"
    chattr +i /etc/resolv.conf
    echo -e "\033[1;32m文件已成功锁定！\033[0m"
    ;;

  3)
    # 一键更换 nameserver
  echo -e "\033[1;34m检测 /etc/resolv.conf 是否为符号链接...\033[0m"

  # 检测是否为符号链接
  if [ -L /etc/resolv.conf ]; then
    TARGET_FILE=$(readlink -f /etc/resolv.conf)
    echo -e "\033[1;33m检测到 /etc/resolv.conf 是符号链接，指向 $TARGET_FILE。\033[0m"
  else
    TARGET_FILE="/etc/resolv.conf"
    echo -e "\033[1;32m /etc/resolv.conf 是普通文件。\033[0m"
  fi

  echo -e "\033[1;34m检测 $TARGET_FILE 是否被锁定...\033[0m"

  # 检测是否被锁定
  if lsattr $TARGET_FILE | grep -q 'i'; then
    echo -e "\033[1;33m检测到 $TARGET_FILE 被锁定，正在解锁...\033[0m"
    chattr -i $TARGET_FILE
    if [ $? -eq 0 ]; then
      echo -e "\033[1;32m文件已解锁！\033[0m"
    else
      echo -e "\033[31m解锁失败，请检查权限！\033[0m"
      exit 1
    fi
  else
    echo -e "\033[1;32m文件未锁定，无需解锁。\033[0m"
  fi

  # 提示用户输入新的 nameserver 地址
  echo -e "\033[1;34m请输入要更换的 nameserver 地址（例如 8.8.8.8）：\033[0m"
  read nameserver

  # 验证输入是否为有效的 IP 地址
  if [[ ! $nameserver =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo -e "\033[31m输入的 DNS 地址无效，请输入正确的 IPv4 地址！\033[0m"
    exit 1
  fi

  # 更新目标文件
  echo -e "\033[1;34m正在更新 $TARGET_FILE 配置...\033[0m"
  echo "nameserver $nameserver" > $TARGET_FILE
  if [ $? -eq 0 ]; then
    echo -e "\033[1;32m更新成功：nameserver $nameserver\033[0m"
  else
    echo -e "\033[31m更新失败，请检查权限！\033[0m"
    exit 1
  fi

  # 锁定目标文件
  echo -e "\033[1;34m正在锁定 $TARGET_FILE...\033[0m"
  chattr +i $TARGET_FILE
  if [ $? -eq 0 ]; then
    echo -e "\033[1;32m文件已成功锁定！\033[0m"
  else
    echo -e "\033[31m锁定失败，请检查权限！\033[0m"
    exit 1
  fi

  # 重启 DNS 服务
  echo -e "\033[1;34m正在重启系统 DNS 服务...\033[0m"
  systemctl restart systemd-resolved
  if [ $? -eq 0 ]; then
    echo -e "\033[1;32m系统 DNS 服务已重启！\033[0m"
  else
    echo -e "\033[31m系统 DNS 服务重启失败，请检查配置或日志！\033[0m"
    exit 1
  fi
  ;;

  4)
    # 恢复原始配置
    echo -e "\033[1;34m恢复原始 /etc/resolv.conf 配置...\033[0m"
    cp /etc/resolv.conf.bak /etc/resolv.conf
    chattr -i /etc/resolv.conf
    echo -e "\033[1;32m已恢复原始配置！\033[0m"
    ;;
    
  5)
    # 一键恢复 8.8.8.8 并重启系统 DNS
    echo -e "\033[1;34m检测 /etc/resolv.conf 是否为符号链接...\033[0m"
    if [ -L /etc/resolv.conf ]; then
        TARGET_FILE=$(readlink -f /etc/resolv.conf)
        echo -e "\033[1;33m检测到 /etc/resolv.conf 是符号链接，指向 $TARGET_FILE。\033[0m"
    else
        TARGET_FILE="/etc/resolv.conf"
        echo -e "\033[1;32m /etc/resolv.conf 是普通文件。\033[0m"
    fi

    echo -e "\033[1;34m检测 $TARGET_FILE 是否被锁定...\033[0m"
    if lsattr $TARGET_FILE | grep -q "\-i\-"; then
        echo -e "\033[1;33m文件已锁定，正在解锁...\033[0m"
        chattr -i $TARGET_FILE
        echo -e "\033[1;32m文件已解锁，继续操作...\033[0m"
    else
        echo -e "\033[1;32m文件未锁定，无需解锁。\033[0m"
    fi

    echo -e "\033[1;34m备份原有的 $TARGET_FILE 文件...\033[0m"
    cp $TARGET_FILE $TARGET_FILE.bak

    echo -e "\033[1;34m修改 $TARGET_FILE 配置为 8.8.8.8...\033[0m"
    echo -e "nameserver 8.8.8.8\nnameserver 8.8.4.4" > $TARGET_FILE

    echo -e "\033[1;34m重启系统 DNS 服务...\033[0m"
    systemctl restart systemd-resolved
    if [ $? -eq 0 ]; then
        echo -e "\033[1;32m系统 DNS 已成功设置为 8.8.8.8 并重启！\033[0m"
    else
        echo -e "\033[31m[错误] DNS 服务重启失败，请检查配置！\033[0m"
    fi
    ;;
      
    0)
      break
      ;;
    *)
      echo -e "\033[31m无效选择，请重新输入！\033[0m"
      ;;
    esac
  done
  ;;

4)
  # 检测流媒体解锁支持情况
  echo -e "\033[1;34m检测流媒体解锁支持情况...\033[0m"
  if run_unlock_test; then
    echo -e "\033[1;32m流媒体解锁检测完成！\033[0m"
  else
    echo -e "\033[31m流媒体解锁检测失败，请查看上方错误信息。\033[0m"
  fi
  ;;

5)
  # 检查系统端口 53 占用情况
  check_port_usage 53
  ;;

6)
  # 删除脚本本地文件
  echo -e "\033[1;34m删除脚本本地文件...\033[0m"
  rm -f $0
  echo -e "\033[1;32m脚本已成功删除！\033[0m"
  ;;

7)
  update_management_script
  ;;

  0)
  echo -e "\033[1;31m退出脚本...\033[0m"
  exit 0
  ;;

*)
  echo -e "\033[31m无效选择，请重新输入！\033[0m"
  ;;
esac
