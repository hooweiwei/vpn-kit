# vpn.ps1 —— Windows 版 mihomo 终端控制台（与 macOS 版同款命令）
# 用法: vpn <命令> [参数]    （经 vpn.cmd 包装后可直接在 cmd / PowerShell 里用 vpn）
param(
  [Parameter(Position = 0)][string]$Command = "status",
  [Parameter(Position = 1, ValueFromRemainingArguments = $true)][string[]]$Rest
)

$ErrorActionPreference = "Stop"
# PowerShell binds -v to the common -Verbose parameter before collecting $Rest.
$DetailedStatus = $PSBoundParameters['Verbose'] -or $Rest -contains '-v'

$InstallDir = Join-Path $env:ProgramData "vpn"
$Kernel     = Join-Path $InstallDir "mihomo.exe"
$ConfDir    = Join-Path $env:USERPROFILE ".config\vpn"
$ActiveFile = Join-Path $ConfDir ".active-config"
$SelFile    = Join-Path $ConfDir ".selected-node"
$LogFile    = Join-Path $ConfDir "logs\mihomo.log"
$Api        = "http://127.0.0.1:9090"
$ProxyHttp  = "http://127.0.0.1:7890"
. (Join-Path $PSScriptRoot "vpn-assets.ps1")
$RootTask   = "vpn-root"
$AutoTask   = "vpn-autostart"

if ($env:VPN_CONFIG) { $Conf = $env:VPN_CONFIG }
elseif (Test-Path $ActiveFile) { $Conf = (Get-Content $ActiveFile -Raw -Encoding UTF8).Trim() }
else { $Conf = Join-Path $ConfDir "config.yaml" }

function Die([string]$msg) { Write-Host "✗ $msg"; exit 1 }

function Get-ArgString {
  if ($null -eq $Rest) { return "" }
  return ($Rest -join " ")
}

function Is-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $p = New-Object Security.Principal.WindowsPrincipal($id)
  return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Get-KernelProcs {
  Get-CimInstance Win32_Process -Filter "Name='mihomo.exe'" -ErrorAction SilentlyContinue
}

function Test-Running {
  return [bool](Get-KernelProcs)
}

function Test-Api {
  try {
    Invoke-RestMethod -Uri "$Api/version" -TimeoutSec 1 | Out-Null
    return $true
  } catch { return $false }
}

function Get-ProxyState {
  $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
  $v = (Get-ItemProperty -Path $key -Name ProxyEnable -ErrorAction SilentlyContinue).ProxyEnable
  if ($v -eq 1) { return "Yes" } else { return "No" }
}

function Get-GroupName {
  if ($env:VPN_GROUP) { return $env:VPN_GROUP }
  try {
    $p = (Invoke-RestMethod -Uri "$Api/proxies" -TimeoutSec 3).proxies
  } catch { return "" }
  $best = ""; $bestCnt = -1
  foreach ($prop in $p.PSObject.Properties) {
    $n = $prop.Name; $v = $prop.Value
    if ($n -ne "GLOBAL" -and $v.type -eq "Selector") {
      $cnt = 0
      if ($v.all) { $cnt = @($v.all).Count }
      if ($cnt -gt $bestCnt) { $best = $n; $bestCnt = $cnt }
    }
  }
  return $best
}

# 通过计划任务 vpn-root（最高权限）执行动作，无需每次 UAC 弹窗
function Invoke-Root([string]$action, [string]$arg = "") {
  New-Item -ItemType Directory -Force -Path $ConfDir | Out-Null
  $cmdFile  = Join-Path $ConfDir ".root-cmd"
  $doneFile = Join-Path $ConfDir ".root-done"
  $resFile  = Join-Path $ConfDir ".root-result"
  Remove-Item $doneFile, $resFile -ErrorAction SilentlyContinue
  $payload = @{ action = $action; arg = $arg } | ConvertTo-Json -Compress
  [System.IO.File]::WriteAllText($cmdFile, $payload, (New-Object System.Text.UTF8Encoding($false)))
  & schtasks.exe /run /tn $RootTask 2>$null | Out-Null
  if ($LASTEXITCODE -ne 0) { return @{ ok = $false; text = "无法运行计划任务 $RootTask" } }
  $started = Get-Date
  $deadline = $started.AddSeconds(40)
  if ($action -eq "start") { $deadline = $started.AddSeconds(390) }
  $nextNotice = 15
  while ((Get-Date) -lt $deadline) {
    $elapsed = ((Get-Date) - $started).TotalSeconds
    if ($action -eq "start" -and $elapsed -ge $nextNotice) {
      Write-Host "仍在等待内核就绪（已等待 $([int]$elapsed) 秒）。日志: $LogFile"
      $nextNotice += 30
    }
    if (Test-Path $doneFile) {
      $ok = $false; $text = ""
      try {
        $r = Get-Content $resFile -Raw -Encoding UTF8 | ConvertFrom-Json
        $ok = [bool]$r.ok; $text = [string]$r.text
      } catch { }
      Remove-Item $doneFile -ErrorAction SilentlyContinue
      return @{ ok = $ok; text = $text }
    }
    Start-Sleep -Milliseconds 200
  }
  return @{ ok = $false; text = "root 助手超时（计划任务 $RootTask 未执行？重新运行 install.ps1）" }
}

function Invoke-ApiGet([string]$path) {
  return Invoke-RestMethod -Uri ($Api + $path) -TimeoutSec 5
}

function Invoke-ApiJson([string]$method, [string]$path, $bodyObj) {
  $body = $bodyObj | ConvertTo-Json -Compress
  try {
    Invoke-RestMethod -Method $method -Uri ($Api + $path) -ContentType "application/json" -Body $body -TimeoutSec 5 | Out-Null
    return $true
  } catch { return $false }
}

function Apply-SavedNode {
  if (-not (Test-Path $SelFile)) { return }
  $want = (Get-Content $SelFile -Raw -Encoding UTF8).Trim()
  if (-not $want) { return }
  if (-not (Test-Api)) { return }
  $group = Get-GroupName
  if (-not $group) { return }
  $proxies = (Invoke-ApiGet "/proxies").proxies
  $now = ""
  $g = $proxies.PSObject.Properties[$group]
  if ($g -and $g.Value.now) { $now = $g.Value.now }
  if ($now -eq $want) { return }
  $enc = [uri]::EscapeDataString($group)
  if (Invoke-ApiJson "Put" ("/proxies/" + $enc) @{ name = $want }) {
    Write-Host "  ↺ 恢复上次节点: $want"
  }
}

function Cmd-On {
  if (-not (Test-Path $Kernel)) { Die "找不到内核 ${Kernel}，请先运行 install.ps1" }
  Initialize-VpnConfigGeo $Conf $ConfDir $Kernel
  $r = Invoke-Root "start" $Conf
  if (-not $r.ok) { Die ("启动失败: " + $r.text) }
  Start-Sleep -Milliseconds 500
  Apply-SavedNode
  Write-Host ("✓ 已开启  " + (Get-StatusShort))
}

function Cmd-Off {
  $r = Invoke-Root "stop"
  if (-not $r.ok) { Die ("关闭失败: " + $r.text) }
  Write-Host ("✓ 已关闭  系统代理 " + (Get-ProxyState))
}

function Get-StatusShort {
  $p = Get-KernelProcs | Select-Object -First 1
  if ($p) {
    $proc = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
    $mb = if ($proc) { [math]::Round($proc.WorkingSet64 / 1MB, 1) } else { 0 }
    return "内核 pid $($p.ProcessId) (${mb} MB) 系统代理 $(Get-ProxyState)"
  }
  return "内核未运行"
}

function Cmd-Status {
  if (-not $DetailedStatus -and -not [Console]::IsOutputRedirected) {
    Show-VpnStatus
    return
  }
  $p = Get-KernelProcs | Select-Object -First 1
  if ($p) {
    $proc = Get-Process -Id $p.ProcessId -ErrorAction SilentlyContinue
    $mb = if ($proc) { [math]::Round($proc.WorkingSet64 / 1MB, 1) } else { 0 }
    Write-Host "内核    : 运行中 (pid $($p.ProcessId), ${mb} MB)"
  } else {
    Write-Host "内核    : 未运行"
  }
  Write-Host ("系统代理: " + (Get-ProxyState) + "   端口 7890(http) / 7891(socks)")
  Write-Host ("配置    : " + $Conf)
  if (Test-Api) {
    try {
      $cfg = Invoke-ApiGet "/configs"
      $tun = if ($cfg.tun -and $cfg.tun.enable) { "on" } else { "off" }
      Write-Host ("模式    : " + $cfg.mode)
      Write-Host ("TUN     : " + $tun)
      $group = Get-GroupName
      if ($group) {
        $proxies = (Invoke-ApiGet "/proxies").proxies
        $g = $proxies.PSObject.Properties[$group]
        $now = if ($g -and $g.Value.now) { $g.Value.now } else { "?" }
        Write-Host ("当前节点: " + $now)
      }
      $code = "000"; $t = 0
      try {
        $r = & curl.exe -s -o NUL -w "%{http_code} %{time_total}" --max-time 6 -x $ProxyHttp "https://www.google.com/generate_204" 2>$null
        if ($r) { $parts = $r -split " "; $code = $parts[0]; $t = $parts[1] }
      } catch { }
      Write-Host ("连通性  : google $code ${t}s")
    } catch { }
  }
}

function Cmd-Mode {
  $m = $Rest[0]
  if (-not $m) { Write-Host "用法: vpn mode rule|global|direct"; exit 1 }
  if (-not (Test-Api)) { Die "内核未运行" }
  if (-not (Invoke-ApiJson "Patch" "/configs" @{ mode = $m })) { Die "切换失败" }
  Set-YamlMode $Conf $m
  Write-Host ("✓ 模式 = ${m}（已写入配置，重启后保持）")
}

function Cmd-Tun {
  $v = $Rest[0]
  if ($v -ne "on" -and $v -ne "off") { Write-Host "用法: vpn tun on|off"; exit 1 }
  if (-not (Test-Api)) { Die "内核未运行" }
  $enable = ($v -eq "on")
  $body = @{ tun = @{ enable = $enable; stack = "system"; "auto-route" = $true; "auto-detect-interface" = $true; "dns-hijack" = @("any:53") } }
  if (-not (Invoke-ApiJson "Patch" "/configs" $body)) { Die "切换失败" }
  Set-YamlTun $Conf $v
  Start-Sleep -Seconds 1
  try {
    $now = if ((Invoke-ApiGet "/configs").tun.enable) { "on" } else { "off" }
  } catch { $now = "?" }
  if ($now -eq $v) { Write-Host ("✓ TUN = " + $v) }
  else { Write-Host ("✗ TUN 实际为 ${now}（TUN 需要管理员权限与 wintun.dll，日志见 vpn log）"); exit 1 }
}

function Cmd-Configs {
  Write-Host ("配置目录: " + $ConfDir)
  Get-ChildItem -Path $ConfDir -Filter *.yaml -ErrorAction SilentlyContinue | ForEach-Object {
    $mark = if ($_.FullName -eq $Conf) { "*" } else { " " }
    Write-Host ("  $mark {0,-32} {1:N0} KB" -f $_.Name, ($_.Length / 1KB))
  }
}

function Cmd-Use {
  $name = $Rest[0]
  if (-not $name) { Write-Host "用法: vpn use <配置名或路径>"; exit 1 }
  if (Test-Path $name) { $path = (Resolve-Path $name).Path }
  else { $path = Join-Path $ConfDir $name }
  if (-not (Test-Path $path)) { Die "找不到配置: $path" }
  Initialize-VpnConfigGeo $path $ConfDir $Kernel
  [System.IO.File]::WriteAllText($ActiveFile, $path, (New-Object System.Text.UTF8Encoding($false)))
  $script:Conf = $path
  Write-Host ("✓ 生效配置 → " + $path)
  if (Test-Api) {
    if (Invoke-ApiJson "Put" "/configs?force=true" @{ path = $path }) {
      Write-Host "  已热重载"
      Apply-SavedNode
    } else {
      Write-Host "  热重载失败，可 vpn restart"
    }
  }
}

function Cmd-Reload {
  if (-not (Test-Api)) { Die "内核未运行" }
  Initialize-VpnConfigGeo $Conf $ConfDir $Kernel
  if (-not (Invoke-ApiJson "Put" "/configs?force=true" @{ path = $Conf })) { Die "重载失败" }
  Write-Host ("✓ 已重载 " + $Conf)
  Apply-SavedNode
}

function Cmd-Node {
  if (-not (Test-Api)) { Die "内核未运行" }
  $group = Get-GroupName
  if (-not $group) { Die "找不到节点选择组（可用环境变量 VPN_GROUP=组名 指定）" }
  $proxies = (Invoke-ApiGet "/proxies").proxies
  $g = $proxies.PSObject.Properties[$group].Value
  if ($null -eq $Rest -or $Rest.Count -eq 0) {
    Write-Tone ("  " + (Safe-Text $group)) Cyan
    Write-Host ("  当前 * " + (Safe-Text $g.now))
    $i = 1
    foreach ($n in $g.all) {
      $mark = if ($n -ceq $g.now) { "*" } else { " " }
      Write-Tone (" {0} {1,4}  {2}" -f $mark, $i, (Safe-Text $n)) $(if ($mark -eq "*") { "Cyan" })
      $i++
    }
    return
  }
  $name = Get-ArgString
  if ($Rest.Count -eq 2 -and $Rest[0] -eq '--name') {
    $name = $Rest[1]
  } elseif ($name -match '^[0-9]+$') {
    $idx = [int]$name
    $all = @($g.all)
    if ($idx -lt 1 -or $idx -gt $all.Count) { Die ("序号 $idx 超出范围（共 " + $all.Count + " 个节点）") }
    $name = $all[$idx - 1]
  }
  $enc = [uri]::EscapeDataString($group)
  if (Invoke-ApiJson "Put" ("/proxies/" + $enc) @{ name = $name }) {
    [System.IO.File]::WriteAllText($SelFile, $name, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host ("✓ 已切到: " + $name)
  } else {
    Write-Host "✗ 切换失败"
  }
}

function Cmd-Ping {
  if (-not (Test-Api)) { Die "内核未运行" }
  $filt = if ($Rest) { $Rest[0] } else { "" }
  $group = Get-GroupName
  if (-not $group) { Die "找不到节点选择组" }
  Write-Host "测速中…"
  $enc = [uri]::EscapeDataString($group)
  $url = [uri]::EscapeDataString("http://www.gstatic.com/generate_204")
  $delay = Invoke-RestMethod -Uri "$Api/group/$enc/delay?timeout=5000&url=$url" -TimeoutSec 60
  $proxies = (Invoke-ApiGet "/proxies").proxies
  $g = $proxies.PSObject.Properties[$group].Value
  $now = $g.now
  $rows = @(Get-PanelRows $g.all $filt $delay)
  $ok = 0
  foreach ($r in $rows) {
    $mark = if ($r.Name -eq $now) { "*" } else { " " }
    if ($r.Delay -gt 0 -and $r.Delay -lt 99999) {
      $color = if ($r.Delay -lt 100) { "Green" } elseif ($r.Delay -lt 250) { "Yellow" } else { "Red" }
      Write-Tone (" {0} {1,4}  {2,5} ms  {3}" -f $mark, $r.Index, $r.Delay, (Safe-Text $r.Name)) $color
      $ok++
    } else {
      Write-Tone (" {0} {1,4}      超时  {2}" -f $mark, $r.Index, (Safe-Text $r.Name)) Red
    }
  }
  Write-Host ("`n共 {0} 个节点，可用 {1} 个；当前: {2}" -f $rows.Count, $ok, (Safe-Text $now))
}

function Cmd-Best {
  if (-not (Test-Api)) { Die "内核未运行" }
  $group = Get-GroupName
  if (-not $group) { Die "找不到节点选择组" }
  Write-Host "测速中…"
  $enc = [uri]::EscapeDataString($group)
  $url = [uri]::EscapeDataString("http://www.gstatic.com/generate_204")
  $delay = Invoke-RestMethod -Uri "$Api/group/$enc/delay?timeout=5000&url=$url" -TimeoutSec 60
  $bestName = ""; $bestDelay = 999999
  foreach ($prop in $delay.PSObject.Properties) {
    if ($prop.Name -in @("DIRECT", "REJECT", "PASS")) { continue }
    $v = $prop.Value
    if (($v -is [int] -or $v -is [long]) -and $v -gt 0 -and $v -lt $bestDelay) { $bestDelay = [int]$v; $bestName = $prop.Name }
  }
  if (-not $bestName) { Die "没有可用节点" }
  $script:Rest = @('--name',$bestName)
  Cmd-Node
}

function Cmd-Log {
  $n = 30
  if ($Rest -and $Rest[0]) { [void][int]::TryParse($Rest[0], [ref]$n) }
  if (Test-Path $LogFile) { Get-Content $LogFile -Tail $n } else { Write-Host "(无日志)" }
}

# ---- 内核更新 ----

function Get-KernelVer {
  if (-not (Test-Path $Kernel)) { return "" }
  $line = (& $Kernel -v 2>$null | Select-Object -First 1)
  if ($line -and $line -match 'v\d+\.\d+\.\d+') { return $Matches[0] }
  return ""
}

function Compare-Version([string]$a, [string]$b) {
  # a 比 b 新 → $true
  $va = @($a.TrimStart("v").Split("-")[0].Split(".") | ForEach-Object { [int]$_ })
  $vb = @($b.TrimStart("v").Split("-")[0].Split(".") | ForEach-Object { [int]$_ })
  for ($i = 0; $i -lt [Math]::Max($va.Count, $vb.Count); $i++) {
    $x = if ($i -lt $va.Count) { $va[$i] } else { 0 }
    $y = if ($i -lt $vb.Count) { $vb[$i] } else { 0 }
    if ($x -ne $y) { return ($x -gt $y) }
  }
  return $false
}

function Cmd-CheckUpdate {
  $cur = Get-KernelVer
  if (-not $cur) { Die "读不到当前内核版本（$Kernel -v 失败）" }
  $latest = Get-VpnRelease $ProxyHttp
  if (-not $latest) { Die "查询内核发布信息失败（可设置 VPN_DOWNLOAD_MIRROR）" }
  if (Compare-Version $latest.tag $cur) {
    Write-Host ("当前内核: " + $cur)
    Write-Host ("最新版本: " + $latest.tag)
    Write-Host "→ 有新版本，执行 vpn upgrade core 更新"
  } else {
    Write-Host ("✓ 已是最新: " + $cur)
  }
}

function Cmd-Upgrade {
  $cur = Get-KernelVer
  if (-not $cur) { Die "读不到当前内核版本" }
  $latest = Get-VpnRelease $ProxyHttp
  if (-not $latest) { Die "查询内核发布信息失败（可设置 VPN_DOWNLOAD_MIRROR）" }
  if (-not (Compare-Version $latest.tag $cur)) { Write-Host ("✓ 已是最新: ${cur}（无需更新）"); return }
  $mb = [math]::Round($latest.size / 1MB, 1)
  Write-Host ("准备更新: $cur → $($latest.tag)（约 $mb MB）")
  $tmp = Join-Path $env:TEMP ("vpn-upgrade-" + [guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $wasRunning = Test-Running
  try {
    $exe = Get-VpnKernel $latest $tmp $ProxyHttp
    $r = Invoke-Root "install-kernel" $exe
    if (-not $r.ok) { Die ("安装失败: " + $r.text) }
  } finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
  if ($wasRunning) {
    Write-Host -NoNewline "重启内核… "
    Cmd-On | Out-Null
    Write-Host "完成"
  }
  Write-Host ("✓ 内核已更新: $cur → $(Get-KernelVer)（旧版备份在 ${Kernel}.bak）")
}

# ---- YAML 写回（mode / tun）----

function Set-YamlMode([string]$path, [string]$val) {
  if (-not (Test-Path $path)) { return }
  $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
  if ($text -match '(?m)^mode\s*:.*$') {
    $rx = [regex]'(?m)^mode\s*:.*$'
    $text = $rx.Replace($text, "mode: $val", 1)
  } else {
    $text = $text.TrimEnd() + "`nmode: $val`n"
  }
  [System.IO.File]::WriteAllText($path, $text, (New-Object System.Text.UTF8Encoding($false)))
}

function Set-YamlTun([string]$path, [string]$v) {
  if (-not (Test-Path $path)) { return }
  $enable = if ($v -eq "on") { "true" } else { "false" }
  $block = @(
    "tun:",
    "  enable: $enable",
    "  stack: system",
    "  auto-route: true",
    "  auto-detect-interface: true",
    "  dns-hijack:",
    "    - any:53"
  ) -join "`n"
  $text = [System.IO.File]::ReadAllText($path, [System.Text.Encoding]::UTF8)
  $lines = $text -split "`n"
  $start = -1
  for ($i = 0; $i -lt $lines.Count; $i++) {
    if ($lines[$i] -match '^tun\s*:') { $start = $i; break }
  }
  if ($start -ge 0) {
    $end = $start + 1
    while ($end -lt $lines.Count -and ($lines[$end].StartsWith(" ") -or $lines[$end].StartsWith("`t") -or $lines[$end].Trim() -eq "")) { $end++ }
    $before = if ($start -gt 0) { $lines[0..($start - 1)] } else { @() }
    $after = if ($end -lt $lines.Count) { $lines[$end..($lines.Count - 1)] } else { @() }
    $new = @($before) + ($block -split "`n") + @($after)
  } else {
    $new = @($lines) + ($block -split "`n")
  }
  [System.IO.File]::WriteAllText($path, ($new -join "`n"), (New-Object System.Text.UTF8Encoding($false)))
}

# ---- 卸载 ----

function Cmd-Uninstall {
  $yes = ($Rest -contains "-y") -or ($Rest -contains "--yes")
  if (-not $yes) {
    Write-Host "将卸载以下全部内容："
    Write-Host ("  • 内核      " + $Kernel + "（含 .bak 备份）")
    Write-Host ("  • 计划任务  " + $RootTask + " / " + $AutoTask)
    Write-Host ("  • 配置目录  " + $ConfDir)
    Write-Host ("  • 命令脚本  %USERPROFILE%\.local\bin\{vpn.ps1,vpn.cmd,vpn-root.ps1}")
    Write-Host ""
    $ans = Read-Host "确认全部删除？输入 yes 继续"
    if ($ans -ne "yes") { Write-Host "已取消"; return }
  }
  if (-not (Is-Admin)) {
    Write-Host "→ 需要管理员权限，弹出 UAC 请确认…"
    $argsList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"", "uninstall", "-y")
    Start-Process -FilePath "powershell.exe" -ArgumentList $argsList -Verb RunAs -Wait
    return
  }
  Write-Host "→ 关闭 VPN（清系统代理 + 停内核）"
  try { Invoke-Root "stop" | Out-Null } catch { }
  Get-CimInstance Win32_Process -Filter "Name='mihomo.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
  }
  Write-Host "→ 移除计划任务"
  & schtasks.exe /delete /tn $RootTask /f 2>$null | Out-Null
  & schtasks.exe /delete /tn $AutoTask /f 2>$null | Out-Null
  Write-Host "→ 移除内核与安装目录"
  Remove-Item $InstallDir -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host ("→ 移除配置目录 " + $ConfDir)
  Remove-Item $ConfDir -Recurse -Force -ErrorAction SilentlyContinue
  Write-Host "→ 移除命令脚本"
  $bin = Join-Path $env:USERPROFILE ".local\bin"
  Remove-Item (Join-Path $bin "vpn.ps1"), (Join-Path $bin "vpn.cmd"), (Join-Path $bin "vpn-root.ps1"), (Join-Path $bin "vpn-assets.ps1"), (Join-Path $bin "vpn-update.ps1"), (Join-Path $bin "vpn-ui.ps1") -Force -ErrorAction SilentlyContinue
  Write-Host "✓ 已全部卸载（内核 / 计划任务 / 配置 / 命令）"
}

function Cmd-Help {
  $helpText = @"
vpn —— 无 GUI 的 mihomo 终端控制台（Windows）

用法: vpn <命令> [参数]

交互控制台
  ui            节点搜索、测速、切换、配置、日志（q 退出）
  copy <类型>   http / socks / env / node / config
  status -v     完整诊断信息

日常开关
  on            开启：启动内核 + 设置系统代理
  off           关闭：清除系统代理 + 停内核
  restart       重启内核（重新读配置）
  status        查看：内核/代理/配置/模式/TUN/节点/连通性

模式切换
  mode rule     规则模式（默认）
  mode global   全局代理
  mode direct   全部直连

TUN 模式
  tun on        开 TUN（接管所有流量，需管理员 + wintun.dll）
  tun off       关 TUN

节点
  node          列出所有节点（带序号），标出当前
  node <序号>   按序号选节点，如: vpn node 1
  node <名称>   按名称选节点
  ping [关键词] 测速
  best          自动切到延迟最低的节点
  （每次手动选择会记住，开/重启/重载后自动恢复）

配置
  configs       列出配置文件，* 标当前生效
  use <配置>    切换配置并热重载
  reload        改完 yaml 后重载
  log [行数]    看日志，默认 30 行

版本与更新
  version       查看 VPN Kit 和 mihomo 版本
  check-update  检查工具和内核更新（别名 check）
  upgrade       更新工具和内核（别名 update），可指定 kit 或 core
  rollback      恢复上一次工具备份，不影响内核

卸载
  uninstall     卸载全部（加 -y 跳过确认）

  help          显示本帮助（等同 --help / -h）

环境变量
  VPN_CONFIG    指定生效配置文件路径
  VPN_GROUP     指定节点选择组名（默认自动探测）

文件位置
  配置目录   %USERPROFILE%\.config\vpn\
  内核       %ProgramData%\vpn\mihomo.exe
  日志       %USERPROFILE%\.config\vpn\logs\mihomo.log
"@
  foreach ($line in $helpText -split "\r?\n") {
    if ($line -match "^\S") { Write-Tone $line Cyan } else { Write-Host $line }
  }
}

. (Join-Path $PSScriptRoot "vpn-update.ps1")
. (Join-Path $PSScriptRoot "vpn-ui.ps1")
# ---- 分发 ----
switch ($Command.ToLower()) {
  "ui"       { Show-Panel }
  "copy"     { Copy-VpnValue (Get-ArgString) }
  "on"       { Cmd-On }
  "start"    { Cmd-On }
  "off"      { Cmd-Off }
  "stop"     { Cmd-Off }
  "restart"  { Cmd-On }
  "status"   { Cmd-Status }
  "st"       { Cmd-Status }
  "mode"     { Cmd-Mode }
  "tun"      { Cmd-Tun }
  "node"     { Cmd-Node }
  "configs"  { Cmd-Configs }
  "ls"       { Cmd-Configs }
  "use"      { Cmd-Use }
  "reload"   { Cmd-Reload }
  "ping"     { Cmd-Ping }
  "delay"    { Cmd-Ping }
  "best"     { Cmd-Best }
  "log"      { Cmd-Log }
  "_kit-version" { $KitVersion }
  "version" { Write-Host "VPN Kit $KitVersion"; Write-Host "mihomo $(Get-KernelVer)" }
  "rollback" { Update-Kit rollback }
  { $_ -in @('check-update','check') } {
    $failure = $null
    try { Update-Kit check } catch { $failure = $_; Write-Host "VPN Kit 检查失败 $_" }
    Cmd-CheckUpdate
    if ($failure) { exit 1 }
  }
  { $_ -in @('upgrade','update') } {
    $target = Get-ArgString
    if ($target -notin @('','kit','core')) { Die '用法: vpn upgrade [kit|core]' }
    if ($target -ne 'core') { Update-Kit upgrade }
    if ($target -ne 'kit') { Cmd-Upgrade }
  }
  "uninstall"    { Cmd-Uninstall }
  "purge"        { Cmd-Uninstall }
  "help"         { Cmd-Help }
  "-h"           { Cmd-Help }
  "--help"       { Cmd-Help }
  default        { Write-Host ("未知命令: " + $Command); Cmd-Help; exit 1 }
}
