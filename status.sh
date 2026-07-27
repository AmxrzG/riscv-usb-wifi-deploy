#!/bin/bash
# ============================================================
# WiFi 状态检测脚本 — RISC-V Linux 板卡
# 功能: 全面检测 WiFi 适配器、驱动、连接、网关、DNS 及互联网连通性
# 用法: sudo ./status.sh
# ============================================================

# 注意: 诊断脚本必须在各种异常状态下 (wpa 未运行/无接口/无 DNS) 都能完整跑完,
# 因此不启用 -e / pipefail, 仅保留 -u 防止未定义变量
set -u

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/lib/wifi_common.sh"

# ============================================================
# 1. 检测 WiFi 接口
# ============================================================
header "1. WiFi 接口检测"

WIFI_IFACE=$(detect_wifi_iface)

if [ -n "$WIFI_IFACE" ]; then
    ok "检测到 WiFi 接口: ${WIFI_IFACE}"
else
    err "未检测到 WiFi 接口 (wlan0 / wlx*)"
    echo "  可用网络接口列表:"
    ip -o link show 2>/dev/null | awk -F': ' '{print "    - "$2}'
fi

# ============================================================
# 2. 检查 8188eu 驱动模块
# ============================================================
header "2. 8188eu 驱动检查"

LSMOD_CACHE=$(lsmod 2>/dev/null || true)
if echo "$LSMOD_CACHE" | grep -q 8188eu; then
    DRV_LINE=$(echo "$LSMOD_CACHE" | grep 8188eu)
    DRV_SIZE=$(echo "$DRV_LINE" | awk '{print $2}')
    DRV_REFCOUNT=$(echo "$DRV_LINE" | awk '{print $3}')
    ok "8188eu 驱动已加载 (大小: ${DRV_SIZE}, 引用计数: ${DRV_REFCOUNT})"
else
    err "8188eu 驱动未加载"
    if modinfo 8188eu &>/dev/null; then
        warn "模块存在于系统中，可尝试: sudo modprobe 8188eu"
    else
        err "模块不在 modprobe 搜索路径中，可能需要编译安装"
        FOUND_KO=$(find "/lib/modules/$(uname -r)" -name "8188eu.ko" 2>/dev/null | head -1 || true)
        if [ -n "$FOUND_KO" ]; then
            info "找到 .ko 文件: ${FOUND_KO}"
            warn "可尝试: sudo insmod ${FOUND_KO}"
        fi
    fi
fi

# ============================================================
# 3. WiFi 接口状态详情
# ============================================================
header "3. WiFi 接口状态"

if [ -n "$WIFI_IFACE" ]; then
    IFSTATE=$(cat "/sys/class/net/${WIFI_IFACE}/operstate" 2>/dev/null || echo "UNKNOWN")
    if [ "$IFSTATE" = "up" ]; then
        ok "接口状态: UP"
    elif [ "$IFSTATE" = "down" ]; then
        warn "接口状态: DOWN"
    else
        err "接口状态: ${IFSTATE}"
    fi

    IP_ADDR=$(ip -4 addr show "${WIFI_IFACE}" 2>/dev/null | awk '/inet /{print $2}' || true)
    if [ -n "$IP_ADDR" ]; then
        ok "IP 地址: ${IP_ADDR}"
    else
        warn "未获取到 IP 地址"
    fi

    BSSID=$(wpa_cli -i "${WIFI_IFACE}" status 2>/dev/null | awk -F= '/bssid=/{print $2}' || true)
    FREQ=$(wpa_cli -i "${WIFI_IFACE}" status 2>/dev/null | awk -F= '/freq=/{print $2}' || true)
    info "BSSID: ${BSSID:-N/A} | 频率: ${FREQ:-N/A} MHz"

    MAC_ADDR=$(ip link show "${WIFI_IFACE}" 2>/dev/null | awk '/link\/ether/{print $2}')
    info "MAC 地址: ${MAC_ADDR:-N/A}"

    if command -v iwconfig &>/dev/null; then
        info "iwconfig 链路信息:"
        iwconfig "${WIFI_IFACE}" 2>/dev/null | while read -r line; do echo "    ${line}"; done
    fi

    if command -v iw &>/dev/null; then
        info "iw 连接信息:"
        IW_INFO=$(iw dev "${WIFI_IFACE}" info 2>/dev/null)
        if [ -n "$IW_INFO" ]; then
            echo "$IW_INFO" | while read -r line; do echo "    ${line}"; done
        else
            echo "    (无连接信息)"
        fi

        SSID=$(iw dev "${WIFI_IFACE}" link 2>/dev/null | awk '/SSID/{for(i=3;i<=NF;i++) printf $i" "; print ""}' | xargs)
        if [ -n "$SSID" ]; then
            ok "当前连接 SSID: ${SSID}"
            SIGNAL=$(iw dev "${WIFI_IFACE}" link 2>/dev/null | awk '/signal:/{print $2" "$3}')
            info "信号强度: ${SIGNAL:-N/A}"
        else
            warn "未连接到任何 AP"
        fi
    fi
else
    warn "跳过 (未检测到 WiFi 接口)"
fi

# ============================================================
# 4. 网关与 DNS
# ============================================================
header "4. 网关与 DNS 配置"

DEFAULT_GW=$(ip route show default 2>/dev/null | awk '{print $3; exit}')
if [ -n "$DEFAULT_GW" ]; then
    ok "默认网关: ${DEFAULT_GW}"
else
    warn "未设置默认网关"
fi

if [ -n "$WIFI_IFACE" ]; then
    WIFI_GW=$(ip route show dev "${WIFI_IFACE}" 2>/dev/null | awk '/default/{print $3; exit}')
    if [ -n "$WIFI_GW" ]; then
        ok "WiFi 网关: ${WIFI_GW}"
    else
        warn "WiFi 接口无默认路由"
    fi
    WIFI_ROUTES=$(ip route show dev "${WIFI_IFACE}" 2>/dev/null)
    if [ -n "$WIFI_ROUTES" ]; then
        info "WiFi 路由表:"
        echo "$WIFI_ROUTES" | while read -r line; do echo "    ${line}"; done
    fi
fi

info "DNS 配置 (/etc/resolv.conf):"
if [ -f /etc/resolv.conf ]; then
    grep -E "^nameserver" /etc/resolv.conf 2>/dev/null | while read -r line; do echo "    ${line}"; done
    DNS_COUNT=$(grep -cE "^nameserver" /etc/resolv.conf 2>/dev/null || true)
    DNS_COUNT=${DNS_COUNT:-0}
    if [ "$DNS_COUNT" -eq 0 ]; then
        err "无 nameserver 条目!"
    fi
else
    err "/etc/resolv.conf 不存在"
fi

# ============================================================
# 5. 互联网连通性测试
# ============================================================
header "5. 互联网连通性测试"

echo -n "  ping 8.8.8.8 (3次, 5秒超时): "
if ping -c 3 -W 5 8.8.8.8 &>/dev/null; then
    ok "可达"
else
    err "不可达 (可能网关/DNS 问题)"
fi

echo -n "  ping baidu.com (3次, 5秒超时): "
if ping -c 3 -W 5 baidu.com &>/dev/null; then
    ok "可达 (DNS 解析正常)"
else
    err "不可达 (DNS 解析或网络问题)"
fi

if [ -n "$DEFAULT_GW" ]; then
    echo -n "  ping 网关 ${DEFAULT_GW} (3次, 2秒超时): "
    if ping -c 3 -W 2 "${DEFAULT_GW}" &>/dev/null; then
        ok "网关可达"
    else
        err "网关不可达"
    fi
fi

# ============================================================
# 6. NetworkManager 状态
# ============================================================
header "6. NetworkManager 状态"

if command -v nmcli &>/dev/null; then
    NM_STATE=$(nmcli general status 2>/dev/null | awk 'NR==2{print $1}')
    info "NM 整体状态: ${NM_STATE:-N/A}"

    if [ -n "$WIFI_IFACE" ]; then
        NM_DEV_STATUS=$(nmcli device status 2>/dev/null | grep -E "^${WIFI_IFACE}[[:space:]]" | awk -F'  +' '{for(i=1;i<=NF;i++) printf $i" | "; print ""}')
        if [ -n "$NM_DEV_STATUS" ]; then
            info "NM 设备状态: ${NM_DEV_STATUS}"
            NM_MANAGED=$(nmcli device show "${WIFI_IFACE}" 2>/dev/null | awk '/GENERAL.NM-MANAGED/{print $2}')
            if [ "$NM_MANAGED" = "yes" ]; then
                warn "WiFi 设备被 NetworkManager 管理 (可能与 wpa_supplicant 冲突)"
            else
                ok "WiFi 设备未被 NetworkManager 管理 (由 wpa_supplicant 管控)"
            fi
        else
            warn "NM 中未找到设备 ${WIFI_IFACE}"
        fi
    fi

    NM_WIFI=$(nmcli radio wifi 2>/dev/null)
    info "NM WiFi 无线开关: ${NM_WIFI:-N/A}"
else
    warn "nmcli 命令不可用, NetworkManager 可能未安装"
    if systemctl is-active NetworkManager &>/dev/null; then
        info "NetworkManager 服务: 运行中"
    else
        info "NetworkManager 服务: 未运行"
    fi
fi

# ============================================================
# 7. wpa_supplicant 进程检查
# ============================================================
header "7. wpa_supplicant 进程"

WPA_PID=$(pgrep -f -- "wpa_supplicant.*-i" 2>/dev/null | head -1)
if [ -n "$WPA_PID" ]; then
    ok "wpa_supplicant 正在运行 (PID: ${WPA_PID})"
    WPA_CMD=$(ps -p "${WPA_PID}" -o args= 2>/dev/null)
    info "启动命令: ${WPA_CMD}"
else
    warn "wpa_supplicant 未运行"
fi

WPA_CONF="/etc/wpa_supplicant/wpa_wifi.conf"
if [ -f "$WPA_CONF" ]; then
    ok "配置文件存在: ${WPA_CONF}"
    info "配置内容 (SSID 部分):"
    grep -E "^(network|ssid|psk|#psk)" "$WPA_CONF" 2>/dev/null | sed -E 's/(#?psk=).*/\1***/' | while read -r line; do
        echo "    ${line}"
    done
else
    warn "配置文件不存在: ${WPA_CONF}"
fi

# ============================================================
# 汇总
# ============================================================
header "检测汇总"

TOTAL_OK=0
TOTAL_WARN=0
TOTAL_FAIL=0

# 注意: 不使用 "cond && ((X++)) || ((Y++))" 写法 —
# 后缀自增在值为 0 时返回码为 1, 会导致 || 分支被误执行且计数错误
count_check() {  # 用法: count_check <ok|warn|fail 条件结果> <失败时级别 warn|fail>
    if [ "$1" = "0" ]; then
        TOTAL_OK=$((TOTAL_OK + 1))
    elif [ "$2" = "warn" ]; then
        TOTAL_WARN=$((TOTAL_WARN + 1))
    else
        TOTAL_FAIL=$((TOTAL_FAIL + 1))
    fi
}

[ -n "$WIFI_IFACE" ];                          count_check "$?" fail
echo "$LSMOD_CACHE" | grep -q 8188eu;          count_check "$?" fail
[ -n "${IP_ADDR:-}" ];                         count_check "$?" warn
[ -n "$DEFAULT_GW" ];                          count_check "$?" warn
[ -n "${SSID:-}" ];                            count_check "$?" warn
ping -c 1 -W 2 8.8.8.8 &>/dev/null;            count_check "$?" fail
ping -c 1 -W 2 baidu.com &>/dev/null;          count_check "$?" warn

echo -e "  ${GREEN}通过: ${TOTAL_OK}${NC}  ${YELLOW}警告: ${TOTAL_WARN}${NC}  ${RED}失败: ${TOTAL_FAIL}${NC}"
echo ""
