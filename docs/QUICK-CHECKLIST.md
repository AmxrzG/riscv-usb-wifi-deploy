# 现场快速排查清单 (Quick Checklist)

> 面向现场操作，按顺序逐项检查：**任何一项失败，先按"失败时处理"操作，完成后从该项重新检查再继续。**
> 详细原理与说明见 [TROUBLESHOOTING.md](TROUBLESHOOTING.md)。

## 第 0 步：一键体检

```bash
sudo ./status.sh
```

正常则无需继续；有 FAIL/WARN 时按下表逐项定位。

## 排查顺序表

| # | 检查项 | 命令 | 期望结果 | 失败时处理 |
|---|--------|------|----------|-----------|
| 1 | USB 硬件识别 | `lsusb \| grep -i realtek` | 看到 `0bda:8179` | 重新插拔 / 换 USB 口 / 换线 |
| 2 | 驱动已加载 | `lsmod \| grep 8188eu` | 有输出 | `sudo modprobe 8188eu`；失败→ `find /lib/modules/$(uname -r) -name "8188eu.ko*"` 后 `sudo insmod <路径>`；仍失败→重新编译（内核 6.6+ 用 gglluukk 分支），见 `dmesg \| tail -30` |
| 3 | 固件存在 | `ls /lib/firmware/rtlwifi/rtl8188eufw.bin` | 文件存在 | 从驱动源码目录复制：`sudo cp rtl8188eufw.bin /lib/firmware/rtlwifi/` |
| 4 | 接口出现 | `ip link show \| grep -E 'wlan\|wlx'` | 有 `wlan0` 或 `wlx*` | 看 `dmesg \| tail -30` 驱动报错；回到第 2 项 |
| 5 | 接口 UP | `cat /sys/class/net/wlan0/operstate` | `up` | `sudo ip link set wlan0 up` |
| 6 | NM 未接管 | `nmcli device show wlan0 \| grep NM-MANAGED` | `no` | `sudo nmcli device set wlan0 managed no`（持久化见 NETWORKMANAGER.md） |
| 7 | wpa 进程在跑 | `pgrep -af wpa_supplicant` | 有进程 | 看日志 `cat /var/log/wpa_wifi.log`；前台调试：`sudo wpa_supplicant -i wlan0 -c /etc/wpa_supplicant/wpa_wifi.conf -D wext -dd` |
| 8 | 已关联 AP | `wpa_cli -i wlan0 status \| grep wpa_state` | `COMPLETED` | 核对 SSID/密码；尝试换驱动 `-D wext` 或 `-D nl80211`；`wpa_cli -i wlan0 scan && wpa_cli -i wlan0 scan_results` 确认能扫到目标 AP |
| 9 | 已获取 IP | `ip -4 addr show wlan0` | 有 `inet x.x.x.x` | `sudo dhclient -v -1 wlan0`；DHCP 不可用则配静态 IP |
| 10 | 默认路由正确 | `ip route show default` | `via <GW> dev wlan0` | 走了有线：`sudo ip route del default dev eth0`；缺失：`sudo ip route add default via <GW> dev wlan0` |
| 11 | DNS 可用 | `cat /etc/resolv.conf` | 有 `nameserver` 条目 | 补写 nameserver；若是 systemd-resolved symlink，见 TROUBLESHOOTING.md 对应章节 |
| 12 | 连通性 | `ping -c 3 8.8.8.8` 和 `ping -c 3 baidu.com` | 都通 | 8.8.8.8 不通→回第 10 项查路由；仅域名不通→回第 11 项查 DNS |
| 13 | 自启已启用 | `systemctl is-enabled wifi-rtl8188eu` | `enabled` | `sudo systemctl enable wifi-rtl8188eu` |

## 常见症状速查（直接跳转到对应项）

| 症状 | 从第几项查起 |
|------|-------------|
| `lsmod` 无 8188eu / modprobe 报错 | 1 → 2 → 3 |
| 有驱动但没有 wlan0 接口 | 3 → 4 |
| `wpa_state=COMPLETED` 但没有 IP | 9 |
| 有 IP 但 ping 不通外网 | 10 → 11 |
| 能 ping 8.8.8.8 但域名解析失败 | 11 |
| 重启后 WiFi 不自动连接 | 见下方"重启自启验证" |
| 信号弱 / 频繁掉线 | 2.4G 干扰大：靠近路由器/换信道；长期方案换 MT7612U |

## 重启自启验证

```bash
sudo reboot
# 重启后通过有线网口 SSH 连入
systemctl status wifi-rtl8188eu.service   # 应为 active (exited)
ip addr show wlan0                        # 应有 IP
ping -c 3 baidu.com                       # 应通
```

失败时依次查看：

```bash
journalctl -u wifi-rtl8188eu.service -b -n 100   # 本次开机服务日志
cat /var/log/wpa_wifi.log                        # wpa_supplicant 日志
ls /etc/udev/rules.d/99-rtl8188eu.rules          # udev 规则是否已安装
nmcli device show wlan0 | grep NM-MANAGED        # NM 是否重新接管 (应为 no)
```
