# install.ps1 —— vpn-kit Windows 安装脚本（需管理员权限，会自动弹 UAC 提权）
#
# 用法:
#   powershell -ExecutionPolicy Bypass -File windows\install.ps1
#   powershell -ExecutionPolicy Bypass -File windows\install.ps1 -KernelFile D:\mihomo.exe -GeoFile D:\geoip.metadb
#
# 做的事:
#   1. 下载最新 mihomo（按架构 amd64/arm64）到 %ProgramData%\vpn\mihomo.exe
#   2. 尝试下载 wintun.dll（TUN 模式需要；下载失败不影响系统代理模式）
#   3. 安装命令到 %USERPROFILE%\.local\bin（vpn.ps1 / vpn.cmd）与 %ProgramData%\vpn\vpn-root.ps1
#   4. 准备配置目录 %USERPROFILE%\.config\vpn（无配置时复制示例 config.yaml）
#   5. 创建计划任务 vpn-root（按需、最高权限）与 vpn-autostart（登录自启、最高权限）
#   6. 启动内核并打印 vpn status
param(
  [string]$KernelFile = "",
  [string]$GeoFile = "",
  [string]$WintunFile = ""
)

$ErrorActionPreference = "Stop"

function Is-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  $p = New-Object Security.Principal.WindowsPrincipal($id)
  return $p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

if ($KernelFile) { $KernelFile = (Resolve-Path -LiteralPath $KernelFile).Path }
if ($GeoFile) { $GeoFile = (Resolve-Path -LiteralPath $GeoFile).Path }
if ($WintunFile) { $WintunFile = (Resolve-Path -LiteralPath $WintunFile).Path }

if (-not (Is-Admin)) {
  Write-Host "→ 需要管理员权限，弹出 UAC 请确认…"
  $a = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", "`"$PSCommandPath`"")
  if ($KernelFile) { $a += @("-KernelFile", "`"$KernelFile`"") }
  if ($GeoFile) { $a += @("-GeoFile", "`"$GeoFile`"") }
  if ($WintunFile) { $a += @("-WintunFile", "`"$WintunFile`"") }
  $p = Start-Process -FilePath "powershell.exe" -ArgumentList $a -Verb RunAs -Wait -PassThru
  exit $p.ExitCode
}

$InstallDir = Join-Path $env:ProgramData "vpn"
$Kernel     = Join-Path $InstallDir "mihomo.exe"
$ConfDir    = Join-Path $env:USERPROFILE ".config\vpn"
$BinDir     = Join-Path $env:USERPROFILE ".local\bin"
$KitWin     = $PSScriptRoot
$RepoDir    = Split-Path -Parent $KitWin

. (Join-Path $KitWin "vpn-assets.ps1")
$offline = $KernelFile -and $GeoFile
$archName = Get-VpnWindowsArch
Write-Host ("== vpn-kit 安装（用户: " + $env:USERNAME + "，架构: " + $archName + "）==")

$tmp = Join-Path $env:TEMP ("vpn-install-" + [guid]::NewGuid().ToString("N"))
New-Item -ItemType Directory -Path $tmp | Out-Null
try {
  # 先准备并校验内核和 GeoIP，再覆盖已安装的内核。
  if ($KernelFile) {
    $source = $KernelFile
    Write-Host "→ 使用本地内核: $source"
  } else {
    Write-Host "→ 查询最新 mihomo 版本…"
    $release = Get-VpnRelease
    if (-not $release) { throw "无法查询内核发布信息，请设置 VPN_DOWNLOAD_MIRROR 或使用 -KernelFile。" }
    $source = Get-VpnKernel $release $tmp
  }
  $version = & $source -v | Select-Object -First 1
  if ($LASTEXITCODE -ne 0 -or -not $version) { throw "不是可执行的 mihomo 内核: $source" }
  Write-Host "→ 内核: $version"
  Initialize-VpnGeo $ConfDir $source $GeoFile

  New-Item -ItemType Directory -Force -Path $InstallDir | Out-Null

  $wintun = Join-Path $InstallDir "wintun.dll"
  if ($WintunFile) {
    if ($WintunFile -ne $wintun) { Copy-Item -LiteralPath $WintunFile -Destination $wintun -Force }
  } elseif (-not (Test-Path -LiteralPath $wintun)) {
    if ($offline) {
      Write-Host "⚠ 离线安装缺少 wintun.dll；如需 TUN，请传入 -WintunFile。"
    } else {
      try {
        $zip = Join-Path $tmp "wintun.zip"
        $extract = Join-Path $tmp "wintun"
        $validate = {
          param($file)
          Expand-Archive -LiteralPath $file -DestinationPath $extract -Force
          return (Test-Path -LiteralPath (Join-Path $extract "wintun\bin\$archName\wintun.dll") -PathType Leaf)
        }
        if (-not (Save-VpnAsset "https://www.wintun.net/builds/wintun-0.14.1.zip" $zip 60 60 $validate)) {
          throw "未取得 $archName 版 wintun.dll"
        }
        Copy-Item -LiteralPath (Join-Path $extract "wintun\bin\$archName\wintun.dll") -Destination $wintun -Force
        Write-Host "→ 已安装 wintun.dll（TUN 可用）"
      } catch {
        Write-Host "⚠ 下载 wintun.dll 失败（系统代理模式可用，TUN 可能不可用）"
      }
    }
  }
  if ($source -ne $Kernel) {
    Get-CimInstance Win32_Process -Filter "Name='mihomo.exe'" |
      Where-Object { $_.ExecutablePath -eq $Kernel } |
      ForEach-Object {
        $running = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue
        if ($running) {
          Stop-Process -InputObject $running -Force
          [void]$running.WaitForExit(3000)
        }
      }
    Install-VpnKernelFile $source $Kernel
  }
} finally {
  Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

# 3. 脚本
Write-Host ("→ 安装命令到 " + $BinDir)
New-Item -ItemType Directory -Force -Path $BinDir | Out-Null
Copy-Item (Join-Path $KitWin "vpn.ps1") (Join-Path $BinDir "vpn.ps1") -Force
Copy-Item (Join-Path $KitWin "vpn-update.ps1") (Join-Path $BinDir "vpn-update.ps1") -Force
Copy-Item (Join-Path $KitWin "vpn-ui.ps1") (Join-Path $BinDir "vpn-ui.ps1") -Force
Copy-Item (Join-Path $KitWin "vpn-assets.ps1") (Join-Path $BinDir "vpn-assets.ps1") -Force
Copy-Item (Join-Path $KitWin "vpn-assets.ps1") (Join-Path $InstallDir "vpn-assets.ps1") -Force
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
if ($LASTEXITCODE -ne 0) { throw "内核启动失败。配置及日志位于 $ConfDir。" }
if (-not $offline) {
  & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $BinDir "vpn.ps1") status
}

Write-Host ""
Write-Host "✓ 安装完成"
Write-Host "  日常命令: vpn on | off | status | node 28 | ping 香港 | check-update | upgrade"
Write-Host "  若提示 vpn 不是内部或外部命令: 重开一个终端窗口"
