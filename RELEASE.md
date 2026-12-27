## VPN Kit v1.1.1 表头分隔对齐修复

- 去掉双栏节点表头之间的分隔点，改用等宽空白对齐「倍率」和「#」，避免表头处出现错位分隔符。
- 节点行之间的弱化分隔点保持不变。

### v1.1.0 包含的主要更新

- 控制台沿用终端主题色，光标所在项使用反显；窗口达到 70 列 × 24 行时显示左侧「操作」菜单。
- 节点列表满行时分为双栏，先从上到下排满左栏再接右栏，最多展示 15 行。
- macOS 启动增加连通性检查与 `mihomo.log` 日志轮转。

### 更新方式

已安装 v1.1.0 的用户运行 `vpn upgrade kit`，再重新打开 `vpn ui` 即可。工具升级不重启 VPN。

如需同时获得 v1.1.0 中的启动连通性检查和日志轮转（涉及 root 助手 `/usr/local/bin/vpn-root`），请下载 **vpn-kit-v1.1.1.zip**，备份个人配置并解压后，在包含 install.sh 的目录运行对应命令。安装器保留已有 config.yaml，会重新安装并启动内核，网络可能短暂中断。

- macOS 运行 `bash install.sh`
- Windows PowerShell 运行 `powershell -ExecutionPolicy Bypass -File .\windows\install.ps1`
