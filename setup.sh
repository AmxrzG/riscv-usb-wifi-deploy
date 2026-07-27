#!/bin/bash
# ============================================================
# WiFi 一键初始化 + 部署脚本 — RISC-V Linux 板卡
# 功能: 安装依赖 → 编译安装 8188eu 驱动 → 安装 udev 规则
#       → 部署 WiFi 连接 (调用 deploy.sh) → 确认开机自启
# 用法: sudo ./setup.sh <SSID> [PSK] [驱动源码目录]
#   PSK 建议省略 (交互式输入不回显), 或通过环境变量 WIFI_PSK 传入
# 环境变量:
#   FORCE_REBUILD=1    驱动已安装时也强制重新编译
#   DRIVER_REPO=<url>  自定义驱动仓库地址 (默认按内核版本自动选择)
#   SKIP_APT=1         跳过 apt 依赖安装 (离线环境)
# ============================================================

set -Eeuo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
source "${SCRIPT_DIR}/lib/wifi_common.sh"
trap 'err "Error at line $LINENO (exit $?)"' ERR

require_root

SSID="${1:?用法: sudo $0 <SSID> [PSK] [驱动源码目录]}"
if [ -n "${2:-}" ]; then
    PSK="$2"
    warn "通过命令行传入 PSK 会留在 shell 历史与进程列表中, 建议省略第 2 参数改用交互输入"
elif [ -n "${WIFI_PSK:-}" ]; then
    PSK="$WIFI_PSK"
else
    read -rs -p "请输入 WiFi 密码 (输入不回显): " PSK
    echo ""
fi
DRIVER_SRC="${3:-}"

# 提前校验 SSID/PSK, 避免驱动编译数分钟后才发现密码非法
# (validate_ssid_psk 在 lib/wifi_common.sh 中定义)
validate_ssid_psk "$SSID" "$PSK"

KERNEL_REL="$(uname -r)"
DRIVER_BUILD_DIR="/usr/local/src/rtl8188eus"
FIRMWARE_FILE="/lib/firmware/rtlwifi/rtl8188eufw.bin"
UDEV_RULE_SRC="${SCRIPT_DIR}/udev/99-rtl8188eu.rules"
UDEV_RULE_DST="/etc/udev/rules.d/99-rtl8188eu.rules"
SYSTEMD_SERVICE="wifi-rtl8188eu"

echo -e "${CYAN}==========================================${NC}"
echo -e "${CYAN}  WiFi 一键初始化 + 部署 — RISC-V Linux${NC}"
echo -e "${CYAN}==========================================${NC}"
echo -e "  内核版本: ${GREEN}${KERNEL_REL}${NC}"

# ============================================================
# 步骤 1: 安装编译与运行依赖
# ============================================================
step "1/6 — 安装编译与运行依赖"

if [ "${SKIP_APT:-0}" = "1" ]; then
    info "SKIP_APT=1, 跳过依赖安装"
elif command -v apt-get &>/dev/null; then
    info "使用 apt-get 安装依赖 ..."
    apt-get update -qq || warn "apt-get update 失败 (继续尝试安装)"
    apt-get install -y --no-install-recommends \
        build-essential bc bison flex git \
        wpasupplicant isc-dhcp-client iw usbutils \
        || die "依赖安装失败; 离线环境请设置 SKIP_APT=1 并自备工具链"
    apt-get install -y "linux-headers-${KERNEL_REL}" 2>/dev/null \
        || warn "软件源中无 linux-headers-${KERNEL_REL} (若板卡镜像已内置内核头文件可忽略)"
else
    warn "非 apt 系发行版, 请自行确保已安装: gcc/make/内核头文件/wpa_supplicant/dhclient/iw"
fi

ok "依赖处理完成"

# ============================================================
# 步骤 2: 获取驱动源码
# ============================================================
step "2/6 — 获取 RTL8188EUS 驱动源码"

NEED_BUILD=1
if [ "${FORCE_REBUILD:-0}" != "1" ] && modinfo 8188eu &>/dev/null; then
    ok "8188eu 驱动已安装 (modinfo 可见), 跳过编译 (FORCE_REBUILD=1 可强制重编)"
    NEED_BUILD=0
fi

if [ "$NEED_BUILD" = "1" ]; then
    if [ -n "$DRIVER_SRC" ]; then
        [ -d "$DRIVER_SRC" ] || die "指定的驱动源码目录不存在: ${DRIVER_SRC}"
        DRIVER_BUILD_DIR="$DRIVER_SRC"
        ok "使用本地驱动源码: ${DRIVER_BUILD_DIR}"
    elif [ -d "${DRIVER_BUILD_DIR}/.git" ]; then
        ok "复用已有源码目录: ${DRIVER_BUILD_DIR}"
    elif [ -d "$DRIVER_BUILD_DIR" ]; then
        # 已存在但非 git 仓库 (如上次 clone 中断残留 / 手动解压的 tarball)
        warn "目录 ${DRIVER_BUILD_DIR} 已存在但非 git 仓库, 直接使用已有源码"
    else
        # 内核 >= 6.6 使用 gglluukk 分支, 否则 aircrack-ng 主线
        KMAJ="${KERNEL_REL%%.*}"
        KREST="${KERNEL_REL#*.}"
        KMIN="${KREST%%[.-]*}"
        DEFAULT_REPO="https://github.com/aircrack-ng/rtl8188eus.git"
        if [ "$KMAJ" -gt 6 ] || { [ "$KMAJ" -eq 6 ] && [ "$KMIN" -ge 6 ]; }; then
            DEFAULT_REPO="https://github.com/gglluukk/rtl8188eus.git"
        fi
        REPO="${DRIVER_REPO:-$DEFAULT_REPO}"
        info "克隆驱动源码: ${REPO}"
        git clone --depth 1 "$REPO" "$DRIVER_BUILD_DIR" \
            || die "克隆失败; 无网络时可将源码拷到板上并以第 3 个参数指定目录"
        ok "源码就绪: ${DRIVER_BUILD_DIR}"
    fi
fi

# ============================================================
# 步骤 3: 编译并安装驱动 + 固件检查
# ============================================================
step "3/6 — 编译并安装驱动"

if [ "$NEED_BUILD" = "1" ]; then
    # 内核构建目录检查放在此处 (而非步骤1), 这样"驱动已安装只需重连"时
    # 即使板卡镜像删除了内核头文件也不会被阻断
    [ -e "/lib/modules/${KERNEL_REL}/build" ] \
        || die "缺少内核构建目录 /lib/modules/${KERNEL_REL}/build, 无法编译驱动 (FORCE_REBUILD=1 时才会尝试编译)"
    info "板端 native 编译中 (可能需要几分钟) ..."
    make -C "$DRIVER_BUILD_DIR" -j"$(nproc 2>/dev/null || echo 1)" \
        || die "编译失败; 请确认内核头文件与驱动分支匹配 (6.6+ 用 gglluukk 分支)"
    make -C "$DRIVER_BUILD_DIR" install || die "make install 失败"
    depmod -a
    ok "驱动编译安装完成"
else
    info "跳过编译"
fi

if [ -f "$FIRMWARE_FILE" ]; then
    ok "固件已就位: ${FIRMWARE_FILE}"
else
    FW_SRC=$(find "$DRIVER_BUILD_DIR" -name "rtl8188eufw.bin" 2>/dev/null | head -1 || true)
    if [ -n "$FW_SRC" ]; then
        mkdir -p /lib/firmware/rtlwifi
        cp "$FW_SRC" "$FIRMWARE_FILE"
        ok "固件已复制到: ${FIRMWARE_FILE}"
    else
        warn "未找到 rtl8188eufw.bin (部分驱动分支内置固件, 可先继续观察)"
    fi
fi

# ============================================================
# 步骤 4: 安装 udev 规则 (插入 USB 自动加载驱动)
# ============================================================
step "4/6 — 安装 udev 规则"

cp "$UDEV_RULE_SRC" "$UDEV_RULE_DST"
udevadm control --reload-rules 2>/dev/null || true
udevadm trigger --subsystem-match=usb 2>/dev/null || true
ok "udev 规则已安装: ${UDEV_RULE_DST}"

# ============================================================
# 步骤 5: 部署 WiFi 连接 (驱动加载/关联/DHCP/路由/DNS/自启服务)
# ============================================================
step "5/6 — 部署 WiFi 连接 (deploy.sh)"

# 通过环境变量传递 PSK, 避免出现在进程列表中
WIFI_PSK="$PSK" bash "${SCRIPT_DIR}/deploy.sh" "$SSID"

# ============================================================
# 步骤 6: 确认开机自启
# ============================================================
step "6/6 — 确认开机自启"

if systemctl is-enabled "$SYSTEMD_SERVICE" &>/dev/null; then
    ok "服务 ${SYSTEMD_SERVICE} 已启用开机自启"
else
    systemctl enable "$SYSTEMD_SERVICE" \
        && ok "已补充启用开机自启" \
        || die "systemctl enable ${SYSTEMD_SERVICE} 失败"
fi

echo ""
echo -e "${GREEN}==========================================${NC}"
echo -e "${GREEN}  初始化 + 部署全部完成!${NC}"
echo -e "${GREEN}==========================================${NC}"
echo -e "  验证自启:  sudo reboot 后运行 sudo ./status.sh"
echo -e "  快速排查:  docs/QUICK-CHECKLIST.md"
echo ""
