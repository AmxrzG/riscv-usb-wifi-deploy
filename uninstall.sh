#!/bin/bash
# ============================================================
# WiFi 部署卸载/清理脚本 — RISC-V Linux 板卡
# 功能: 停止服务并清理 deploy.sh / setup.sh 部署的全部产物
# 用法: sudo ./uninstall.sh [--purge]
#   默认保留 WiFi 密码配置与备份; --purge 则一并删除
# ============================================================

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/lib/wifi_common.sh"
trap 'err "Error at line $LINENO (exit $?)"' ERR

require_root

PURGE=0
[ "${1:-}" = "--purge" ] && PURGE=1

SYSTEMD_SERVICE="wifi-rtl8188eu"
SYSTEMD_FILE="/etc/systemd/system/${SYSTEMD_SERVICE}.service"
ROUTE_SCRIPT="/usr/local/bin/wifi-route-setup.sh"
LIB_DST="/usr/local/lib/wifi_common.sh"
WPA_CONF="/etc/wpa_supplicant/wpa_wifi.conf"
WPA_LOG="/var/log/wpa_wifi.log"
WPA_DRIVER_CONF="/etc/wifi-driver.conf"   # 旧版本残留文件, 一并清理
NM_CONF="/etc/NetworkManager/conf.d/99-unmanage-wifi.conf"
UDEV_RULE="/etc/udev/rules.d/99-rtl8188eu.rules"
LOGROTATE_FILE="/etc/logrotate.d/wifi-rtl8188eu"

echo -e "${CYAN}==========================================${NC}"
echo -e "${CYAN}  WiFi 部署卸载 — RISC-V Linux${NC}"
echo -e "${CYAN}==========================================${NC}"

# --- 停止并禁用服务 ---
step "1/5 — 停止并禁用 systemd 服务"
# 直接 stop/disable (|| true), 不依赖 list-unit-files 判定, 未 daemon-reload 索引时也可清理
systemctl stop "$SYSTEMD_SERVICE" 2>/dev/null || true
systemctl disable "$SYSTEMD_SERVICE" 2>/dev/null || true
ok "服务已停止并取消开机自启 (若未安装则跳过)"

# --- 终止 wpa_supplicant ---
step "2/5 — 终止 wpa_supplicant"
WIFI_IFACE=$(detect_wifi_iface)
if [ -n "$WIFI_IFACE" ]; then
    wpa_cli -i "$WIFI_IFACE" terminate &>/dev/null || true
    ok "已请求终止 ${WIFI_IFACE} 上的 wpa_supplicant"
else
    info "未检测到 WiFi 接口, 跳过"
fi

# --- 删除服务与脚本文件 ---
step "3/5 — 删除服务与脚本文件"
for f in "$SYSTEMD_FILE" "$ROUTE_SCRIPT" "$LIB_DST" "$WPA_DRIVER_CONF" "$NM_CONF" "$UDEV_RULE" "$LOGROTATE_FILE"; do
    if [ -e "$f" ]; then
        rm -f "$f" && ok "已删除 ${f}"
    fi
done
systemctl daemon-reload 2>/dev/null || true
udevadm control --reload-rules 2>/dev/null || true
# 触发 udev 重新枚举, 使删除的规则立即生效 (USB 适配器不再被本规则处理)
udevadm trigger --subsystem-match=usb 2>/dev/null || true
# NetworkManager 重新接管接口 (恢复被 unmanaged 的设备)
systemctl reload NetworkManager 2>/dev/null || true

# --- 恢复 resolv.conf 备份 ---
step "4/5 — 恢复 DNS 配置"
if [ -e /etc/resolv.conf.bak ]; then
    cp -P /etc/resolv.conf.bak /etc/resolv.conf 2>/dev/null || true
    ok "已从 /etc/resolv.conf.bak 恢复"
else
    info "无 resolv.conf 备份, 跳过 (如使用 systemd-resolved, 可删除 /etc/systemd/resolved.conf.d/wifi-dns.conf)"
fi

# --- 清理密码配置 (仅 --purge) ---
step "5/5 — 清理 WiFi 密码配置"
if [ "$PURGE" = "1" ]; then
    rm -f "$WPA_CONF" "$WPA_LOG" /etc/resolv.conf.bak /etc/systemd/resolved.conf.d/wifi-dns.conf 2>/dev/null || true
    ok "已删除 WiFi 配置/日志/备份 (--purge)"
else
    info "保留 ${WPA_CONF} 与日志 (使用 --purge 可一并删除)"
fi

echo ""
echo -e "${GREEN}卸载完成。${NC}如需彻底移除驱动: sudo rmmod 8188eu && sudo depmod -a"
echo ""
