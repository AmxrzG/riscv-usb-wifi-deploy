#!/bin/bash
# ============================================================
# WiFi 部署公共函数库
# 提供颜色定义、辅助函数、WiFi 接口检测等公共功能
# 用法: source lib/wifi_common.sh
# ============================================================

# --- 颜色定义 ---
# 非 TTY (管道/systemd 日志/重定向) 或设置 NO_COLOR 时禁用颜色, 避免日志出现转义码
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    RED='\033[0;31m'
    GREEN='\033[0;32m'
    YELLOW='\033[1;33m'
    BLUE='\033[0;34m'
    CYAN='\033[0;36m'
    NC='\033[0m'
else
    RED=''; GREEN=''; YELLOW=''; BLUE=''; CYAN=''; NC=''
fi

# --- 辅助函数 ---
ok()   { echo -e "  ${GREEN}[OK]${NC} $1"; }
warn() { echo -e "  ${YELLOW}[WARN]${NC} $1"; }
err()  { echo -e "  ${RED}[FAIL]${NC} $1"; }
info() { echo -e "  ${CYAN}[INFO]${NC} $1"; }
step() { echo -e "\n${BLUE}>>> 步骤 $1 <<<${NC}"; }
header() { echo -e "\n${BLUE}========================================${NC}"; echo -e "${BLUE}  $1${NC}"; echo -e "${BLUE}========================================${NC}"; }
die()  { err "$1"; exit 1; }

# --- 校验 SSID / PSK (防止注入 wpa_supplicant 配置, 约束 WPA-PSK 长度) ---
# 用法: validate_ssid_psk <SSID> <PSK>
# 在 setup.sh 与 deploy.sh 共用, 避免编译数分钟后才发现密码非法
validate_ssid_psk() {
    local ssid="$1" psk="$2"
    case "$ssid" in
        *\"*) die "SSID 不能包含双引号" ;;
        *$'\n'*) die "SSID 不能包含换行符" ;;
    esac
    case "$psk" in
        *\"*) die "PSK 不能包含双引号" ;;
        *$'\n'*) die "PSK 不能包含换行符" ;;
    esac
    local len=${#psk}
    if [ "$len" -lt 8 ] || [ "$len" -gt 63 ]; then
        die "WPA-PSK 密码长度须为 8-63 个字符 (当前 ${len})"
    fi
}

# --- PSK 脱敏 (对含 psk= 的行做脱敏, 供日志/配置回显复用) ---
mask_psk() {
    echo "$1" | sed -E 's/(#?psk=).*/\1***/'
}

# --- 上游 DNS (可通过环境变量 DNS_SERVERS 覆盖, 空格分隔) ---
DNS_SERVERS="${DNS_SERVERS:-114.114.114.114 8.8.8.8}"

# --- WiFi 接口自动检测 ---
# 输出: 检测到的接口名 (wlan0 优先, 其次 wlx*)
detect_wifi_iface() {
    local found="" name iface
    for iface in /sys/class/net/*/; do
        name=$(basename "$iface")
        if [ -d "${iface}wireless" ] || [ -d "${iface}phy80211" ]; then
            if [ "$name" = "wlan0" ]; then
                found="$name"
                break
            elif [[ "$name" == wlx* ]]; then
                found="$name"
            fi
        fi
    done

    if [ -z "$found" ] && command -v iw &>/dev/null; then
        found=$(iw dev 2>/dev/null | awk '/Interface/{print $2; exit}')
    fi

    if [ -z "$found" ]; then
        found=$(ip -o link show 2>/dev/null | awk -F': ' '{print $2}' | grep -E '^(wlan|wlx)' | head -1)
    fi

    echo "$found"
}

# --- 针对指定接口探测 wpa_supplicant 驱动 ---
# 仅当目标接口对应的 phy 支持 nl80211 时才用 nl80211,wext, 否则回退 wext
# 输出: 驱动字符串
detect_wpa_driver() {
    local iface="$1"
    if command -v iw &>/dev/null && iw dev "$iface" info &>/dev/null; then
        echo "nl80211,wext"
    else
        echo "wext"
    fi
}

# --- 从 IP/CIDR 推断网关 (取网段首个可用地址) ---
# 用法: infer_gateway <ip/cidr, 如 192.168.1.50/24>
# 仅在无法从 DHCP/路由获取网关时作为兜底, 对非 /24 也尽量正确
infer_gateway() {
    local cidr="$1" ip prefix
    ip="${cidr%%/*}"
    prefix="${cidr##*/}"
    [ -z "$ip" ] && return 1
    # 非 CIDR 或解析失败时退化为 /24 首地址
    if ! [[ "$prefix" =~ ^[0-9]+$ ]]; then
        echo "$ip" | awk -F. '{printf "%s.%s.%s.1", $1, $2, $3}'
        return 0
    fi
    # 计算网络地址后 +1 作为网关 (常见约定)
    local i1 i2 i3 i4 ipnum netmask netnum
    IFS=. read -r i1 i2 i3 i4 <<< "$ip"
    ipnum=$(( (i1<<24) + (i2<<16) + (i3<<8) + i4 ))
    netmask=$(( 0xFFFFFFFF << (32 - prefix) & 0xFFFFFFFF ))
    netnum=$(( ipnum & netmask ))
    local gw=$(( netnum + 1 ))
    printf "%d.%d.%d.%d" $(( (gw>>24)&255 )) $(( (gw>>16)&255 )) $(( (gw>>8)&255 )) $(( gw&255 ))
}

# --- DHCP 获取 IP (自动回退 dhclient → dhcpcd → udhcpc) ---
# 用法: run_dhcp <iface>
run_dhcp() {
    local iface="$1"
    if command -v dhclient &>/dev/null; then
        dhclient -r "$iface" 2>/dev/null || true
        dhclient -v -1 "$iface" 2>&1 | tail -5
        return 0
    elif command -v dhcpcd &>/dev/null; then
        dhcpcd -n "$iface" 2>&1 | tail -5
        return 0
    elif command -v udhcpc &>/dev/null; then
        udhcpc -i "$iface" -n -q 2>&1 | tail -5
        return 0
    fi
    return 1
}

# --- 写入 resolv.conf (自动处理 systemd-resolved / symlink) ---
# 用法: write_resolv_conf <主DNS(网关)>
write_resolv_conf() {
    local primary="$1" ns
    local servers="${primary} ${DNS_SERVERS}"

    # systemd-resolved 场景优先用 resolvconf
    if systemctl is-active systemd-resolved &>/dev/null; then
        if command -v resolvconf &>/dev/null; then
            { for ns in $servers; do echo "nameserver $ns"; done; } | resolvconf -a "${2:-wlan0}" 2>/dev/null && return 0
        fi
        # 回退: 通过 resolved.conf.d 配置 (持久且不与 stub 冲突)
        if [ -d /etc/systemd ]; then
            mkdir -p /etc/systemd/resolved.conf.d 2>/dev/null || true
            { echo "[Resolve]"; echo "DNS=${servers}"; } > /etc/systemd/resolved.conf.d/wifi-dns.conf
            systemctl restart systemd-resolved 2>/dev/null || true
            return 0
        fi
    fi

    # /etc/resolv.conf 是 symlink 时先移除, 避免 cat > 穿透写到 /run 而重启失效
    if [ -L /etc/resolv.conf ]; then
        rm -f /etc/resolv.conf
    fi
    {
        echo "# DNS 配置 — 由 deploy.sh 自动生成 $(date '+%Y-%m-%d %H:%M:%S')"
        echo ""
        for ns in $servers; do echo "nameserver $ns"; done
    } > /etc/resolv.conf
}

# --- 权限检查 ---
require_root() {
    [ "$(id -u)" -eq 0 ] || die "请使用 sudo 运行此脚本"
}
