# vpn-kit

一个 `vpn` 命令管住 mihomo：开关、切节点、测速、换配置、看日志，不用再开一个桌面客户端挂在后台。

它不带节点，也不卖机场。你得先有一份自己的 Clash/mihomo 配置（订阅导出的 YAML 或自建的都行）。装完后后台常驻的只有 mihomo 内核本身，`vpn ui` 也只在你打开时才跑，关掉终端界面，代理照常工作。

![在真实终端中运行的 vpn ui（节点为演示数据）](assets/vpn-ui.png)

支持 macOS（Intel / Apple Silicon）和 Windows 10/11（amd64 / arm64）。

## 装好之后先做这三件事

```bash
cp /path/to/your-config.yaml ~/.config/vpn/config.yaml  # 放你自己的配置
vpn restart
vpn status
```

Windows 把第一行换成：

```powershell
Copy-Item C:\path\to\your-config.yaml "$HOME\.config\vpn\config.yaml" -Force
```

`vpn status` 里内核在跑、系统代理是开的，再跑 `vpn node` 能列出节点，就算接通了。仓库里那份 [`examples/config.yaml`](examples/config.yaml) 只是直连示例：拿它启动没问题，但不会走代理，别拿它当节点用。

## 安装

装之前退出 ClashX、Clash Verge、FlClash 这类已经在用 `7890` / `7891` / `9090` 端口的程序，不然安装器会停在端口检查那一步。

macOS（需要先装好 Xcode Command Line Tools，过程中会要一次管理员密码）：

```bash
git clone https://github.com/hooweiwei/vpn-kit.git
cd vpn-kit
bash install.sh
source ~/.zshrc
```

Windows（在 PowerShell 里，会弹 UAC 确认）：

```powershell
git clone https://github.com/hooweiwei/vpn-kit.git
cd vpn-kit
powershell -ExecutionPolicy Bypass -File windows\install.ps1
```

装完重开一个终端窗口。安装器做的事其实不少，提前说清楚：它会把命令放到 `~/.local/bin/`，把 mihomo 内核放到系统目录，写一条只允许当前用户免密调用 root 助手的 sudoers 规则，并注册开机自启（macOS 的 LaunchDaemon、Windows 的 `vpn-autostart` 计划任务；Windows 还会另建一个高权限的 `vpn-root` 任务来启内核）。如果你已有 `config.yaml`，安装器不会覆盖。重复跑安装器没问题，内核会重新装、网络可能闪断一下。

不想敲命令装的话，可以把这段话交给一个能在本机执行命令的 AI 编程助手：

```text
请在这台电脑上帮我安装 vpn-kit（https://github.com/hooweiwei/vpn-kit）。先检查系统和 CPU 架构；有本地仓库就用本地仓库，否则克隆。读 README.md 和 AGENT.md，执行适合本机的安装脚本，保留我已有的 VPN 配置。需要管理员权限时告诉我在本机输密码或点 UAC 确认，不要在聊天里向我要管理员密码或订阅凭证。装完运行 vpn status，并告诉我怎么放自己的配置、怎么开关 VPN。
```

## 日常命令

大部分时候就用下面这几个，剩下的随时 `vpn --help` 查：

| 想做什么 | 命令 |
|---|---|
| 开 / 关 VPN | `vpn on` / `vpn off` |
| 重启内核（改完配置用这个） | `vpn restart` |
| 看状态 | `vpn status`，加 `-v` 看完整诊断 |
| 列节点、切节点 | `vpn node`、`vpn node 28`、`vpn node "节点名"` |
| 测速全部 / 只测关键词 | `vpn ping` / `vpn ping 香港` |
| 自动切到最快的节点 | `vpn best` |
| 切模式 | `vpn mode rule`（规则分流）/ `global` / `direct` |
| 开 / 关 TUN | `vpn tun on` / `vpn tun off` |
| 换配置文件 | `vpn configs` 看列表，`vpn use 文件名` 切换 |
| 只重载配置不动内核 | `vpn reload` |
| 看日志 | `vpn log`（默认最后 30 行） |
| 打开终端控制台 | `vpn ui` |

手动选过的节点会被记住，重启、重载、换配置后会自动恢复。

`vpn ui` 里常用的键：方向键移动，Enter 确认，`/` 搜索，`t` 测速，`r` 刷新，`m` 切模式，`f` 换配置，`l` 看日志，`o` 开关代理，`u` 检查更新，Esc 返回，`q` 退出。退出界面不会关 VPN。

还有几个 `vpn copy` 子命令，作用是把地址放进剪贴板，省得手抄错：`vpn copy http` / `socks` / `node` / `config`，以及 `vpn copy env`（复制一段设置当前终端代理环境变量的命令，粘过去执行才生效，它本身不会改你的终端）。

## 写自己的配置

配置目录在 macOS 和 Windows 上都是 `.config/vpn`（即 `~/.config/vpn/`）。把订阅的整份 YAML 丢进去叫 `config.yaml` 就能用；放多个 `.yaml` 文件时用 `vpn use` 换。订阅怎么下载、协议怎么转换不在 vpn-kit 的活里，它只管把配置喂给内核。

一份配置至少要对下面这几处。完整字段照着 [`examples/config.yaml`](examples/config.yaml) 抄，把里面的 `proxies` / `proxy-groups` / `rules` 换成订阅里的那三段就行：

```yaml
mixed-port: 7890
socks-port: 7891
external-controller: 127.0.0.1:9090

profile:
  store-selected: true   # 记住手动选的节点

tun:
  enable: true
  stack: system
  auto-route: true
  auto-detect-interface: true
  dns-hijack: [any:53]

proxies: []        # ← 换成订阅里的节点
proxy-groups: []   # ← 换成订阅里的策略组
rules:
  - MATCH,DIRECT   # ← 换成订阅里的规则
```

有两个坑值得先知道。一是配置里得有至少一个 `type: select` 的策略组，`vpn node` 靠它切换节点（默认挑节点最多的那个选择组，挑错了用 `VPN_GROUP="组名"` 指定）。二是订阅里的节点如果用了域名、又解析不了，多半是 DNS 的问题，可以在 `dns.nameserver-policy` 里给节点域名留一条走公共 DNS（比如 `223.5.5.5`）的规则，改完 `vpn reload`。

## 更新和回退

```bash
vpn version          # 看工具和内核版本
vpn check-update     # 查有没有新版
vpn upgrade kit      # 只更新命令和控制台，不动正在跑的 VPN
vpn upgrade core     # 只换内核，运行中的内核会重启
vpn upgrade          # 两个都更，各自独立
vpn rollback         # 工具更新翻车了就退回上一版，不影响内核和配置
```

有一点容易误会：`vpn upgrade kit` 只更新你用户目录下的命令。root 助手、开机自启这些系统级文件如果也要更新，重新跑一遍安装器，别指望 `upgrade` 全包。备份快照存在 `~/.local/state/vpn-kit`，刚装完那会儿还没有可回退的版本。

从很早、连 `vpn version` 都没有的版本升级：先备份 `~/.config/vpn`，去 [GitHub Releases](https://github.com/hooweiwei/vpn-kit/releases/latest) 下 `vpn-kit-v*.zip`，解压跑安装器就行，不用先卸载。

## 它是怎么跑起来的

`vpn on` 通过 root 助手把 mihomo 拉起来，等 `7890` 和控制接口 `9090` 能用了，再去设系统代理（macOS 用 `networksetup`，Windows 改系统代理设置）。所以界面上显示“内核运行中”不等于网页一定打得开。节点本身连不上时，代理地址设好了也没用，`vpn ping` 一测就知道。`vpn off` 先撤系统代理再停内核，超时才强杀，`cache.db` 会尽量写盘，节点状态就不会丢。

切节点、切模式、测速都是通过本机 `127.0.0.1:9090` 那个 mihomo 接口做的。网络服务名和节点选择组不用你填，脚本会按当前默认网卡和配置自己找。

几个文件的位置，排查问题时用得上：

| 放什么 | 在哪 |
|---|---|
| 命令 | `~/.local/bin/` |
| 配置、日志、状态 | `~/.config/vpn/` |
| macOS 内核 / root 助手 | `/Library/PrivilegedHelperTools/mihomo` / `/usr/local/bin/vpn-root` |
| Windows 内核 | `%ProgramData%\vpn\mihomo.exe` |

环境变量只有几个，平时基本用不到：`VPN_CONFIG` 指定配置文件，`VPN_GROUP` 指定选择组，`VPN_SERVICE` 指定 macOS 网络服务名（系统代理设不上时靠它救命，名字用 `networksetup -listallnetworkservices` 查）。下载相关的三个放进下面折叠的离线安装一节了。

## 常见问题

**安装卡在端口被占用。** 退出 ClashX / Clash Verge / FlClash 再重试。macOS 上也可以跑 `sudo /usr/local/bin/vpn-root check-ports` 看是谁占着。

**`vpn status` 一切正常，但网页没走代理。** 先确认你用的不是那份直连示例配置，再 `vpn node` 看看当前节点、 `vpn ping` 测一下。状态正常只说明内核和系统代理起来了，节点本身好不好使是另一回事。

**`vpn node` 说找不到节点选择组。** 配置里补一个 `type: select` 的策略组，或者临时用 `VPN_GROUP="组名" vpn node` 指定一个。

**TUN 一直是关的。** TUN 需要内核以高权限启动，所以走 `vpn on` 或 `vpn restart`，别自己直接跑二进制。Windows 上还要有对应架构的 `wintun.dll`，安装时没下到的话去补这一个文件。

**GEOIP 规则让内核启动失败。** `vpn on` / `use` / `reload` 在加载 MMDB 类型的 GEOIP 数据前会先检查数据库，下载是写到临时目录校验过才替换的。如果还是起不来，看 `vpn log`，按报错给的路径放一份校验过的 `geoip.metadb`。配置里如果开了 `geodata-mode: true`，那走的是 `GeoIP.dat`，要另外准备那个文件。

**macOS 开机后一会儿之内网页打不开。** 内核起来后助手会重试约 20 秒的 DNS 和代理请求，开机日志在 `/tmp/vpn-boot.log`。如果最终还是不行，通常是当时选的节点连不通，`vpn ping` 换一个再试。

## 卸载

```bash
vpn uninstall      # 会列出要删的东西，输入 yes 确认
vpn uninstall -y   # 跳过确认
```

它会把内核、自启、root 助手和 sudoers 规则、命令，以及 `~/.config/vpn` 里的配置、日志、状态一起删掉。配置里有订阅信息，要留先自己备份。

## 几点安全上的实话

内核需要高权限主要是为了开 TUN。macOS 侧的妥协是：sudoers 只放行了当前用户免密执行 `/usr/local/bin/vpn-root` 这一个助手，不是把整个 shell 交出去。

mihomo 的控制接口默认只开在 `127.0.0.1:9090`，而且没有密码。自己改配置把它开到 `0.0.0.0` 等于把开关开到局域网里，知道地址的人就能切你的节点，别这么干。

你的 `config.yaml` 里是订阅凭证，只留在本机，别提交到公开 git 仓库。下载镜像和离线二进制只从自己信得过的来源拿，因为装 VPN 本身就是在装一个能接管流量的程序，回头再校验一遍发布页给的 SHA-256 不亏。

<details>
<summary>离线安装和下载镜像（网络受限时看）</summary>

没有可用 VPN、GitHub 又直连不通的时候，先在能联网的机器上备齐三样东西，并按发布页公布的 SHA-256 核对：vpn-kit 仓库、目标架构的 [mihomo 发布包](https://github.com/MetaCubeX/mihomo/releases)、配套的 [`geoip.metadb`](https://github.com/MetaCubeX/meta-rules-dat/releases/tag/latest)。Windows 要用 TUN 的话再加对应架构的 `wintun.dll`。macOS 上核对的命令是 `shasum -a 256 geoip.metadb`，Windows 是 `Get-FileHash .\geoip.metadb -Algorithm SHA256`。

拷到目标机器后：

```bash
# macOS，两个文件必须同时给，才会走本地文件校验启动的离线流程
bash install.sh --kernel /path/to/mihomo --geo /path/to/geoip.metadb
```

```powershell
# Windows
powershell -ExecutionPolicy Bypass -File windows\install.ps1 `
  -KernelFile D:\mihomo.exe `
  -GeoFile D:\geoip.metadb `
  -WintunFile D:\wintun.dll
```

配置如果还依赖 `GeoIP.dat`、`GeoSite.dat`、ASN 数据或远程规则集，也要一并备好，安装器只保证 MMDB 这一路。

GitHub 下载老是失败、但有个能用的镜像时，设 `VPN_DOWNLOAD_MIRROR`。注意它不是代理地址，而是一个前缀，前缀后面会拼上完整的原始 URL，比如 `https://mirror.example` 实际拼成 `https://mirror.example/https://api.github.com/repos/MetaCubeX/mihomo/releases/latest`。只有源站超时、中断或校验失败时才会回退。镜像能碰到你下载的二进制，只填你信得过的：

```bash
VPN_DOWNLOAD_MIRROR=https://mirror.example bash install.sh
```

```powershell
$env:VPN_DOWNLOAD_MIRROR = "https://mirror.example"
powershell -ExecutionPolicy Bypass -File windows\install.ps1
```

跟下载有关的另外两个变量：`VPN_GEO_URL` 指定 GeoIP MMDB 的完整下载地址（会优先于内置的 jsDelivr 回退），`VPN_GEO_SHA256` 把预期哈希钉死。本机已经有 HTTP 代理的话，两边下载器都会用 `HTTPS_PROXY`。

Windows 的目录、权限和 TUN 细节另写在 [windows/README.md](windows/README.md)。

</details>

## License

MIT
