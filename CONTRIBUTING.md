# 贡献指南

感谢您对 riscv-usb-wifi-deploy 的关注！

## 如何贡献

### 报告问题

- 使用 [GitHub Issues](../../issues) 报告 Bug 或提出功能建议
- 请包含：板卡型号、内核版本、WiFi 芯片、错误日志

### 提交代码

1. Fork 本仓库
2. 创建特性分支：`git checkout -b feature/my-feature`
3. 提交修改：`git commit -m 'Add some feature'`
4. 推送分支：`git push origin feature/my-feature`
5. 提交 Pull Request

### 代码规范

- Shell 脚本请通过 shellcheck 检查：`shellcheck deploy.sh status.sh`
- 新增函数请在 `lib/wifi_common.sh` 中定义（避免重复）
- 不硬编码凭据（SSID/PSK/IP/密码）
- 新增功能请更新对应文档

### 特别欢迎的贡献

- 更多 RISC-V 板卡的适配和测试报告
- 更多 WiFi 芯片的支持（如 MT7612U）
- systemd 开机自启的改进方案
- 其他 Linux 发行版（Ubuntu、Fedora 等）的支持
- 国际化/翻译

## 许可证

提交的代码将采用 MIT 许可证。
