# Windows 版（PowerShell）

和 macOS 版同款命令、同一份 `config.yaml` 配置，只是把外壳换成了 PowerShell。

## 安装

在**管理员 PowerShell**里（或普通 PowerShell，脚本会自动弹 UAC 提权）：

```powershell
cd vpn-kit
powershell -ExecutionPolicy Bypass -File windows\install.ps1
```

安装脚本会：

1. 从 GitHub 下载最新 `mihomo-windows-<amd64|arm64>-<tag>.zip` 到 `%ProgramData%\vpn\mihomo.exe`
2. 校验并预置 GeoIP MMDB；尝试准备 `wintun.dll`（供 TUN 使用）
3. 把 `vpn.ps1` / `vpn-ui.ps1` / `vpn-assets.ps1` / `vpn.cmd` 装到 `%USERPROFILE%\.local\bin`，`vpn-root.ps1` 装到 `%ProgramData%\vpn`
4. 准备配置目录 `%USERPROFILE%\.config\vpn`（无配置时复制示例 `config.yaml`）
5. 创建计划任务：
   - `vpn-root`：按需运行、最高权限（相当于 macOS 的 sudoers 免密，`vpn on/off` 不再弹 UAC）
   - `vpn-autostart`：登录时自动启动内核并设置系统代理
6. 启动内核并打印 `vpn status`

离线安装时，把已解压的同架构内核、已校验 SHA-256 的 `geoip.metadb` 和仓库拷贝到目标设备。需要 TUN 时，准备对应架构的 [`wintun.dll`](https://www.wintun.net/)：

```powershell
powershell -ExecutionPolicy Bypass -File windows\install.ps1 -KernelFile D:\mihomo.exe -GeoFile D:\geoip.metadb -WintunFile D:\wintun.dll
```

如需镜像，在管理员 PowerShell 设置 `$env:VPN_DOWNLOAD_MIRROR`；也可用 `$env:VPN_GEO_URL` 指定完整的 GeoIP 镜像地址，用 `$env:VPN_GEO_SHA256` 校验数据库。默认路径为 `%USERPROFILE%\.config\vpn\geoip.metadb`。镜像格式、发布页和 SHA-256 文件见[主 README](../README.md#无-vpn-环境离线安装)。

安装完重开一个终端窗口，就能直接敲 `vpn`：

```powershell
vpn status
vpn on
vpn node 28
vpn ping 香港
vpn off
```

## 命令

旧版用户请参阅[版本与更新](../README.md#版本与更新)。

输入 `vpn ui` 打开[交互控制台](../README.md#交互控制台)，按 `q` 退出。首次打开时 PowerShell 按需加载 Windows 控制台输入接口。若当前终端不支持鼠标或策略限制 `Add-Type`，可使用键盘。复制功能使用 `Set-Clipboard`，`vpn copy env` 生成 PowerShell 命令。

```
vpn on | off | restart | status
vpn status -v
vpn ui
vpn copy http|socks|env|node|config
vpn mode rule|global|direct
vpn tun on|off
vpn node [序号|名称]
vpn ping [关键词] | best
vpn configs | use <配置> | reload | log [行数]
vpn version
vpn check-update
vpn upgrade [kit|core]
vpn rollback
vpn uninstall [-y]
vpn help
```

## 配置

- 配置文件：`%USERPROFILE%\.config\vpn\config.yaml`（与 macOS 版通用）
- 节点选择组自动探测（类型 `Selector`、节点最多的组，排除 `GLOBAL`）；可用环境变量 `VPN_GROUP` 指定
- 记住上次手动选择的节点（`%USERPROFILE%\.config\vpn\.selected-node`），`vpn on/reload/use` 后自动恢复

## 工作原理

| 功能 | Windows 实现 |
|---|---|
| 系统代理 | 注册表 `HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings`（`ProxyEnable` / `ProxyServer` / `ProxyOverride`）+ WinINet 刷新 + `netsh winhttp` |
| 后台运行 | `Start-Process -WindowStyle Hidden`（由最高权限计划任务拉起） |
| 免 UAC | 计划任务 `vpn-root` 以最高权限运行，`vpn.ps1` 通过 `.root-cmd` 文件传参、`.root-done` 等结果 |
| 开机自启 | 计划任务 `vpn-autostart`（登录触发） |
| TUN | 内核自带 TUN + `wintun.dll`（需管理员，已由计划任务保证） |
| 进程检测 | `Get-CimInstance Win32_Process` |

## 卸载

```powershell
vpn uninstall      # 会弹一次 UAC，输入 yes 确认
```

会删除：内核与 `%ProgramData%\vpn`、计划任务 `vpn-root` / `vpn-autostart`、配置目录、命令脚本。

## 注意

- `vpn uninstall` 需要管理员权限，会自动弹 UAC 提权。
- 部分应用不读系统代理（如部分 UWP / 命令行工具），可设置环境变量 `HTTP_PROXY=http://127.0.0.1:7890` 或开启 TUN 模式。
- Windows 上停止内核为强制结束进程（无法像 macOS 那样 SIGTERM 落盘），节点选择靠 `.selected-node` 恢复。
