# install.ps1 —— vpn-kit Windows 安装脚本（需管理员权限，会自动弹 UAC 提权）
#
# 用法:
#   powershell -ExecutionPolicy Bypass -File windows\install.ps1
#   powershell -ExecutionPolicy Bypass -File windows\install.ps1 -KernelFile D:\mihomo.exe
#
# 做的事:
#   1. 下载最新 mihomo（按架构 amd64/arm64）到 %ProgramData%\vpn\mihomo.exe
#   2. 尝试下载 wintun.dll（TUN 模式需要；下载失败不影响系统代理模式）
#   3. 安装命令到 %USERPROFILE%\.local\bin（vpn.ps1 / vpn.cmd）与 %ProgramData%\vpn\vpn-root.ps1
#   4. 准备配置目录 %USERPROFILE%\.config\vpn（无配置时复制示例 config.yaml）
#   5. 创建计划任务 vpn-root（按需、最高权限）与 vpn-autostart（登录自启、最高权限）
#   6. 启动内核并打印 vpn status
param([string]$KernelFile = "")

$ErrorActionPreference = "Stop"

function Is-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $p = New-Object Security.Principal.WindowsPrincipal($id)
  return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if (-not (Is-Admin)) {
  Write-Host "→ 需要管理员权限，弹出 UAC 请确认…"
  $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
  if ($KernelFile) { $a += @("-KernelFile", "`"$KernelFile`"") }
  $p = Start-Process -FilePath "powershell.exe" -ArgumentList $a -Verb RunAs -Wait -PassThru
  exit $p.ExitCode
}

$InstallDir = Join-Path $env:ProgramData "vpn"
$Kernel     = Join-Path $InstallDir "mihomo.exe"
$ConfDir    = Join-Path $env:USERPROFILE ".config\vpn"
$BinDir     = Join-Path $env:USERPROFILE ".local\bin"
$KitWin     = $PSScriptRoot
$RepoDir    = Split-Path -Parent $KitWin

$archName = if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64") { "arm64" } else { "amd64" }
Write-Host ("== vpn-kit 安装（用户: " + $env:USERNAME + "，架构: " + $archName + "）==")

New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

# 1. 内核
if ($KernelFile) {
  if (-not (Test-Path $KernelFile)) { Write-Host ("✗ 内核文件不存在: " + $KernelFile); exit 1 }
  Copy-Item $KernelFile $Kernel -Force
  Write-Host ("→ 使用本地内核: " + $KernelFile)
} else {
  Write-Host "→ 查询最新 mihomo 版本…"
  $rel = $null
  try { $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest" -TimeoutSec 20 -Headers @{ "User-Agent" = "vpn-kit" } } catch { }
  if (-not $rel) {
    Write-Host "✗ 无法访问 GitHub（可先开启代理，或用 -KernelFile 指定本地 mihomo.exe）"
    exit 1
  }
  $tag = $rel.tag_name
  $assetName = "mihomo-windows-$archName-$tag.zip"
  $url = $null
  foreach ($a in $rel.assets) { if ($a.name -eq $assetName) { $url = $a.browser_download_url; break } }
  if (-not $url) { Write-Host ("✗ 找不到发布包: " + $assetName); exit 1 }
  Write-Host ("→ 下载 mihomo $tag ($archName)…")
  $tmp = Join-Path $env:TEMP ("vpn-install-" + [guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  $zip = Join-Path $tmp "mihomo.zip"
  Invoke-WebRequest -Uri $url -OutFile $zip -TimeoutSec 300 -UseBasicParsing
  Expand-Archive -Path $zip -DestinationPath $tmp -Force
  $exe = Get-ChildItem -Path $tmp -Filter *.exe -Recurse | Select-Object -First 1
  if (-not $exe) { Write-Host "✗ 压缩包里找不到 exe"; exit 1 }
  Copy-Item $exe.FullName $Kernel -Force
  Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
Write-Host ("→ 内核: " + (& $Kernel -v 2>$null | Select-Object -First 1))

# 2. wintun.dll（TUN 需要，失败不致命）
$wintun = Join-Path $InstallDir "wintun.dll"
if (-not (Test-Path $wintun)) {
  try {
    $w = Join-Path $env:TEMP ("wintun-" + [guid]::NewGuid().ToString("N") + ".zip")
    Invoke-WebRequest -Uri "https://www.wintun.net/builds/wintun-0.14.1.zip" -OutFile $w -TimeoutSec 60 -UseBasicParsing
    $wd = Join-Path $env:TEMP ("wintun-" + [guid]::NewGuid().ToString("N"))
    Expand-Archive -Path $w -DestinationPath $wd -Force
    $dll = Get-ChildItem -Path $wd -Filter wintun.dll -Recurse | Where-Object { $_.FullName -like "*\$archName\*" } | Select-Object -First 1
    if (-not $dll) { $dll = Get-ChildItem -Path $wd -Filter wintun.dll -Recurse | Select-Object -First 1 }
    if ($dll) { Copy-Item $dll.FullName $wintun -Force; Write-Host "→ 已安装 wintun.dll（TUN 可用）" }
    Remove-Item $w, $wd -Recurse -Force -ErrorAction SilentlyContinue
  } catch {
    Write-Host "⚠ 下载 wintun.dll 失败（不影响系统代理模式，TUN 可能不可用）"
  }
}

# 3. 脚本
Write-Host ("→ 安装命令到 " + $BinDir)
New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
Copy-Item (Join-Path $KitWin "vpn.ps1") (Join-Path $BinDir "vpn.ps1") -Force
Copy-Item (Join-Path $KitWin "vpn.cmd") (Join-Path $BinDir "vpn.cmd") -Force
Copy-Item (Join-Path $KitWin "vpn-root.ps1") (Join-Path $InstallDir "vpn-root.ps1") -Force
Copy-Item (Join-Path $KitWin "vpn-root.ps1") (Join-Path $BinDir "vpn-root.ps1") -Force

# 4. 配置目录
Write-Host ("→ 准备配置目录 " + $ConfDir)
New-Item -ItemType Directory -Force -Path (Join-Path $ConfDir "logs") | Out-Null
$confFile = Join-Path $ConfDir "config.yaml"
if (-not (Test-Path $confFile)) {
  $example = Join-Path $RepoDir "examples\config.yaml"
  if (Test-Path $example) {
    Copy-Item $example $confFile -Force
    Write-Host "  已放置示例配置 config.yaml —— 请填入你自己的节点（proxies / proxy-groups / rules）"
  } else {
    Write-Host "  未找到示例配置，请手动创建 $confFile"
  }
} else {
  Write-Host "  已有配置，保持不变"
}

# 5. PATH（用户级）
$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
if (-not $userPath) { $userPath = "" }
if (($userPath -split ";") -notcontains $BinDir) {
  $newPath = if ($userPath) { $userPath.TrimEnd(";") + ";" + $BinDir } else { $BinDir }
  [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
  Write-Host "→ 已把 $BinDir 加入用户 PATH（重开终端生效）"
}

# 6. 计划任务
Write-Host "→ 创建计划任务（最高权限运行，后续 vpn on/off 不再弹 UAC）"
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Highest
$rootScript = Join-Path $InstallDir "vpn-root.ps1"

$actionRoot = New-ScheduledTaskAction -Execute "powershell.exe" -Argument ("-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"" + $rootScript + "`"")
Register-ScheduledTask -TaskName "vpn-root" -Action $actionRoot -Principal $principal -Force | Out-Null

$actionAuto = New-ScheduledTaskAction -Execute "powershell.exe" -Argument ("-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"" + $rootScript + "`" -Action start")
$trigger = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
Register-ScheduledTask -TaskName "vpn-autostart" -Action $actionAuto -Trigger $trigger -Principal $principal -Force | Out-Null

# 7. 启动并验证
Write-Host "→ 启动内核…"
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File $rootScript -Action start
Start-Sleep -Seconds 1
& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $BinDir "vpn.ps1") status

Write-Host ""
Write-Host "✓ 安装完成"
Write-Host "  日常命令: vpn on | off | status | node 28 | ping 香港 | check-update | upgrade"
Write-Host "  若提示 vpn 不是内部或外部命令: 重开一个终端窗口"
