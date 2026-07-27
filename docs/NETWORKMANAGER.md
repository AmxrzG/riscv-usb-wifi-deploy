# NetworkManager 不兼容问题与解决方案

## 问题现象

在 SiFive P550 (EIC7700X) 板卡上使用 RTL8188EUS USB WiFi 适配器时，
NetworkManager 反复报告 `ssid-not-found` 关联超时，导致无法自动连接 WiFi。

## 根因

RTL8188EUS 驱动（aircrack-ng 开源版本）与 NetworkManager 的 wpa_supplicant 集成不兼容：
- NM 调用 wpa_supplicant 时使用的 nl80211 接口，RTL8188EUS 仅部分支持
- 驱动注册的 `wext` 接口在 NM 管理下不稳定
- NM 的 WiFi 扫描/关联超时阈值与该驱动的响应时间不匹配

## 解决方案

### 方案 A：绕过 NetworkManager（推荐，本工具默认）

1. 将 WiFi 接口设为 NM unmanaged：
   ```bash
   nmcli device set wlan0 managed no
   ```

2. 写入持久化配置：
   ```bash
   cat > /etc/NetworkManager/conf.d/99-unmanage-wifi.conf <<EOF
   [keyfile]
   unmanaged-devices=interface-name:wlan0
   EOF
   ```

3. 手动使用 wpa_supplicant + dhclient 连接

### 方案 B：完全禁用 NetworkManager

```bash
sudo systemctl stop NetworkManager
sudo systemctl disable NetworkManager
```

> **注意**：如果板卡通过有线网口连接且依赖 NM 管理，不要禁用 NM，使用方案 A。

### 方案 C：换用兼容 NM 的 WiFi 芯片

MT7612U（MediaTek）使用内核原生 `mt76` 驱动，与 NetworkManager 完全兼容，
支持 2.4G+5G 双频，即插即用无需编译驱动。长期使用推荐此方案。

## 本工具的处理

`deploy.sh` 在步骤 2 中自动执行方案 A：
1. 检测 NM 是否运行
2. 将检测到的 WiFi 接口设为 unmanaged
3. 写入持久化配置文件

如果 NM 未运行或 nmcli 不可用，则自动跳过。
