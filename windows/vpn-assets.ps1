# 由 install.ps1 和 vpn.ps1 加载。
$VpnMihomoApi = "https://api.github.com/repos/MetaCubeX/mihomo/releases/latest"
$VpnGeoOfficial = "https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb"
$VpnGeoCdn = "https://testingcf.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.metadb"

function Save-VpnDownload([string]$url, [string]$file, [int]$timeout, [scriptblock]$validate, [string]$proxy = "") {
  Write-Host "→ 下载 $url"
  try {
    $options = @{ Uri = $url; OutFile = $file; TimeoutSec = $timeout; UseBasicParsing = $true }
    if ($proxy) { $options.Proxy = $proxy }
    elseif ($env:HTTPS_PROXY) { $options.Proxy = $env:HTTPS_PROXY }
    Invoke-WebRequest @options
    if (& $validate $file) { return $true }
  } catch {
    Write-Host $_.Exception.Message
  }
  Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
  Write-Host "下载或校验失败: $url"
  return $false
}

function Save-VpnAsset([string]$url, [string]$file, [int]$direct, [int]$retry, [scriptblock]$validate, [string]$proxy = "") {
  if (Save-VpnDownload $url $file $direct $validate) { return $true }
  if ($env:VPN_DOWNLOAD_MIRROR) {
    $mirrorUrl = $env:VPN_DOWNLOAD_MIRROR.TrimEnd("/") + "/" + $url
    if (Save-VpnDownload $mirrorUrl $file $retry $validate) { return $true }
  }
  if ($proxy) { return (Save-VpnDownload $url $file $retry $validate $proxy) }
  return $false
}

function Get-VpnWindowsArch {
  if ($env:PROCESSOR_ARCHITECTURE -eq "ARM64" -or $env:PROCESSOR_ARCHITEW6432 -eq "ARM64") { return "arm64" }
  return "amd64"
}

function Read-VpnRelease([string]$file, [string]$arch) {
  $release = Get-Content -LiteralPath $file -Raw -Encoding UTF8 | ConvertFrom-Json
  $tag = $release.tag_name
  if ($tag -notmatch '^v[0-9][\w.-]*$') { return }
  $asset = $release.assets | Where-Object { $_.name -ceq "mihomo-windows-$arch-$tag.zip" } | Select-Object -First 1
  if ($asset -and $asset.size -gt 0 -and $asset.browser_download_url -match '^https://\S+$' -and
      (-not $asset.digest -or $asset.digest -match '^sha256:[a-f0-9]{64}$')) {
    return @{ tag = $tag; url = $asset.browser_download_url; size = $asset.size; digest = ($asset.digest -replace '^sha256:', '') }
  }
}

function Get-VpnRelease([string]$proxy = "") {
  $arch = Get-VpnWindowsArch
  $file = [IO.Path]::GetTempFileName()
  try {
    if (Save-VpnAsset $VpnMihomoApi $file 20 20 { param($path) [bool](Read-VpnRelease $path $arch) } $proxy) {
      return (Read-VpnRelease $file $arch)
    }
  } finally {
    Remove-Item -LiteralPath $file -Force -ErrorAction SilentlyContinue
  }
}

function Get-VpnKernel([hashtable]$release, [string]$stage, [string]$proxy = "") {
  $zip = Join-Path $stage "mihomo.zip"
  $extract = Join-Path $stage "kernel"
  $validate = {
    param($file)
    if ((Get-Item -LiteralPath $file).Length -ne $release.size) { return $false }
    if ($release.digest -and (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $release.digest) { return $false }
    Remove-Item -LiteralPath $extract -Recurse -Force -ErrorAction SilentlyContinue
    Expand-Archive -LiteralPath $file -DestinationPath $extract -Force
    return [bool](Get-ChildItem -LiteralPath $extract -Filter *.exe -File -Recurse | Select-Object -First 1)
  }
  if (-not (Save-VpnAsset $release.url $zip 120 180 $validate $proxy)) { throw "内核下载失败，请设置 VPN_DOWNLOAD_MIRROR 或使用 -KernelFile。" }
  return (Get-ChildItem -LiteralPath $extract -Filter *.exe -File -Recurse | Select-Object -First 1).FullName
}

function Get-VpnMmdbPath([string]$confDir) {
  [string[]]$names = @(Get-ChildItem -LiteralPath $confDir -File -Force |
    Where-Object { $_.Name -in "country.mmdb", "geoip.db", "geoip.metadb" } |
    ForEach-Object Name)
  if ($names.Count -eq 0) { return (Join-Path $confDir "geoip.metadb") }
  [Array]::Sort($names, [StringComparer]::Ordinal)
  return (Join-Path $confDir $names[0])
}

function Test-VpnMmdb([string]$file) {
  try {
    $stream = [IO.File]::Open($file, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
    try {
      if ($stream.Length -lt 64KB) { return $false }
      [void]$stream.Seek(-[Math]::Min($stream.Length, 128KB), [IO.SeekOrigin]::End)
      $reader = New-Object IO.BinaryReader($stream)
      $tail = [Text.Encoding]::GetEncoding(28591).GetString($reader.ReadBytes(128KB))
      $marker = [Text.Encoding]::GetEncoding(28591).GetString([byte[]](0xAB, 0xCD, 0xEF)) + "MaxMind.com"
      $index = $tail.LastIndexOf($marker, [StringComparison]::Ordinal)
      if ($index -lt 0) { return $false }
      $metadata = $tail.Substring($index + $marker.Length)
      if (-not ($metadata.Contains("database_type") -and $metadata.Contains("node_count") -and $metadata.Contains("record_size"))) { return $false }
    } finally {
      $stream.Dispose()
    }
    return (-not $env:VPN_GEO_SHA256 -or (Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -eq $env:VPN_GEO_SHA256)
  } catch { return $false }
}

function Publish-VpnFile([string]$file, [string]$dest) {
  if ([IO.File]::Exists($dest)) { [IO.File]::Replace($file, $dest, [NullString]::Value) }
  else { [IO.File]::Move($file, $dest) }
}

function Install-VpnKernelFile([string]$source, [string]$dest) {
  $stage = Join-Path (Split-Path -Parent $dest) (".vpn-kernel." + [guid]::NewGuid().ToString("N"))
  try {
    Copy-Item -LiteralPath $source -Destination $stage
    Publish-VpnFile $stage $dest
  } finally {
    Remove-Item -LiteralPath $stage -Force -ErrorAction SilentlyContinue
  }
}

function Get-VpnGeoHint([string]$dest) {
  return @"
请准备 $dest
MMDB 镜像: $VpnGeoCdn
SHA-256 随版本变化，请与对应发布页的 geoip.metadb.sha256sum 核对: https://github.com/MetaCubeX/meta-rules-dat/releases/download/latest/geoip.metadb.sha256sum
可用 install.ps1 -KernelFile D:\mihomo.exe -GeoFile D:\geoip.metadb 离线安装。
"@
}

function Initialize-VpnGeo([string]$confDir, [string]$kernel, [string]$source = "") {
  New-Item -ItemType Directory -Force -Path $confDir | Out-Null
  $dest = Get-VpnMmdbPath $confDir
  $stage = Join-Path $confDir (".vpn-geo." + [guid]::NewGuid().ToString("N"))
  New-Item -ItemType Directory -Path $stage | Out-Null
  try {
    $file = Join-Path $stage "geoip.metadb"
    $testConfig = Join-Path $stage "config.yaml"
    @"
geodata-mode: false
geox-url:
  mmdb: http://127.0.0.1:1/geoip.metadb
rules:
  - GEOIP,CN,DIRECT
  - MATCH,DIRECT
"@ | Set-Content -LiteralPath $testConfig -Encoding Ascii
    $validate = {
      param($candidate)
      if (-not (Test-VpnMmdb $candidate)) { return $false }
      & $kernel -t -d $stage -f $testConfig *> (Join-Path $stage "check.log")
      return ($LASTEXITCODE -eq 0 -and (Test-VpnMmdb $candidate))
    }
    if ($source) {
      Copy-Item -LiteralPath $source -Destination $file
      if (-not (& $validate $file)) { throw "本地 GeoIP 文件校验失败: $source" }
    } else {
      if (Test-VpnMmdb $dest) {
        Copy-Item -LiteralPath $dest -Destination $file
        if (& $validate $file) { return }
      }
      Write-Host "→ 准备 GeoIP 数据: $dest"
      $ready = $env:VPN_GEO_URL -and (Save-VpnDownload $env:VPN_GEO_URL $file 120 $validate)
      if (-not $ready) { $ready = Save-VpnAsset $VpnGeoOfficial $file 30 120 $validate }
      if (-not $ready) { $ready = Save-VpnDownload $VpnGeoCdn $file 120 $validate }
      if (-not $ready) { throw "GeoIP 数据下载失败。" }
    }
    Publish-VpnFile $file $dest
  } catch {
    throw ($_.Exception.Message + [Environment]::NewLine + (Get-VpnGeoHint $dest))
  } finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
  }
}

function Initialize-VpnConfigGeo([string]$conf, [string]$confDir, [string]$kernel) {
  $yaml = Get-Content -LiteralPath $conf -Raw -Encoding UTF8
  if ($yaml -match '(?m)^[^#\r\n]*[\s(,"''-]GEOIP[^\S\r\n]*,' -and
      $yaml -notmatch '(?m)^[^#\r\n]*["'']?geodata-mode["'']?[^\S\r\n]*:[^\S\r\n]*true(?=[\s},#]|$)') {
    Initialize-VpnGeo $confDir $kernel
  }
}
