#!/bin/bash
# ============================================================
# WiFi 一键部署脚本 — RISC-V Linux 板卡
# 功能: 一条命令完成 WiFi 驱动加载 → 连接 → 开机自启
# 用法: sudo ./deploy.sh <SSID> [PSK]
#   PSK 建议省略 (交互式输入不回显), 或通过环境变量 WIFI_PSK 传入,
#   避免密码留在 shell 历史与进程列表中
# 示例: sudo ./deploy.sh MyWiFi
# ============================================================

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/lib/wifi_common.sh"
trap 'err "Error at line $LINENO (exit $?)"' ERR

require_root

# --- 参数 ---
SSID="${1:?用法: sudo $0 <SSID> [PSK]  (PSK 可省略改为交互输入, 或用环境变量 WIFI_PSK)}"
if [ -n "${2:-}" ]; then
    PSK="$2"
    warn "通过命令行传入 PSK 会留在 shell 历史与进程列表中, 建议省略第 2 参数改用交互输入"
elif [ -n "${WIFI_PSK:-}" ]; then
    PSK="$WIFI_PSK"
else
    read -rs -p "请输入 WiFi 密码 (输入不回显): " PSK
    echo ""
fi

# --- 输入校验 (防止注入 wpa_supplicant 配置) ---
validate_ssid_psk "$SSID" "$PSK"

# --- 路径常量 ---
WPA_CONF="/etc/wpa_supplicant/wpa_wifi.conf"
WPA_LOG="/var/log/wpa_wifi.log"
SYSTEMD_SERVICE="wifi-rtl8188eu"
SYSTEMD_FILE="/etc/systemd/system/${SYSTEMD_SERVICE}.service"
ROUTE_SCRIPT="/usr/local/bin/wifi-route-setup.sh"
LIB_DST="/usr/local/lib/wifi_common.sh"
LOGROTATE_FILE="/etc/logrotate.d/wifi-rtl8188eu"

echo -e "${CYAN}==========================================${NC}"
echo -e "${CYAN}  WiFi 一键部署 — RISC-V Linux${NC}"
echo -e "${CYAN}==========================================${NC}"
echo -e "  目标 SSID: ${GREEN}${SSID}${NC}"
echo -e "  密码:      ${GREEN}******${NC}"

# ============================================================
# 步骤 1: 检查/加载 8188eu 驱动
# ============================================================
step "1/10 — 检查 8188eu 驱动"

LSMOD_CACHE=$(lsmod 2>/dev/null || true)
if echo "$LSMOD_CACHE" | grep -q 8188eu; then
    ok "8188eu 驱动已加载"
else
    info "8188eu 驱动未加载, 尝试 modprobe ..."
    if modprobe 8188eu 2>/dev/null; then
        ok "8188eu 驱动加载成功"
    else
        warn "modprobe 失败, 尝试 insmod ..."
        KO_FILE=$(find "/lib/modules/$(uname -r)" -name "8188eu.ko" 2>/dev/null | head -1 || true)
        if [ -n "$KO_FILE" ]; then
            if insmod "$KO_FILE" 2>/dev/null; then
                ok "insmod ${KO_FILE} 成功"
            else
                die "insmod 也失败, 请确认驱动已编译安装"
            fi
        else
            die "找不到 8188eu.ko, 请先编译安装 RTL8188EU 驱动"
        fi
    fi
fi

sleep 2

# ============================================================
# 自动检测 WiFi 接口
# ============================================================
info "检测 WiFi 接口 ..."
WIFI_IFACE=$(detect_wifi_iface)

if [ -z "$WIFI_IFACE" ]; then
    die "未检测到 WiFi 接口, 驱动可能加载失败或 USB 适配器未插入"
fi
ok "WiFi 接口: ${WIFI_IFACE}"

# ============================================================
# 步骤 2: 设置 NetworkManager 不管理 WiFi 设备
# ============================================================
step "2/10 — NetworkManager 解除 WiFi 设备管理"

if command -v nmcli &>/dev/null; then
    if systemctl is-active NetworkManager &>/dev/null; then
        info "设置 NM 不管理 ${WIFI_IFACE} ..."
        nmcli device set "${WIFI_IFACE}" managed no 2>/dev/null && ok "已设置 unmanaged" || warn "设置 unmanaged 失败 (可忽略)"

        NM_CONF_DIR="/etc/NetworkManager/conf.d"
        mkdir -p "$NM_CONF_DIR" 2>/dev/null || true
        cat > "${NM_CONF_DIR}/99-unmanage-wifi.conf" <<EOF
[keyfile]
unmanaged-devices=interface-name:${WIFI_IFACE}
EOF
        ok "NM 持久化配置已写入"
    else
        info "NetworkManager 未运行, 跳过"
    fi
else
    info "nmcli 不可用, 跳过 NM 设置"
fi

# ============================================================
# 步骤 3: 启动 WiFi 接口
# ============================================================
step "3/10 — 启动 WiFi 接口"

ip link set "${WIFI_IFACE}" down 2>/dev/null || true
sleep 1

if ip link set "${WIFI_IFACE}" up 2>/dev/null; then
    ok "接口 ${WIFI_IFACE} 已启动"
else
    die "接口 ${WIFI_IFACE} 启动失败"
fi

sleep 2

# ============================================================
# 步骤 4: 生成 wpa_supplicant 配置
# ============================================================
step "4/10 — 生成 wpa_supplicant 配置"

info "生成配置文件: ${WPA_CONF}"

if command -v wpa_passphrase &>/dev/null; then
    # 删除 wpa_passphrase 输出中的 "#psk=明文" 注释行, 避免明文密码落盘
    WPA_PSK_BLOCK=$(wpa_passphrase "$SSID" "$PSK" | sed '/^[[:space:]]*#psk=/d')
else
    warn "wpa_passphrase 不可用, 将以明文 psk 写入配置 (权限 600)"
    WPA_PSK_BLOCK=$(printf 'network={\n    ssid="%s"\n    psk="%s"\n}' "$SSID" "$PSK")
fi

mkdir -p /etc/wpa_supplicant 2>/dev/null || true
# 先以 600 权限创建文件, 再写入, 避免默认 umask 下的可读窗口
rm -f "$WPA_CONF"
install -m 600 /dev/null "$WPA_CONF"
cat > "$WPA_CONF" <<EOF
# WiFi 连接配置 — 由 deploy.sh 自动生成
# 生成时间: $(date '+%Y-%m-%d %H:%M:%S')
# 接口: ${WIFI_IFACE}

ctrl_interface=/var/run/wpa_supplicant
ctrl_interface_group=0
update_config=1

${WPA_PSK_BLOCK}
EOF

chmod 600 "$WPA_CONF"
ok "配置文件已生成 (权限 600)"

# ============================================================
# 步骤 5: 启动 wpa_supplicant
# ============================================================
step "5/10 — 启动 wpa_supplicant"

# 优先用 wpa_cli 优雅终止本接口的 wpa_supplicant, 避免 pgrep -f 误杀无关进程
wpa_cli -i "${WIFI_IFACE}" terminate &>/dev/null || true
sleep 1
# 兜底: 精确匹配 "-i <iface>" 参数的残留进程
WPA_PIDS=$(pgrep -f -- "wpa_supplicant.*-i[ =]${WIFI_IFACE}([ ]|$)" 2>/dev/null || true)
if [ -n "$WPA_PIDS" ]; then
    info "终止残留 wpa_supplicant 进程: ${WPA_PIDS}"
    for pid in $WPA_PIDS; do
        kill "$pid" 2>/dev/null || true
    done
    sleep 2
    WPA_PIDS=$(pgrep -f -- "wpa_supplicant.*-i[ =]${WIFI_IFACE}([ ]|$)" 2>/dev/null || true)
    for pid in $WPA_PIDS; do
        kill -9 "$pid" 2>/dev/null || true
    done
    sleep 1
fi

# 针对目标接口探测驱动 (仅当该接口 phy 支持 nl80211 时才启用)
WPA_DRIVER=$(detect_wpa_driver "${WIFI_IFACE}")
info "使用 wpa_supplicant 驱动: ${WPA_DRIVER}"

info "启动 wpa_supplicant ..."
wpa_supplicant -B -i "${WIFI_IFACE}" -c "${WPA_CONF}" -D "${WPA_DRIVER}" -f "${WPA_LOG}" 2>/dev/null || true

sleep 5

if pgrep -f -- "wpa_supplicant.*-i[ =]${WIFI_IFACE}([ ]|$)" &>/dev/null; then
    ok "wpa_supplicant 已启动"
else
    warn "启动失败, 尝试仅使用 wext 驱动 ..."
    wpa_supplicant -B -i "${WIFI_IFACE}" -c "${WPA_CONF}" -D wext -f "${WPA_LOG}" 2>/dev/null || true
    sleep 5
    if pgrep -f -- "wpa_supplicant.*-i[ =]${WIFI_IFACE}([ ]|$)" &>/dev/null; then
        ok "wpa_supplicant (wext) 已启动"
        WPA_DRIVER="wext"
    else
        die "wpa_supplicant 启动失败, 请检查日志: ${WPA_LOG}"
    fi
fi

info "等待 WiFi 关联 ..."
ASSOCIATED=false
for _ in $(seq 1 30); do
    if timeout 3 wpa_cli -i "${WIFI_IFACE}" status 2>/dev/null | grep -q "wpa_state=COMPLETED"; then
        ASSOCIATED=true
        break
    fi
    sleep 1
    echo -n "."
done
echo ""

if $ASSOCIATED; then
    ok "WiFi 已关联成功"
    BSSID=$(wpa_cli -i "${WIFI_IFACE}" status 2>/dev/null | awk -F= '/bssid=/{print $2}' || true)
    FREQ=$(wpa_cli -i "${WIFI_IFACE}" status 2>/dev/null | awk -F= '/freq=/{print $2}' || true)
    info "BSSID: ${BSSID:-N/A} | 频率: ${FREQ:-N/A} MHz"
else
    warn "30 秒内未完成关联, 继续 DHCP 尝试 ..."
fi

# ============================================================
# 步骤 6: dhclient 获取 IP
# ============================================================
step "6/10 — DHCP 获取 IP 地址"

info "运行 DHCP 客户端获取 IP (${WIFI_IFACE}) ..."
if run_dhcp "${WIFI_IFACE}"; then
    ok "DHCP 客户端执行完成"
else
    warn "DHCP 客户端返回非零 (可能未获取到 IP, 继续检查 ...)"
fi

IP_ADDR=$(ip -4 addr show "${WIFI_IFACE}" 2>/dev/null | awk '/inet /{print $2}' || true)
if [ -n "$IP_ADDR" ]; then
    ok "IP 地址: ${IP_ADDR}"
else
    die "未获取到 IP 地址"
fi

# ============================================================
# 步骤 7: 自动检测 WiFi 网关并更新默认路由
# ============================================================
step "7/10 — 配置默认路由"

sleep 2

WIFI_GW=$(detect_wifi_gw "${WIFI_IFACE}" "${IP_ADDR}" || true)
if [ -z "$WIFI_GW" ]; then
    warn "无法确定 WiFi 网关 (路由表/DHCP lease/IP 推断均失败)"
fi

ok "WiFi 网关: ${WIFI_GW:-N/A}"

# 先确保 WiFi 默认路由存在 (metric 100, 与既有路由共存, 不先删旧路由)
if ip route show default dev "${WIFI_IFACE}" 2>/dev/null | grep -q default; then
    ok "默认路由已存在 (通过 ${WIFI_IFACE})"
elif [ -n "$WIFI_GW" ]; then
    info "添加默认路由 via ${WIFI_GW} dev ${WIFI_IFACE} (metric 100) ..."
    if ip route add default via "${WIFI_GW}" dev "${WIFI_IFACE}" metric 100 2>/dev/null; then
        ok "默认路由添加成功"
    else
        warn "添加默认路由失败 (可能已存在)"
    fi
else
    warn "网关为空, 跳过默认路由添加"
fi

# 验证 WiFi 网关确实可达后, 才移除其他接口的默认路由 (防止误删有线路由导致 SSH 失联)
if [ -n "$WIFI_GW" ] && ping -c 2 -W 3 -I "${WIFI_IFACE}" "${WIFI_GW}" &>/dev/null; then
    ok "WiFi 网关连通性验证通过, 切换默认路由到 ${WIFI_IFACE}"
    ip -o route show default 2>/dev/null | while read -r line; do
        iface=$(echo "$line" | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}')
        if [ -n "$iface" ] && [ "$iface" != "${WIFI_IFACE}" ]; then
            info "移除 ${iface} 上的默认路由"
            ip route del default dev "$iface" 2>/dev/null || true
        fi
    done
else
    warn "WiFi 网关 ${WIFI_GW:-N/A} 不可达, 保留原有默认路由 (避免 SSH 失联)"
    warn "WiFi 恢复后可手动切换: sudo ip route del default dev <有线接口>"
fi

# ============================================================
# 步骤 8: 更新 DNS 配置
# ============================================================
step "8/10 — 更新 DNS 配置"

info "更新 DNS 配置 ..."

# 备份原 resolv.conf (symlink 也一并备份指向, 便于回退)
if [ -e /etc/resolv.conf ] && [ ! -e /etc/resolv.conf.bak ]; then
    cp -P /etc/resolv.conf /etc/resolv.conf.bak 2>/dev/null || true
fi

# 统一交由公共函数处理 (自动识别 systemd-resolved / resolvconf / symlink)
write_resolv_conf "${WIFI_GW}" "${WIFI_IFACE}"

ok "DNS 已更新:"
# 遍历网关 + DNS_SERVERS 中的每个 nameserver
for ns in "${WIFI_GW}" ${DNS_SERVERS:-}; do
    [ -n "$ns" ] || continue
    info "  nameserver ${ns}"
done

# ============================================================
# 步骤 9: 安装 systemd 开机自启服务
# ============================================================
step "9/10 — 安装 systemd 开机自启服务"

info "创建路由设置脚本: ${ROUTE_SCRIPT}"
mkdir -p /usr/local/bin 2>/dev/null || true
cat > "$ROUTE_SCRIPT" <<'ROUTE_EOF'
#!/bin/bash
# WiFi 路由自动设置脚本 — 开机后由 systemd 调用
# 复用 /usr/local/lib/wifi_common.sh 中的公共函数, 避免与 deploy.sh 逻辑重复
set -euo pipefail

LIB="/usr/local/lib/wifi_common.sh"
# shellcheck source=/usr/local/lib/wifi_common.sh
if [ -f "$LIB" ]; then
    # shellcheck disable=SC1090
    source "$LIB"
else
    echo "WiFi 公共库未找到: $LIB (请重新运行 deploy.sh)" >&2
    exit 1
fi

WIFI_IFACE=$(detect_wifi_iface)
[ -z "$WIFI_IFACE" ] && { echo "未检测到 WiFi 接口" >&2; exit 1; }

# 等待接口拿到 IP (最长 30 秒)
for _ in $(seq 1 30); do
    ip -4 addr show "${WIFI_IFACE}" 2>/dev/null | grep -q "inet " && break
    sleep 1
done

# 确保已通过任一 DHCP 客户端获取 IP (支持 dhclient/dhcpcd/udhcpc 回退)
IP_ADDR=$(ip -4 addr show "${WIFI_IFACE}" 2>/dev/null | awk '/inet /{print $2; exit}')
if [ -z "$IP_ADDR" ]; then
    run_dhcp "${WIFI_IFACE}" || true
fi

# 检测网关: 优先路由表/DHCP lease, 失败再用 IP 推断
WIFI_GW=$(detect_wifi_gw "${WIFI_IFACE}" "${IP_ADDR}" || true)
[ -z "$WIFI_GW" ] && { echo "无法确定 WiFi 网关" >&2; exit 1; }

# 先添加 WiFi 默认路由 (metric 100), 验证网关可达后才移除其他默认路由
if ! ip route show default dev "${WIFI_IFACE}" 2>/dev/null | grep -q default; then
    ip route add default via "${WIFI_GW}" dev "${WIFI_IFACE}" metric 100 2>/dev/null || true
fi

if ping -c 2 -W 3 -I "${WIFI_IFACE}" "${WIFI_GW}" &>/dev/null; then
    ip -o route show default 2>/dev/null | while read -r line; do
        iface=$(echo "$line" | awk '{for(i=1;i<NF;i++) if($i=="dev") print $(i+1)}')
        if [ -n "$iface" ] && [ "$iface" != "${WIFI_IFACE}" ]; then
            ip route del default dev "$iface" 2>/dev/null || true
        fi
    done
fi

# 更新 DNS (自动识别 systemd-resolved / resolvconf / symlink)
write_resolv_conf "${WIFI_GW}" "${WIFI_IFACE}"
ROUTE_EOF
chmod +x "$ROUTE_SCRIPT"
ok "路由脚本已创建"

# 安装公共函数库到板卡固定路径, 供 wifi-route-setup.sh 在开机时 source
mkdir -p "$(dirname "$LIB_DST")" 2>/dev/null || true
install -m 644 "${SCRIPT_DIR}/lib/wifi_common.sh" "$LIB_DST"
ok "公共函数库已安装: ${LIB_DST}"

# 使用本次实际生效的驱动 (可能因回退而为 wext)
WPA_DRV_FROM_CONF="${WPA_DRIVER}"

info "创建 systemd 服务: ${SYSTEMD_FILE}"
cat > "$SYSTEMD_FILE" <<EOF
[Unit]
Description=RTL8188EUS WiFi auto-connect (${WIFI_IFACE})
Wants=network-pre.target
After=network-pre.target systemd-udevd.service local-fs.target
StartLimitIntervalSec=300
StartLimitBurst=3

[Service]
Type=oneshot
RemainAfterExit=yes
TimeoutStartSec=180
ExecStartPre=-/sbin/modprobe 8188eu
# 等待 USB WiFi 网卡枚举完成 (最长 60 秒), 避免开机时接口未就绪导致失败
ExecStartPre=/bin/sh -c 'i=0; while [ \$i -lt 60 ]; do [ -e /sys/class/net/${WIFI_IFACE} ] && exit 0; i=\$((i+1)); sleep 1; done; echo "${WIFI_IFACE} not found" >&2; exit 1'
ExecStartPre=-/bin/mkdir -p /var/run/wpa_supplicant
ExecStartPre=-/sbin/ip link set ${WIFI_IFACE} up
ExecStart=/sbin/wpa_supplicant -B -i ${WIFI_IFACE} -c ${WPA_CONF} -D ${WPA_DRV_FROM_CONF} -f ${WPA_LOG}
# 等待关联完成 (最长 30 秒) 再进入路由脚本, 代替固定 sleep
ExecStartPost=-/bin/sh -c 'i=0; while [ \$i -lt 30 ]; do wpa_cli -i ${WIFI_IFACE} status 2>/dev/null | grep -q "wpa_state=COMPLETED" && exit 0; i=\$((i+1)); sleep 1; done; exit 0'
# DHCP + 默认路由 + DNS 统一由路由脚本处理 (支持 dhclient/dhcpcd/udhcpc 回退)
ExecStartPost=${ROUTE_SCRIPT}
ExecStop=-/sbin/wpa_cli -i ${WIFI_IFACE} terminate
ExecStop=-/sbin/dhclient -r ${WIFI_IFACE}
ExecStop=-/sbin/ip link set ${WIFI_IFACE} down

[Install]
WantedBy=multi-user.target
EOF

ok "服务文件已创建"

# 安装 logrotate 配置, 防止 wpa 日志长期增长撑满 rootfs
if [ -d /etc/logrotate.d ]; then
    cat > "$LOGROTATE_FILE" <<EOF
${WPA_LOG} {
    weekly
    rotate 4
    size 1M
    compress
    missingok
    notifempty
    copytruncate
}
EOF
    ok "logrotate 配置已安装: ${LOGROTATE_FILE}"
else
    warn "系统无 /etc/logrotate.d, 跳过日志轮转配置 (注意定期清理 ${WPA_LOG})"
fi

systemctl daemon-reload 2>/dev/null && ok "systemctl daemon-reload 完成" || warn "daemon-reload 失败"
systemctl enable "${SYSTEMD_SERVICE}" 2>/dev/null && ok "开机自启已启用" || warn "enable 失败"

# ============================================================
# 步骤 10: 验证连通性
# ============================================================
step "10/10 — 验证连通性"

echo -n "  "
if [ -n "$WIFI_GW" ] && ping -c 3 -W 5 "${WIFI_GW}" &>/dev/null; then
    ok "网关 ${WIFI_GW} 可达"
else
    err "网关 ${WIFI_GW:-N/A} 不可达"
fi

echo -n "  "
if ping -c 3 -W 5 8.8.8.8 &>/dev/null; then
    ok "8.8.8.8 可达 (IP 层连通)"
else
    err "8.8.8.8 不可达 (网关或路由问题)"
fi

echo -n "  "
if ping -c 3 -W 5 baidu.com &>/dev/null; then
    ok "baidu.com 可达 (DNS + 网络正常)"
else
    err "baidu.com 不可达 (DNS 或网络问题)"
fi

# ============================================================
# 完成汇总
# ============================================================
echo ""
echo -e "${GREEN}==========================================${NC}"
echo -e "${GREEN}  WiFi 部署完成!${NC}"
echo -e "${GREEN}==========================================${NC}"
echo -e "  接口:     ${WIFI_IFACE}"
echo -e "  SSID:     ${SSID}"
echo -e "  IP:       ${IP_ADDR}"
echo -e "  网关:     ${WIFI_GW:-N/A}"
echo -e "  DNS:      ${WIFI_GW:-N/A} / ${DNS_SERVERS}"
echo -e "  配置:     ${WPA_CONF}"
echo -e "  服务:     ${SYSTEMD_SERVICE}.service (已启用开机自启)"
echo -e "  路由脚本: ${ROUTE_SCRIPT}"
echo ""
echo -e "  ${CYAN}常用命令:${NC}"
echo -e "    查看连接状态:  wpa_cli -i ${WIFI_IFACE} status"
echo -e "    扫描附近 AP:   wpa_cli -i ${WIFI_IFACE} scan && wpa_cli -i ${WIFI_IFACE} scan_results"
echo -e "    重启 WiFi 服务: systemctl restart ${SYSTEMD_SERVICE}"
echo -e "    查看服务状态:  systemctl status ${SYSTEMD_SERVICE}"
echo -e "    停止开机自启:  systemctl disable ${SYSTEMD_SERVICE}"
echo ""
