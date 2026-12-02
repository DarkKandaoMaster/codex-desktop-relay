# 给 Codex 桌面端发消息（Windows）：用 codex:// 深链接把消息预填进输入框，再模拟回车发出。
# 用法（powershell -NoProfile -ExecutionPolicy Bypass -File codex_send.ps1 ...）：
#   codex_send.ps1 send [-t 会话ID] "消息"   # 不带 -t 开新会话（落在桌面端当前选中的项目）；打印会话 ID
#   codex_send.ps1 wait 会话ID [超时秒]       # 等这一轮跑完，打印 Codex 最后一条回复（默认不超时）
#   codex_send.ps1 last                       # 打印最近更新的会话 ID 和标题
# 注意：发送时会把 Codex 窗口切到前台并按一次回车，这一两秒里别在键盘上打字。
$ErrorActionPreference = 'Stop'
try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding $false } catch {}

function Fail([string]$m, [int]$code = 1) { [Console]::Error.WriteLine($m); exit $code }

$CodexHome = if ($env:CODEX_HOME) { $env:CODEX_HOME } else { Join-Path $HOME '.codex' }
$SessDirs = @('sessions', 'archived_sessions') | ForEach-Object { Join-Path $CodexHome $_ } | Where-Object { Test-Path $_ }
if (-not $SessDirs) { Fail "找不到 $CodexHome\sessions，Codex 桌面端装了吗？" }
# Windows 版桌面端的进程叫 ChatGPT；可用 CODEX_APP 覆盖
$App = if ($env:CODEX_APP) { $env:CODEX_APP -replace '\.exe$', '' } else { 'ChatGPT' }

function Test-Id([string]$id) { if ($id -notmatch '^[0-9a-fA-F-]{36}$') { Fail "会话 ID 格式不对：$id" } }
function Get-Rollouts([string]$pattern = '*.jsonl') {
  foreach ($d in $SessDirs) { [IO.Directory]::EnumerateFiles($d, $pattern, [IO.SearchOption]::AllDirectories) }
}
function Find-Rollout([string]$id) { Get-Rollouts "*-$id.jsonl" | Select-Object -First 1 }
function Open-Shared([string]$path) {
  $fs = New-Object IO.FileStream($path, [IO.FileMode]::Open, [IO.FileAccess]::Read, ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
  New-Object IO.StreamReader($fs, (New-Object Text.UTF8Encoding $false))
}
# 读会话记录：已开始的轮数、这一轮是否结束、最后一轮的回复
function Get-Status([string]$path) {
  $started = 0; $last = $null
  try { $r = Open-Shared $path } catch { return @{ Started = 0; Done = $false; Msg = '' } }
  try {
    while ($null -ne ($line = $r.ReadLine())) {
      if (-not ($line.Contains('"task_') -or $line.Contains('"turn_aborted"'))) { continue }
      try { $p = ($line | ConvertFrom-Json).payload } catch { continue }
      if ($null -eq $p) { continue }
      $t = $p.type
      if ($t -eq 'task_started') { $started++; $last = $null }
      elseif ($t -eq 'task_complete' -or $t -eq 'turn_aborted') { $last = $p }
    }
  } finally { $r.Close() }
  if ($null -eq $last) { return @{ Started = $started; Done = $false; Msg = '' } }
  $msg = $last.last_agent_message
  if (-not $msg) { $msg = "(本轮结束：$($last.type))" }
  @{ Started = $started; Done = $true; Msg = $msg }
}
function First-Line([string]$path) {
  try { $r = Open-Shared $path; try { $r.ReadLine() } finally { $r.Close() } } catch { $null }
}

$Win32 = @'
using System;
using System.Text;
using System.Threading;
using System.Runtime.InteropServices;
public static class CodexWin {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc f, IntPtr l);
  [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern bool IsIconic(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassName(IntPtr h, StringBuilder s, int n);
  [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
  [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
  [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool attach);
  [DllImport("kernel32.dll")] static extern uint GetCurrentThreadId();
  [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
  [DllImport("user32.dll")] static extern void mouse_event(uint flags, int dx, int dy, uint data, UIntPtr extra);

  // 进程的主窗口：无 owner、Chrome_WidgetWin_1、有标题；优先可见的
  public static IntPtr FindMain(uint[] pids) {
    IntPtr best = IntPtr.Zero; bool bestVis = false;
    EnumWindows(delegate (IntPtr h, IntPtr l) {
      uint pid; GetWindowThreadProcessId(h, out pid);
      if (Array.IndexOf(pids, pid) < 0 || GetWindow(h, 4) != IntPtr.Zero || GetWindowTextLength(h) == 0) return true;
      StringBuilder c = new StringBuilder(64); GetClassName(h, c, 64);
      if (c.ToString() != "Chrome_WidgetWin_1") return true;
      bool vis = IsWindowVisible(h);
      if (best == IntPtr.Zero || (vis && !bestVis)) { best = h; bestVis = vis; }
      return true;
    }, IntPtr.Zero);
    return best;
  }
  public static bool IsVisible(IntPtr h) { return IsWindowVisible(h) && !IsIconic(h); }

  static bool Ok(IntPtr h) { Thread.Sleep(150); return GetForegroundWindow() == h; }
  // 依次尝试几种绕过前台锁的办法，返回成功的那种；都不行返回 null
  public static string Activate(IntPtr h) {
    if (IsIconic(h)) ShowWindow(h, 9);            // SW_RESTORE
    else if (!IsWindowVisible(h)) ShowWindow(h, 5); // SW_SHOW
    if (GetForegroundWindow() == h) return "already";
    SetForegroundWindow(h);
    if (Ok(h)) return "SetForegroundWindow";
    // 挂到当前前台线程的输入队列上再切
    uint dummy; uint fgThread = GetWindowThreadProcessId(GetForegroundWindow(), out dummy);
    uint me = GetCurrentThreadId();
    bool att = fgThread != 0 && fgThread != me && AttachThreadInput(me, fgThread, true);
    BringWindowToTop(h); SetForegroundWindow(h);
    if (att) AttachThreadInput(me, fgThread, false);
    if (Ok(h)) return "AttachThreadInput";
    // 本进程先产生一次输入（原地不动的鼠标移动），满足"最后输入来自本进程"
    mouse_event(0x0001, 0, 0, 0, UIntPtr.Zero);
    SetForegroundWindow(h);
    if (Ok(h)) return "mouse_event+SetForegroundWindow";
    // 经典 Alt 键法
    keybd_event(0x12, 0, 0, UIntPtr.Zero); keybd_event(0x12, 0, 2, UIntPtr.Zero);
    SetForegroundWindow(h);
    if (Ok(h)) return "Alt+SetForegroundWindow";
    // 最小化再还原
    ShowWindow(h, 6); ShowWindow(h, 9); SetForegroundWindow(h);
    if (Ok(h)) return "Minimize+Restore";
    return null;
  }
  // 先最小化再切回来，让窗口重新走一遍激活（输入框重新拿到焦点）
  public static string Reactivate(IntPtr h) {
    ShowWindow(h, 6); Thread.Sleep(300);
    return Activate(h);
  }
  public static void PressEnter() {
    keybd_event(0x0D, 0x1C, 0, UIntPtr.Zero);
    Thread.Sleep(30);
    keybd_event(0x0D, 0x1C, 2, UIntPtr.Zero);
  }
}
'@

function Get-AppPids { @(Get-Process -Name $App -ErrorAction SilentlyContinue | ForEach-Object { [uint32]$_.Id }) }
function Get-ForegroundProcessName {
  $h = [CodexWin]::GetForegroundWindow(); $fpid = [uint32]0
  [void][CodexWin]::GetWindowThreadProcessId($h, [ref]$fpid)
  try { (Get-Process -Id $fpid).ProcessName } catch { '' }
}
function Encode-Uri([string]$s) {
  # EscapeDataString 在 .NET Framework 上有长度上限，分段编码（不切开代理对）
  $sb = New-Object Text.StringBuilder; $i = 0
  while ($i -lt $s.Length) {
    $n = [Math]::Min(4000, $s.Length - $i)
    if ($i + $n -lt $s.Length -and [char]::IsHighSurrogate($s[$i + $n - 1])) { $n-- }
    [void]$sb.Append([Uri]::EscapeDataString($s.Substring($i, $n))); $i += $n
  }
  $sb.ToString()
}

$cmd = if ($args.Count -ge 1) { [string]$args[0] } else { '' }
$rest = @(if ($args.Count -gt 1) { $args[1..($args.Count - 1)] })

switch ($cmd) {
  'send' {
    $tid = ''
    if ($rest.Count -ge 1 -and $rest[0] -eq '-t') {
      if ($rest.Count -lt 2) { Fail '缺会话ID' }
      $tid = [string]$rest[1]; Test-Id $tid
      $rest = @(if ($rest.Count -gt 2) { $rest[2..($rest.Count - 1)] })
    }
    if ($rest.Count -lt 1 -or [string]::IsNullOrEmpty([string]$rest[0])) { Fail '缺消息' }
    $msg = [string]$rest[0]
    if ($tid) {
      $f = Find-Rollout $tid; if (-not $f) { Fail "找不到会话 $tid" }
      $n0 = (Get-Status $f).Started
    } else {
      $before = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
      foreach ($p in Get-Rollouts) { [void]$before.Add($p) }
    }
    $url = "codex://threads/$(if ($tid) { $tid } else { 'new' })?prompt=$(Encode-Uri $msg)"
    if ($url.Length -gt 32000) { Fail "消息太长（编码后 $($url.Length) 字符，上限约 32000），把内容写进文件，消息里只说读哪个文件" }
    Add-Type -TypeDefinition $Win32
    Start-Process $url
    Start-Sleep -Seconds 2
    # 等主窗口出现（桌面端没开或缩在托盘时，深链接会把它拉起来）
    $h = [IntPtr]::Zero
    for ($i = 0; $i -lt 30; $i++) {
      $pids = Get-AppPids
      if ($pids.Count) { $h = [CodexWin]::FindMain([uint32[]]$pids) }
      if ($h -ne [IntPtr]::Zero -and [CodexWin]::IsVisible($h)) { break }
      Start-Sleep -Milliseconds 500
    }
    if ($h -eq [IntPtr]::Zero) { Fail "找不到 $App 的主窗口，Codex 桌面端开着吗？（进程名不对可设 CODEX_APP）" }
    # 切到前台、确认前台真是 Codex 后才按回车；不是就退出，绝不往别的窗口按
    function Press-EnterInCodex([bool]$again) {
      $how = if ($again) { [CodexWin]::Reactivate($h) } else { [CodexWin]::Activate($h) }
      Start-Sleep -Milliseconds 300
      $fg = Get-ForegroundProcessName
      if ($env:CODEX_SEND_DEBUG) { [Console]::Error.WriteLine("前台切换：$how；前台进程：$fg") }
      if (-not $how -or $fg -ne $App) { Fail "没能把 Codex 窗口切到前台（当前前台是 $fg），没有按回车；消息还预填在 Codex 输入框里" }
      [CodexWin]::PressEnter()
    }
    # 确认发出去了：新会话出现，或指定会话开始了新的一轮
    function Get-Sent {
      if ($tid) { if ((Get-Status $f).Started -gt $n0) { return $tid }; return $null }
      foreach ($p in Get-Rollouts) {
        if ($before.Contains($p)) { continue }
        $first = First-Line $p
        if (-not $first -or $first.Contains('"source":"exec"')) { continue }  # 跳过 codex exec 同时建的会话
        if ([IO.Path]::GetFileNameWithoutExtension($p) -match '([0-9a-fA-F-]{36})$') { return $Matches[1] }
      }
      $null
    }
    Press-EnterInCodex $false
    for ($i = 1; $i -le 30; $i++) {
      Start-Sleep -Seconds 1
      $got = Get-Sent
      if ($got) { Write-Output $got; exit 0 }
      # 窗口本来就在前台时，回车有时落空（输入框没拿到焦点）；最小化再切回来补按一次
      if ($i -eq 5 -or $i -eq 12) { Press-EnterInCodex $true }
    }
    Fail '30 秒内没看到消息发出，去 Codex 窗口看一眼（可能停在输入框里没发）'
  }
  'wait' {
    if ($rest.Count -lt 1) { Fail '缺会话ID' }
    $tid = [string]$rest[0]; Test-Id $tid
    $limit = if ($rest.Count -ge 2) { [int]$rest[1] } else { 0 }
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $f = Find-Rollout $tid; if (-not $f) { Fail "找不到会话 $tid" }
    while ($true) {
      $st = Get-Status $f
      if ($st.Done) { Write-Output $st.Msg; exit 0 }
      if ($limit -gt 0 -and $sw.Elapsed.TotalSeconds -gt $limit) { Fail '超时，还在跑' 2 }
      Start-Sleep -Seconds 10
    }
  }
  'last' {
    $f = Get-Rollouts | Sort-Object { [IO.File]::GetLastWriteTimeUtc($_) } -Descending | Select-Object -First 1
    if (-not $f) { Fail '还没有任何会话' }
    if ([IO.Path]::GetFileNameWithoutExtension($f) -notmatch '([0-9a-fA-F-]{36})$') { Fail "看不懂会话文件名：$f" }
    $id = $Matches[1]; $title = ''
    $idx = Join-Path $CodexHome 'session_index.jsonl'
    if (Test-Path $idx) {
      $r = Open-Shared $idx
      try {
        while ($null -ne ($line = $r.ReadLine())) {
          if ($line.Contains($id)) { try { $title = [string]($line | ConvertFrom-Json).thread_name } catch {} }
        }
      } finally { $r.Close() }
    }
    $title = $title -replace "`r?`n", ' '
    if ($title.Length -gt 60) { $title = $title.Substring(0, 60) }
    Write-Output "$id  $title"
  }
  default {
    Get-Content -LiteralPath $PSCommandPath -Encoding UTF8 -TotalCount 6
    exit 1
  }
}
