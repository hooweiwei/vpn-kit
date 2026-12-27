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
- **按需更新**：`vpn check-update` 检查工具和内核，`vpn upgrade kit` 仅更新工具
- **一键卸载**：`vpn uninstall` 清掉内核、自启、sudoers、配置、命令
- **自动适配**：网络服务名（Wi-Fi / 有线 / 雷雳）与节点选择组自动探测，不写死

## 文件结构

```
vpn-kit/
├── install.sh                     # 安装脚本（下载内核 + 装命令/自启/sudoers）
├── bin/
│   ├── vpn                        # 主命令：开关/状态/模式/TUN/节点/测速/配置/更新/卸载
│   ├── vpn-root                   # root 助手：启停内核 + 设/清系统代理 + 安装内核
│   ├── vpn-assets                 # 内核和 GeoIP 数据的下载及校验
│   ├── vpncfg                     # 读写 YAML 里的 mode / tun
│   ├── vpn_update.py              # 工具更新和回滚
│   ├── vpn_ui.py                  # 状态展示、剪贴板和交互控制台
│   └── vpnping                    # 节点测速（vpn ping / vpn best 调用）
├── launchd/
│   └── com.vpn.mihomo.plist       # 开机自启模板
├── examples/
│   └── config.yaml                # 最小示例配置
├── windows/                       # Windows 版（PowerShell）
│   ├── install.ps1                # 安装脚本（自动提权 + 下载内核 + 计划任务）
│   ├── vpn.ps1                    # 主命令（同款命令）
│   ├── vpn-update.ps1             # Windows 工具更新和回滚
│   ├── vpn-ui.ps1                 # Windows 控制台与剪贴板
│   ├── vpn-root.ps1               # 提权助手（计划任务 vpn-root 调用）
│   ├── vpn-assets.ps1             # 内核和 GeoIP 数据的下载及校验
│   ├── vpn.cmd                    # 包装，让 vpn 可直接在 cmd/PowerShell 里用
│   └── README.md
├── AGENT.md                       # 给 AI 编程助手的安装说明
└── README.md
```

## 安装

### 让 Agent 帮你安装

如果你用的是能在本机运行终端命令的编程助手（例如 Codex 或 Claude Code），复制下面整段发给它即可。

```text
请在这台电脑上帮我安装 vpn-kit（https://github.com/hooweiwei/vpn-kit）。我不熟悉命令行，请直接执行安装并验证结果。

1. 先检查系统和 CPU 架构。有本地 vpn-kit 仓库就使用它，否则从上面的地址下载。阅读仓库里的 README.md 和 AGENT.md，再运行适合本机的安装脚本。请保留我已有的 VPN 配置。
2. 如果 GitHub 下载失败，请按文档尝试可用的可信镜像。如果仍然失败，请告诉我要准备哪种架构的内核和哪些离线文件，等我提供本地路径后继续安装。
3. 需要管理员权限时，请告诉我何时在本机终端输入密码或确认 Windows 的 UAC 提示。请勿在聊天中索要管理员密码或订阅凭证。
4. 安装后运行 vpn status，确认内核和系统代理状态，并告诉我怎么开关 VPN。如果当前使用的是示例配置，请告诉我把自己的订阅配置放在哪里，以及如何加载它。
```

### 手动安装（macOS）

要求：macOS（Intel 或 Apple Silicon）、已装 Xcode Command Line Tools（自带 `python3`、`curl`、`networksetup`）。

```bash
git clone https://github.com/hooweiwei/vpn-kit.git
cd vpn-kit
bash install.sh
```

安装脚本会：

1. 从 [MetaCubeX/mihomo](https://github.com/MetaCubeX/mihomo/releases) 下载最新内核（可用 `--kernel <本地二进制>` 跳过下载）
2. 把 `vpn` / `vpn-root` / `vpncfg` / `vpnping` / `vpn_ui.py` / `vpn_update.py` / `vpn-assets` 装到 `~/.local/bin`
3. 在 `~/.config/vpn/` 准备并校验 MMDB 格式的 GeoIP 数据（默认 `geoip.metadb`），没有配置时放示例 `config.yaml`
4. 装 root 助手 `/usr/local/bin/vpn-root` 与 `/etc/sudoers.d/vpn`（仅允许当前用户免密调用这一个命令）
5. 装内核到 `/Library/PrivilegedHelperTools/mihomo`（root:wheel 755）
6. 验证内核与三个端口就绪，再加载开机自启 LaunchDaemon `/Library/LaunchDaemons/com.vpn.mihomo.plist`

过程中需要管理员权限。安装会检查 TCP 7890、7891 和 9090，若被占用，请先退出 ClashX、Clash Verge 等程序后重试。

首次安装会启动示例配置，其中没有代理节点，所有流量按 `MATCH,DIRECT` 直连。导入自己的订阅后执行 `vpn restart`。

### 无 VPN 环境离线安装

在能联网的设备上准备 vpn-kit 仓库、目标系统架构对应的 [mihomo 发布包](https://github.com/MetaCubeX/mihomo/releases)和 [`geoip.metadb`](https://github.com/MetaCubeX/meta-rules-dat/releases/tag/latest)。核对发布页上的 SHA-256 后，解压出内核二进制并把文件拷贝到目标设备。GeoIP 也可从 [jsDelivr 镜像](https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.metadb) 下载。镜像与官方发布可能处在不同版本，请用对应版本的 `geoip.metadb.sha256sum` 核对。macOS 可用 `shasum -a 256 geoip.metadb`，Windows 可用 `Get-FileHash .\geoip.metadb -Algorithm SHA256`。

macOS：

```bash
bash install.sh --kernel /path/to/mihomo --geo /path/to/geoip.metadb
```

Windows（需要 TUN 时一并准备对应架构的 `wintun.dll`）：

```powershell
powershell -ExecutionPolicy Bypass -File windows\install.ps1 -KernelFile D:\mihomo.exe -GeoFile D:\geoip.metadb -WintunFile D:\wintun.dll
```

同时提供内核和 GeoIP 后，安装器使用本地文件并在本机验证启动。若已有配置依赖 `GeoIP.dat`、`GeoSite.dat`、ASN 数据或远程规则/节点集，离线前也要准备这些依赖。已有 `country.mmdb`、`geoip.db` 等兼容名称时，安装器按 mihomo 的选择顺序使用相应路径。

### 使用下载镜像

内核发布 API、发布包和 GeoIP 下载都支持 `VPN_DOWNLOAD_MIRROR`。它接收支持在前缀后拼接**完整原始 URL** 的可信镜像。例如前缀为 `https://mirror.example` 时，GitHub API 请求的回退地址是 `https://mirror.example/https://api.github.com/repos/MetaCubeX/mihomo/releases/latest`。源站超时、下载中断或校验失败时才回退。GeoIP 另有内置 jsDelivr 镜像，也可用 `VPN_GEO_URL` 指定优先使用的完整下载地址。

```bash
VPN_DOWNLOAD_MIRROR=https://mirror.example bash install.sh
```

Windows 请在运行安装器的同一个管理员 PowerShell 窗口里设置 `$env:VPN_DOWNLOAD_MIRROR = 'https://mirror.example'`。如果已有 HTTP 代理，两端下载器也可使用 `HTTPS_PROXY`。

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

## 版本与更新

**首次从旧版迁移**（没有 `vpn version` 的版本）请先备份 `~/.config/vpn`，从 [GitHub Releases](https://github.com/hooweiwei/vpn-kit/releases/latest) 下载 `vpn-kit-v*.zip`，解压到新目录，进入包含 install.sh 的目录。macOS 执行 `bash install.sh`，Windows 执行 `powershell -ExecutionPolicy Bypass -File .\windows\install.ps1`。无需卸载，已有 config.yaml 会保留。覆盖安装会重装并启动内核，网络可能短暂中断。用 `vpn version` 确认安装。

| 命令 | 作用 |
|---|---|
| `vpn version` | 显示 VPN Kit 和 mihomo 版本 |
| `vpn check-update` | 手动检查工具和内核更新 |
| `vpn upgrade kit` | 更新用户目录下的命令和控制台，无需重启 VPN |
| `vpn upgrade core` | 仅升级 mihomo，运行中的内核会重启 |
| `vpn upgrade` | 先更新工具，再升级内核。两步独立，内核失败时工具保持新版 |
| `vpn rollback` | 恢复上次工具更新前的备份，不改变内核或配置 |

控制台按 `u` 检查工具更新，显示新版本后再按 `u` 确认，完成后重新打开控制台。不会后台轮询。工具更新从 GitHub 正式 Release 下载，校验 SHA-256 后仅替换 `~/.local/bin` 中指定的工具文件。替换或验证失败时尝试恢复，工具快照保存在 `~/.local/state/vpn-kit`。首次安装尚无回退版本。系统级助手和自启任务如需更新，请按迁移流程覆盖安装。

## 交互控制台

直接运行 `vpn` 查看状态，`vpn status -v` 查看 PID、内存和完整配置路径。运行 `vpn ui` 打开控制台，按 `q` 退出后保持当前 VPN 状态。控制台只在打开时运行，沿用 macOS 的 Python 3 标准库和 Windows 自带的 PowerShell。

| 操作 | 快捷键 |
|---|---|
| 上下移动、左右换栏、翻页 | ↑ ↓、← →、Page Up / Page Down |
| 确认切换节点、配置或模式 | Enter |
| 搜索当前列表 | `/` 后输入关键词，Enter 结束输入，再按 Enter 切换 |
| 清空搜索、返回节点页 | Esc |
| 测速、刷新 | `t`、`r` |
| 复制所选节点名、配置路径或日志行 | `c` |
| 复制 HTTP、SOCKS5、终端代理命令、当前配置路径 | `h`、`s`、`e`、`p` |
| 切换模式、选择配置、浏览最近 200 行日志 | `m`、`f`、`l` |
| 直接开启或关闭 VPN | `o` |

窗口达到 70 列 × 24 行时，左侧显示操作菜单，右侧显示列表。较小的窗口使用横向菜单。控制台沿用终端主题，光标所在项使用反显。

节点列表最多显示 15 行。侧栏布局下窗口宽度达到 106 列（横向菜单下为 80 列）且一栏放不下时，自动分为两栏，先从上到下排满左栏，再排右栏。标题显示当前可见范围和总数。

支持鼠标的终端可以点击方括号按钮，单击选中一项，双击确认切换，滚轮浏览。按钮只在 `vpn ui` 内有效。窗口最小为 42 列 × 10 行，窄屏隐藏的按钮仍可用快捷键操作。设定 `NO_COLOR=1` 可关闭配色。

`*` 表示当前生效项，`›` 表示光标。测速只在按下 `t` 时发起，等待时可以浏览列表，测完后再切换。搜索和延迟排序都保留原编号，`vpn ping` 结果中的编号也可用于 `vpn node <序号>`。使用 `VPN_CONFIG` 固定配置时，先取消该环境变量再切换配置。

`vpn copy env` 将代理设置命令复制到剪贴板，在目标终端粘贴并执行后才生效。macOS 输出 shell 命令，Windows 输出 PowerShell 命令。

## 命令速查

```
日常开关
  vpn on / off / restart
  vpn status | st          内核/代理/配置/模式/TUN/节点/连通性
  vpn status -v            完整诊断
  vpn ui                   交互控制台
  vpn copy http|socks|env|node|config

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

版本、更新与卸载
  vpn version
  vpn check-update | check
  vpn upgrade [kit|core] | update
  vpn rollback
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
| `VPN_DOWNLOAD_MIRROR` | 失败后回退的可信镜像 URL 前缀，同时用于发布 API、内核包和 GeoIP |
| `VPN_GEO_URL` | 优先使用的 GeoIP MMDB 完整下载地址 |
| `VPN_GEO_SHA256` | 可选的 64 位十六进制 SHA-256，校验准备或复用的 GeoIP MMDB |

## 工作原理

- `vpn on` → `sudo -n /usr/local/bin/vpn-root start [配置]`
  - 用 `python3` 的 `start_new_session=True` 让内核脱离终端在后台运行（macOS 没有 `setsid`）
  - 通常等待最多 60 秒。检测到内核正在下载 Geo 数据时，等待上限延长到 6 分钟，并定期提示进度。确认新内核监听 7890、7891、9090 且控制接口可用后，再设置系统代理
  - `networksetup` 设置 HTTP/HTTPS/SOCKS 系统代理与 bypass 列表
- `vpn off` → 清系统代理，先 `SIGTERM` 等内核最多约 3 秒优雅退出（落盘 `cache.db` 保留节点选择），再强杀
- 状态与切换走 mihomo 的 REST API（`/proxies`、`/configs`、`/group/.../delay`）
- 开机自启：LaunchDaemon 以 root 执行 `/usr/local/bin/vpn-root start-if-needed`（环境变量 `VPN_HOME` 指定配置目录）

## 卸载

```bash
vpn uninstall        # 列出将删除的内容，输入 yes 确认
vpn uninstall -y     # 跳过确认
```

会删除：内核（含 `.bak`）、LaunchDaemon、`/usr/local/bin/vpn-root`、`/etc/sudoers.d/vpn`、`~/.config/vpn`、`~/.local/bin/{vpn,vpn-root,vpncfg,vpnping,vpn-assets,vpn_ui.py,vpn_update.py}`。

## 常见问题

**端口 7890、7891 或 9090 被占用？** 先退出占用端口的代理软件（ClashX、Clash Verge、FlClash 等），然后重试。

**GEOIP 规则启动失败？** `vpn on`、`vpn use` 和 `vpn reload` 会在加载常见 MMDB 型 GEOIP 规则前检查数据库。下载在临时目录完成，经大小、格式和 mihomo 试读校验后原子替换。若所有下载源不可用，按报错路径提供经过 SHA-256 校验的 MMDB，或按离线流程重装。若配置使用 `geodata-mode: true`，请查看 `vpn log` 并检查对应的 `GeoIP.dat`。

**macOS 启动后端口可用，网页仍打不开？** `vpn-root` 在监听端口和控制 API 就绪后，用约 20 秒重试 mihomo 的 DNS 查询及经本机 HTTP 代理的 Google 204 请求。请求按当前配置的分流规则走，可同时检验匹配到的代理节点能否连接。探测超时会提示 DNS 和代理各自的状态，内核会继续运行。开机启动的提示在 `/tmp/vpn-boot.log`。

**订阅节点域名解析失败？** 可以在本地自定义 YAML 的 `dns.nameserver-policy` 中，把订阅里对应域名后缀的单个服务器改成列表，保留原上游并加入已验证能解析该后缀的公共 DNS，例如 `223.5.5.5` 和 `119.29.29.29`。命中策略的域名使用该列表，mihomo 可能并发查询这些服务器。如果配置定义了 `dns.proxy-server-nameserver`，请在 `dns.proxy-server-nameserver-policy` 中配置节点域名的对应策略。改完用 `vpn reload` 应用。 [mihomo DNS 配置](https://wiki.metacubex.one/en/config/dns/)

**macOS 日志太大？** `logs/mihomo.log` 在运行期间按约 10 MiB 轮转，保留最近三个旧文件 `mihomo.log.1` 到 `mihomo.log.3`。用 `vpn log` 查看当前日志。

**系统代理没设上？** 一般是网络服务名没匹配到，`VPN_SERVICE="以太网" vpn on` 显式指定（`networksetup -listallnetworkservices` 可看列表）。

**`vpn node` 提示找不到节点选择组？** 配置里需要一个 `type: select` 的 proxy-group；或用 `VPN_GROUP="你的组名" vpn node`。

**TUN 不生效？** TUN 需要 root，只能通过 `vpn on` 由 `vpn-root` 启动；`vpn status -v` 里 TUN 应为 `on`。

**节点选择重启后丢了？** 配置里加 `profile: {store-selected: true}`；本方案另外用 `~/.config/vpn/.selected-node` 记录上次手动选择，`vpn on` / `reload` / `use` 后自动恢复。

## 安全说明

- 内核以 root 运行（TUN 必需），`/etc/sudoers.d/vpn` 只授权当前用户免密执行 `/usr/local/bin/vpn-root` 这一条命令。
- 控制接口默认只监听 `127.0.0.1:9090`，无密码；不要改成 `0.0.0.0` 暴露到局域网。
- 你的节点配置/订阅凭证只存在本机 `~/.config/vpn/`，本仓库不包含任何订阅或节点信息。

## License

MIT
