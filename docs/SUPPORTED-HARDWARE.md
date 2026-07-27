# 支持硬件列表

## 已验证板卡

| 板卡 | SoC | 架构 | 内核 | 状态 | 备注 |
|------|-----|------|------|------|------|
| SiFive HiFive Premier P550 | EIC7700X | riscv64 | 6.6.138-eic7x-2606 | ✅ 实测通过 | Debian |

## 已验证 WiFi 适配器

| 芯片 | USB ID | 频段 | 驱动 | 内核原生 | 状态 | 备注 |
|------|--------|------|------|----------|------|------|
| RTL8188EUS | 0bda:8179 | 2.4GHz | 8188eu (aircrack-ng) | ❌ | ✅ 实测通过 | 需编译安装，NM 不兼容 |
| MT7612U | - | 2.4G+5G | mt76 | ✅ | 🟡 推荐但未实测 | 即插即用，NM 兼容 |

## RTL8188EUS 驱动编译

### 上游源码
- 主线：https://github.com/aircrack-ng/rtl8188eus (v5.7.6.1)
- Linux 6.6+ 适配：https://github.com/gglluukk/rtl8188eus

### 板端编译步骤
```bash
git clone https://github.com/gglluukk/rtl8188eus.git
cd rtl8188eus
make                    # 板端 native 编译
sudo make install       # 安装 .ko 和固件
sudo depmod -a          # 更新模块依赖
```

### 固件部署
编译安装后固件 `rtl8188eufw.bin` 应自动部署到 `/lib/firmware/rtlwifi/`。
如果未自动部署：
```bash
sudo cp rtl8188eufw.bin /lib/firmware/rtlwifi/
```

## 欢迎贡献

如果您在其他 RISC-V 板卡或 WiFi 芯片上测试成功，欢迎提交 PR 更新此列表！

需要提供：
- 板卡型号和 SoC
- 内核版本 (`uname -r`)
- WiFi 芯片型号
- 驱动版本/来源
- 测试结果（连接速度、信号强度、稳定性）
