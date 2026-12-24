# vpn-kit —— 最轻量的 VPN 就是命令行

一套 **无 GUI 的 mihomo（Clash.Meta）终端控制方案**：内核以 root 运行（支持 TUN），用 `vpn` 一条命令开关、切节点、测速、更新；系统代理由脚本设置，开机自启走 LaunchDaemon。

> 为什么是命令行？  
> 图形客户端要常驻一个 Electron/Swift 外壳、菜单栏图标、配置界面——几百 MB 内存、一堆权限与更新。  
> 内核本身只有 ~30–60 MB RSS；把外壳去掉，换成几条终端命令，就是一个最轻量的 VPN。

## 平台支持

| 平台 | 状态 | 内核下载 |
|---|---|---|
| macOS Intel（x86_64） | ✅ | 自动选 `mihomo-darwin-amd64` |
| macOS Apple Silicon（arm64） | ✅ | 自动选 `mihomo-darwin-arm64` |
| Windows 10/11（amd64 / arm64） | ✅（PowerShell 版，见 [`windows/`](windows/)） | 自动选 `mihomo-windows-amd64/arm64` |

macOS 上脚本本身与架构无关（bash + python3），`install.sh` 按 `uname -m` 自动下载对应架构的内核；
Windows 上提供同款命令的 PowerShell 实现，配置文件 `config.yaml` 与 macOS 通用。

## 特性

- **零 GUI**：没有 App、没有菜单栏、没有 Electron，只有内核 + shell 脚本
- **一条命令开关**：`vpn on` / `vpn off`，自动设置/清除 macOS 系统代理
- **TUN 支持**：内核以 root 运行，TUN 模式可接管所有流量（含非 HTTP）
- **节点管理**：列表、按序号/名称切换、批量测速、自动选最低延迟；手动选择会被记住，重启/重载后自动恢复
- **模式切换**：`rule` / `global` / `direct`，写回 YAML 持久化
- **多配置**：`vpn use <配置>` 热切换不同订阅/配置
- **开机自启**：LaunchDaemon 拉起内核并设好系统代理
- **内核自更新**：`vpn check-update` 检查新版、`vpn upgrade` 一键升级（自动识别 Intel / Apple Silicon）
- **一键卸载**：`vpn uninstall` 清掉内核、自启、sudoers、配置、命令
- **自动适配**：网络服务名（Wi-Fi / 有线 / 雷雳）与节点选择组自动探测，不写死

## 文件结构

```
vpn-kit/
├── install.sh                     # 安装脚本（下载内核 + 装命令/自启/sudoers）
├── bin/
│   ├── vpn                        # 主命令：开关/状态/模式/TUN/节点/测速/配置/更新/卸载
│   ├── vpn-root                   # root 助手：启停内核 + 设/清系统代理 + 安装内核
│   ├── vpncfg                     # 读写 YAML 里的 mode / tun
│   └── vpnping                    # 节点测速（vpn ping / vpn best 调用）
├── launchd/
│   └── com.vpn.mihomo.plist       # 开机自启模板
├── examples/
│   └── config.yaml                # 最小示例配置
├── windows/                       # Windows 版（PowerShell）
│   ├── install.ps1                # 安装脚本（自动提权 + 下载内核 + 计划任务）
│   ├── vpn.ps1                    # 主命令（同款命令）
│   ├── vpn-root.ps1               # 提权助手（计划任务 vpn-root 调用）
│   ├── vpn.cmd                    # 包装，让 vpn 可直接在 cmd/PowerShell 里用
│   └── README.md
├── AGENT.md                       # 给 AI 编程助手的安装说明
└── README.md
```

## 安装

要求：macOS（Intel 或 Apple Silicon）、已装 Xcode Command Line Tools（自带 `python3`、`curl`、`networksetup`）。

```bash
git clone https://github.com/hooweiwei/vpn-kit.git
cd vpn-kit
bash install.sh
```

安装脚本会：

1. 从 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo/releases) 下载最新内核（可用 `--kernel <本地二进制>` 跳过下载）
2. 把 `vpn` / `vpn-root` / `vpncfg` / `vpnping` 装到 `~/.local/bin`
3. 准备 `~/.config/vpn/`（没有配置时放示例 `config.yaml`）
4. 装 root 助手 `/usr/local/bin/vpn-root` 与 `/etc/sudoers.d/vpn`（仅允许当前用户免密调用这一个命令）
5. 装内核到 `/Library/PrivilegedHelperTools/mihomo`（root:wheel 755）
6. 验证内核与三个端口就绪，再加载开机自启 LaunchDaemon `/Library/LaunchDaemons/com.vpn.mihomo.plist`

过程中需要管理员权限。安装会检查 TCP 7890、7891 和 9090，若被占用，请先退出 ClashX、Clash Verge 等程序后重试。

首次安装会启动示例配置，其中没有代理节点，所有流量按 `MATCH,DIRECT` 直连。导入自己的订阅后执行 `vpn restart`。

## Windows 安装

在 PowerShell 里（脚本会自动弹 UAC 提权）：

```powershell
git clone https://github.com/hooweiwei/vpn-kit.git
cd vpn-kit
powershell -ExecutionPolicy Bypass -File windows\install.ps1
```

之后同样用 `vpn on` / `vpn off` / `vpn node 28` 等命令，配置放 `%USERPROFILE%\.config\vpn\config.yaml`。
详见 [`windows/README.md`](windows/README.md)。

## 配置

把机场/自建的节点配置放到 `~/.config/vpn/config.yaml`（或任意 `.yaml` 再用 `vpn use 文件名` 切换）。

最小可用的配置结构见 [`examples/config.yaml`](examples/config.yaml)：

```yaml
mixed-port: 7890
socks-port: 7891
external-controller: 127.0.0.1:9090
profile:
  store-selected: true     # 记住手动选的节点
tun:
  enable: true
  stack: system
  auto-route: true
  auto-detect-interface: true
  dns-hijack: [any:53]
proxies: [...]             # 你的节点
proxy-groups: [...]        # 你的策略组（含一个 Selector 组用于 vpn node 切换）
rules: [...]
```

导入整份 Clash/mihomo 订阅 YAML 时，请检查以下配置。

- HTTP 使用 `mixed-port: 7890` 或 `port: 7890`，SOCKS 使用 `socks-port: 7891`。
- 控制接口使用 `external-controller: 127.0.0.1:9090`。
- 如需 TUN 或内核记住上次选择的节点，请检查或补上示例里的 `tun:` 和 `profile.store-selected: true`。

脚本会自动找出节点最多的 `Selector` 组作为「节点选择组」。也可以用 `VPN_GROUP=组名` 手动指定。

改完配置后：

```bash
vpn reload        # 热重载
vpn restart       # 或重启内核
```

## 命令速查

```
日常开关
  vpn on / off / restart
  vpn status | st          内核/代理/配置/模式/TUN/节点/连通性

模式与 TUN
  vpn mode rule|global|direct
  vpn tun on|off

节点
  vpn node                 列出节点（带序号），标出当前
  vpn node 28              按序号切换
  vpn node "🇯🇵 东京 01"     按名称切换
  vpn ping [关键词]         测速（可按关键词过滤）
  vpn best                 切到延迟最低的节点

配置
  vpn configs | ls
  vpn use <配置名|路径>
  vpn reload
  vpn log [行数]

内核更新与卸载
  vpn check-update | check
  vpn upgrade | update
  vpn uninstall [-y]

帮助
  vpn --help | -h | help
```

## 环境变量

| 变量 | 作用 |
|---|---|
| `VPN_CONFIG` | 指定生效配置文件路径 |
| `VPN_GROUP` | 指定节点选择组名（默认自动探测节点最多的 Selector 组） |
| `VPN_SERVICE` | 指定系统网络服务名（默认自动探测默认路由所在网卡） |

## 工作原理

- `vpn on` → `sudo -n /usr/local/bin/vpn-root start [配置]`
  - 用 `python3` 的 `start_new_session=True` 让内核脱离终端在后台运行（macOS 没有 `setsid`）
  - 等待最多 60 秒，确认新内核监听 7890、7891、9090 且控制接口可用。启动失败时会结束本次启动的内核
  - `networksetup` 设置 HTTP/HTTPS/SOCKS 系统代理与 bypass 列表
- `vpn off` → 清系统代理，先 `SIGTERM` 等内核最多约 3 秒优雅退出（落盘 `cache.db` 保留节点选择），再强杀
- 状态与切换走 mihomo 的 REST API（`/proxies`、`/configs`、`/group/.../delay`）
- 开机自启：LaunchDaemon 以 root 执行 `/usr/local/bin/vpn-root start-if-needed`（环境变量 `VPN_HOME` 指定配置目录）

## 卸载

```bash
vpn uninstall        # 列出将删除的内容，输入 yes 确认
vpn uninstall -y     # 跳过确认
```

会删除：内核（含 `.bak`）、LaunchDaemon、`/usr/local/bin/vpn-root`、`/etc/sudoers.d/vpn`、`~/.config/vpn`、`~/.local/bin/{vpn,vpn-root,vpncfg,vpnping}`。

## 常见问题

**端口 7890、7891 或 9090 被占用？** 先退出占用端口的代理软件（ClashX、Clash Verge、FlClash 等），然后重试。

**首次启动提示下载 Geo 数据？** 内核首次读取含 Geo 规则的配置时可能需要下载对应数据库。如果 60 秒内未就绪，用 `vpn log` 查看下载错误，确认网络可访问 Geo 数据源后重试。

**系统代理没设上？** 一般是网络服务名没匹配到，`VPN_SERVICE="以太网" vpn on` 显式指定（`networksetup -listallnetworkservices` 可看列表）。

**`vpn node` 提示找不到节点选择组？** 配置里需要一个 `type: select` 的 proxy-group；或用 `VPN_GROUP="你的组名" vpn node`。

**TUN 不生效？** TUN 需要 root，只能通过 `vpn on` 由 `vpn-root` 启动；`vpn status` 里 TUN 应为 `on`。

**节点选择重启后丢了？** 配置里加 `profile: {store-selected: true}`；本方案另外用 `~/.config/vpn/.selected-node` 记录上次手动选择，`vpn on` / `reload` / `use` 后自动恢复。

## 安全说明

- 内核以 root 运行（TUN 必需），`/etc/sudoers.d/vpn` 只授权当前用户免密执行 `/usr/local/bin/vpn-root` 这一条命令。
- 控制接口默认只监听 `127.0.0.1:9090`，无密码；不要改成 `0.0.0.0` 暴露到局域网。
- 你的节点配置/订阅凭证只存在本机 `~/.config/vpn/`，本仓库不包含任何订阅或节点信息。

## License

MIT
