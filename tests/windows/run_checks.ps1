# Real server/client PROCESSES on Windows (the bash tests in tests/*.sh cannot run here).
# Usage (Windows PowerShell 5.1):
#   powershell -NoProfile -ExecutionPolicy Bypass -File tests\windows\run_checks.ps1 `
#       -Godot "C:\path\Godot_v4.8-stable_win64.exe" -Root "C:\path\to\project" [-PortBase 28000]
# Prints "  PASS ..." / "  FAIL ..." lines; exit code 1 if anything failed.
# It uses its own APPDATA/LOCALAPPDATA in a new temporary folder (whose name has a space and
# a non-ASCII letter on purpose), so real saves are never opened. It stops only processes it
# started (or servers its own clients started) and deletes only its own folder.
# Headless: window, keyboard and mouse are NOT covered. Keep this file UTF-8 WITH BOM.
param(
    [Parameter(Mandatory = $true)][string]$Godot,
    [Parameter(Mandatory = $true)][string]$Root,
    [int]$PortBase = 28000,
    [string]$TempRoot = [IO.Path]::GetTempPath(),
    [switch]$KeepFiles
)
Set-StrictMode -Version 2
$ErrorActionPreference = 'Stop'
$script:passed = 0; $script:failed = 0; $script:n = 0
$script:port = $PortBase
$script:mine = New-Object System.Collections.ArrayList   # Process objects with an open handle
$Root = (Resolve-Path -LiteralPath $Root).ProviderPath.TrimEnd('\')
$Godot = (Resolve-Path -LiteralPath $Godot).ProviderPath
$Tmp = Join-Path $TempRoot ("aftermath check İ " + [Guid]::NewGuid().ToString('N').Substring(0, 8))
$old = @{ APPDATA = $env:APPDATA; LOCALAPPDATA = $env:LOCALAPPDATA; MODE = $env:AFTERMATH_STOP_MODE; CTL = $env:AFTERMATH_STOPCTL }

function Check([string]$what, [bool]$ok, [string]$detail = '') {
    if ($ok) { $script:passed++; Write-Output "  PASS $what" }
    else { $script:failed++; Write-Output "  FAIL $what :: $detail" }
}
function Quote([string]$s) { if ($s -match '[\s;]') { '"' + $s + '"' } else { $s } }

# ---- processes
function Start-Godot([string[]]$list) {
    $script:n++
    $log = Join-Path $Tmp ("log{0:d2}.txt" -f $script:n)
    $line = (@('--headless', '--path', $Root) + $list | ForEach-Object { Quote $_ }) -join ' '
    $p = Start-Process -FilePath $Godot -ArgumentList $line -PassThru -WindowStyle Hidden -RedirectStandardOutput $log -RedirectStandardError "$log.err"
    $null = $p.Handle                       # keeps the exit code readable and the PID ours
    [void]$script:mine.Add($p)
    return New-Object PSObject -Property @{ P = $p; Log = $log }
}
function Read-Log($r) {
    $fs = New-Object IO.FileStream($r.Log, [IO.FileMode]::Open, [IO.FileAccess]::Read, [IO.FileShare]::ReadWrite)
    $sr = New-Object IO.StreamReader($fs, [Text.Encoding]::UTF8)
    try { return $sr.ReadToEnd() } finally { $sr.Close() }
}
function Get-Tail($r) { $t = (Read-Log $r) -split "`r?`n" | Where-Object { $_ }; return (@($t) | Select-Object -Last 4) -join ' / ' }
function Wait-Log($r, [string]$pattern, [int]$sec = 30) {
    $end = (Get-Date).AddSeconds($sec)
    while ((Get-Date) -lt $end) {
        if ((Read-Log $r) -match $pattern) { return $true }
        if ($r.P.HasExited) { Start-Sleep -Milliseconds 100; return ((Read-Log $r) -match $pattern) }
        Start-Sleep -Milliseconds 50
    }
    return $false
}
# exit code, or 'TIMEOUT' (then it is stopped)
function Wait-End($p, [int]$sec) {
    if (-not $p.WaitForExit($sec * 1000)) { $p.Kill(); [void]$p.WaitForExit(5000); return 'TIMEOUT' }
    $p.WaitForExit(); return $p.ExitCode
}
function Stop-Hard($p) { if (-not $p.HasExited) { $p.Kill() }; [void]$p.WaitForExit(5000) }
# The server a client of ours started: only accepted if its command line names OUR folder.
function Get-ChildServer($r) {
    $m = [regex]::Matches((Read-Log $r), 'started server pid (\d+)')
    if ($m.Count -eq 0) { return $null }
    $id = [int]$m[$m.Count - 1].Groups[1].Value
    try { $p = [Diagnostics.Process]::GetProcessById($id); $null = $p.Handle } catch { return $null }
    $ci = Get-CimInstance Win32_Process -Filter "ProcessId=$id"
    if ($null -eq $ci -or -not $ci.CommandLine -or $ci.CommandLine.Replace('\', '/').IndexOf($Tmp.Replace('\', '/'), [StringComparison]::OrdinalIgnoreCase) -lt 0) { return $null }
    [void]$script:mine.Add($p)
    return $p
}
function Next-Port { $script:port += 20; return $script:port }

# ---- game commands
function New-Profile([string]$name) {        # a fresh Windows profile folder = a fresh DEV world
    $d = Join-Path $Tmp $name
    New-Item -ItemType Directory -Path "$d\Roaming", "$d\Local" | Out-Null
    $env:APPDATA = "$d\Roaming"; $env:LOCALAPPDATA = "$d\Local"
    return "$d\Roaming\Godot\app_userdata\AFTERMATH\saves\g3_net_dev"
}
function Start-Server([string]$world, [int]$port, [string[]]$more = @()) {
    return Start-Godot (@('res://scenes/main.tscn', '--', '--server', '--world', $world.Replace('\', '/'), '--port', "$port") + $more)
}
function Start-Play([int]$port, [string]$drive, [string[]]$more = @()) {
    return Start-Godot (@('res://scenes/main.tscn', '--', '--client', '--play-local', '--port-base', "$port", '--test-drive', $drive) + $more)
}
function Start-Scene([int]$port, [string]$drive) {   # what the owner starts with F6
    return Start-Godot @('res://scenes/play_local.tscn', '--', '--port-base', "$port", '--test-drive', $drive)
}
# "[drive] <label> ... axe=1 wood=2 ..." -> "axe=1 wood=2"
function Get-Told($r, [string]$label) {
    if ((Read-Log $r) -match "\[drive\] $label [^\r\n]*?(axe=\d+ wood=\d+)") { return $Matches[1] }
    return "nothing told ($label)"
}

# ---- disk (read only). The pack may be in any player_*.json; two non-empty packs in one of
# these single-player worlds would be a duplicate, so quantities are summed over all files.
function Get-Json([string]$path) { return [IO.File]::ReadAllText($path, [Text.Encoding]::UTF8) | ConvertFrom-Json }
function Get-Disk([string]$world) {
    $files = @(Get-ChildItem -LiteralPath $world -File -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^player_.+\.json$' })
    if ($files.Count -eq 0) { return 'no player file' }
    $sum = @{ axe_basic = 0; wood = 0 }
    foreach ($f in $files) { foreach ($s in @((Get-Json $f.FullName).inventory)) { if ($s -and $sum.ContainsKey($s.item_id)) { $sum[$s.item_id] += [int]$s.quantity } } }
    return "axe=$($sum.axe_basic) wood=$($sum.wood)"
}
function Get-OakLeft([string]$world) {
    $res = (Get-Json (Join-Path $world 'world.json')).resources
    if ($res.PSObject.Properties['oak_1']) { return [int]$res.oak_1.remaining }
    return 4
}
function Get-Print([string]$world) {         # names + hashes of everything in the world folder but the heartbeat
    return (Get-ChildItem -LiteralPath $world -Recurse -File | Where-Object { $_.Name -notlike 'owner.json*' } | Sort-Object FullName |
        ForEach-Object { $_.Name + ':' + (Get-FileHash -LiteralPath $_.FullName).Hash }) -join '|'
}
function Test-Locked([string]$world) { return (Test-Path -LiteralPath (Join-Path $world 'world.lock')) }
function Get-Leftovers([string]$world) {
    return (@(Get-ChildItem -LiteralPath $world | Where-Object { $_.Name -match '^(journal\.json|world\.commit$|world\.lock\.takeover$)|\.tmp$' }) | ForEach-Object { $_.Name }) -join ','
}

$AXE = 'face:rack;hold:0,-1,1.6;wait:0.3;use;print:rack'
$OAK = 'face:oak;hold:0,-1,2.6;wait:0.3;use;print:oak'

try {
    New-Item -ItemType Directory -Path $Tmp | Out-Null
    $env:AFTERMATH_STOP_MODE = $null; $env:AFTERMATH_STOPCTL = $null
    [void](New-Profile 'import')
    if (-not (Test-Path -LiteralPath "$Root\.godot\global_script_class_cache.cfg")) {
        $r = Start-Godot @('--import'); [void](Wait-End $r.P 120)
    }

    Write-Output '1. a server on its own'
    [void](New-Profile 'p1'); $w = Join-Path $Tmp 'w1'; $port = Next-Port
    $r = Start-Server $w $port
    $c = Wait-End $r.P 30
    Check 'no stop helper and no own end: the server refuses to start (exit 6), world untouched' ($c -eq 6 -and -not (Test-Path -LiteralPath $w)) "exit $c $(Get-Tail $r)"
    $a = Start-Server $w $port @('--idle-stop-seconds', '12')
    $ready = Wait-Log $a '\[server\] ready'
    Check 'server ready; it says stop control is unavailable; world locked' ($ready -and (Read-Log $a) -match 'stop control UNAVAILABLE' -and (Test-Locked $w)) (Get-Tail $a)
    $before = Get-Print $w
    $b = Start-Server $w (Next-Port) @('--idle-stop-seconds', '5')
    $c = Wait-End $b.P 30
    Check 'second server on the same world: refused (exit 2), files unchanged, first still runs' ($c -eq 2 -and $before -eq (Get-Print $w) -and -not $a.P.HasExited) "exit $c $(Get-Tail $b)"
    New-Item -ItemType Directory -Path "$w.stop" | Out-Null
    $said = Wait-Log $a 'stop request refused: NativeUnavailable' 6
    Check 'a stop entry is refused safely: reported, left in place, server keeps running' ($said -and (Test-Path -LiteralPath "$w.stop") -and -not $a.P.HasExited) (Get-Tail $a)
    $c = Wait-End $a.P 30
    Check 'idle stop still works: exit 0, lock released, stop entry not consumed' ($c -eq 0 -and (Read-Log $a) -match 'stopped, lock released' -and -not (Test-Locked $w) -and (Test-Path -LiteralPath "$w.stop")) "exit $c $(Get-Tail $a)"
    $r = Start-Server $w (Next-Port) @('--idle-stop-seconds', '3'); $c = Wait-End $r.P 30
    Check 'an old stop entry blocks the next start (exit 6) and is left for a person' ($c -eq 6 -and (Test-Path -LiteralPath "$w.stop")) "exit $c $(Get-Tail $r)"
    Remove-Item -LiteralPath "$w.stop"

    Write-Output '2. several servers started at the same moment'
    [void](New-Profile 'p2'); $w = Join-Path $Tmp 'w2'
    foreach ($round in 'new world', 'dead lock') {
        $rs = @(1..3 | ForEach-Object { Start-Server $w (Next-Port) @('--idle-stop-seconds', '20') })
        $end = (Get-Date).AddSeconds(30)
        while ((Get-Date) -lt $end -and @($rs | Where-Object { -not $_.P.HasExited -and (Read-Log $_) -notmatch '\[server\] ready' }).Count) { Start-Sleep -Milliseconds 100 }
        $won = @($rs | Where-Object { (Read-Log $_) -match '\[server\] ready' })
        $lost = @($rs | Where-Object { $_.P.HasExited -and $_.P.ExitCode -eq 2 })
        Check "3 servers at once ($round): exactly one opens the world, two refused (exit 2)" ($won.Count -eq 1 -and $lost.Count -eq 2) "ready=$($won.Count) refused=$($lost.Count) $(($rs | ForEach-Object { Get-Tail $_ }) -join ' || ')"
        foreach ($r in $rs) { Stop-Hard $r.P }      # hard kill: leaves the dead lock for round two
    }

    Write-Output '3. play, leave, reopen at once (F6 scene, default idle stop, same port)'
    $w = New-Profile 'p3'; $port = Next-Port
    $r = Start-Scene $port "print:start;$AXE;$OAK;wait:0.3;close"
    $joined = Wait-Log $r '\[client\] welcomed as'; $srv = Get-ChildServer $r
    Check 'client starts its own server and joins with an empty pack' ($joined -and $null -ne $srv -and (Wait-Log $r '\[drive\] start ') -and (Get-Told $r 'start') -eq 'axe=0 wood=0') (Get-Tail $r)
    $c = Wait-End $r.P 60; $told = Get-Told $r 'oak'
    Check 'took the axe from the rack' ((Read-Log $r) -match '\[drive\] rack [^\r\n]*axe=1 [^\r\n]*last=take_tool:ok') (Get-Tail $r)
    Check 'chopped the oak' ($told -eq 'axe=1 wood=2' -and (Read-Log $r) -match '\[drive\] oak [^\r\n]*last=harvest:ok') $told
    Check 'on disk = what the client was told; oak has 3 left' ((Get-Disk $w) -eq $told -and (Get-OakLeft $w) -eq 3) "told [$told] disk [$(Get-Disk $w)] oak $(Get-OakLeft $w)"
    Check 'leaving: stop refused and reported, exit 12, no stop entry, server not killed' ($c -eq 12 -and (Read-Log $r) -match 'stop refused: the native stop helper' -and -not (Test-Path -LiteralPath "$w.stop") -and $null -ne $srv -and -not $srv.HasExited) "exit $c $(Get-Tail $r)"
    $r2 = Start-Scene $port 'print:start;close'
    $c = Wait-End $r2.P 90; $log = Read-Log $r2
    Check 'reopened at once: waited for the old server, then started with the saved pack' ($log -match 'world is still in use' -and (Get-Told $r2 'start') -eq $told -and $c -eq 12) "exit $c told [$(Get-Told $r2 'start')] $(Get-Tail $r2)"
    $srv2 = Get-ChildServer $r2
    $c1 = if ($srv) { Wait-End $srv 5 } else { 'none' }; $c2 = if ($srv2) { Wait-End $srv2 40 } else { 'none' }
    Check 'both servers stopped themselves when idle (exit 0), lock released, nothing left behind' ("$c1 $c2" -eq '0 0' -and -not (Test-Locked $w) -and (Get-Leftovers $w) -eq '') "exits $c1 $c2 locked=$(Test-Locked $w) left=$(Get-Leftovers $w)"
    Check 'pack on disk unchanged after both' ((Get-Disk $w) -eq $told) (Get-Disk $w)

    Write-Output '4. the client is killed'
    $w = New-Profile 'p4'
    $r = Start-Play (Next-Port) "$AXE;$OAK;wait:60" @('--idle-stop-seconds', '4')
    [void](Wait-Log $r '\[drive\] oak '); $told = Get-Told $r 'oak'; $srv = Get-ChildServer $r
    Stop-Hard $r.P
    $alive = $null -ne $srv -and -not $srv.HasExited
    $sw = [Diagnostics.Stopwatch]::StartNew(); $c = if ($srv) { Wait-End $srv 60 } else { 'none' }
    Check 'client killed: its server lives on, notices, stops itself (exit 0), lock released' ($alive -and $c -eq 0 -and -not (Test-Locked $w)) "alive=$alive exit $c after $([int]$sw.Elapsed.TotalSeconds) s"
    Check 'nothing lost: disk = last thing the client was told' ($told -eq 'axe=1 wood=2' -and (Get-Disk $w) -eq $told) "told [$told] disk [$(Get-Disk $w)]"

    Write-Output '5. the server is killed hard, then restarted'
    $w = New-Profile 'p5'
    $r = Start-Play (Next-Port) "$AXE;$OAK;wait:60" @('--idle-stop-seconds', '4')
    [void](Wait-Log $r '\[drive\] oak '); $told = Get-Told $r 'oak'; $srv = Get-ChildServer $r
    if ($srv) { Stop-Hard $srv }
    $c = Wait-End $r.P 30
    Check 'server killed: client reports it and exits 9, no restart, no fallback' ($c -eq 9 -and (Read-Log $r) -match 'no local fallback' -and [regex]::Matches((Read-Log $r), 'started server pid').Count -eq 1) "exit $c $(Get-Tail $r)"
    Check 'after the kill: dead lock still there, disk = last thing the client was told' ((Test-Locked $w) -and $told -eq 'axe=1 wood=2' -and (Get-Disk $w) -eq $told) "locked=$(Test-Locked $w) told [$told] disk [$(Get-Disk $w)]"
    $r = Start-Play (Next-Port) "print:start;$AXE;$OAK;wait:0.3;close" @('--idle-stop-seconds', '4')
    $joined = Wait-Log $r '\[drive\] start '; $srv = Get-ChildServer $r; $c = Wait-End $r.P 60
    $aside = @(Get-ChildItem -LiteralPath $w -Directory | Where-Object { $_.Name -like 'world.lock.dead-*' }).Count
    Check 'restart: takes over the dead lock and starts with the same pack' ($joined -and $aside -eq 1 -and (Get-Told $r 'start') -eq $told) "aside=$aside told [$(Get-Told $r 'start')] $(Get-Tail $r)"
    Check 'no second axe (AlreadyClaimed); one more chop counts once' ((Read-Log $r) -match '\[drive\] rack [^\r\n]*axe=1 [^\r\n]*AlreadyClaimed' -and (Get-Told $r 'oak') -eq 'axe=1 wood=4') "$(Get-Told $r 'oak') $(Get-Tail $r)"
    $c = if ($srv) { Wait-End $srv 30 } else { 'none' }
    Check 'then stopped by itself (exit 0); disk: 1 axe, 4 wood, oak 2 left (nothing lost or doubled)' ($c -eq 0 -and -not (Test-Locked $w) -and (Get-Disk $w) -eq 'axe=1 wood=4' -and (Get-OakLeft $w) -eq 2 -and (Get-Leftovers $w) -eq '') "exit $c disk [$(Get-Disk $w)] oak $(Get-OakLeft $w) left=$(Get-Leftovers $w)"

    Write-Output '6. the client stop request without the helper'
    $w = New-Profile 'p6'
    $r = Start-Godot @('res://scenes/main.tscn', '--', '--client', '--request-stop-only'); $c = Wait-End $r.P 30
    Check 'stop request refused (NativeUnavailable), nothing created' ($c -eq 0 -and (Read-Log $r) -match 'created=false reason=NativeUnavailable' -and -not (Test-Path -LiteralPath "$w.stop")) "exit $c $(Get-Tail $r)"

    Write-Output '7. the server is killed at the moment a save begins (world.commit appears)'
    $w = New-Profile 'p7'
    $r = Start-Play (Next-Port) "$AXE;$OAK;wait:0.3;close" @('--idle-stop-seconds', '4')
    [void](Wait-Log $r '\[drive\] oak '); $told = Get-Told $r 'oak'; $srv = Get-ChildServer $r; [void](Wait-End $r.P 60)
    if ($srv) { [void](Wait-End $srv 40) }
    $commit = Join-Path $w 'world.commit'; $by = Join-Path $commit 'by.json'; $kills = 0; $unsigned = $false
    for ($i = 0; $i -lt 12 -and -not $unsigned; $i++) {     # until a kill hits before the folder is signed
        $port = Next-Port
        $a = Start-Server $w $port @('--idle-stop-seconds', '20')
        if (-not (Wait-Log $a '\[server\] ready')) { break }
        while ([IO.Directory]::Exists($commit)) { Start-Sleep -Milliseconds 10 }
        $r = Start-Godot @('res://scenes/main.tscn', '--', '--client', '--port', "$port", '--quit-after-welcome')   # joining saves
        $end = [DateTime]::UtcNow.AddSeconds(15)
        while ([DateTime]::UtcNow -lt $end) { if ([IO.Directory]::Exists($commit)) { $a.P.Kill(); break } }
        Stop-Hard $a.P; [void](Wait-End $r.P 20)
        if ([IO.Directory]::Exists($commit)) {
            $kills++
            $unsigned = -not [IO.File]::Exists($by) -or (New-Object IO.FileInfo $by).Length -eq 0
        }
    }
    $r = Start-Play (Next-Port) 'print:start;close' @('--idle-stop-seconds', '4')
    $joined = Wait-Log $r '\[drive\] start ' 60; $srv = Get-ChildServer $r; [void](Wait-End $r.P 60)
    $c = if ($srv) { Wait-End $srv 40 } else { 'none' }
    Check 'killed before the save folder was signed: the next start opens the world and joins with the same pack' ($unsigned -and $joined -and $told -eq 'axe=1 wood=2' -and (Get-Told $r 'start') -eq $told -and (Get-Disk $w) -eq $told -and (Get-OakLeft $w) -eq 3) "rounds=$i kills=$kills unsigned=$unsigned joined=$joined told [$told] disk [$(Get-Disk $w)] $(Get-Tail $r)"
    Check 'and that server ends cleanly (exit 0), lock released, nothing left behind' ($c -eq 0 -and -not (Test-Locked $w) -and (Get-Leftovers $w) -eq '') "exit $c left=$(Get-Leftovers $w)"

    Write-Output '8. a damaged player file'
    $files = @(Get-ChildItem -LiteralPath $w -File | Where-Object { $_.Name -match '^player_k.+\.json(\.bak)?$' })
    foreach ($f in $files) { [IO.File]::WriteAllText($f.FullName, '{ damaged') }
    $r = Start-Play (Next-Port) 'print:start' @('--idle-stop-seconds', '4')
    $sw = [Diagnostics.Stopwatch]::StartNew(); $c = Wait-End $r.P 60; $srv = Get-ChildServer $r; if ($srv) { [void](Wait-End $srv 40) }
    $kept = @($files | Where-Object { [IO.File]::ReadAllText($_.FullName) -eq '{ damaged' }).Count
    Check 'the client is told the true reason and ends (exit 9) without waiting for the time limit; files untouched' ($files.Count -ge 2 -and $c -eq 9 -and $sw.Elapsed.TotalSeconds -lt 25 -and (Read-Log $r) -match 'cannot play: your saved player file' -and (Read-Log $r) -notmatch 'not ready after' -and $kept -eq $files.Count) "exit $c after $([int]$sw.Elapsed.TotalSeconds) s kept=$kept/$($files.Count) $(Get-Tail $r)"
}
catch {
    $script:failed++
    Write-Output "  FAIL the script itself stopped: $_ (line $($_.InvocationInfo.ScriptLineNumber))"
}
finally {
    foreach ($p in $script:mine) { try { if (-not $p.HasExited) { $p.Kill(); [void]$p.WaitForExit(5000) } } catch { } }
    $env:APPDATA = $old.APPDATA; $env:LOCALAPPDATA = $old.LOCALAPPDATA; $env:AFTERMATH_STOP_MODE = $old.MODE; $env:AFTERMATH_STOPCTL = $old.CTL
    if ($KeepFiles) { Write-Output "files kept in $Tmp" }
    else {
        for ($i = 0; $i -lt 10 -and (Test-Path -LiteralPath $Tmp); $i++) {
            try { Remove-Item -LiteralPath $Tmp -Recurse -Force -Confirm:$false } catch { Start-Sleep -Milliseconds 500 }
        }
        if (Test-Path -LiteralPath $Tmp) { Write-Output "note: could not delete $Tmp" }
    }
}
if ($script:failed -eq 0) { Write-Output "WINDOWS CHECKS: PASS ($($script:passed) passed)"; exit 0 }
Write-Output "WINDOWS CHECKS: FAIL ($($script:passed) passed, $($script:failed) failed)"
exit 1
