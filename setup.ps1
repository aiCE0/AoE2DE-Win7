# AoE2Setup - kit v2.1 main installer (PowerShell 2.0 compatible).
# State machine with RunOnce auto-continue across reboots. See README.md.
param(
    [switch]$PatchOnly,
    [string]$Stage = '',
    [switch]$Resume,
    [switch]$Reset,
    [switch]$DryRun,
    [string]$Wddm2 = 'nov19',
    [switch]$SeparateLib,
    [switch]$SelfTest,
    [switch]$FromRunOnce,
    [switch]$FromCmd,
    [switch]$NoElevate,
    [switch]$Elevated,
    [switch]$Yes
)

$ErrorActionPreference = 'Continue'
$script:ThisFile = $MyInvocation.MyCommand.Path
if (-not $script:ThisFile) { $script:ThisFile = 'C:\AoE2Setup\kit\setup.ps1' }
$script:KitHome = Split-Path -Parent $script:ThisFile
$script:SetupDir = 'C:\AoE2Setup21'
if ($PatchOnly) { $script:SetupDir += '-Patch' }
$script:LocalKit = Join-Path $script:SetupDir 'kit'
$script:LogFile = ''
$script:StageNames = @('updates', 'wddm2', 'gpu', 'steam', 'auth', 'game', 'paths', 'runtimes', 'patch')
# stages that must run from an interactive (user-launched) session
$script:InteractiveStages = @{ 'gpu' = $true; 'steam' = $true; 'auth' = $true; 'game' = $true; 'paths' = $true; 'updates' = $true }
$script:WinrtOrigHash = '741824500ed73df9'

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Initialize-SetupDir {
    if (-not (Test-Path -LiteralPath $script:SetupDir)) { New-Item -ItemType Directory -Path $script:SetupDir | Out-Null }
    $ld = Join-Path $script:SetupDir 'logs'
    if (-not (Test-Path -LiteralPath $ld)) { New-Item -ItemType Directory -Path $ld | Out-Null }
    $bd = Join-Path $script:SetupDir 'backup'
    if (-not (Test-Path -LiteralPath $bd)) { New-Item -ItemType Directory -Path $bd | Out-Null }
    $script:LogFile = Join-Path $ld ('setup_' + (Get-Date -Format 'yyyyMMdd') + '.log')
}

function Write-Log {
    param([string]$Msg)
    $line = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss') + '  ' + $Msg
    Write-Host $line
    if ($script:LogFile) {
        try { [IO.File]::AppendAllText($script:LogFile, $line + [Environment]::NewLine, [Text.Encoding]::UTF8) } catch { }
    }
}

function Get-State {
    $st = @{ }
    $p = Join-Path $script:SetupDir 'state.txt'
    if (Test-Path -LiteralPath $p) {
        foreach ($l in [IO.File]::ReadAllLines($p)) {
            $t = $l.Trim()
            if ($t.Length -lt 1 -or $t.StartsWith('#')) { continue }
            $i = $t.IndexOf('=')
            if ($i -gt 0) { $st[$t.Substring(0, $i)] = $t.Substring($i + 1) }
        }
    }
    return $st
}

function Save-State {
    param([hashtable]$St)
    $p = Join-Path $script:SetupDir 'state.txt'
    $tmp = $p + '.tmp'
    $keys = @()
    foreach ($k in $St.Keys) { $keys += $k }
    [Array]::Sort($keys)
    $lines = @()
    foreach ($k in $keys) { $lines += ($k + '=' + [string]$St[$k]) }
    [IO.File]::WriteAllLines($tmp, $lines, [Text.Encoding]::UTF8)
    Move-Item -LiteralPath $tmp -Destination $p -Force
}

function Get-Sha256File {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path)) { return '' }
    $sha = [System.Security.Cryptography.SHA256]::Create()
    try {
        $fs = [IO.File]::OpenRead($Path)
        try {
            $b = $sha.ComputeHash($fs)
            $s = ''
            foreach ($x in $b) { $s += $x.ToString('x2') }
            return $s
        } finally { $fs.Close() }
    } finally { $sha.Clear() }
}

# Copy the whole kit into C:\AoE2Setup\kit when running from removable/network media.
function Ensure-KitLocal {
    param([switch]$TestOnly)
    $src = $script:KitHome
    if ($src -ne $script:LocalKit) {
        if ($TestOnly) { return $script:LocalKit }
        Write-Log ('Copying kit ' + $src + ' -> ' + $script:LocalKit)
        if (-not (Test-Path -LiteralPath $script:LocalKit)) { New-Item -ItemType Directory -Path $script:LocalKit | Out-Null }
        $null = robocopy.exe $src $script:LocalKit /E /NFL /NDL /NJH /NJS /NP /R:2 /W:2
        if ($LASTEXITCODE -ge 8) { throw ('robocopy failed with code ' + $LASTEXITCODE) }
    }
    return $script:LocalKit
}

function New-DesktopShortcut {
    param([string]$Name, [string]$Target, [string]$Args2, [string]$Desc)
    try {
        $ws = New-Object -ComObject WScript.Shell
        $desk = [Environment]::GetFolderPath('Desktop')
        $lnkPath = Join-Path $desk ($Name + '.lnk')
        $lnk = $ws.CreateShortcut($lnkPath)
        $lnk.TargetPath = $Target
        if ($Args2) { $lnk.Arguments = $Args2 }
        $lnk.Description = $Desc
        $lnk.Save()
        Write-Log ('Shortcut created: ' + $lnkPath)
    } catch { Write-Log ('Shortcut failed: ' + $_.Exception.Message) }
}

function Set-RunOnce {
    param([string]$Args2)
    $cmd = 'powershell.exe -NoProfile -ExecutionPolicy Bypass -File "' + $script:LocalKit + '\setup.ps1" ' + $Args2
    Set-ItemProperty -Path 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'AoE2SetupContinue' -Value $cmd
    Write-Log ('RunOnce set: ' + $cmd)
    New-DesktopShortcut -Name 'AoE2Setup - prodolzhit ustanovku' -Target 'powershell.exe' -Args2 ('-NoProfile -ExecutionPolicy Bypass -File "' + $script:LocalKit + '\setup.ps1" ' + $Args2) -Desc 'AoE2Setup continue'
}

function Clear-RunOnce {
    try {
        Remove-ItemProperty -Path 'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce' -Name 'AoE2SetupContinue' -ErrorAction SilentlyContinue
        Write-Log 'RunOnce cleared'
    } catch { }
}

function Restart-Computer-Soon {
    Write-Log 'Rebooting in 15 seconds (planned by AoE2Setup)'
    & shutdown.exe /r /t 15 /f /c "AoE2Setup: prodolzhenie posle perezagruzki" | Out-Null
}

function Test-ElevatedInteractive {
    return (-not $FromRunOnce)
}

function Require-Yes {
    param([string]$What)
    if ($Yes) { Write-Log ('YES given via command line for: ' + $What); return $true }
    if (-not (Test-ElevatedInteractive)) { throw ('Stage requires interactive confirmation but is running from RunOnce: ' + $What) }
    Write-Log ('CONFIRM REQUIRED: ' + $What)
    $a = Read-Host 'Type YES to continue'
    if ($a -ne 'YES') { throw 'Not confirmed - aborting stage' }
    return $true
}

function Start-Stage {
    param([hashtable]$St, [string]$Name)
    if ($St.ContainsKey('Wddm2PendingCheck')) {
        # verification phase of an already-running attempt: do not consume an attempt
        Write-Log ('=== STAGE CHECK: ' + $Name + ' ===')
        return
    }
    $k = 'Status_' + $Name
    $St[$k] = 'running'
    $a = 'Attempts_' + $Name
    $n = 1
    if ($St.ContainsKey($a)) { $n = ([int]$St[$a]) + 1 }
    $St[$a] = [string]$n
    Save-State $St
    Write-Log ('=== STAGE START: ' + $Name + ' (attempt ' + $n + ') ===')
    if ($n -gt 3) { throw ('Attempt limit (3) exceeded for stage ' + $Name) }
}

function Finish-Stage {
    param([hashtable]$St, [string]$Name, [string]$Status, [string]$Note)
    $St['Status_' + $Name] = $Status
    if ($Note) { $St['Note_' + $Name] = $Note }
    $St['LastStage'] = $Name
    $St['LastFinish'] = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    Save-State $St
    $msg = '=== STAGE ' + $Status.ToUpper() + ': ' + $Name
    if ($Note) { $msg = $msg + '  (' + $Note + ')' }
    Write-Log ($msg + ' ===')
}

function Write-Summary {
    param([hashtable]$St)
    $p = Join-Path $script:SetupDir 'SUMMARY.txt'
    $lines = @()
    $lines += 'AoE2Setup SUMMARY  ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    $lines += 'Kit: ' + $script:LocalKit
    $lines += ''
    foreach ($n in $script:StageNames) {
        $s = '?'
        if ($St.ContainsKey('Status_' + $n)) { $s = $St['Status_' + $n] }
        $note = ''
        if ($St.ContainsKey('Note_' + $n)) { $note = '  [' + $St['Note_' + $n] + ']' }
        $lines += ('{0,-10} {1}{2}' -f $n, $s, $note)
    }
    $lines += ''
    if ($St.ContainsKey('SteamDir')) { $lines += 'Steam: ' + $St['SteamDir'] }
    if ($St.ContainsKey('GameDir')) { $lines += 'Game: ' + $St['GameDir'] }
    if ($St.ContainsKey('Wddm2Version')) { $lines += 'WDDM2: ' + $St['Wddm2Version'] }
    if ($St.ContainsKey('EsuStatus')) { $lines += 'ESU: ' + $St['EsuStatus'] }
    [IO.File]::WriteAllLines($p, $lines, [Text.Encoding]::UTF8)
    Write-Log ('Summary written: ' + $p)
}

function New-RestorePoint {
    param([string]$Name)
    try {
        $sr = [WMIClass]'\\.\root\default:SystemRestore'
        $null = $sr.CreateRestorePoint($Name, 0, 100)
        Write-Log ('Restore point created: ' + $Name)
        return $true
    } catch {
        Write-Log ('Restore point NOT created (' + $_.Exception.Message + ') - file backup remains the rollback path')
        return $false
    }
}

function Backup-Files {
    param([string]$DestRoot, [string[]]$Files)
    $n = 0
    foreach ($f in $Files) {
        if (Test-Path -LiteralPath $f) {
            $rel = $f.Substring(3)
            $dst = Join-Path $DestRoot $rel
            $d2 = Split-Path -Parent $dst
            if (-not (Test-Path -LiteralPath $d2)) { New-Item -ItemType Directory -Path $d2 -Force | Out-Null }
            Copy-Item -LiteralPath $f -Destination $dst -Force
            $n++
        }
    }
    Write-Log ('Backed up ' + $n + ' files to ' + $DestRoot)
    return $n
}

# ---------------- E2: updates + ESU ----------------

function Get-KbSet {
    $set = @{ }
    try {
        $hf = Get-HotFix
        foreach ($h in $hf) { $set[$h.HotFixID.ToUpper()] = $h.Description }
    } catch { Write-Log ('Get-HotFix failed: ' + $_.Exception.Message) }
    return $set
}

function Read-ReferenceKbs {
    param([string]$Path)
    $list = @()
    if (Test-Path -LiteralPath $Path) {
        foreach ($l in [IO.File]::ReadAllLines($Path)) {
            if ($l -match '^(KB\d+)\s') { $list += $Matches[1].ToUpper() }
        }
    }
    return ,@($list)
}

function Invoke-WuCycle {
    param([hashtable]$St, [int]$MaxCycles)
    $cycle = 1
    if ($St.ContainsKey('WUCycles')) { $cycle = [int]$St['WUCycles'] }
    while ($cycle -le $MaxCycles) {
        Write-Log ('WU search cycle ' + $cycle + ' of ' + $MaxCycles + ' ...')
        $St['WUCycles'] = [string]$cycle
        Save-State $St
        $session = $null
        try { $session = New-Object -ComObject Microsoft.Update.Session } catch {
            Write-Log ('WU COM unavailable: ' + $_.Exception.Message)
            return $false
        }
        $searcher = $session.CreateUpdateSearcher()
        try {
            $result = $searcher.Search('IsInstalled=0 and IsHidden=0')
        } catch {
            Write-Log ('WU search failed: ' + $_.Exception.Message)
            Write-Log 'Recommendation: install missing KBs manually from Microsoft Update Catalog (see missing_updates.txt).'
            $St['WUStatus'] = 'search-failed'
            Save-State $St
            return $false
        }
        $cnt = $result.Updates.Count
        Write-Log ('WU found ' + $cnt + ' pending updates')
        if ($cnt -eq 0) {
            $St['WUStatus'] = 'complete'
            Save-State $St
            return $true
        }
        if ($DryRun) {
            foreach ($u in $result.Updates) { Write-Log ('  would install: ' + $u.Title) }
            $St['WUStatus'] = 'dryrun-listed'
            Save-State $St
            return $true
        }
        $coll = New-Object -ComObject Microsoft.Update.UpdateColl
        foreach ($u in $result.Updates) {
            if (-not $u.EulaAccepted) { $u.AcceptEula() }
            $null = $coll.Add($u)
        }
        try {
            $down = $session.CreateUpdateDownloader()
            $down.Updates = $coll
            $dr = $down.Download()
            Write-Log ('download result: ' + $dr.ResultCode)
            $inst = $session.CreateUpdateInstaller()
            $inst.Updates = $coll
            $ir = $inst.Install()
            Write-Log ('install result: ' + $ir.ResultCode + ' rebootRequired=' + $ir.RebootRequired)
        } catch {
            Write-Log ('WU download/install failed: ' + $_.Exception.Message)
            $St['WUStatus'] = 'install-failed'
            Save-State $St
            return $false
        }
        if ($ir.RebootRequired) {
            $St['PendingReboot'] = 'wu'
            $St['WUCycles'] = [string]($cycle + 1)
            Save-State $St
            Set-RunOnce '-Resume'
            Restart-Computer-Soon
            return $false
        }
        $cycle++
        $St['WUCycles'] = [string]$cycle
        Save-State $St
    }
    return $true
}

function Invoke-EsuSubstage {
    param([hashtable]$St)
    $wuEsu = Join-Path $env:SystemRoot 'WuEsu'
    $sle = Join-Path $env:SystemRoot 'System32\sle.dll'
    $svc = $null
    try { $svc = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\services\wuauserv\Parameters' -ErrorAction SilentlyContinue } catch { }
    $already = $false
    if (($svc -ne $null) -and (Test-Path -LiteralPath $wuEsu) -and (Test-Path -LiteralPath $sle) -and ($svc.ServiceDll -match 'wuaueng3')) { $already = $true }
    if ($already) {
        Write-Log 'ESU mechanism (WuEsu) already present - skip'
        $St['EsuStatus'] = 'present'
        Save-State $St
        return
    }
    Require-Yes 'ESU sub-stage: install WuEsu (wuaueng patch + sle.dll + boot task). User decision on licensing - see README.'
    $bk = Join-Path $script:SetupDir 'backup\esu'
    if (-not (Test-Path -LiteralPath $bk)) { New-Item -ItemType Directory -Path $bk | Out-Null }
    $null = & reg.exe export 'HKLM\SYSTEM\CurrentControlSet\services\wuauserv' (Join-Path $bk 'wuauserv.reg') /y 2>&1
    $null = & reg.exe export 'HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion' (Join-Path $bk 'CurrentVersion.reg') /y 2>&1
    $srcEsu = Join-Path $script:LocalKit 'bin\esu\WuEsu'
    if (-not (Test-Path -LiteralPath $srcEsu)) { throw ('ESU payload missing in kit: ' + $srcEsu) }
    if (Test-Path -LiteralPath (Join-Path $srcEsu 'sle.dll')) {
        Copy-Item -LiteralPath (Join-Path $srcEsu 'sle.dll') -Destination $sle -Force
        Write-Log 'sle.dll copied to System32'
    }
    if (-not (Test-Path -LiteralPath $wuEsu)) { New-Item -ItemType Directory -Path $wuEsu | Out-Null }
    $null = robocopy.exe $srcEsu $wuEsu /E /NFL /NDL /NJH /NJS /NP /R:2 /W:2
    Write-Log ('WuEsu payload copied to ' + $wuEsu)
    $null = & schtasks.exe /create /f /tn 'Patch WU ESU' /ru SYSTEM /rl HIGHEST /tr ($wuEsu + '\PatchWU.cmd') /sc onstart 2>&1
    Write-Log 'scheduled task "Patch WU ESU" created (boot trigger, SYSTEM)'
    if (-not $DryRun) {
        $null = & schtasks.exe /run /tn 'Patch WU ESU' 2>&1
        Start-Sleep -Seconds 10
    }
    $ok3 = Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\wuaueng3.dll')
    $svc2 = $null
    try { $svc2 = Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\services\wuauserv\Parameters' -ErrorAction SilentlyContinue } catch { }
    $okSvc = ($svc2 -ne $null) -and ($svc2.ServiceDll -match 'wuaueng3')
    if ($ok3 -and $okSvc) {
        $St['EsuStatus'] = 'installed'
        Write-Log 'ESU: wuaueng3.dll present, ServiceDll patched - OK'
    } else {
        $St['EsuStatus'] = 'installed-incomplete'
        Write-Log ('ESU: check incomplete (wuaueng3=' + $ok3 + ' serviceDll=' + $okSvc + ') - finalizes at next boot')
    }
    Save-State $St
}

function Stage-Updates {
    param([hashtable]$St)
    if ($St.ContainsKey('PendingReboot') -and $St['PendingReboot'] -eq 'wu') {
        Write-Log 'Continuing after WU reboot - resuming update cycles'
        $St.Remove('PendingReboot')
        Save-State $St
    }
    Require-Yes 'E2 updates: install Windows updates (incl. ESU mechanism). System files and registry will change.'
    if (-not $St.ContainsKey('EsuStatus')) { $St['EsuStatus'] = 'pending' }
    Save-State $St
    Invoke-EsuSubstage $St
    $ref = Join-Path $script:LocalKit 'reference\updates_reference.txt'
    $missing = @()
    if (Test-Path -LiteralPath $ref) {
        $have = Get-KbSet
        $refKbs = Read-ReferenceKbs $ref
        $uniq = @{ }
        foreach ($k in $refKbs) { $uniq[$k] = $true }
        foreach ($k in $uniq.Keys) {
            if (-not $have.ContainsKey($k)) { $missing += $k }
        }
        Write-Log ('reference KBs: ' + $uniq.Count + '; installed: ' + $have.Count + '; missing: ' + $missing.Count)
        if ($missing.Count -gt 0) {
            $mf = Join-Path $script:SetupDir 'missing_updates.txt'
            [IO.File]::WriteAllLines($mf, $missing, [Text.Encoding]::UTF8)
            Write-Log ('missing KB list saved: ' + $mf)
        }
    } else {
        Write-Log 'reference file not found in kit - WU cycle only'
    }
    if ($missing.Count -gt 0 -or (-not (Test-Path -LiteralPath $ref))) {
        Invoke-WuCycle $St 5 | Out-Null
    } else {
        Write-Log 'system matches the reference - WU cycle skipped'
        $St['WUStatus'] = 'match-reference'
        Save-State $St
    }
    if ($St.ContainsKey('PendingReboot')) { return }
    Finish-Stage $St 'updates' 'done'
}

# ---------------- E3: WDDM2 ----------------

function Get-Wddm2TargetFiles {
    param([string]$Pkg)
    $targets = @()
    $map = @(
        @{ src = 'Dlls'; dst = 'System32' },
        @{ src = 'Dlls32'; dst = 'SysWOW64' },
        @{ src = 'Drivers'; dst = 'System32\Drivers' },
        @{ src = 'BasicDisplay'; dst = 'System32\Drivers' }
    )
    foreach ($m in $map) {
        $sd = Join-Path $Pkg $m.src
        if (-not (Test-Path -LiteralPath $sd)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $sd -Recurse -Force)) {
            if ($f.PSIsContainer) { continue }
            $targets += (Join-Path $env:SystemRoot ($m.dst + '\' + $f.Name))
        }
    }
    foreach ($d in @('Dlls', 'Dlls32')) {
        $sa = Join-Path $Pkg ($d + '\D3D12Agility')
        if (-not (Test-Path -LiteralPath $sa)) { continue }
        foreach ($f in (Get-ChildItem -LiteralPath $sa -Recurse -Force)) {
            if ($f.PSIsContainer) { continue }
            $rel = $f.FullName.Substring($sa.Length)
            if ($d -eq 'Dlls') { $targets += (Join-Path $env:SystemRoot ('System32\D3D12Agility' + $rel)) }
            else { $targets += (Join-Path $env:SystemRoot ('SysWOW64\D3D12Agility' + $rel)) }
        }
    }
    $targets += (Join-Path $env:SystemRoot 'System32\Drivers\vga.sys')
    $targets += (Join-Path $env:SystemRoot 'System32\Drivers\vgapnp.sys')
    return ,@($targets)
}

function Copy-Wddm2Tree {
    param([string]$Pkg, [string]$Sub, [string]$Dest)
    $sd = Join-Path $Pkg $Sub
    if (-not (Test-Path -LiteralPath $sd)) { return 0 }
    $n = 0
    foreach ($f in (Get-ChildItem -LiteralPath $sd -Recurse -Force)) {
        if ($f.PSIsContainer) { continue }
        $rel = $f.FullName.Substring($sd.Length).TrimStart('\')
        $dst = Join-Path $Dest $rel
        $d2 = Split-Path -Parent $dst
        if (-not (Test-Path -LiteralPath $d2)) { New-Item -ItemType Directory -Path $d2 -Force | Out-Null }
        # same as vendor install.bat: rename the existing (possibly in-use) file to .old, then copy the new one.
        # the full backup was already taken by Backup-Files, so removing a stale .old is safe.
        if (Test-Path -LiteralPath $dst) {
            $null = & takeown.exe /f $dst /a 2>&1
            $null = & icacls.exe $dst /grant "$env:USERNAME`:F" 2>&1
            $oldPath = $dst + '.old'
            if (Test-Path -LiteralPath $oldPath) { Remove-Item -LiteralPath $oldPath -Force -ErrorAction SilentlyContinue }
            try { [IO.File]::Move($dst, $oldPath) } catch { Write-Log ('rename failed for ' + $dst + ': ' + $_.Exception.Message) }
        }
        Copy-Item -LiteralPath $f.FullName -Destination $dst -Force
        $n++
    }
    return $n
}

function Test-Wddm2Installed {
    $r = $null
    try { $r = Get-ItemProperty 'HKLM:\SOFTWARE\WDDM2' -ErrorAction SilentlyContinue } catch { }
    if (($r -ne $null) -and ($r.Installed -eq 1)) { return $r }
    return $null
}

function Stage-Wddm2 {
    param([hashtable]$St)
    # post-reboot verification branch
    if ($St.ContainsKey('Wddm2PendingCheck')) {
        $St.Remove('Wddm2PendingCheck')
        $sel = 'nov19'
        if ($St.ContainsKey('Wddm2Selected')) { $sel = $St['Wddm2Selected'] }
        $r = Test-Wddm2Installed
        $ok = ($r -ne $null)
        $ver = ''
        if ($ok) { $ver = $r.Version }
        $dxgi = Get-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\dxgi.dll') -ErrorAction SilentlyContinue
        $dxgiVer = ''
        if ($dxgi -ne $null) { $dxgiVer = $dxgi.VersionInfo.FileVersion }
        $wrapsOk = $true
        foreach ($w in 'k32wrp.dll', 'ntwrp.dll', 'd3dst.dll', 'vrwrp.dll', 'msvcwr.dll') {
            if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot ('System32\' + $w)))) { $wrapsOk = $false }
        }
        $winrt = Get-Sha256File (Join-Path $env:SystemRoot 'System32\api-ms-win-core-winrt-string-l1-1-0.dll')
        $winrtOk = $winrt.StartsWith($script:WinrtOrigHash)
        $St['Wddm2Version'] = $ver
        $St['Wddm2Check'] = ('installed=' + $ok + ' dxgi=' + $dxgiVer + ' wraps=' + $wrapsOk + ' winrtHashOk=' + $winrtOk)
        Save-State $St
        if ($ok -and $wrapsOk -and $winrtOk) {
            Finish-Stage $St 'wddm2' 'done' ($sel + ' ' + $ver + ' dxgi=' + $dxgiVer)
        } else {
            Finish-Stage $St 'wddm2' 'failed' ('installed=' + $ok + ' wraps=' + $wrapsOk + ' winrtOk=' + $winrtOk)
        }
        return
    }

    $sel = $Wddm2.ToLower()
    if (($sel -ne 'nov19') -and ($sel -ne 'dec6')) { throw ('bad -Wddm2 value: ' + $Wddm2) }
    $sub = ''
    if ($sel -eq 'dec6') { $sub = '_dec6' }
    $pkg = Join-Path $script:LocalKit ('bin\wddm2' + $sub)
    if (-not (Test-Path -LiteralPath $pkg)) { throw ('WDDM2 package missing in kit: ' + $pkg) }
    $r = Test-Wddm2Installed
    $isUpdate = $false
    if ($r -ne $null) {
        $want = ($sel + '_final')
        if ($r.Version -eq $want) {
            Write-Log ('WDDM2 already installed, version ' + $r.Version + ' - skipping')
            $St['Wddm2Version'] = $r.Version
            Save-State $St
            Finish-Stage $St 'wddm2' 'skipped' ('already ' + $r.Version)
            return
        }
        # same package family installed -> update mode (vendor install.bat copies files unconditionally too)
        Write-Log ('WDDM2 update: ' + $r.Version + ' -> ' + $want + ' (devices are left as they are; BasicDisplay files are refreshed)')
        $isUpdate = $true
    }
    Require-Yes ('E3 WDDM2 ' + $sel + ': replace graphics system files (System32/SysWOW64/Drivers), remove vga.sys/vgapnp.sys. Safe Mode will NOT work after this. Rollback: restore point + backup.')
    $dt = (Get-Date -Format 'yyyyMMdd_HHmmss')
    $bk = Join-Path $script:SetupDir ('backup\wddm2\' + $dt)
    if (-not (Test-Path -LiteralPath $bk)) { New-Item -ItemType Directory -Path $bk -Force | Out-Null }
    $targets = Get-Wddm2TargetFiles $pkg
    Backup-Files $bk $targets | Out-Null
    $null = & reg.exe export 'HKLM\SOFTWARE\WDDM2' (Join-Path $bk 'wddm2.reg') /y 2>&1
    $null = & reg.exe export 'HKLM\SYSTEM\CurrentControlSet\Services\ntoswrap' (Join-Path $bk 'ntoswrap.reg') /y 2>&1
    New-RestorePoint ('AoE2Setup WDDM2 ' + $sel) | Out-Null
    if ($DryRun) {
        Write-Log ('DryRun: would copy ' + (@($targets).Count) + ' files from ' + $pkg)
        Finish-Stage $St 'wddm2' 'skipped' 'dryrun'
        return
    }
    $n1 = Copy-Wddm2Tree $pkg 'Dlls' (Join-Path $env:SystemRoot 'System32')
    $n2 = Copy-Wddm2Tree $pkg 'Dlls32' (Join-Path $env:SystemRoot 'SysWOW64')
    $n3 = Copy-Wddm2Tree $pkg 'Drivers' (Join-Path $env:SystemRoot 'System32\Drivers')
    $n4 = Copy-Wddm2Tree $pkg 'BasicDisplay' (Join-Path $env:SystemRoot 'System32\Drivers')
    Write-Log ('copied: System32=' + $n1 + ' SysWOW64=' + $n2 + ' Drivers=' + $n3 + ' BasicDisplay=' + $n4)
    foreach ($v in 'vga.sys', 'vgapnp.sys') {
        $p = Join-Path $env:SystemRoot ('System32\Drivers\' + $v)
        if (Test-Path -LiteralPath $p) {
            $null = & takeown.exe /f $p /a 2>&1
            $null = & icacls.exe $p /grant "$env:USERNAME`:F" 2>&1
            Remove-Item -LiteralPath $p -Force
            Write-Log ('removed ' + $v + ' (backup saved)')
        }
    }
    $regs = Join-Path $pkg 'Regs'
    if (Test-Path -LiteralPath $regs) {
        foreach ($rf in (Get-ChildItem -LiteralPath $regs -Filter '*.reg')) {
            Write-Log ('importing ' + $rf.Name)
            $null = & reg.exe import $rf.FullName 2>&1
        }
    }
    if ((-not $isUpdate) -and ((Test-Wddm2Installed) -eq $null)) {
        $bd = Join-Path $pkg 'BasicDisplay'
        if (Test-Path -LiteralPath (Join-Path $bd 'devcon.exe')) {
            Push-Location $bd
            $null = & .\devcon.exe install basicrender.inf 'ROOT\BasicRender' 2>&1
            $null = & .\devcon.exe install basicdisplay.inf 'ROOT\BasicDisplay' 2>&1
            Pop-Location
            Write-Log 'devcon install of BasicRender/BasicDisplay done'
        } else {
            Write-Log 'devcon.exe not found - BasicDisplay devices must be installed manually (Device Manager)'
        }
    }
    $vtag = $sel
    $null = & reg.exe add 'HKLM\SOFTWARE\WDDM2' /v Installed /t REG_DWORD /d 1 /f 2>&1
    $null = & reg.exe add 'HKLM\SOFTWARE\WDDM2' /v Version /t REG_SZ /d ($vtag + '_final') /f 2>&1
    $St['Wddm2Selected'] = $sel
    $St['Wddm2PendingCheck'] = '1'
    Save-State $St
    Set-RunOnce '-Resume'
    Restart-Computer-Soon
}

# ---------------- E4-E11: driver, steam, auth, game, paths, runtimes, patch ----------------

function Find-SteamDir {
    $p = ''
    try {
        $r = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
        if (($r -ne $null) -and $r.SteamPath) { $p = $r.SteamPath }
    } catch { }
    if (($p -eq '') -or (-not (Test-Path -LiteralPath (Join-Path $p 'steam.exe')))) {
        try {
            $r = Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam' -ErrorAction SilentlyContinue
            if (($r -ne $null) -and $r.InstallPath) { $p = $r.InstallPath }
        } catch { }
    }
    if (($p -ne '') -and (Test-Path -LiteralPath (Join-Path $p 'steam.exe'))) { return $p }
    try {
        $pr = Get-WmiObject Win32_Process -Filter "name='steam.exe'" | Select-Object -First 1
        if ($pr -and $pr.ExecutablePath) {
            $p = Split-Path -Parent $pr.ExecutablePath
            if (Test-Path -LiteralPath (Join-Path $p 'steam.exe')) { return $p }
        }
    } catch { }
    foreach ($d in (Get-WmiObject Win32_LogicalDisk -Filter 'DriveType=3')) {
        foreach ($c in (($d.DeviceID + '\Steam'), ($d.DeviceID + '\Program Files\Steam'), ($d.DeviceID + '\Program Files (x86)\Steam'), ($d.DeviceID + '\Games\Steam'))) {
            if (Test-Path -LiteralPath (Join-Path $c 'steam.exe')) { return $c }
        }
    }
    return ''
}

function Get-LibraryPaths {
    param([string]$SteamDir)
    $list = @()
    if ($SteamDir) {
        $vdf = Join-Path $SteamDir 'config\libraryfolders.vdf'
        if (Test-Path -LiteralPath $vdf) {
            foreach ($l in [IO.File]::ReadAllLines($vdf)) {
                if ($l -match '"path"\s+"(.*)"') {
                    $pth = $Matches[1] -replace '\\\\', '\'
                    if (-not ($list -contains $pth)) { $list += $pth }
                }
            }
        }
        if (-not ($list -contains $SteamDir)) { $list += $SteamDir }
    }
    foreach ($d in (Get-WmiObject Win32_LogicalDisk -Filter 'DriveType=3')) {
        $c = $d.DeviceID + '\AoE2Lib'
        if (Test-Path -LiteralPath $c) { if (-not ($list -contains $c)) { $list += $c } }
    }
    return ,@($list)
}

function Find-GameDir {
    param([string]$SteamDir)
    foreach ($lib in (Get-LibraryPaths $SteamDir)) {
        $acf = Join-Path $lib 'steamapps\appmanifest_813780.acf'
        if (Test-Path -LiteralPath $acf) {
            $t = [IO.File]::ReadAllText($acf)
            if ($t -match '"installdir"\s+"([^"]+)"') {
                $gd = Join-Path $lib ('steamapps\' + $Matches[1])
                if (Test-Path -LiteralPath (Join-Path $gd 'AoE2DE_s.exe')) { return $gd }
            }
        }
    }
    foreach ($lib in (Get-LibraryPaths $SteamDir)) {
        $c = Join-Path $lib 'steamapps\common\AoE2DE\AoE2DE_s.exe'
        if (Test-Path -LiteralPath $c) { return (Split-Path -Parent $c) }
    }
    return ''
}

function Stage-Gpu {
    param([hashtable]$St)
    # post-reboot verification branch
    if ($St.ContainsKey('GpuPendingCheck')) {
        $St.Remove('GpuPendingCheck')
        Save-State $St
        $vc = Get-WmiObject Win32_VideoController | Select-Object -First 1
        $err = ''
        try {
            $pnpid = [string]$vc.PNPDeviceID
            foreach ($pe in (Get-WmiObject Win32_PnPEntity)) {
                if ([string]$pe.PNPDeviceID -eq $pnpid) { $err = [string]$pe.ConfigManagerErrorCode; break }
            }
        } catch { }
        $St['GpuCheck'] = ('driver=' + $vc.DriverVersion + ' status=' + $vc.Status + ' cmerr=' + $err)
        Save-State $St
        if ($err -eq '0') {
            Finish-Stage $St 'gpu' 'done' $St['GpuCheck']
        } else {
            Finish-Stage $St 'gpu' 'failed' $St['GpuCheck']
        }
        return
    }

    Require-Yes 'E4 GPU driver: install the vendor driver for the detected video card (reboot afterwards).'
    $vc = Get-WmiObject Win32_VideoController | Select-Object -First 1
    $pnp = [string]$vc.PNPDeviceID
    Write-Log ('detected GPU: ' + $vc.Name + ' (' + $pnp + ')')
    $pkg = ''
    if ($pnp -match 'PCI\\VEN_1002&DEV_([0-9A-Fa-f]{4})') {
        $dev = $Matches[1].ToUpper()
        $pol = (Join-Path $script:LocalKit 'bin\gpu\amd_polaris')
        $nav = (Join-Path $script:LocalKit 'bin\gpu\amd_navi')
        if ((Test-Path -LiteralPath $pol) -and (& findstr.exe /I /M ('DEV_' + $dev) (Join-Path $pol '*.inf') 2>$null)) { $pkg = 'amd_polaris' }
        elseif ((Test-Path -LiteralPath $nav) -and (& findstr.exe /I /M ('DEV_' + $dev) (Join-Path $nav '*.inf') 2>$null)) { $pkg = 'amd_navi' }
    } elseif ($pnp -match 'PCI\\VEN_10DE') { $pkg = 'nvidia' }
    if (-not $pkg) {
        Write-Log 'GPU not supported by the bundled drivers - skipping'
        Finish-Stage $St 'gpu' 'skipped' ('unsupported ' + $pnp)
        return
    }
    Write-Log ('recommended driver package: ' + $pkg)
    if ((Test-ElevatedInteractive) -and (-not $Yes)) {
        $a = Read-Host 'Press Enter to accept the recommended package, or type amd_polaris|amd_navi|nvidia|skip'
        if ($a -eq 'skip') { Finish-Stage $St 'gpu' 'skipped' 'user skipped'; return }
        if (@('amd_polaris', 'amd_navi', 'nvidia') -contains $a) { $pkg = $a }
    }
    $pkgPath = Join-Path $script:LocalKit ('bin\gpu\' + $pkg)
    if (-not (Test-Path -LiteralPath $pkgPath)) { throw ('driver package missing in kit: ' + $pkgPath) }
    if ($DryRun) { Write-Log ('DryRun: would install driver from ' + $pkgPath); Finish-Stage $St 'gpu' 'skipped' 'dryrun'; return }
    $inf = $null
    foreach ($f in (Get-ChildItem -LiteralPath $pkgPath -Filter '*.inf' -Recurse)) {
        $hit = & findstr.exe /I /M ($pnp.ToUpper()) $f.FullName 2>$null
        if ($hit) { $inf = $f.FullName; break }
    }
    if (-not $inf) {
        foreach ($f in (Get-ChildItem -LiteralPath $pkgPath -Filter '*.inf' -Recurse)) { $inf = $f.FullName; break }
        Write-Log ('no exact PnP-id match - falling back to first inf: ' + $inf)
    }
    $cat = $null
    foreach ($f in (Get-ChildItem -LiteralPath $pkgPath -Filter '*.cat' -Recurse)) { $cat = $f.FullName; break }
    if ($cat) {
        Write-Log ('adding publisher certificate to TrustedPublisher: ' + $cat)
        $null = & certutil.exe -addstore -f TrustedPublisher $cat 2>&1
    }
    $devcon = Join-Path $script:LocalKit 'bin\wddm2\BasicDisplay\devcon.exe'
    if (-not (Test-Path -LiteralPath $devcon)) { throw 'devcon.exe not found in kit (bin\wddm2\BasicDisplay)' }
    Write-Log ('updating driver: ' + $inf)
    $null = & $devcon update $inf $pnp 2>&1
    $St['GpuSelected'] = $pkg
    $St['GpuPendingCheck'] = '1'
    Save-State $St
    Set-RunOnce '-Resume'
    Restart-Computer-Soon
}

function Stage-Steam {
    param([hashtable]$St)
    $steam = Find-SteamDir
    if ($steam) {
        Write-Log ('Steam already installed: ' + $steam + ' - skip')
        $St['SteamDir'] = $steam
        Save-State $St
        Finish-Stage $St 'steam' 'skipped' ('already ' + $steam)
        return
    }
    Require-Yes 'E5 Steam: install the modified Win7 Steam client (SteamSetup /S + client files overlay, same steps as the vendor installer).'
    $dst = 'C:\Steam'
    $src = Join-Path $script:LocalKit 'bin\steam'
    if (-not (Test-Path -LiteralPath (Join-Path $src 'extras\SteamSetup.exe'))) { throw 'Steam payload missing in kit (bin\steam)' }
    if ($DryRun) {
        Write-Log ('DryRun: would install Steam to ' + $dst)
        Finish-Stage $St 'steam' 'skipped' 'dryrun'
        return
    }
    Write-Log ('Installing base Steam to ' + $dst + ' (SteamSetup /S)...')
    $sp = Start-Process -FilePath (Join-Path $src 'extras\SteamSetup.exe') -ArgumentList ('/S /D=' + $dst) -Wait -PassThru
    Write-Log ('SteamSetup exit code ' + $sp.ExitCode)
    if (-not (Test-Path -LiteralPath (Join-Path $dst 'steam.exe'))) { throw 'steam.exe not found after SteamSetup' }
    Write-Log 'Copying the modified client files over the installation...'
    $null = robocopy.exe (Join-Path $src 'client') $dst /E /NFL /NDL /NJH /NJS /NP /R:2 /W:2
    if ($LASTEXITCODE -ge 8) { throw ('robocopy failed with code ' + $LASTEXITCODE) }
    $St['SteamDir'] = $dst
    Save-State $St
    Finish-Stage $St 'steam' 'done' $dst
}

function Stage-Auth {
    param([hashtable]$St)
    $steam = ''
    if ($St.ContainsKey('SteamDir')) { $steam = $St['SteamDir'] } else { $steam = Find-SteamDir }
    if (-not $steam) {
        Finish-Stage $St 'auth' 'failed' 'Steam directory not found'
        return
    }
    Write-Log ('Starting Steam: ' + (Join-Path $steam 'steam.exe'))
    if (-not $DryRun) {
        Start-Process -FilePath (Join-Path $steam 'steam.exe') -ArgumentList '-silent'
    }
    Write-Log 'Waiting for Steam logon (up to 20 minutes). If a login window appears - sign in manually (Steam Guard too).'
    $deadline = (Get-Date).AddMinutes(20)
    $logon = $false
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 15
        $cl = Join-Path $steam 'logs\connection_log.txt'
        if (Test-Path -LiteralPath $cl) {
            $tail = Get-Content -LiteralPath $cl -Tail 60 -ErrorAction SilentlyContinue
            foreach ($l in $tail) { if ($l -match '\[Logged On') { $logon = $true; break } }
        }
        if (-not $logon) {
            try {
                $r = Get-ItemProperty 'HKCU:\Software\Valve\Steam' -ErrorAction SilentlyContinue
                if (($r -ne $null) -and ($r.ActiveUser -ne $null) -and ([int]$r.ActiveUser -ne 0)) { $logon = $true }
            } catch { }
        }
        if ($logon) { break }
    }
    if ($logon) {
        Finish-Stage $St 'auth' 'done' 'logged on'
    } else {
        Finish-Stage $St 'auth' 'failed' 'logon timeout 20 min'
    }
}

function Stage-Game {
    param([hashtable]$St)
    Require-Yes 'E7 game: open steam://install/813780 and wait for the download (poll 30 s, timeout 6 h). Confirm if ready to download now.'
    if (-not $DryRun) {
        try { Start-Process 'steam://install/813780' } catch { Write-Log ('steam://install failed: ' + $_.Exception.Message) }
    }
    Write-Log 'Waiting for appmanifest_813780.acf StateFlags=4 ...'
    $deadline = (Get-Date).AddHours(6)
    $acf = $null
    while ((Get-Date) -lt $deadline) {
        Start-Sleep -Seconds 30
        foreach ($lib in (Get-LibraryPaths (Find-SteamDir))) {
            $c = Join-Path $lib 'steamapps\appmanifest_813780.acf'
            if (Test-Path -LiteralPath $c) {
                $t = [IO.File]::ReadAllText($c)
                if (($t -match '"StateFlags"\s+"4"') -and ($t -match '"BytesToDownload"\s+"0"')) { $acf = $c; break }
            }
        }
        if ($acf) { break }
    }
    if (-not $acf) {
        Finish-Stage $St 'game' 'failed' 'download timeout 6 h'
        return
    }
    Write-Log ('appmanifest ready: ' + $acf)
    Finish-Stage $St 'game' 'done' $acf
}

function Stage-Paths {
    param([hashtable]$St)
    $steam = ''
    if ($St.ContainsKey('SteamDir')) { $steam = $St['SteamDir'] } else { $steam = Find-SteamDir }
    $gd = Find-GameDir $steam
    if ($gd) {
        $St['GameDir'] = $gd
        Save-State $St
        Write-Log ('Game directory found: ' + $gd)
        Finish-Stage $St 'paths' 'done' $gd
    } else {
        Finish-Stage $St 'paths' 'failed' 'AoE2DE_s.exe not found in any library'
    }
}

function Stage-Runtimes {
    param([hashtable]$St)
    Require-Yes 'E11 runtimes: install missing UCRT / d3dcompiler_47 / VC++ redistributable.'
    $missing = @()
    if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\d3dcompiler_47.dll'))) { $missing += 'd3dcompiler_47 (KB4019990)' }
    if (-not (Test-Path -LiteralPath (Join-Path $env:SystemRoot 'System32\ucrtbase.dll'))) { $missing += 'UCRT (KB2999226/KB3118401 or VC++ redist)' }
    $m140 = Get-Item -LiteralPath (Join-Path $env:SystemRoot 'System32\msvcp140.dll') -ErrorAction SilentlyContinue
    if ($m140 -eq $null) {
        $missing += 'VC++ 2015-2022 x64 redistributable'
    } elseif ($m140.VersionInfo.FileVersion -match '^14\.[5-9][2-9]') {
        $missing += 'VC++ redist too new (>=14.52) - reinstall 14.42 from bin\runtimes'
    }
    if ($missing.Count -eq 0) {
        Write-Log 'runtimes present - skip'
        Finish-Stage $St 'runtimes' 'done' 'present'
        return
    }
    Write-Log ('missing runtimes: ' + ($missing -join '; '))
    $rt = Join-Path $script:LocalKit 'bin\runtimes'
    if (-not (Test-Path -LiteralPath $rt)) { throw ('runtime payload missing in kit: ' + $rt + ' (place VC++ redist / .msu there)') }
    foreach ($f in (Get-ChildItem -LiteralPath $rt -File)) {
        if ($f.Name -like 'vc_redist*.exe') {
            Write-Log ('installing ' + $f.Name)
            $p = Start-Process -FilePath $f.FullName -ArgumentList '/install /quiet /norestart' -Wait -PassThru
            Write-Log ($f.Name + ' exit ' + $p.ExitCode)
        } elseif ($f.Name -like '*.msu') {
            Write-Log ('installing ' + $f.Name)
            $null = & wusa.exe $f.FullName /quiet /norestart 2>&1
        } else {
            Write-Log ('skipping file ' + $f.Name + ' (no installer rule)')
        }
    }
    Finish-Stage $St 'runtimes' 'done' (($missing -join '; '))
}


function Stage-Patch {
    param([hashtable]$St)
    $gameDir = Find-GameDir (Find-SteamDir)
    if (!$gameDir -or $gameDir -notmatch '^([a-z]:\\.+)\\steamapps\\common\\AoE2DE$') { throw 'Expected local Steam library with steamapps\common\AoE2DE' }
    $libPath = $Matches[1]
    if ((New-Object IO.DriveInfo($libPath.Substring(0,1))).DriveType -ne 'Fixed') { throw 'Fixed disk required' }
    $exe = Join-Path $gameDir 'AoE2DE_s.exe'
    if ((Get-Item -LiteralPath $exe -ErrorAction Stop).VersionInfo.FileVersion -ne '101.103.57257.0') { throw 'Expected build 101.103.57257.0' }
    $hash = Get-Sha256File (Join-Path $gameDir 'PartyWin.dll')
    if ($hash -ne '037CAFB5B3682A4EAB8D55A72ED79BBE8D2A73EAC524AD65377217AC67B9F222' -and $hash -ne '1AC6E8330C62DADB23F1D9BA7AEE22820DC0231422B51E08E0D6B71C3255063A') { throw 'Unknown PartyWin.dll' }
    $St['GameDir'] = $gameDir
    if ($DryRun) { Finish-Stage $St 'patch' 'skipped' ('dryrun ' + $libPath); return }
    Require-Yes ('Patch ' + $gameDir + ', Steam library and System32 compatibility DLLs. Steam will close.')
    foreach ($tool in @('install','verify')) {
        $out = Join-Path $script:SetupDir ('logs\' + $tool + '_' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.log')
        $argv = @('-NoProfile','-ExecutionPolicy','Bypass','-File',(Join-Path $script:LocalKit ($tool + '.ps1')),'-LibPath',$libPath)
        if ($tool -eq 'install') {
            $argv += @('-SkipCopy','-Yes')
            if ($PatchOnly) { $argv += '-NoWer' }
        }
        & powershell.exe @argv > $out 2>&1
        $rc = $LASTEXITCODE
        Write-Log ($tool + ' exit=' + $rc + ' log=' + $out)
        if ($rc -ne 0) { throw ($tool + ' failed, see ' + $out) }
    }
    Finish-Stage $St 'patch' 'done' $gameDir
}

# ---------------- self test of RunOnce continuation ----------------

function Invoke-SelfTest {
    param([hashtable]$St)
    if (-not $St.ContainsKey('SelfTestA')) {
        Initialize-SetupDir
        Write-Log 'SELFTEST phase A: writing marker, setting RunOnce, rebooting'
        $St['SelfTestA'] = (Get-Date -Format 'HH:mm:ss')
        Save-State $St
        Set-RunOnce '-Resume'
        Restart-Computer-Soon
        return
    }
    if ($St.ContainsKey('SelfTestA') -and -not $St.ContainsKey('SelfTestB')) {
        Initialize-SetupDir
        Write-Log 'SELFTEST phase B: RunOnce continuation works'
        $St['SelfTestB'] = (Get-Date -Format 'HH:mm:ss')
        if ($FromRunOnce) { $St['SelfTestFromRunOnce'] = '1' }
        Save-State $St
        Clear-RunOnce
        Write-Log 'SELFTEST COMPLETE'
        return
    }
    Write-Log 'SELFTEST already complete'
}

# ---------------- orchestration ----------------

function Run-StageByName {
    param([hashtable]$St, [string]$name)
    try {
        switch ($name) {
            'updates' { Stage-Updates $St }
            'wddm2' { Stage-Wddm2 $St }
            'gpu' { Stage-Gpu $St }
            'steam' { Stage-Steam $St }
            'auth' { Stage-Auth $St }
            'game' { Stage-Game $St }
            'paths' { Stage-Paths $St }
            'runtimes' { Stage-Runtimes $St }
            'patch' { Stage-Patch $St }
        }
        return $true
    } catch {
        Write-Log ('STAGE ERROR: ' + $_.Exception.Message)
        Finish-Stage $St $name 'failed' ($_.Exception.Message)
        Write-Summary $St
        return $false
    }
}

function Main {
    if ([Environment]::OSVersion.Version.Major -ne 6 -or [Environment]::OSVersion.Version.Minor -ne 1 -or [IntPtr]::Size -ne 8) { throw 'Windows 7 x64 required' }
    if ($PatchOnly) {
        if ($Stage -or $Resume -or $SelfTest) { throw 'PatchOnly cannot be combined with Stage, Resume or SelfTest' }
        $script:StageNames = @('paths','patch')
    }
    if ($DryRun -and !$PatchOnly -and $Stage -ne 'patch') { throw 'DryRun only supported for patch' }
    Initialize-SetupDir
    Write-Log ('setup.ps1 start; args: Stage=' + $Stage + ' Resume=' + $Resume + ' Reset=' + $Reset + ' DryRun=' + $DryRun + ' Wddm2=' + $Wddm2 + ' SelfTest=' + $SelfTest + ' FromRunOnce=' + $FromRunOnce)

    if (-not (Test-Admin)) {
        if ($NoElevate) { Write-Log 'WARNING: running without admin rights (NoElevate)' }
        else {
            Write-Log 'Not elevated - relaunching via UAC'
            $a = '-NoProfile -ExecutionPolicy Bypass -File "' + $script:ThisFile + '"'
            if ($PatchOnly) { $a += ' -PatchOnly' }
            if ($Reset) { $a += ' -Reset' }
            if ($Stage) { $a += (' -Stage ' + $Stage) }
            if ($Resume) { $a += ' -Resume' }
            if ($DryRun) { $a += ' -DryRun' }
            if ($SeparateLib) { $a += ' -SeparateLib' }
            if ($SelfTest) { $a += ' -SelfTest' }
            if ($Yes) { $a += ' -Yes' }
            if ($FromRunOnce) { $a += ' -FromRunOnce' }
            $a += (' -Wddm2 ' + $Wddm2)
            Start-Process -FilePath 'powershell.exe' -ArgumentList $a -Verb RunAs
            return
        }
    }

    if ($PatchOnly) {
        $script:LocalKit = $script:KitHome
        $Reset = $true
        $root = $script:LocalKit
    } else { $root = Ensure-KitLocal }
    foreach ($line in [IO.File]::ReadAllLines((Join-Path $root 'patch.sha256'))) {
        if ($line -notmatch '^([a-f0-9]{64}) \*(.+)$') { throw 'Bad checksum record' }
        $file = Join-Path $root $Matches[2]
        $expected = $Matches[1]
        if ((Get-Sha256File $file) -ne $expected) { throw ('Missing or damaged: ' + $file) }
    }
    Write-Log ('Kit root: ' + $root)

    $St = Get-State
    if ($Reset) {
        Write-Log 'Reset requested - clearing stage statuses'
        foreach ($n in $script:StageNames) { $St.Remove('Status_' + $n); $St.Remove('Attempts_' + $n); $St.Remove('Note_' + $n) }
        $St['Started'] = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
        Save-State $St
    }
    if (-not $St.ContainsKey('Started')) { $St['Started'] = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'); Save-State $St }

    if ($SelfTest) { $St = Get-State; Invoke-SelfTest $St; return }

    if ($Resume) {
        Clear-RunOnce
        $St = Get-State
        if ($St.ContainsKey('SelfTestA') -and -not $St.ContainsKey('SelfTestB')) { Invoke-SelfTest $St; return }
        $target = ''
        foreach ($n in $script:StageNames) {
            $s = 'pending'
            if ($St.ContainsKey('Status_' + $n)) { $s = $St['Status_' + $n] }
            if ($s -ne 'done' -and $s -ne 'skipped') { $target = $n; break }
        }
        if (-not $target) { Write-Log 'Resume: all stages complete'; Write-Summary $St; return }
        Write-Log ('Resume: continuing with stage ' + $target)
        $Stage = $target
        $StageSpecified = $true
    }

    $St = Get-State
    $single = ''
    if ($Stage -and $Stage -ne 'all') {
        $name = $Stage
        if ($name -match '^\d+$') {
            $idx = [int]$name - 1
            if ($idx -lt 0 -or $idx -ge $script:StageNames.Count) { throw ('bad stage index ' + $name) }
            $name = $script:StageNames[$idx]
        }
        $known = $false
        foreach ($n in $script:StageNames) { if ($n -eq $name) { $known = $true } }
        if (-not $known) { throw ('unknown stage: ' + $name) }
        $single = $name
    }

    if ($single) {
        if ($script:InteractiveStages.ContainsKey($single) -and (-not (Test-ElevatedInteractive))) {
            Write-Log ('Stage ' + $single + ' needs interactive session - stopping here')
            New-DesktopShortcut -Name 'AoE2Setup - prodolzhit ustanovku' -Target ($script:LocalKit + '\AoE2Setup.cmd') -Args2 '' -Desc 'AoE2Setup continue'
            Write-Summary $St
            return
        }
        $skipStart = $St.ContainsKey('Wddm2PendingCheck') -and $single -eq 'wddm2'
        if (-not $skipStart) { Start-Stage $St $single }
        $St = Get-State
        $null = Run-StageByName $St $single
        $St = Get-State
        Write-Summary $St
        if ($St["Status_" + $single] -eq "failed") { exit 1 }
        return
    }

    foreach ($n in $script:StageNames) {
        $St = Get-State
        $s = 'pending'
        if ($St.ContainsKey('Status_' + $n)) { $s = $St['Status_' + $n] }
        if ($s -eq 'done' -or $s -eq 'skipped') { continue }
        if ($script:InteractiveStages.ContainsKey($n) -and (-not (Test-ElevatedInteractive))) {
            Write-Log ('Stage ' + $n + ' needs interactive session - stopping full run here')
            break
        }
        $skipStart2 = $St.ContainsKey('Wddm2PendingCheck') -and $n -eq 'wddm2'
        if (-not $skipStart2) { Start-Stage $St $n }
        $St = Get-State
        if ($n -eq 'game' -and (Find-GameDir (Find-SteamDir))) {
            Finish-Stage $St 'game' 'skipped' 'already installed'
        } elseif ($n -eq 'auth' -and (Find-GameDir (Find-SteamDir))) {
            Finish-Stage $St 'auth' 'skipped' 'existing game; sign in before launch'
        } else { $null = Run-StageByName $St $n }
        $ok = (Get-State)['Status_' + $n] -ne 'failed'
        if (-not $ok) { Write-Summary (Get-State); exit 1 }
        $St = Get-State
        if ($St.ContainsKey('PendingReboot') -or $St.ContainsKey('Wddm2PendingCheck')) { return }
    }
    $St = Get-State
    Write-Summary $St
}

Main
