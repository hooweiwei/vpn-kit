# Display helpers for Windows PowerShell 5.1. Native input is loaded only for vpn ui.
function Safe-Text([string]$text) { return ($text -replace '[\x00-\x1f\x7f-\x9f]', ' ') }

function Write-Tone($text, $color) {
  if ($color -and -not [Console]::IsOutputRedirected -and $null -eq $env:NO_COLOR) {
    Write-Host $text -ForegroundColor $color
  } else { Write-Host $text }
}

function Copy-VpnValue($kind, $value = $null) {
  switch ($kind) {
    http   { $value = $ProxyHttp }
    socks  { $value = "socks5://127.0.0.1:7891" }
    env    { $value = "`$env:http_proxy='$ProxyHttp'`r`n`$env:https_proxy='$ProxyHttp'" }
    config { if (-not $value) { $value = $Conf } }
    node   {
      if (-not $value) {
        $group = Get-GroupName
        if ($group) { $value = (Invoke-ApiGet "/proxies").proxies.PSObject.Properties[$group].Value.now }
      }
    }
    default { throw "用法: vpn copy http|socks|env|node|config" }
  }
  if (-not $value) { throw "没有可复制的内容" }
  Set-Clipboard -Value $value
  Write-Tone "✓ 已复制 $kind" Green
}

function Get-PanelState {
  $running = Test-Running
  $state = @{ Running=$running; Proxy=(Get-ProxyState); Mode="?"; Tun="?"; Group=""; Names=@(); Now=""; Error="" }
  if ($running) {
    try {
      $cfg = Invoke-ApiGet "/configs"
      $state.Mode = $cfg.mode
      $state.Tun = if ($cfg.tun.enable) { "开" } else { "关" }
      $state.Group = Get-GroupName
      if ($state.Group) {
        $g = (Invoke-ApiGet "/proxies").proxies.PSObject.Properties[$state.Group].Value
        $state.Names = @($g.all)
        $state.Now = $g.now
      }
    } catch { $state.Error = "无法读取控制接口" }
  }
  return $state
}

function Show-VpnStatus {
  $state = Get-PanelState
  if ($state.Running) { Write-Tone "  VPN KIT $KitVersion   ● 内核运行中" Green }
  else { Write-Tone "  VPN KIT $KitVersion   ○ 内核未运行" Yellow }
  Write-Host "  系统代理  $($state.Proxy)    TUN  $($state.Tun)"
  Write-Host "  配置      $(Split-Path $Conf -Leaf)"
  if ($state.Error) { Write-Tone $state.Error Yellow }
  if ($state.Running) { Write-Tone "  节点      $(Safe-Text $state.Now)  ·  $($state.Mode)" Cyan }
  Write-Host "  HTTP      127.0.0.1:7890   SOCKS5  127.0.0.1:7891"
  if ($state.Running) {
    Write-Host "  连通性    检测中…" -NoNewline
    $result = "探测失败"
    try {
      $r = & curl.exe -s -o NUL -w "%{http_code} %{time_total}" --max-time 6 -x $ProxyHttp "https://www.google.com/generate_204" 2>$null
      if ($r -match '^(\d+) ([\d.]+)') { $result = "Google $($Matches[1]) · $([math]::Round([double]$Matches[2]*1000)) ms" }
    } catch {}
    Write-Host "`r  连通性    $result    "
  }
  Write-Host "  vpn ui  控制台    vpn status -v  诊断"
}

function Initialize-PanelInput {
  if (-not ("VpnInput" -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class VpnInput {
    [StructLayout(LayoutKind.Explicit, Size=20)]
    public struct Record {
        [FieldOffset(0)] public ushort Type;
        [FieldOffset(4)] public int Down;
        [FieldOffset(10)] public ushort Key;
        [FieldOffset(14)] public ushort Unicode;
        [FieldOffset(4)] public short X;
        [FieldOffset(6)] public short Y;
        [FieldOffset(8)] public int Buttons;
        [FieldOffset(16)] public int Flags;
    }
    [DllImport("kernel32.dll")] static extern IntPtr GetStdHandle(int id);
    [DllImport("kernel32.dll")] static extern bool GetConsoleMode(IntPtr h, out uint mode);
    [DllImport("kernel32.dll")] static extern bool SetConsoleMode(IntPtr h, uint mode);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll")] static extern bool ReadConsoleInputW(IntPtr h, out Record r, uint n, out uint count);
    static IntPtr input;
    static uint original, originalOut;
    static IntPtr output;
    static bool alternate;
    public static bool SupportsVT { get { return alternate; } }
    public static bool Start() {
        input = GetStdHandle(-10);
        if (!GetConsoleMode(input, out original) || !SetConsoleMode(input, (original | 0xb8u) & ~0x47u)) return false;
        output = GetStdHandle(-11);
        alternate = GetConsoleMode(output, out originalOut) && SetConsoleMode(output, originalOut | 5u);
        if (alternate) Console.Write("\x1b[?1049h");
        return true;
    }
    public static void Stop() {
        SetConsoleMode(input, original);
        if (alternate) {
            Console.Write("\x1b[?1049l");
            SetConsoleMode(output, originalOut);
        }
    }
    public static string Read() {
        Record r;
        uint count;
        while (WaitForSingleObject(input, 180) == 0) {
            if (!ReadConsoleInputW(input, out r, 1, out count)) throw new InvalidOperationException("Console input unavailable");
            if (r.Type == 4) return "Resize";
            if (r.Type == 1 && r.Down != 0) {
                if (r.Unicode == 3) return "Quit";
                if (r.Unicode >= 32) return ((char)r.Unicode).ToString();
                if (r.Key != 0) return ((ConsoleKey)r.Key).ToString();
            }
            if (r.Type == 2) {
                if (r.Flags == 4) return r.Buttons < 0 ? "WheelDown" : "WheelUp";
                if ((r.Flags == 0 || r.Flags == 2) && r.Buttons == 1)
                    return "Click,"+(r.X-Console.WindowLeft)+","+(r.Y-Console.WindowTop)+","+r.Flags;
            }
        }
        return "";
    }
}
'@
  }
  return [VpnInput]::Start()
}

function Limit-Row([string]$text, [int]$width) {
  $text = Safe-Text $text
  $size = 0
  for ($i = 0; $i -lt $text.Length; $i++) {
    $c = [int]$text[$i]
    if ($c -ge 0x2e80 -and ($c -lt 0xd800 -or $c -gt 0xdfff)) { $size++ }
    $size++
    if ($size -gt $width) {
      if ($i -gt 0 -and [char]::IsHighSurrogate($text[$i-1])) { $i-- }
      return $text.Substring(0,$i)
    }
  }
  return $text
}

function Get-PanelRows($names, $filterText, $delays) {
  $i = 0
  $items = foreach ($name in $names) {
    $i++
    if ($null -eq $name -or $name.IndexOf($filterText, [StringComparison]::OrdinalIgnoreCase) -lt 0) { continue }
    $ms = 99999
    if ($delays) {
      $prop = $delays.PSObject.Properties[$name]
      if ($prop -and $prop.Value -gt 0) { $ms = [int]$prop.Value }
    }
    [pscustomobject]@{ Index=$i; Name=$name; Delay=$ms }
  }
  if ($delays) { $items | Sort-Object Delay,Index } else { $items }
}

function Write-PanelCell($x, $y, $span, $text, $tone = 'Gray', $focus = $false) {
  [Console]::SetCursorPosition(([Console]::WindowLeft+$x), ([Console]::WindowTop+$y))
  $value = Limit-Row $text $span
  if ($useVT) {
    $bg = if ($focus) { '35;49;59' } else { '16;20;23' }
    [Console]::Write("$([char]27)[48;2;$bg;38;2;$($palette[$tone])m$value$([char]27)[0m")
  } else {
    if ($null -eq $env:NO_COLOR) { [Console]::ForegroundColor = $tone }
    [Console]::Write($value)
    [Console]::ForegroundColor = $originalColor
  }
}

function Write-PanelLine($y, $text, $tone = 'Gray') {
  Write-PanelCell 0 $y $width $text $tone
  $used = [Console]::CursorLeft - [Console]::WindowLeft
  if ($used -lt $width) { Write-PanelCell $used $y ($width-$used) (' ' * ($width-$used)) }
}

function Write-PanelButtons($y, $labels) {
  Write-PanelLine $y ''
  $left = 0
  foreach ($label in $labels) {
    $key, $caption = $label.Split(':',2)
    $hot, $action = $caption.Split(' ',2)
    $button = "[$hot] $action"
    $buttonWidth = [Math]::Min($slot, $rule.Length-$left)
    if ((Limit-Row $button ($buttonWidth-1)) -ne $button) { $button = "[$hot]" }
    Write-PanelCell $left $y $buttonWidth $button
    $right = [Console]::CursorLeft - [Console]::WindowLeft
    Write-PanelCell $left $y $buttonWidth "[$hot]" Cyan
    for ($col=$left; $col -lt $right; $col++) { $hits["$col,$y"] = $key }
    $left += $slot
  }
}

function Write-PanelNode($left, $rowY, $item, $focus = $false) {
  $heading = $null -eq $item
  $active = !$heading -and $item.Name -ceq $state.Now
  $title = if ($heading) { '节点名称' } else { $item.Name }
  $number = if ($heading) { '#' } else { $item.Index }
  $tone = if ($heading) { 'DarkGray' } elseif ($active) { 'Green' } elseif ($focus) { 'White' } else { 'Gray' }
  if ($focus) {
    Write-PanelCell $left $rowY $span ('›' + ' '*($span-1)) Cyan $true
  }
  if ($active) { Write-PanelCell ($left+1) $rowY 1 '●' Green $focus }
  Write-PanelCell ($left+2) $rowY 5 ('{0,4}' -f $number) DarkGray $focus
  $offset = 8
  if ($times) {
    $delayTone = 'DarkGray'
    $delayText = if ($heading) { '   延迟' } elseif ($item.Delay -eq 99999) { '   超时' } else { '{0,4} ms' -f $item.Delay }
    if (!$heading -and $item.Delay -ge 100) { $delayTone = if ($item.Delay -lt 250) { 'Yellow' } else { 'Red' } }
    Write-PanelCell ($left+$offset) $rowY 9 $delayText $delayTone $focus
    $offset += 9
  }
  $room = $span-$offset
  if ($room -ge 30) {
    $route = ''; $rate = ''
    if ($heading) { $route = '线路'; $rate = '倍率' }
    elseif ($title -match '^([^|]+?)\s*\|\s*(.+)$') {
      $title = $Matches[1]; $route = $Matches[2]
      if ($route -match '^(?:(.+?)\s*\|\s*)?([x×]\d+(?:\.\d+)?)$') {
        $route = $Matches[1]; $rate = $Matches[2]
      }
    }
    if ($route -or $rate) {
      $extra = $room-30
      $room = 14 + [int][Math]::Floor($extra*2/5)
      $routeWidth = 8 + [int][Math]::Floor($extra*3/10)
      $rateOffset = $offset+$room+$routeWidth+2
      Write-PanelCell ($left+$offset+$room+1) $rowY $routeWidth $route DarkGray $focus
      Write-PanelCell ($left+$rateOffset) $rowY ($span-$rateOffset) $rate DarkGray $focus
    }
  }
  Write-PanelCell ($left+$offset) $rowY $room $title $tone $focus
}

function Show-Panel {
  if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) { throw "vpn ui 需要交互终端" }
  $originalColor = [Console]::ForegroundColor
  $visible = [Console]::CursorVisible
  $native = $false
  $client = $null
  $pending = $null
  $state = Get-PanelState
  $message = $state.Error
  $page = '节点'
  $filterText = ''
  $editing = $false
  $delays = $null
  $pos = [Math]::Max(0, [array]::IndexOf($state.Names, $state.Now))
  $start = 0
  $offer = $null
  $previousBottom = 0
  $load = $true
  try {
    try { $native = Initialize-PanelInput } catch { $message = '键盘模式' }
    $useVT = $native -and [VpnInput]::SupportsVT -and $null -eq $env:NO_COLOR
    $palette = @{
      Gray='208;213;218'; White='242;244;246;1'; DarkGray='146;158;168'; DarkBlue='70;81;90'
      Cyan='170;207;225'; Green='147;200;164'; Yellow='227;194;133'; Red='224;143;143'
    }
    $border = if ($useVT) { 'DarkBlue' } else { 'DarkGray' }
    [Console]::CursorVisible = $false
    [Console]::Clear()
    while ($true) {
      $width = [Console]::WindowWidth - 1
      $height = [Console]::WindowHeight
      $roomy = $height -ge 19
      $slot = [int][Math]::Floor([Math]::Min(125,$width)/5)
      $slot = [Math]::Max($slot, [int][Math]::Floor(([Math]::Min(125,$width)-11)/4))
      $first = 6
      if ($roomy) {
        $first += 6
        if ($page -eq '节点') { $first++ }
      }
      $depth = [Math]::Max(1, $height - $first - 2)
      if ($page -eq '节点') { $depth = [Math]::Min(15,$depth) }
      $rule = '─' * [Math]::Max(0,[Math]::Min(125,$width))
      if ($load) {
        $load = $false
        switch ($page) {
          '节点' { $names = $state.Names }
          '模式' { $names = @('rule','global','direct') }
          '配置' { $names = @(Get-ChildItem -LiteralPath $ConfDir -File -Filter *.yaml -ErrorAction SilentlyContinue | ForEach-Object { $_.Name }) }
          '日志' {
            $names = @(Get-Content -LiteralPath $LogFile -Tail 200 -Encoding UTF8 -ErrorAction SilentlyContinue)
            $pos = [math]::Max(0,$names.Count-1)
          }
        }
      }
      $times = if ($page -eq '节点') { $delays }
      $items = @(Get-PanelRows $names $filterText $times)
      $pos = [Math]::Max(0,[Math]::Min($pos, $items.Count-1))
      $across = if ($page -eq '节点' -and $width -ge 79 -and $items.Count -gt $depth) { 2 } else { 1 }
      $size = $depth*$across
      $span = if ($across -eq 2) { [int][Math]::Floor(($rule.Length-3)/2) } else { $rule.Length }
      $last = [Math]::Max(0,([int][Math]::Ceiling($items.Count/$across)-$depth)*$across)
      $start = [Math]::Max(0,[Math]::Min($pos,[Math]::Min($start,$last)))
      $start -= $start % $across
      $start = [Math]::Max($start, $pos-($pos % $across)-$size+$across)
      $end = [Math]::Min($items.Count, $start+$size)
      $visibleRows = [Math]::Max(1,[int][Math]::Ceiling(($end-$start)/$across))
      $small = $width -lt 41 -or $height -lt 10
      if ($small) { Write-PanelLine 0 '窗口过小 · 需要 42×10 · q 退出' }
      else {
        $y = 0
        if ($roomy) {
          $edge = $rule.Substring(2)
          Write-PanelLine 0 "┌$edge┐" $border
          Write-PanelLine 3 "└$edge┘" $border
          foreach ($name in @('VPN KIT', $KitVersion)) {
            $y++
            Write-PanelLine $y ('│' + ' '*$edge.Length + '│') $border
            $center = [int][Math]::Floor(($rule.Length-$name.Length)/2)
            Write-PanelCell $center $y $name.Length $name $(if ($y -eq 1) { 'White' } else { 'DarkGray' })
          }
          $y = 4
        }
        $power = if ($state.Running) { '● 运行中' } else { '○ 未运行' }
        $proxyValue = switch ($state.Proxy) { 'Yes' { '开' } 'No' { '关' } default { '?' } }
        $modeLabel = switch ($state.Mode) { 'rule' { '规则分流' } 'global' { '全局代理' } 'direct' { '全部直连' } default { '?' } }
        Write-PanelLine $y ''
        $step = [int][Math]::Floor(($rule.Length-14)/3)
        $configStart = [Math]::Min((2*$step), [Math]::Max([int][Math]::Floor($rule.Length/2), ($rule.Length-42)))
        if ($width -ge 70) {
          Write-PanelCell 0 $y 4 '状态' DarkGray
          Write-PanelCell 5 $y 8 $power $(if ($state.Running) { 'Green' } else { 'Yellow' })
          Write-PanelCell $step $y 8 '系统代理' DarkGray
          Write-PanelCell ($step+9) $y 2 $proxyValue
          Write-PanelCell (2*$step) $y 3 'TUN' DarkGray
          Write-PanelCell (2*$step+4) $y 2 $state.Tun
          Write-PanelCell (3*$step) $y 4 '模式' DarkGray
          Write-PanelCell (3*$step+5) $y 8 $modeLabel White
        } else { Write-PanelLine $y "$power  代理 $proxyValue  TUN $($state.Tun)  模式 $modeLabel" }
        $y++
        Write-PanelLine $y '节点' DarkGray
        Write-PanelCell 5 $y ($configStart-6) $state.Now White
        Write-PanelCell ($configStart) $y 4 '配置' DarkGray
        Write-PanelCell ($configStart+5) $y ($rule.Length-$configStart-5) (Split-Path $Conf -Leaf)
        $hits = @{}
        $y++
        if ($roomy) { Write-PanelLine $y $rule $border; $y++ }
        $httpLabel = if ($slot -ge 15) { 'h:h HTTP:7890' } else { 'h:h HTTP' }
        $socksLabel = if ($slot -ge 15) { 's:s SOCKS:7891' } else { 's:s SOCKS' }
        Write-PanelButtons $y @($httpLabel,$socksLabel,'e:e 环境变量','p:p 配置路径','r:r 刷新')
        $toggle = if ($state.Running) { 'o:o 关闭' } else { 'o:o 开启' }
        $y++
        Write-PanelButtons $y @($toggle,'m:m 模式','f:f 配置','l:l 日志','q:q 退出')
        $y++
        $tools = @()
        if ($page -ne '日志') { $tools += 'Enter:Enter 切换' }
        if ($page -eq '节点') { $tools += 't:t 测速' }
        Write-PanelButtons $y ($tools + @('/:/ 搜索','c:c 复制','Escape:Esc 返回'))
        $search = if ($editing) { "搜索 $filterText|" } else { $filterText }
        $y++
        if ($roomy) { Write-PanelLine $y $rule $border; $y++ }
        $range = if ($end) { "$($start+1)–$end/$($items.Count)" } else { '0/0' }
        $context = if ($search) { $search } else { $state.Group }
        Write-PanelLine $y "$page  $range   $context" DarkGray
        Write-PanelCell 0 $y 4 $page White
        if ($page -eq '节点' -and $width -ge 65 -and !$search) {
          Write-PanelCell ($rule.Length-23) $y 13 '● 当前连接   ' Green
          Write-PanelCell ($rule.Length-10) $y 10 '› 光标位置' Cyan
        }
        if ($roomy -and $page -eq '节点') {
          Write-PanelLine ($y+1) ''
          Write-PanelNode 0 ($y+1) $null
          if ($across -eq 2) {
            Write-PanelCell $span ($y+1) 3 ' │ ' $border
            Write-PanelNode ($span+3) ($y+1) $null
          }
        }
        for ($j=0; $j -lt $visibleRows*$across; $j++) {
          $rowY = $first + [int][Math]::Floor($j/$across)
          $left = ($j % $across)*($span+3)
          if (!$left) { Write-PanelLine $rowY '' }
          else { Write-PanelCell $span $rowY 3 ' │ ' $border }
          $k = $start + $j
          $line = ''; $tone = 'Gray'
          if ($k -lt $items.Count) {
            $row = $items[$k]
            if ($page -eq '节点') {
              Write-PanelNode $left $rowY $row ($k -eq $pos)
              continue
            }
            $prefix = if ($k -eq $pos) { '›' } else { ' ' }
            $active = switch ($page) {
              '节点' { $state.Now }
              '配置' { Split-Path $Conf -Leaf }
              '模式' { $state.Mode }
            }
            $mark = if ($row.Name -ceq $active) { '●' } else { ' ' }
            if ($k -eq $pos) { $tone = 'White' }
            $line = "$prefix$mark  $($row.Name)"
          } elseif (-not $items.Count -and $j -eq 0) { $line = ' 暂无结果' }
          Write-PanelCell $left $rowY $span $line $tone ($k -eq $pos)
        }
        $footer = $first+$visibleRows
        $arrows = if ($across -eq 2) { '↑↓←→' } else { '↑↓' }
        $hint = if ($editing) { 'Enter 完成搜索   Esc 清除' }
                elseif ($width -lt 48) { "$arrows 移动  Enter 确认  q 退出" }
                else { "$arrows 移动  Enter 确认  PgUp/PgDn 翻页  q 退出" }
        $inline = $width -ge 70 -and !$pending -and !$message -and !$offer
        if ($pending) { Write-PanelLine $footer ' 测速中… 仍可浏览，q 退出' Yellow }
        elseif ($message) { Write-PanelLine $footer " $message" $(if ($message -like '✓*') { 'Green' } else { 'Yellow' }) }
        else {
          $caption = if ($offer) { "[u] 更新到 $offer" } else { '[u] 检查更新' }
          $buttonY = $footer
          if ($inline) {
            Write-PanelLine $footer $rule $border
            $buttonY++
          }
          Write-PanelLine $buttonY $caption
          Write-PanelCell 0 $buttonY 3 '[u]' Cyan
          for ($i=0; $i -lt $caption.Length+4; $i++) { $hits["$i,$buttonY"] = 'u' }
        }
        if ($inline) { Write-PanelCell ([int][Math]::Floor($rule.Length/5)) ($footer+1) ($width-$slot) $hint DarkGray }
        else { Write-PanelLine ($footer+1) $hint DarkGray }
        for ($i=$footer+2; $i -lt $previousBottom -and $i -lt $height; $i++) { Write-PanelLine $i '' }
        $previousBottom = $footer+2
      }
      try {
        do {
          $key = ''
          if ($pending -and $pending.IsCompleted) {
            $done = $pending
            $pending = $null
            $client.Dispose()
            $delays = $done.GetAwaiter().GetResult() | ConvertFrom-Json
            $message = '测速完成 · 已按延迟排序，编号不变'
            if ($page -eq '节点' -and $items.Count) {
              $sorted = @(Get-PanelRows $names $filterText $delays)
              $pos = [array]::IndexOf([array]$sorted.Index, $items[$pos].Index)
            }
            $key = 'Resize'
          } elseif ($native) { $key = [VpnInput]::Read() }
          elseif ([Console]::KeyAvailable) {
            $eventKey = [Console]::ReadKey($true)
            $key = if ([int]$eventKey.KeyChar -ge 32) { [string]$eventKey.KeyChar } else { [string]$eventKey.Key }
          } else { Start-Sleep -Milliseconds 180 }
        } until ($key -or $width -ne [Console]::WindowWidth-1 -or $height -ne [Console]::WindowHeight)
        if ($key -eq 'Quit' -or ($key -eq 'q' -and (-not $editing -or $small))) { break }
        if ($small -or -not $key -or $key -eq 'Resize') { continue }
        if ($key -like 'Click,*') {
          $parts = $key.Split(',')
          $x = [int]$parts[1]; $y = [int]$parts[2]
          $editing = $false
          $key = ''
          if ($y -ge $first -and $y -lt $footer) {
            $column = [int][Math]::Floor($x/($span+3))
            $target = $start+($y-$first)*$across+$column
            if ($column -ge $across -or ($x % ($span+3)) -ge $span -or $target -ge $end) { continue }
            $pos = $target
            if ($parts[3] -eq '2') { $key = 'Enter' }
          } else { $key = $hits["$x,$y"] }
          if ($key -eq 'q') { break }
          if (-not $key) { continue }
        }
        if ($editing) {
          if ($key -eq 'Escape') { $editing = $false; $filterText = '' }
          elseif ($key -in @('Enter','UpArrow','DownArrow')) { $editing = $false }
          elseif ($key -eq 'Backspace' -and $filterText) { $filterText = $filterText.Substring(0,$filterText.Length-1) }
          elseif ($key.Length -eq 1) { $filterText += $key }
          $pos = 0
          continue
        }
        $message = ''
        $action = $null
        $expected = $offer
        $offer = $null
        switch ($key) {
          'u' {
            if ($pending) { continue }
            Write-PanelLine $footer '正在访问 GitHub…' Yellow
            if ($expected) { $message = [string](Update-Kit upgrade $expected 6>&1) }
            else {
              $latest = Get-KitRelease
              if (Compare-Version $latest.Tag $KitVersion) { $offer = $latest.Tag }
              else { $message = "✓ VPN Kit 已是最新 $KitVersion" }
            }
          }
          'DownArrow' { $pos += $across }
          'UpArrow' { $pos -= $across }
          'LeftArrow' { $pos -= $pos % $across }
          'RightArrow' { if ($across -eq 2) { $pos += 1-($pos % 2) } }
          'WheelDown' { $pos += 3*$across; $start += 3*$across }
          'WheelUp' { $pos -= 3*$across; $start -= 3*$across }
          'PageUp' { $pos -= $size }
          'PageDown' { $pos += $size }
          '/' { $editing = $true }
          { $_ -in @('m','f','l','Escape') } {
            if ($key -ne 'Escape' -or -not $filterText) {
              $page = @{m='模式'; f='配置'; l='日志'; Escape='节点'}[$key]
              $load = $true
            }
            $pos = 0; $filterText = ''
          }
          { $_ -in @('h','s','e','p') } {
            $kind = @{h='http';s='socks';e='env';p='config'}[$key]
            $message = [string](Copy-VpnValue $kind 6>&1)
          }
          'c' {
            if ($items.Count) {
              $chosen = $items[$pos].Name
              if ($page -eq '配置') { $chosen = Join-Path $ConfDir $chosen }
              Set-Clipboard -Value $chosen
              $message = '✓ 已复制所选内容'
            }
          }
          't' {
            if ($page -eq '节点' -and $state.Group -and -not $pending) {
              $enc = [uri]::EscapeDataString($state.Group)
              $url = [uri]::EscapeDataString("http://www.gstatic.com/generate_204")
              $client = New-Object System.Net.WebClient
              $client.Proxy = $null
              $client.Encoding = [Text.Encoding]::UTF8
              $pending = $client.DownloadStringTaskAsync([uri]"$Api/group/$enc/delay?timeout=5000&url=$url")
            }
          }
          'o' { $action = if ($state.Running) { 'off' } else { 'on' } }
          'r' { if ($page -eq '日志') { $load = $true } else { $action = 'refresh' } }
          'Enter' {
            if ($items.Count) {
              $chosen = $items[$pos]
              switch ($page) {
                '模式' { $action = @('mode',$chosen.Name) }
                '配置' {
                  if ($env:VPN_CONFIG) { throw '请先取消 VPN_CONFIG 环境变量' }
                  $action = @('use',(Join-Path $ConfDir $chosen.Name))
                }
                '节点' { $action = @('node','--name',$chosen.Name) }
              }
            }
          }
        }
        if ($action -and -not $pending) {
          if (@($action)[0] -ne 'refresh') {
            Write-PanelLine $footer ' 执行中…' Yellow
            $params = @($action)
            $output = & (Join-Path $PSScriptRoot 'vpn.ps1') @params 6>&1
            $message = [string]($output | Select-Object -Last 1)
          }
          if (-not $env:VPN_CONFIG -and (Test-Path $ActiveFile)) { $Conf = (Get-Content $ActiveFile -Raw -Encoding UTF8).Trim() }
          $state = Get-PanelState
          if (@($action)[0] -ne 'node') { $delays = $null }
          $filterText = ''; $page = '节点'; $load = $true
          $sorted = @(Get-PanelRows $state.Names '' $delays)
          $pos = 0
          if ($sorted.Count) { $pos = [Math]::Max(0,[array]::IndexOf([array]$sorted.Name,$state.Now)) }
        }
      } catch { $message = $_.Exception.Message }
    }
  } finally {
    if ($client) { $client.Dispose() }
    [Console]::ForegroundColor = $originalColor
    [Console]::CursorVisible = $visible
    [Console]::Clear()
    if ($native) { [VpnInput]::Stop() }
  }
}
