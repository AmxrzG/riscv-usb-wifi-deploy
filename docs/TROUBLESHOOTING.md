# 常见问题排查 (Troubleshooting)

## 驱动加载失败

### 症状
`lsmod | grep 8188eu` 无输出，或 `modprobe 8188eu` 报错

### 排查步骤

1. 确认 USB 设备已插入：`lsusb | grep -i realtek`
2. 确认内核版本匹配：`uname -r`（6.6+ 内核需用 gglluukk 分支）
3. 确认 .ko 文件存在：`find /lib/modules/$(uname -r) -name "8188eu.ko*"`
4. 尝试 insmod：`sudo insmod /path/to/8188eu.ko`
5. 查看内核日志：`dmesg | tail -30`

### 常见原因
- 未编译安装驱动（需在板端 native `make && make install`）
- 固件缺失：确认 `/lib/firmware/rtlwifi/rtl8188eufw.bin` 存在
- 内核版本不匹配：需重新编译

---

## wpa_supplicant 启动失败

### 症状
`pgrep wpa_supplicant` 无输出，或 `wifi-rtl8188eu.service` failed

### 排查步骤

1. 查看日志：`cat /var/log/wpa_wifi.log`
2. 确认配置文件存在：`ls -la /etc/wpa_supplicant/wpa_wifi.conf`
3. 尝试前台启动调试：
   ```bash
   sudo wpa_supplicant -i wlan0 -c /etc/wpa_supplicant/wpa_wifi.conf -D wext -dd
   ```
4. 尝试不同驱动：`-D nl80211` 或 `-D wext`

---

## WiFi 已关联但无 IP

### 症状
`wpa_cli status` 显示 `wpa_state=COMPLETED`，但 `ip addr` 无 IP

### 排查步骤

1. 手动运行 dhclient：`sudo dhclient -v -1 -timeout 30 wlan0`
2. 检查 DHCP 服务是否可达
3. 尝试静态 IP 配置（如果 DHCP 不可用）

---

## 有 IP 但无法上网

### 症状
`ip addr` 有 IP，但 `ping 8.8.8.8` 失败

### 排查步骤

1. 检查默认路由：`ip route show default`
   - 如果走有线接口：`sudo ip route del default dev eth0`
   - 添加 WiFi 路由：`sudo ip route add default via <GW> dev wlan0`
2. 检查 DNS：`cat /etc/resolv.conf`
   - 确保有 `nameserver` 条目
3. 分层测试：
   - `ping <GW>` → 网关可达？
   - `ping 8.8.8.8` → IP 层连通？
   - `ping baidu.com` → DNS 正常？

---

## systemd 开机自启不生效

### 症状
重启后 WiFi 未自动连接

### 排查步骤

1. 查看服务状态：`systemctl status wifi-rtl8188eu.service`
2. 查看启动日志：`journalctl -u wifi-rtl8188eu.service --boot=0 -n 100`
3. 常见原因：
   - USB 设备未就绪（udev 未完成枚举）→ 安装 udev 规则：`sudo cp udev/99-rtl8188eu.rules /etc/udev/rules.d/`
   - PIDFile 目录不存在 → 已在 ExecStartPre 中 mkdir
   - NetworkManager 重新接管 → 确认 unmanaged 配置生效：`nmcli device show wlan0 | grep NM-MANAGED`
   - dhclient 超时 → 已改为 `-1 -timeout 30` 防止阻塞

### 验证
```bash
sudo reboot
# 重启后通过有线网口 SSH 连入
ssh user@board
systemctl status wifi-rtl8188eu.service  # 应 active (exited)
ip addr show wlan0                        # 应有 IP
ping -c 3 baidu.com                       # 应通
```

---

## systemd-resolved 与 /etc/resolv.conf 冲突

### 症状
DNS 无法解析，`/etc/resolv.conf` 是 symlink 到 `/run/systemd/resolve/stub-resolv.conf`

### 解决

1. 使用 resolvconf（如果可用）：
   ```bash
   echo -e "nameserver 192.168.1.1\nnameserver 8.8.8.8" | sudo resolvconf -a wlan0
   ```
2. 或者直接修改 systemd-resolved 配置：
   ```bash
   sudo mkdir -p /etc/systemd/resolved.conf.d
   cat > /etc/systemd/resolved.conf.d/dns.conf <<EOF
   [Resolve]
   DNS=192.168.1.1 8.8.8.8
   EOF
   sudo systemctl restart systemd-resolved
   ```

---

## 信号弱/不稳定

### 建议
- RTL8188EUS 仅 2.4GHz，2.4G 频段干扰较大
- 尝试靠近路由器或更换信道
- 长期方案：换用 MT7612U（5GHz 双频，内核原生驱动）
