## VPN Kit v1.0.2 更新检查修复

- GitHub API 限流或连接失败时，控制台和 `vpn check-update` 可从 GitHub 正式发布页查询版本。
- 工具和内核版本分开缓存 5 分钟，只缓存成功的查询。升级时重新获取发布信息。
- API 和发布页均不可用时显示简短原因。若 GitHub 提供限流恢复时间，按本地时间提示重试。
- `vpn upgrade kit` 支持从官方发布页读取安装包的 SHA-256，缺少校验值或文件不匹配时停止。内核安装仍沿用原来的 API、镜像和校验流程。

### 更新方式

已安装 v1.0.0 或 v1.0.1 的用户运行 `vpn upgrade kit`，再打开 `vpn ui`。工具升级不重启 VPN。

如果旧版本正在遭遇 API 限流，请等额度恢复后重试。也可下载 **vpn-kit-v1.0.2.zip**，备份个人配置并解压后，在包含 install.sh 的目录运行对应命令。安装器保留已有 config.yaml，会重新安装并启动内核，网络可能短暂中断。

- macOS 运行 `bash install.sh`
- Windows PowerShell 运行 `powershell -ExecutionPolicy Bypass -File .\windows\install.ps1`
