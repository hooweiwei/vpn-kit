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
  # A limited API must still resolve the official tag and verify the exact asset.
  $script:requests = 0
  $script:badDigest = $false
  $script:webDown = $false
  function Invoke-RestMethod { $script:requests++; throw '403' }
  function Get-ReleaseError { return 'GitHub 请求受限，请 15:53 后重试' }
  function Invoke-WebRequest($Uri) {
    if ($script:webDown) { throw 'offline' }
    if ($Uri -like '*/latest') {
      return @{BaseResponse=@{ResponseUri=[uri]'https://github.com/hooweiwei/vpn-kit/releases/tag/v8.0.0'}}
    }
    $name = if ($script:badDigest) { 'vpn-kit-v8.0.0.zip.sha256' } else { 'vpn-kit-v8.0.0.zip' }
    return @{Content=('<clipboard-copy aria-label="Copy to clipboard digest for '+$name+'" value="sha256:'+('a'*64)+'">')}
  }
  if ((Get-CheckedTag) -ne 'v8.0.0' -or (Get-CheckedTag) -ne 'v8.0.0' -or $script:requests -ne 1) { throw 'Cache miss' }
  $tagFile = Join-Path $KitState 'kit.tag'
  [IO.File]::SetLastWriteTimeUtc($tagFile,[DateTime]::UtcNow.AddMinutes(-6))
  $null = Get-CheckedTag
  $null = Get-CheckedTag
  if ($script:requests -ne 2) { throw 'Cache refresh failed' }
  if ((Get-KitRelease).Digest -ne ('sha256:'+('a'*64)) -or $script:requests -ne 3) { throw 'Missing digest' }
  $script:badDigest = $true
  try { Get-KitRelease; throw 'Accepted wrong asset' } catch { if ($_ -notmatch 'SHA-256') { throw } }
  $script:webDown = $true
  try { Get-KitRelease; throw 'Accepted missing release' } catch { if ($_ -notmatch '15:53') { throw } }
  Write-Host 'Update checks passed'
} finally { Remove-Item -LiteralPath $tmp -Recurse -Force }
