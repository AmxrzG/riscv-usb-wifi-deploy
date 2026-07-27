# riscv-usb-wifi-deploy

[English](#english) | [中文](#中文)

---

# 中文

**RISC-V Linux 板卡 USB WiFi 一键部署工具箱**

为 SiFive HiFive Premier P550 (EIC7700X) 等 RISC-V 板卡提供 USB WiFi 适配器的一键部署方案，
包含驱动加载、WiFi 连接、路由/DNS 配置、开机自启等全流程自动化。

## 支持硬件

| 板卡 | WiFi 芯片 | 接口 | 状态 |
|------|-----------|------|------|
| SiFive HiFive Premier P550 (EIC7700X) | RTL8188EUS | USB 2.0 | ✅ 实测 |
| （欢迎社区贡献更多板卡/芯片） | | | |

## 快速开始

### 前提条件

- RISC-V Linux 板卡（Debian 系）
- RTL8188EUS USB 无线网卡
- root 权限（sudo）

### 1. 编译驱动（板端原生编译）

```bash
git clone https://github.com/aircrack-ng/rtl8188eus.git
cd rtl8188eus
make && sudo make install
```

> **注意**：本仓库不包含驱动源码。驱动遵循上游 GPL 许可，
> 用户需自行从 [aircrack-ng/rtl8188eus](https://github.com/aircrack-ng/rtl8188eus) 克隆编译。
> 若内核版本较新（6.6+），可尝试 [gglluukk/rtl8188eus](https://github.com/gglluukk/rtl8188eus) 分支。

### 2. 部署 WiFi 连接

```bash
git clone https://github.com/<you>/riscv-usb-wifi-deploy.git
cd riscv-usb-wifi-deploy
sudo ./deploy.sh <SSID>          # 密码交互式输入 (推荐, 不留 shell 历史)
# 或: sudo WIFI_PSK=<PSK> ./deploy.sh <SSID>
# 或: sudo ./deploy.sh <SSID> <PSK>
```

> 提示：也可使用 `sudo ./setup.sh <SSID>` 一键完成驱动编译 + 部署全流程。

`deploy.sh` 会自动完成：
1. 加载 8188eu 驱动模块
2. 检测 WiFi 接口
3. 解除 NetworkManager 管理
4. 生成 wpa_supplicant 配置
5. 启动 wpa_supplicant 并关联
6. DHCP 获取 IP
7. 配置默认路由和 DNS
8. 安装 systemd 开机自启服务
9. 验证连通性

### 3. 检查状态

```bash
sudo ./status.sh
```

### 4. 取消开机自启

```bash
sudo systemctl disable wifi-rtl8188eu
sudo systemctl stop wifi-rtl8188eu
```

## 已知限制

- **RTL8188EUS 仅支持 2.4GHz**，干扰较大时建议换 MT7612U（内核原生 mt76 驱动，即插即用，2.4G+5G 双频）
- **NetworkManager 不兼容**：RTL8188EUS 驱动与 NM 的 wpa_supplicant 集成不兼容，本工具会自动设置 `nmcli device set <iface> managed no`
- **直接覆写 /etc/resolv.conf**：若系统使用 systemd-resolved 需手动适配（详见 [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md)）
- **systemd 开机自启**：USB 设备枚举时序可能导致 wpa_supplicant 启动失败，已通过 udev 规则和 `After=systemd-udevd.service` 缓解

## 项目结构

```
riscv-usb-wifi-deploy/
├── setup.sh                 # 一键初始化+部署脚本（编译驱动→部署→自启）
├── deploy.sh                # WiFi 部署脚本
├── status.sh                # WiFi 状态检测脚本
├── uninstall.sh             # 卸载/清理脚本
├── lib/
│   └── wifi_common.sh       # 公共函数库（颜色/接口检测/DHCP/网关/DNS）
├── systemd/
│   └── wifi-rtl8188eu.service   # systemd 服务模板
├── udev/
│   └── 99-rtl8188eu.rules       # udev 规则（自动加载驱动）
├── docs/
│   ├── NETWORKMANAGER.md    # NetworkManager 不兼容问题与解决方案
│   ├── TROUBLESHOOTING.md   # 常见问题排查
│   ├── QUICK-CHECKLIST.md   # 现场快速排查清单
│   └── SUPPORTED-HARDWARE.md # 支持硬件列表
├── examples/
│   └── wpa_supplicant.conf.example  # wpa_supplicant 配置示例
├── .gitattributes           # 强制脚本使用 LF 换行
├── LICENSE                  # MIT
└── README.md
```

> DNS 可通过环境变量自定义，例如 `sudo DNS_SERVERS="1.1.1.1 8.8.8.8" ./deploy.sh <SSID>`。

## 贡献

欢迎提交 Issue 和 PR！特别是：
- 更多 RISC-V 板卡/ WiFi 芯片的适配
- 开机自启的改进方案
- 其他 Linux 发行版的支持

详见 [CONTRIBUTING.md](CONTRIBUTING.md)。

## 致谢

- 驱动上游：[aircrack-ng/rtl8188eus](https://github.com/aircrack-ng/rtl8188eus) (v5.7.6.1)
- Linux 6.6+ 适配：[gglluukk/rtl8188eus](https://github.com/gglluukk/rtl8188eus)

## 许可证

- **部署脚本**：MIT License（见 [LICENSE](LICENSE)）
- **驱动源码**：GPL（上游仓库，本仓库不包含）

---

# English

**RISC-V Linux Board USB WiFi One-Click Deployment Toolkit**

A one-click deployment solution for USB WiFi adapters on RISC-V boards like SiFive HiFive Premier P550 (EIC7700X),
providing full automation for driver loading, WiFi connection, routing/DNS configuration, and auto-start on boot.

## Supported Hardware

| Board | WiFi Chip | Interface | Status |
|-------|-----------|-----------|--------|
| SiFive HiFive Premier P550 (EIC7700X) | RTL8188EUS | USB 2.0 | ✅ Tested |
| (Community contributions welcome) | | | |

## Quick Start

### Prerequisites

- RISC-V Linux board (Debian-based)
- RTL8188EUS USB WiFi adapter
- Root access (sudo)

### 1. Compile the driver (on-board native build)

```bash
git clone https://github.com/aircrack-ng/rtl8188eus.git
cd rtl8188eus
make && sudo make install
```

> **Note**: This repository does NOT include driver source code. The driver follows upstream GPL license.
> Users must clone and compile from [aircrack-ng/rtl8188eus](https://github.com/aircrack-ng/rtl8188eus).
> For newer kernels (6.6+), try the [gglluukk/rtl8188eus](https://github.com/gglluukk/rtl8188eus) branch.

### 2. Deploy WiFi connection

```bash
git clone https://github.com/<you>/riscv-usb-wifi-deploy.git
cd riscv-usb-wifi-deploy
sudo ./deploy.sh <SSID>          # PSK entered interactively (recommended)
# or: sudo WIFI_PSK=<PSK> ./deploy.sh <SSID>
```

### 3. Check status

```bash
sudo ./status.sh
```

## Known Limitations

- RTL8188EUS only supports 2.4GHz. Consider MT7612U (native mt76 driver, dual-band) for better stability.
- NetworkManager incompatibility: RTL8188EUS driver doesn't work with NM's wpa_supplicant integration. This tool automatically sets `nmcli device set <iface> managed no`.
- Directly overwrites /etc/resolv.conf. May need manual adaptation for systemd-resolved systems.
- systemd auto-start: USB device enumeration timing may cause wpa_supplicant startup failures. Mitigated via udev rules and `After=systemd-udevd.service`.

## License

- **Deployment scripts**: MIT License
- **Driver source code**: GPL (upstream repository, not included here)
