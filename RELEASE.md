## VPN Kit v1.0.0 首个正式版

- 运行 `vpn ui` 打开交互控制台。支持鼠标点击、滚轮、搜索、测速、双栏节点和一键复制。
- 运行 `vpn version` 查看工具和 mihomo 版本，`vpn check-update` 手动检查更新。
- `vpn upgrade kit` 更新工具，无需重启 VPN。`vpn rollback` 回退上次工具更新。`vpn upgrade core` 单独升级内核，`vpn upgrade` 依次升级两者。

### 从历史版本迁移

旧版的 `vpn upgrade` 只能更新内核。请下载下方的 **vpn-kit-v1.0.0.zip**，解压后在包含 install.sh 的目录执行对应命令。请先备份个人配置，无需卸载。安装器保留已有 config.yaml，会重新安装并启动内核，网络可能短暂中断。

- macOS 运行 `bash install.sh`
- Windows PowerShell 运行 `powershell -ExecutionPolicy Bypass -File .\windows\install.ps1`

安装后用 `vpn version` 确认显示 `VPN Kit v1.0.0`。从本版开始，工具更新无需 Git。发布包不包含 mihomo 内核、订阅或个人配置，离线安装见 README。
