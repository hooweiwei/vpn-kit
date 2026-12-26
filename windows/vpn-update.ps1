# Only user-owned tools are eligible. Never replace scheduled tasks or ProgramData.
$KitVersion = 'v1.0.0'
$KitFiles = @('vpn-assets.ps1','vpn-update.ps1','vpn-ui.ps1','vpn.ps1','vpn.cmd')
$KitState = Join-Path $env:USERPROFILE '.local\state\vpn-kit'

function Get-KitRelease {
  $release = Invoke-RestMethod -Uri 'https://api.github.com/repos/hooweiwei/vpn-kit/releases/latest' -TimeoutSec 30
  $tag = $release.tag_name
  if ($tag -cnotmatch '^v[0-9]+\.[0-9]+\.[0-9]+$' -or $release.draft -or $release.prerelease) { throw '无效的正式版本' }
  $name = "vpn-kit-$tag.zip"
  $asset = $release.assets | Where-Object { $_.name -ceq $name } | Select-Object -First 1
  if (!$asset -or $asset.digest -cnotmatch '^sha256:[a-f0-9]{64}$') { throw '缺少已校验的工具包' }
  return @{ Tag=$tag; Digest=$asset.digest; Url="https://github.com/hooweiwei/vpn-kit/releases/download/$tag/$name" }
}

function Expand-Kit($zip, $digest, $stage) {
  if ("sha256:$((Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash)" -ne $digest) { throw '工具包 SHA-256 校验失败' }
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $archive = [IO.Compression.ZipFile]::OpenRead($zip)
  try {
    foreach ($file in $KitFiles) {
      $entry = $archive.GetEntry("windows/$file")
      if (!$entry -or !$entry.Length -or $entry.Length -gt 1MB) { throw "无效的发布文件 $file" }
      [IO.Compression.ZipFileExtensions]::ExtractToFile($entry,(Join-Path $stage $file))
    }
  } finally { $archive.Dispose() }
}

function Assert-Kit($folder, $tag) {
  foreach ($file in $KitFiles) {
    $path = Join-Path $folder $file
    $item = Get-Item -LiteralPath $path -ErrorAction Stop
    if (!$item.Length -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw "文件异常 $file" }
    if ($file.EndsWith('.ps1')) {
      $parseErrors = $null
      [void][Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$parseErrors)
      if ($parseErrors) { throw "$parseErrors" }
    }
  }
  $installed = & (Join-Path $folder 'vpn.ps1') '_kit-version'
  if ($installed -cne $tag) { throw '工具版本校验失败' }
}

function Install-Kit($source, $tag, $dest) {
  Assert-Kit $source $tag
  Assert-Kit $dest $KitVersion
  $id = [guid]::NewGuid().ToString('N')
  $backup = Join-Path $KitState "snapshot-$id"
  $stage = Join-Path $dest ".update-$id"
  [void][IO.Directory]::CreateDirectory($backup)
  [void][IO.Directory]::CreateDirectory($stage)
  $changed = @()
  try {
    foreach ($file in $KitFiles) {
      Copy-Item -LiteralPath (Join-Path $dest $file) -Destination $backup
      Copy-Item -LiteralPath (Join-Path $source $file) -Destination $stage
    }
    Assert-Kit $backup $KitVersion
    [IO.File]::WriteAllText((Join-Path $backup 'version'),$KitVersion)
    foreach ($file in $KitFiles) {
      [IO.File]::Replace((Join-Path $stage $file),(Join-Path $dest $file),(Join-Path $stage "$file.old"))
      $changed += $file
    }
    Assert-Kit $dest $tag
    $pointer = Join-Path $KitState 'previous'
    $next = Join-Path $KitState "next-$id"
    [IO.File]::WriteAllText($next,"snapshot-$id")
    if (Test-Path -LiteralPath $pointer) { [IO.File]::Replace($next,$pointer,(Join-Path $backup 'prior')) }
    else { [IO.File]::Move($next,$pointer) }
  } catch {
    foreach ($file in $changed) { Copy-Item -LiteralPath (Join-Path $backup $file) -Destination $dest -Force }
    throw
  } finally { Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue }
}

function Update-Kit($operation, $expected = '') {
  if ($operation -ne 'rollback') {
    $release = Get-KitRelease
    $tag = $release.Tag
    if (![bool](Compare-Version $tag $KitVersion)) { Write-Host "✓ VPN Kit 已是最新 $KitVersion"; return }
    if ($operation -eq 'check') { Write-Host "VPN Kit $KitVersion → $tag，运行 vpn upgrade kit"; return }
    if ($expected -and $expected -cne $tag) { throw '发布版本已变化，请重新检查' }
  }
  if ($PSScriptRoot -ne (Join-Path $env:USERPROFILE '.local\bin')) { throw '请使用已安装的 vpn 命令更新，源码目录请使用 git pull' }
  [void][IO.Directory]::CreateDirectory($KitState)
  $lock = [IO.File]::Open((Join-Path $KitState 'lock'),'OpenOrCreate','Write','None')
  $tmp = Join-Path $KitState ([guid]::NewGuid().ToString('N'))
  try {
    if ($operation -eq 'rollback') {
      $pointer = Join-Path $KitState 'previous'
      if (!(Test-Path -LiteralPath $pointer)) { throw '没有可回退的工具版本' }
      $id = [IO.File]::ReadAllText($pointer)
      if ($id -notmatch '^snapshot-[a-f0-9]{32}$') { throw '备份路径异常' }
      $source = Join-Path $KitState $id
      $tag = [IO.File]::ReadAllText((Join-Path $source 'version'))
    } else {
      $source = $tmp
      [void][IO.Directory]::CreateDirectory($tmp)
      $zip = Join-Path $tmp 'kit.zip'
      Invoke-WebRequest -UseBasicParsing -Uri $release.Url -OutFile $zip -TimeoutSec 60
      Expand-Kit $zip $release.Digest $source
    }
    Install-Kit $source $tag $PSScriptRoot
    Write-Host "✓ VPN Kit $KitVersion → $tag，重新打开控制台生效"
  } finally {
    $lock.Dispose()
    if (Test-Path -LiteralPath $tmp) { Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue }
  }
}
