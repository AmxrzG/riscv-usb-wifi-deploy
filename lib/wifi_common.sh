#!/bin/bash
# ============================================================
# WiFi 部署公共函数库
# 提供颜色定义、辅助函数、WiFi 接口检测等公共功能
# 用法: source lib/wifi_common.sh
# ============================================================

# --- 颜色定义 ---
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
NC='\033[0m'

# --- 辅助函数 ---
ok()   { echo -e "  ${GREEN}[OK]${NC} $1"; }
warn() { echo -e "  ${YELLOW}[WARN]${NC} $1"; }
err()  { echo -e "  ${RED}[FAIL]${NC} $1"; }
info() { echo -e "  ${CYAN}[INFO]${NC} $1"; }
step() { echo -e "\n${BLUE}>>> 步骤 $1 <<<${NC}"; }
header() { echo -e "\n${BLUE}========================================${NC}"; echo -e "${BLUE}  $1${NC}"; echo -e "${BLUE}========================================${NC}"; }
die()  { err "$1"; exit 1; }

# --- PSK 脱敏 ---
mask_psk() {
    echo "$1" | sed -E 's/(#?psk=).*/\1***/'
}

# --- WiFi 接口自动检测 ---
# 输出: WIFI_IFACE 变量 (wlan0 或 wlx* 开头)
detect_wifi_iface() {
    WIFI_IFACE=""

    for iface in /sys/class/net/*/; do
        name=$(basename "$iface")
        if [ -d "${iface}wireless" ] || [ -d "${iface}phy80211" ]; then
            if [ "$name" = "wlan0" ]; then
                WIFI_IFACE="$name"
                break
            elif [[ "$name" == wlx* ]]; then
                WIFI_IFACE="$name"
            fi
        fi
    done

    if [ -z "$WIFI_IFACE" ] && command -v iw &>/dev/null; then
        WIFI_IFACE=$(iw dev 2>/dev/null | awk '/Interface/{print $2; exit}')
    fi

    if [ -z "$WIFI_IFACE" ]; then
        WIFI_IFACE=$(ip -o link show 2>/dev/null | awk -F': ' '{print $2}' | grep -E '^(wlan|wlx)' | head -1)
    fi

    echo "$WIFI_IFACE"
}

# --- 权限检查 ---
require_root() {
    [ "$(id -u)" -eq 0 ] || die "请使用 sudo 运行此脚本"
}
