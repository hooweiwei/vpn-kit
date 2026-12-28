# Run in PowerShell without a running VPN, Windows API or real clipboard.
$ErrorActionPreference = 'Stop'
$dir = Join-Path (Split-Path $PSScriptRoot -Parent) 'windows'
foreach ($file in Get-ChildItem $dir -Filter *.ps1) {
  $parseErrors = $null
  [void][System.Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$parseErrors)
  if ($parseErrors) { throw "$parseErrors" }
}
. (Join-Path $dir 'vpn-ui.ps1')
function Assert-Equal($actual, $expected) {
  if ($actual -cne $expected) { throw "Expected $expected, got $actual" }
}
$names = @("香港 01", "香港 02", "Tokyo")
$delays = [pscustomobject]@{"香港 02"=22; Tokyo=8}
$rows = @(Get-PanelRows $names "香港" $delays)
Assert-Equal $rows.Count 2
Assert-Equal $rows[0].Index 2
Assert-Equal $rows[1].Delay 99999
Assert-Equal (Limit-Row "测试中文" 5) "测试"
Assert-Equal (Safe-Text "ab$([char]27)c") "ab c"
$ProxyHttp = "http://127.0.0.1:7890"
function Set-Clipboard($Value) { $script:copied = $Value }
Copy-VpnValue env 6>$null
Assert-Equal $copied "`$env:http_proxy='$ProxyHttp'`r`n`$env:https_proxy='$ProxyHttp'"
Copy-VpnValue node $names[0] 6>$null
Assert-Equal $copied $names[0]
function Test-Running { return $true }
function Get-ProxyState { return 'Yes' }
function Get-GroupName { return 'sample' }
function Invoke-ApiGet($path) {
  if ($path -eq "/configs") { return @{mode="rule";tun=@{enable=$true}} }
  return @{proxies=[pscustomobject]@{sample=@{all=$names;now=$names[0]}}}
}
$state = Get-PanelState
Assert-Equal $state.Now $names[0]
Assert-Equal $state.Names.Count 3
Assert-Equal $state.Tun '开'
Write-Host 'Panel checks passed'

# Exercise the layout and input loop without a native Windows console.
class PanelConsole {
  static [int]$WindowWidth = 120
  static [int]$WindowHeight = 50
  static [int]$WindowTop
  static [int]$WindowLeft
  static [int]$CursorLeft
  static [bool]$CursorVisible
  static [string]$ForegroundColor
  static [string[]]$Output
  static [int[]]$RuleRows = @()
  static [int]$LastY
  static [void] Clear() {}
  static [void] SetCursorPosition([int]$x,[int]$y) {
    if ($y -gt 29) { throw "Unexpected row $y" }
    [PanelConsole]::CursorLeft = $x
    [PanelConsole]::LastY = $y
  }
  static [void] Write([string]$text) {
    if ($text.StartsWith('╶')) { [PanelConsole]::RuleRows += [PanelConsole]::LastY }
    [PanelConsole]::Output += $text
    [PanelConsole]::CursorLeft += $text.Length
  }
}
class PanelInput {
  static [bool]$SupportsVT
  static [int]$Step
  static [void] Stop() {}
  static [string] Read() {
    return @('Click,80,10,0','DownArrow','LeftArrow','l','h','Escape','Click,80,12,0','Click,3,20,0','WheelDown','PageDown','PageDown','Click,3,24,0','q')[[PanelInput]::Step++]
  }
}
$source = Get-Content (Join-Path $dir 'vpn-ui.ps1') -Raw -Encoding UTF8
. ([scriptblock]::Create($source.Replace('[Console]','[PanelConsole]').Replace('[VpnInput]','[PanelInput]')))
function Initialize-PanelInput { return $true }
$KitVersion = 'v1.0.0'
$Conf = '/vpn/test.yaml'
$LogFile = Join-Path ([System.IO.Path]::GetTempPath()) ('vpn-panel-' + [guid]::NewGuid().ToString('N') + '.log')
Set-Content -LiteralPath $LogFile -Value @('log line 1','log line 2','log line 3') -Encoding UTF8
$names = @(1..47 | ForEach-Object { "香港 $_" })
Show-Panel
Assert-Equal $copied '香港 18'
Assert-Equal ([PanelInput]::Step) 12
$uniqueRules = @([PanelConsole]::RuleRows | Sort-Object -Unique)
Assert-Equal $uniqueRules.Count 2
if (([PanelConsole]::Output -join '') -notlike '*-=> VPN KIT*') { throw 'Missing VPN KIT wordmark' }
foreach ($range in @('v1.0.0','操作','[u] 检查更新','[Esc] 返回','[q] 退出','[o] 关闭代理','[h] HTTP :7890','模式','规则分流','线路','倍率','1–30/47','4–33/47','18–47/47')) {
  if (-not ([PanelConsole]::Output -like ("*" + [WildcardPattern]::Escape($range) + "*"))) { throw "Missing range $range" }
}
Remove-Item -LiteralPath $LogFile -Force -ErrorAction SilentlyContinue
Write-Host 'Grid checks passed'
