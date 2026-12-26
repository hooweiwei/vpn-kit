# Offline upgrade and rollback in a disposable simulated user profile.
$ErrorActionPreference = 'Stop'
$tmp = Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString('N'))
$env:USERPROFILE = $tmp
$env:ProgramData = $tmp
$dest = Join-Path $tmp '.local\bin'
$repo = Split-Path $PSScriptRoot -Parent
$source = Join-Path $tmp 'windows'
try {
  [void][IO.Directory]::CreateDirectory($dest)
  [void][IO.Directory]::CreateDirectory($source)
  . (Join-Path $repo 'windows/vpn-update.ps1')
  foreach ($file in $KitFiles) {
    Copy-Item (Join-Path $repo "windows/$file") $dest
    Copy-Item (Join-Path $dest $file) $source
  }
  $module = Join-Path $source 'vpn-update.ps1'
  [IO.File]::WriteAllText($module,([IO.File]::ReadAllText($module).Replace($KitVersion,'v9.0.0')),[Text.Encoding]::UTF8)
  $zip = Join-Path $tmp 'kit.zip'
  Compress-Archive -Path $source -DestinationPath $zip
  $hash = (Get-FileHash $zip).Hash
  $extract = Join-Path $tmp 'extract'
  [void][IO.Directory]::CreateDirectory($extract)
  Expand-Kit $zip "sha256:$hash" $extract
  [void][IO.Directory]::CreateDirectory($KitState)
  Install-Kit $extract 'v9.0.0' $dest
  Assert-Kit $dest 'v9.0.0'
  & (Join-Path $dest 'vpn.ps1') rollback
  Assert-Kit $dest $KitVersion
  Write-Host 'Update checks passed'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force }
