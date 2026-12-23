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
  Get-CimInstance Win32_Process -Filter "Name='mihomo.exe'" -ErrorAction SilentlyContinue | ForEach-Object {
    Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue
  }
  Start-Sleep -Milliseconds 300
}

function Wait-Api([int]$seconds = 10) {
  $deadline = (Get-Date).AddSeconds($seconds)
  while ((Get-Date) -lt $deadline) {
    try {
      Invoke-RestMethod -Uri "http://127.0.0.1:9090/version" -TimeoutSec 1 | Out-Null
      return $true
    } catch { }
    Start-Sleep -Milliseconds 250
  }
  return $false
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
  Start-Process -FilePath $Kernel -ArgumentList @("-d", $ConfDir, "-f", $conf) `
    -WindowStyle Hidden -RedirectStandardOutput $out -RedirectStandardError $err | Out-Null
  if (-not (Wait-Api 10)) { throw "内核启动失败，看日志 $out" }
  Set-SystemProxy
}

# ---- 主流程 ----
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
      Write-Result $true "started"
    }
    "stop" {
      Clear-SystemProxy
      Stop-Kernel
      Write-Result $true "stopped"
    }
    "install-kernel" {
      if (-not $Arg -or -not (Test-Path $Arg)) { throw "找不到新内核文件: $Arg" }
      if (Test-Path $Kernel) { Copy-Item $Kernel "$Kernel.bak" -Force }
      Copy-Item $Arg $Kernel -Force
      $ver = (& $Kernel -v 2>$null | Select-Object -First 1)
      Write-Result $true ("installed " + $ver)
    }
    default {
      throw "未知动作: $Action"
    }
  }
} catch {
  try { Write-Result $false $_.Exception.Message } catch { }
  exit 1
}
