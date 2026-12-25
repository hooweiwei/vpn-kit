# vpn-root.ps1 —— Windows 侧提权助手（由计划任务 vpn-root 以最高权限运行）
# 负责：启停 mihomo 内核、设置/清除系统代理、安装新版内核。
# 命令通过 %USERPROFILE%\.config\vpn\.root-cmd（JSON）传入，结果写到 .root-result + .root-done。
param([string]$Action = "")

$ErrorActionPreference = "Stop"

$InstallDir = Join-Path $env:ProgramData "vpn"
$Kernel     = Join-Path $InstallDir "mihomo.exe"
$ConfDir    = Join-Path $env:USERPROFILE ".config\vpn"
$LogDir     = Join-Path $ConfDir "logs"
$CmdFile    = Join-Path $ConfDir ".root-cmd"
$DoneFile   = Join-Path $ConfDir ".root-done"
$ResFile    = Join-Path $ConfDir ".root-result"

function Write-Result([bool]$ok, [string]$text) {
  $json = @{ ok = $ok; text = $text } | ConvertTo-Json -Compress
  [System.IO.File]::WriteAllText($ResFile, $json, (New-Object System.Text.UTF8Encoding($false)))
  [System.IO.File]::WriteAllText($DoneFile, "1", (New-Object System.Text.UTF8Encoding($false)))
}

function Invoke-RefreshProxy {
  try {
    if (-not ("VpnWinInet" -as [type])) {
      Add-Type -Namespace Vpn -Name WinInet -MemberDefinition @"
[DllImport("wininet.dll", SetLastError = true)]
public static extern bool InternetSetOption(IntPtr hInternet, int dwOption, IntPtr lpBuffer, int dwBufferLength);
"@
    }
    [Vpn.WinInet]::InternetSetOption([IntPtr]::Zero, 39, [IntPtr]::Zero, 0) | Out-Null
    [Vpn.WinInet]::InternetSetOption([IntPtr]::Zero, 37, [IntPtr]::Zero, 0) | Out-Null
  } catch { }
}

function Set-SystemProxy {
  $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
  Set-ItemProperty -Path $key -Name ProxyEnable -Value 1 -Type DWord
  Set-ItemProperty -Path $key -Name ProxyServer -Value "127.0.0.1:7890" -Type String
  Set-ItemProperty -Path $key -Name ProxyOverride -Value "localhost;127.*;10.*;172.16.*;172.17.*;172.18.*;172.19.*;172.20.*;172.21.*;172.22.*;172.23.*;172.24.*;172.25.*;172.26.*;172.27.*;172.28.*;172.29.*;172.30.*;172.31.*;192.168.*;<local>" -Type String
  Invoke-RefreshProxy
  # WinHTTP（服务/系统组件）也指向代理
  & netsh.exe winhttp set proxy proxy-server="127.0.0.1:7890" bypass-list="localhost;127.0.0.1;10.*;172.16.*;192.168.*;<local>" | Out-Null
}

function Clear-SystemProxy {
  $key = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings"
  Set-ItemProperty -Path $key -Name ProxyEnable -Value 0 -Type DWord
  Invoke-RefreshProxy
  & netsh.exe winhttp reset proxy | Out-Null
}

function Stop-Kernel {
  Get-CimInstance Win32_Process -Filter "Name='mihomo.exe'" -ErrorAction SilentlyContinue |
    Where-Object { $_.ExecutablePath -eq $Kernel } |
    ForEach-Object {
      $running = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue
      if ($running) {
        Stop-Process -InputObject $running -Force -ErrorAction SilentlyContinue
        [void]$running.WaitForExit(3000)
      }
    }
}

function Wait-Kernel($process, [string]$out, [string]$err) {
  $watch = [Diagnostics.Stopwatch]::StartNew()
  $timeout = 60
  $nextNotice = 0
  $geoLogs = "MMDB|GeoIP[.]dat|GeoSite[.]dat|ASN"
  try {
    while ($true) {
      $process.Refresh()
      if ($process.HasExited) { throw "内核提前退出。" }
      try {
        Invoke-RestMethod -Uri "http://127.0.0.1:9090/version" -TimeoutSec 1 | Out-Null
        return
      } catch { }
      $elapsed = [int]$watch.Elapsed.TotalSeconds
      if ($timeout -eq 60 -and (Select-String -LiteralPath $out, $err -Pattern "($geoLogs).* (start download|remove and download)|downloading.*(geo|mmdb|asn)" -Quiet -ErrorAction SilentlyContinue)) {
        $timeout = 360
      }
      if ($timeout -eq 360 -and $elapsed -ge $nextNotice) {
        Write-Host "内核正在准备 Geo 数据，已等待 $elapsed 秒（最多 $timeout 秒）。日志: $out"
        $nextNotice = $elapsed + 30
      }
      if ($elapsed -ge $timeout) { throw "等待内核就绪超时（$timeout 秒）。" }
      Start-Sleep -Milliseconds 250
    }
  } catch {
    $failure = $_.Exception.Message
    if (-not $process.HasExited) {
      Stop-Process -InputObject $process -Force -ErrorAction SilentlyContinue
    }
    $failure += " 查看 $out 和 $err。"
    if (Select-String -LiteralPath $out, $err -Pattern $geoLogs -Quiet -ErrorAction SilentlyContinue) {
      $failure += " 请准备 $(Join-Path $ConfDir 'geoip.metadb')。镜像: https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.metadb 。请与对应发布页的 geoip.metadb.sha256sum 核对: https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb.sha256sum"
    }
    throw $failure
  }
}

function Start-Kernel([string]$conf) {
  if (-not $conf) {
    $active = Join-Path $ConfDir ".active-config"
    if (Test-Path $active) { $conf = (Get-Content $active -Raw -Encoding UTF8).Trim() }
    else { $conf = Join-Path $ConfDir "config.yaml" }
  }
  if (-not (Test-Path $conf)) { throw "找不到配置: $conf" }
  if (-not (Test-Path $Kernel)) { throw "找不到内核: $Kernel" }
  Stop-Kernel
  New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
  $out = Join-Path $LogDir "mihomo.log"
  $err = Join-Path $LogDir "mihomo.err.log"
  $process = Start-Process -FilePath $Kernel -ArgumentList @("-d", "`"$ConfDir`"", "-f", "`"$conf`"") `
    -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err -PassThru
  Wait-Kernel $process $out $err
  Set-SystemProxy
}

# ---- 主流程 ----
$fromTask = -not $Action
try {
  New-Item -ItemType Directory -Force -Path $ConfDir | Out-Null

  if (-not $Action) {
    if (-not (Test-Path $CmdFile)) { Write-Result $false "缺少命令文件"; exit 1 }
    $cmd = Get-Content $CmdFile -Raw -Encoding UTF8 | ConvertFrom-Json
    $Action = [string]$cmd.action
    $Arg = [string]$cmd.arg
  } else {
    $Arg = ""
  }

  switch ($Action) {
    "start" {
      Start-Kernel $Arg
      if ($fromTask) { Write-Result $true "started" }
    }
    "stop" {
      Clear-SystemProxy
      Stop-Kernel
      Write-Result $true "stopped"
    }
    "install-kernel" {
      if (-not $Arg -or -not (Test-Path $Arg)) { throw "找不到新内核文件: $Arg" }
      $ver = (& $Arg -v 2>$null | Select-Object -First 1)
      if ($LASTEXITCODE -ne 0 -or -not $ver) { throw "不是可执行的内核文件: $Arg" }
      if (Test-Path $Kernel) { Copy-Item -LiteralPath $Kernel -Destination "$Kernel.bak" -Force }
      Stop-Kernel
      . (Join-Path $InstallDir "vpn-assets.ps1")
      Install-VpnKernelFile $Arg $Kernel
      Write-Result $true ("installed " + $ver)
    }
    default {
      throw "未知动作: $Action"
    }
  }
} catch {
  if ($fromTask) {
    try { Write-Result $false $_.Exception.Message } catch { }
  } else {
    Write-Host $_.Exception.Message
  }
  exit 1
}
