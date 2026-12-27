## VPN Kit v1.1.0 控制台界面重构与启动可靠性

- 控制台去掉固定背景色和 RGB 配色，沿用终端主题色，光标所在项使用反显。
- 状态区改为两列三行；窗口达到 70 列 × 24 行时显示左侧「操作」菜单，集中放置开关、模式、配置、日志、复制、测速、搜索、检查更新和退出，并支持鼠标点击。
- 节点列表在满行时分为双栏，先从上到下排满左栏再接右栏，最多展示 15 行，栏间使用弱化点线分隔。底部保留右对齐的移动和翻页提示。
- macOS 内核启动在端口和控制 API 就绪后继续检查 DNS 与 HTTP 代理连通性，最长约 20 秒；超时仅提示状态，内核继续运行。离线安装跳过该项检查。
- macOS `mihomo.log` 按约 10 MiB 自动轮转，保留最近三个旧日志文件。

### 更新方式

已安装 v1.0.0 及以上版本的用户，只需要新控制台界面时运行 `vpn upgrade kit`，再重新打开 `vpn ui`。工具升级不重启 VPN。

如需获得启动连通性检查和日志轮转（涉及 root 助手 `/usr/local/bin/vpn-root`），或从更早版本升级，请下载 **vpn-kit-v1.1.0.zip**，备份个人配置并解压后，在包含 install.sh 的目录运行对应命令。安装器保留已有 config.yaml，会重新安装并启动内核，网络可能短暂中断。

- macOS 运行 `bash install.sh`
- Windows PowerShell 运行 `powershell -ExecutionPolicy Bypass -File .\windows\install.ps1`
