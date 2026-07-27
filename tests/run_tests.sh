#!/bin/bash
# ============================================================
# 单元测试 — lib/wifi_common.sh
# 用法: bash tests/run_tests.sh
# 无外部框架依赖; 依赖外部命令的函数通过 PATH mock 隔离
# ============================================================

set -u

TESTS_DIR="$(cd "$(dirname "$0")" && pwd)"
REPO_DIR="$(dirname "$TESTS_DIR")"

# shellcheck source=../lib/wifi_common.sh
source "${REPO_DIR}/lib/wifi_common.sh"

PASS=0
FAIL=0

assert_eq() {  # 用法: assert_eq <描述> <期望> <实际>
    local desc="$1" expected="$2" actual="$3"
    if [ "$expected" = "$actual" ]; then
        PASS=$((PASS + 1))
        echo -e "  ${GREEN}[PASS]${NC} ${desc}"
    else
        FAIL=$((FAIL + 1))
        echo -e "  ${RED}[FAIL]${NC} ${desc}"
        echo "         期望: '${expected}'"
        echo "         实际: '${actual}'"
    fi
}

assert_rc() {  # 用法: assert_rc <描述> <期望返回码> <实际返回码>
    assert_eq "$1" "rc=$2" "rc=$3"
}

# --- mock 环境准备 ---
MOCK_DIR=$(mktemp -d)
trap 'rm -rf "$MOCK_DIR"' EXIT

make_mock() {  # 用法: make_mock <命令名> <脚本内容>
    printf '#!/bin/bash\n%s\n' "$2" > "${MOCK_DIR}/$1"
    chmod +x "${MOCK_DIR}/$1"
}

# 一个不含 sbin 的最小 PATH (保证找不到真实的 dhclient/iw 等)
CLEAN_PATH="/usr/bin:/bin"

# ============================================================
echo ""
echo "=== infer_gateway ==="
assert_eq "/24 网段"          "192.168.1.1"  "$(infer_gateway 192.168.1.50/24)"
assert_eq "/16 网段"          "10.0.0.1"     "$(infer_gateway 10.0.5.77/16)"
assert_eq "/22 网段"          "172.16.20.1"  "$(infer_gateway 172.16.20.5/22)"
assert_eq "/8 网段"           "10.0.0.1"     "$(infer_gateway 10.20.30.40/8)"
assert_eq "/25 网段 (下半段)" "192.168.1.129" "$(infer_gateway 192.168.1.200/25)"
assert_eq "无掩码退化为 /24"  "192.168.1.1"  "$(infer_gateway 192.168.1.50)"
infer_gateway "" >/dev/null 2>&1
assert_rc "空输入返回非零" "1" "$?"

# 边界: 前缀越界 / 非法 / octet 越界 均安全退化, 不推断错误网关
assert_eq "prefix=0 退化为 .1"   "192.168.1.1"  "$(infer_gateway 192.168.1.50/0)"
assert_eq "prefix=32 退化为 .1"  "192.168.1.1"  "$(infer_gateway 192.168.1.50/32)"
assert_eq "非法前缀退化为 .1"    "192.168.1.1"  "$(infer_gateway 192.168.1.50/abc)"
assert_eq "octet 越界输出为空"   ""             "$(infer_gateway 192.168.999.1/24)"
infer_gateway 192.168.999.1/24 >/dev/null 2>&1
assert_rc "octet 越界返回非零"   "1"            "$?"

# ============================================================
echo ""
echo "=== mask_psk ==="
assert_eq "明文 psk 行脱敏"   'psk=***'  "$(mask_psk 'psk="MySecret123"')"
assert_eq "#psk 注释行脱敏"   '#psk=***' "$(mask_psk '#psk="MySecret123"')"
assert_eq "psk 十六进制脱敏"  'psk=***'  "$(mask_psk 'psk=abcdef0123456789')"
assert_eq "无 psk 的行原样输出" 'ssid="MyWiFi"' "$(mask_psk 'ssid="MyWiFi"')"

# ============================================================
echo ""
echo "=== detect_wpa_driver ==="
# iw 存在且接口可查询 → nl80211,wext
make_mock iw '[ "$1" = "dev" ] && [ "${3:-}" = "info" ] && exit 0; exit 1'
assert_eq "iw 可查询接口 → nl80211,wext" "nl80211,wext" \
    "$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wpa_driver wlan0)"

# iw 存在但接口查询失败 → wext
make_mock iw 'exit 1'
assert_eq "iw 查询失败 → wext" "wext" \
    "$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wpa_driver wlan0)"

# iw 不存在 → wext
rm -f "${MOCK_DIR}/iw"
assert_eq "无 iw 命令 → wext" "wext" \
    "$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wpa_driver wlan0)"

# ============================================================
echo ""
echo "=== run_dhcp ==="
# 仅有 dhclient → 使用 dhclient
make_mock dhclient 'echo "mock-dhclient $*"'
OUT=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" run_dhcp wlan0)
assert_rc "dhclient 可用时返回 0" "0" "$?"
case "$OUT" in
    *mock-dhclient*) assert_eq "调用的是 dhclient" "yes" "yes" ;;
    *)               assert_eq "调用的是 dhclient" "yes" "no ($OUT)" ;;
esac
rm -f "${MOCK_DIR}/dhclient"

# 仅有 dhcpcd → 回退 dhcpcd
make_mock dhcpcd 'echo "mock-dhcpcd $*"'
OUT=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" run_dhcp wlan0)
assert_rc "回退 dhcpcd 返回 0" "0" "$?"
case "$OUT" in
    *mock-dhcpcd*) assert_eq "调用的是 dhcpcd" "yes" "yes" ;;
    *)             assert_eq "调用的是 dhcpcd" "yes" "no ($OUT)" ;;
esac
rm -f "${MOCK_DIR}/dhcpcd"

# 仅有 udhcpc → 回退 udhcpc
make_mock udhcpc 'echo "mock-udhcpc $*"'
OUT=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" run_dhcp wlan0)
assert_rc "回退 udhcpc 返回 0" "0" "$?"
rm -f "${MOCK_DIR}/udhcpc"

# 三者皆无 → 返回 1
PATH="${MOCK_DIR}:${CLEAN_PATH}" run_dhcp wlan0 >/dev/null 2>&1
assert_rc "无任何 DHCP 客户端返回 1" "1" "$?"

# ============================================================
echo ""
echo "=== detect_wifi_iface ==="
# /sys 无匹配 (或非 Linux 环境) 时回退 iw dev 输出的第一个 Interface
make_mock iw 'if [ "${1:-}" = "dev" ] && [ $# -eq 1 ]; then printf "phy#0\n\tInterface wlan7\n"; exit 0; fi; exit 1'
make_mock ip 'exit 1'
IFACE=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wifi_iface)
# 在真实 Linux 板卡上 /sys 可能命中 wlan0, 两种结果都视为正确
case "$IFACE" in
    wlan7|wlan0) assert_eq "回退 iw dev 检测接口" "yes" "yes" ;;
    *)           assert_eq "回退 iw dev 检测接口" "wlan7|wlan0" "$IFACE" ;;
esac
rm -f "${MOCK_DIR}/iw"

# iw 不可用时回退 ip link (mock 输出含 wlx 接口)
make_mock ip 'printf "1: lo: <LOOPBACK>\n2: eth0: <BROADCAST>\n3: wlx00e1b0102030: <BROADCAST>\n"'
IFACE=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wifi_iface)
case "$IFACE" in
    wlx00e1b0102030|wlan0) assert_eq "回退 ip link 检测 wlx 接口" "yes" "yes" ;;
    *)                     assert_eq "回退 ip link 检测 wlx 接口" "wlx00e1b0102030" "$IFACE" ;;
esac
rm -f "${MOCK_DIR}/ip"

# ============================================================
echo ""
echo "=== detect_wifi_gw ==="
# 1) 路由表已有网关 → 优先返回
make_mock ip 'case "$*" in *"route show dev"*) echo "default via 192.168.1.1 dev wlan0";; *) exit 1;; esac'
OUT=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wifi_gw wlan0 192.168.1.50/24)
assert_eq "路由表网关优先" "192.168.1.1" "$OUT"
rm -f "${MOCK_DIR}/ip"

# 2) 无默认路由 + 提供 IP → 由 IP 推断
make_mock ip 'exit 1'
OUT=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wifi_gw wlan0 192.168.1.50/24)
assert_eq "无路由则 IP 推断" "192.168.1.1" "$OUT"
rm -f "${MOCK_DIR}/ip"

# 3) 全部失败 (无路由 + 无 IP) → 返回非零且输出为空
make_mock ip 'exit 1'
OUT=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wifi_gw wlan0 "")
assert_eq "全部失败输出为空" "" "$OUT"
PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wifi_gw wlan0 "" >/dev/null 2>&1
assert_rc "全部失败返回非零" "1" "$?"
rm -f "${MOCK_DIR}/ip"

# 4) DHCP lease 网关 (仅在可写 /var/lib/dhcp 时验证)
if [ -w /var/lib ] 2>/dev/null; then
    mkdir -p /var/lib/dhcp 2>/dev/null || true
    printf 'option routers 192.168.99.254;\n' > /var/lib/dhcp/dhclient.wlan0.leases
    make_mock ip 'exit 1'
    OUT=$(PATH="${MOCK_DIR}:${CLEAN_PATH}" detect_wifi_gw wlan0 "")
    assert_eq "lease 网关生效" "192.168.99.254" "$OUT"
    rm -f /var/lib/dhcp/dhclient.wlan0.leases
    rm -f "${MOCK_DIR}/ip"
else
    echo "  (跳过 lease 测试: 当前用户无 /var/lib 写权限)"
fi

# ============================================================
echo ""
echo "=== DNS_SERVERS 默认值 ==="
assert_eq "默认 DNS 列表" "114.114.114.114 8.8.8.8" "$DNS_SERVERS"

# ============================================================
echo ""
echo "=========================================="
echo -e "  ${GREEN}通过: ${PASS}${NC}  ${RED}失败: ${FAIL}${NC}"
echo "=========================================="
[ "$FAIL" -eq 0 ]
