## VPN Kit v1.0.1 控制台视觉优化

- `vpn ui` 在顶部居中显示名称和版本号，状态栏和快捷键区随窗口宽度调整间距。窗口低于 19 行时自动收起标题框。
- 绿色圆点标记当前连接，箭头标记光标位置。支持真彩色的终端还会显示浅蓝灰色选中背景。
- 节点列表按可用宽度分列显示名称、线路和倍率。保留键盘导航、鼠标点击、滚动、测速和复制。

### 从 v1.0.0 更新

运行 `vpn upgrade kit`，然后重新打开 `vpn ui`。更新工具无需重启 VPN，也不会更新 mihomo 内核。可用 `vpn version` 确认版本，或用 `vpn rollback` 回退。

### 从更早版本更新

请先备份个人配置，再下载 **vpn-kit-v1.0.1.zip** 并解压。在包含 install.sh 的目录运行对应命令，无需卸载。安装器保留已有 config.yaml，会重新安装并启动内核，网络可能短暂中断。

- macOS 运行 `bash install.sh`
- Windows PowerShell 运行 `powershell -ExecutionPolicy Bypass -File .\windows\install.ps1`
