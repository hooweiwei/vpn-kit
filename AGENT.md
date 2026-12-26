# AGENT.md —— 给 AI 编程助手的安装/维护指南

本文件面向在用户 Mac 上执行任务的 AI 编程助手（Claude Code、Codex、pi 等）。目标：把这套 **命令行 VPN（mihomo 内核 + `vpn` 命令）** 安装好、验证通过，并知道怎么排查。

## 环境要求

- macOS（Intel `x86_64` 或 Apple Silicon `arm64`）：有 `curl`、`python3`（Xcode Command Line Tools 自带）、`networksetup`；用户能输入管理员密码（`install.sh` 会调用 `sudo`）
- Windows 10/11：PowerShell 5.1+，安装脚本会自动弹 UAC 提权

## 安装步骤

### macOS

```bash
git clone https://github.com/hooweiwei/vpn-kit.git
cd vpn-kit
bash install.sh
```

需要用户输入一次管理员密码（写 sudoers、装 LaunchDaemon、装内核）。脚本可重复执行。

如果目标设备无法下载，在能联网的设备准备仓库、对应架构的 mihomo 二进制和 `geoip.metadb`。按 [离线安装流程](README.md#无-vpn-环境离线安装) 校验并拷贝文件，然后执行：

```bash
bash install.sh --kernel /path/to/mihomo --geo /path/to/geoip.metadb
```

### Windows

```powershell
git clone https://github.com/hooweiwei/vpn-kit.git
cd vpn-kit
powershell -ExecutionPolicy Bypass -File windows\install.ps1
# 离线安装（使用 TUN 时同时提供对应架构的 wintun.dll）
powershell -ExecutionPolicy Bypass -File windows\install.ps1 -KernelFile D:\mihomo.exe -GeoFile D:\geoip.metadb -WintunFile D:\wintun.dll
```

安装后重开终端窗口，命令与 macOS 完全一致（`vpn on|off|status|node|ping|...`）。
Windows 实现要点：系统代理走注册表 + WinINet 刷新 + `netsh winhttp`；提权通过计划任务 `vpn-root`（最高权限）实现免 UAC；自启是计划任务 `vpn-autostart`（登录触发）；TUN 需要 `wintun.dll`（安装脚本会尝试下载）。

两端都支持 `VPN_DOWNLOAD_MIRROR`（前缀后拼接完整原始 URL），使用同一镜像回退发布 API、发布包和 MMDB。也可通过 `VPN_GEO_URL` 指定优先的 GeoIP 源，通过 `VPN_GEO_SHA256` 固定其 SHA-256。

## 安装后检查清单

逐条执行并确认：

```bash
~/.local/bin/vpn status -v     # 内核: 运行中；系统代理: Yes；模式: rule；TUN: on；连通性: google 204
~/.local/bin/vpn node          # 列出节点组与节点，当前节点带标记
~/.local/bin/vpn ping 香港      # 测速（按关键词过滤）
~/.local/bin/vpn off           # 关闭：系统代理 No、内核未运行
~/.local/bin/vpn on            # 开启：内核起、系统代理 Yes、自动恢复上次节点
~/.local/bin/vpn check-update  # 检查内核新版
```

PATH：`install.sh` 会自动往 `~/.zshrc` 追加 `export PATH="$HOME/.local/bin:$PATH"`；当前 shell 需 `source ~/.zshrc` 或直接用 `~/.local/bin/vpn`。

## 配置

- 配置目录 `~/.config/vpn/`，默认生效文件 `config.yaml`（`install.sh` 会放一份示例）。
- 用户需要把自己的节点/订阅 YAML 放到 `~/.config/vpn/`，然后 `vpn use <文件名>` 或 `vpn reload`。
- 节点选择组：脚本自动探测类型为 `Selector`、节点最多的组（排除 `GLOBAL`）；也可 `VPN_GROUP="组名"`。
- 系统网络服务：脚本按默认路由网卡自动探测（Wi-Fi / 有线 / 雷雳）；也可 `VPN_SERVICE="以太网"`。

## 常见问题排查

| 现象 | 处理 |
|---|---|
| 端口 7890、7891 或 9090 被占用 | `sudo /usr/local/bin/vpn-root check-ports` 查看外部进程 PID，退出相应代理客户端后重试 |
| `vpn status -v` 系统代理 No | `networksetup -listallnetworkservices` 看服务名，用 `VPN_SERVICE=... vpn on` |
| 内核启动失败 | `vpn log`；检查 `~/.config/vpn/config.yaml` 语法（`/Library/PrivilegedHelperTools/mihomo -t -d ~/.config/vpn -f ~/.config/vpn/config.yaml`） |
| GEOIP 规则启动失败 | 查看 `vpn log` 和安装器给出的 MMDB 路径。用与文件对应的 `geoip.metadb.sha256sum` 校验，按离线流程导入数据库。若 `geodata-mode: true`，检查 `GeoIP.dat`。 |
| TUN 是 off | 必须由 `vpn on`（root）启动；确认 `vpn status -v` 里内核 user 是 root |
| `vpn node` 说找不到节点选择组 | 配置里要有 `type: select` 的 proxy-group；或 `VPN_GROUP=组名` |
| 重启后节点变了 | 配置加 `profile: {store-selected: true}`；方案也会用 `~/.config/vpn/.selected-node` 恢复 |
| 开机没自启 | `launchctl print system/com.vpn.mihomo` 看状态；`/tmp/vpn-boot.log` 看日志 |

## 文件与权限（不要随意改动）

| 路径 | 说明 |
|---|---|
| `~/.local/bin/vpn` | 主命令 |
| `~/.local/bin/vpn-root`、`/usr/local/bin/vpn-root` | root 助手（两处内容需一致，安装脚本会同步） |
| `/Library/PrivilegedHelperTools/mihomo` | 内核（root:wheel 755；`.bak` 是升级前旧版） |
| `/etc/sudoers.d/vpn` | `用户名 ALL=(root) NOPASSWD: /usr/local/bin/vpn-root` |
| `/Library/LaunchDaemons/com.vpn.mihomo.plist` | 开机自启 |
| `~/.config/vpn/` | 配置、日志、`cache.db`、`.active-config`、`.selected-node` |

## 维护命令

```bash
vpn check-update    # 查新版
vpn upgrade         # 下载安装最新内核并重启（旧版备份 mihomo.bak）
vpn uninstall       # 卸载全部（需确认；-y 跳过）
```

## 给用户汇报时

- 明确告诉用户：安装完成 / 内核版本 / 当前节点 / 连通性结果
- 提醒用户：`config.yaml` 里是个人订阅凭证，不要提交到公开仓库
- 提醒用户：`vpn` 命令需要重开终端或 `source ~/.zshrc` 后生效
