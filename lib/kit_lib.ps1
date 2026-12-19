# kit_lib.ps1 - общие функции комплекта переноса AoE2DE 57257 на реальную Win7 SP1 x64.
# Совместимо с Windows PowerShell 2.0 (без $PSScriptRoot, -File, -in, [ordered], Get-FileHash).
# Подключать через: . (Join-Path $KitRoot 'lib\kit_lib.ps1')

$script:KitVersion = '1.0 (19.12.2026)'
$script:GameDirRel = 'steamapps\common\AoE2DE'
$script:AppId = '813780'

# --- эталонные SHA-256 (сняты с рабочего гостя ВМ 19.12.2026, побайтно сверены с D:\32test\VM7-P2V\shims) ---
$script:ShimHash = @{
    'api-ms-win-eventing-classicprovider-l1-1-0.dll' = '2C6E6F0904916739F27692CF13D02528F33D99FEE9E73136E12101FFB9860E44'
    'api-ms-win-eventing-provider-l1-1-0.dll'        = '7C620BE0723F7552A639489BEB598D11C9BCF191099699728F5D40B8DE7D80C8'
    'api-ms-win-core-version-l1-1-0.dll'             = '3A7DAF737EF85F8985AA680518FBCCC9ED8EA38E5FEFAC6D455CA421EE6D9705'
    'api-ms-win-core-libraryloader-l1-2-0.dll'       = '93218A9CCF8218BEFDBE96BA9D9542B8B8036A26A92922D57BFB7CD3A4F724E2'
    'api-ms-win-core-winrt-l1-1-0.dll'               = '1B3EE1A5656498B2279D0E731A393FAE3F79F483430366E9A6B47D2358EF7157'
    'api-ms-win-core-winrt-string-l1-1-0.dll'        = '8EAED75707869A8323A5806E61C6B57D908B3307B54519BDA666F141B7BE51ED'
}
$script:ShimNames = @(
    'api-ms-win-eventing-classicprovider-l1-1-0.dll'
    'api-ms-win-eventing-provider-l1-1-0.dll'
    'api-ms-win-core-version-l1-1-0.dll'
    'api-ms-win-core-libraryloader-l1-2-0.dll'
    'api-ms-win-core-winrt-l1-1-0.dll'
    'api-ms-win-core-winrt-string-l1-1-0.dll'
)
$script:WinrtStringName = 'api-ms-win-core-winrt-string-l1-1-0.dll'
$script:WinrtOrigName   = 'api-ms-win-core-winrt-string-orig.dll'
$script:HashWs2fx       = 'AF91179BF827728F12F92CB1B379475B3B445CFB6079AABD6F5200E00080E13F'
$script:HashPolb        = 'EE5D5DCDD79310991776DFCA6A7D3EDF38757BA72CB2DBCE6715649B884BCB65'   # Second System 3.4.5 x64\p_olb.dll
$script:HashWinrtOrig   = '741824500ED73DF9183500C471A99D73A17DA8EF60664B7612E83975705B3898'   # WDDM2Win7 nov19: API-MS-WIN-CORE-WINRT-STRING-L1-1-0.dll (x64)
$script:HashPartyOrig   = '037CAFB5B3682A4EAB8D55A72ED79BBE8D2A73EAC524AD65377217AC67B9F222'   # PartyWin.dll 101.103.57257.0, оригинал
$script:HashPartyPatched = '1AC6E8330C62DADB23F1D9BA7AEE22820DC0231422B51E08E0D6B71C3255063A'  # тот же файл после патча импорта WS2_32.dll -> ws2fx.dll
$script:GameVersion    = '101.103.57257.0'
$script:BackupRootName = 'AoE2Kit-backup'

# корень комплекта = родитель папки lib (вычисляется при подключении библиотеки; скрипты могут переопределить $script:KitHome)
$script:KitHome = $null
try { $script:KitHome = Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path) } catch { $script:KitHome = $null }

$script:LogFile = $null
$script:Results = New-Object System.Collections.ArrayList

function Get-KitRoot { return $script:KitHome }
function Get-System32 { Join-Path $env:SystemRoot 'System32' }

function Write-Log {
    param([string]$Message, [string]$Color = 'Gray')
    Write-Host $Message -ForegroundColor $Color
    if ($script:LogFile) {
        try { [IO.File]::AppendAllText($script:LogFile, ($Message -replace '\x1b', '') + "`r`n", [Text.Encoding]::UTF8) } catch { }
    }
}
function Start-Log([string]$Name) {
    $dir = Join-Path (Get-KitRoot) 'logs'
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Force -Path $dir | Out-Null }
    $script:LogFile = Join-Path $dir ('{0}_{1}.txt' -f $Name, (Get-Date -Format 'yyyyMMdd_HHmmss'))
    [IO.File]::WriteAllText($script:LogFile, ('== {0} {1} ==' -f $Name, (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')) + "`r`n", [Text.Encoding]::UTF8)
}
function Add-Result {
    param([string]$Status, [string]$Message)   # Status: OK / FAIL / WARN / INFO
    $line = '[{0}] {1}' -f $Status, $Message
    $color = 'Gray'; if ($Status -eq 'OK') { $color = 'Green' } elseif ($Status -eq 'FAIL') { $color = 'Red' } elseif ($Status -eq 'WARN') { $color = 'Yellow' }
    Write-Log $line $color
    [void]$script:Results.Add([pscustomobject]@{ Status = $Status; Message = $Message })
}
function Get-Sha256 {
    param([string]$Path)
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    $fs = [IO.File]::OpenRead($Path); $hex = $null
    try {
        $sha = [Security.Cryptography.SHA256]::Create()
        $h = $sha.ComputeHash($fs); $sha.Clear()
        $hex = ([BitConverter]::ToString($h)).Replace('-', '')
    } finally { $fs.Close() }
    return $hex
}
function Test-FileHash {
    param([string]$Path, [string]$Expected)   # OK / DIFF / MISSING
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return 'MISSING' }
    $h = Get-Sha256 $Path
    if ($h -and $h -eq $Expected) { return 'OK' }
    return 'DIFF'
}
function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    $pr = New-Object Security.Principal.WindowsPrincipal($id)
    return $pr.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}
function Get-FileVersion([string]$Path) {
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { return $null }
    try { return [Diagnostics.FileVersionInfo]::GetVersionInfo($Path).FileVersion } catch { return $null }
}
function Get-SteamDir {
    $p = $null
    try { $p = (Get-ItemProperty -Path 'HKCU:\Software\Valve\Steam' -Name SteamPath -ErrorAction SilentlyContinue).SteamPath } catch { }
    if ($p) { $p = $p.Replace('/', '\') }
    if (-not $p -or -not (Test-Path -LiteralPath $p)) {
        foreach ($c in @((Join-Path ${env:ProgramFiles(x86)} 'Steam'), (Join-Path $env:ProgramFiles 'Steam'))) {
            if (Test-Path -LiteralPath (Join-Path $c 'steam.exe')) { $p = $c; break }
        }
    }
    if ($p -and (Test-Path -LiteralPath $p)) { $p = (Get-Item -LiteralPath $p).FullName }   # реестр хранит путь в нижнем регистре
    return $p
}
function Get-RunningGameProcesses {
    # процессы, блокирующие установку/откат: клиент Steam и сама игра. Остаточные steamwebhelper (после закрытия клиента)
    # и служба steamservice файлами библиотеки не владеют - не учитываются.
    $names = @('steam', 'AoE2DE_s', 'BattleServer', 'GameOverlayUI')
    $found = @()
    foreach ($pr in (Get-Process -ErrorAction SilentlyContinue)) {
        if ($names -contains $pr.ProcessName) { $found += $pr.ProcessName }
    }
    return @($found | Sort-Object -Unique)
}
function Get-DriveInfo([string]$Path) {
    $full = [IO.Path]::GetFullPath($Path)
    $root = [IO.Path]::GetPathRoot($full)
    foreach ($d in [IO.DriveInfo]::GetDrives()) {
        if ($d.Name -eq $root) { return $d }
    }
    return $null
}
function Get-DefaultLibPath {
    # D:\AoE2Lib, если D: - фиксированный локальный диск (не привод), иначе на системном диске
    $d = Get-DriveInfo 'D:\'
    if ($d -and $d.DriveType -eq 'Fixed') { return 'D:\AoE2Lib' }
    return (Join-Path $env:SystemDrive 'AoE2Lib')
}
function Get-DirSize([string]$Path) {
    $sum = 0
    foreach ($f in (Get-ChildItem -LiteralPath $Path -Recurse -Force -ErrorAction SilentlyContinue)) {
        if (-not $f.PSIsContainer) { $sum += $f.Length }
    }
    return $sum
}
function Copy-Safe {   # копия с одной попыткой снять ReadOnly у назначения
    param([string]$Source, [string]$Dest)
    if (Test-Path -LiteralPath $Dest) {
        $i = Get-Item -LiteralPath $Dest -Force
        if ($i.Attributes -band [IO.FileAttributes]::ReadOnly) { $i.Attributes = $i.Attributes -band (-bnot [IO.FileAttributes]::ReadOnly) }
    }
    Copy-Item -LiteralPath $Source -Destination $Dest -Force
}
function Invoke-TakeOwnership([string]$Path) {
    # только для конкретного файла, к которому отказан доступ; вызывается после явного подтверждения
    & takeown.exe /F $Path /A | Out-Null
    & icacls.exe $Path /Grant 'Administrators:F' | Out-Null
}
function Invoke-RegExport {
    param([string]$Key, [string]$File)
    & reg.exe export "$Key" "$File" /y | Out-Null
    return ($LASTEXITCODE -eq 0)
}
function Read-State([string]$File) {
    $h = @{}
    if (Test-Path -LiteralPath $File -PathType Leaf) {
        foreach ($ln in (Get-Content -LiteralPath $File)) {
            $i = $ln.IndexOf('=')
            if ($i -gt 0) { $h[$ln.Substring(0, $i)] = $ln.Substring($i + 1) }
        }
    }
    return $h
}
function Write-State([string]$File, [hashtable]$State) {
    $sb = New-Object System.Text.StringBuilder
    foreach ($k in ($State.Keys | Sort-Object)) { [void]$sb.AppendFormat('{0}={1}', $k, $State[$k]).Append("`r`n") }
    [IO.File]::WriteAllText($File, $sb.ToString(), [Text.Encoding]::UTF8)
}
function Get-BackupStatePath { Join-Path (Join-Path $env:SystemDrive $script:BackupRootName) 'current.txt' }
function Get-CurrentState {
    $cur = Get-BackupStatePath
    if (-not (Test-Path -LiteralPath $cur -PathType Leaf)) { return @{ '_dir' = $null } }
    $dir = ([IO.File]::ReadAllText($cur)).Trim()
    $st = Read-State (Join-Path $dir 'state.txt')
    $st['_dir'] = $dir
    return $st
}
function Restart-Elevated {
    param([string]$ScriptPath, [hashtable]$Params)
    $a = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', ('"{0}"' -f $ScriptPath))
    foreach ($k in $Params.Keys) {
        $v = $Params[$k]
        if ($v -is [System.Management.Automation.SwitchParameter]) { if ($v.IsPresent) { $a += "-$k" } }
        elseif ($v -is [bool]) { if ($v) { $a += "-$k" } else { $a += ('-{0}:$false' -f $k) } }
        elseif ($null -ne $v -and "$v" -ne '') { $a += ('-{0} "{1}"' -f $k, $v) }
    }
    $a += '-Elevated'; $a += '-Pause'
    Write-Log 'Требуются права администратора - запрос UAC...' 'Yellow'
    try {
        $p = Start-Process -FilePath (Join-Path (Get-System32) 'WindowsPowerShell\v1.0\powershell.exe') -ArgumentList ($a -join ' ') -Verb RunAs -Wait -PassThru
        return $p.ExitCode
    } catch {
        Write-Log ('Не удалось повысить права: ' + $_.Exception.Message) 'Red'
        return 1
    }
}
function New-LibraryBlock {
    # блок описания библиотеки для libraryfolders.vdf в формате клиента Steam (пути экранированы двойным бэкслешем)
    param([string]$Index, [string]$LibPath, [string]$ContentId, [string]$TotalSize, [string]$SizeOnDisk, [string]$NL = "`r`n")
    $nl = $NL
    $sb = New-Object System.Text.StringBuilder
    [void]$sb.Append("`t`"$Index`"$nl`t{$nl")
    [void]$sb.Append("`t`t`"path`"`t`t`"" + $LibPath.Replace('\', '\\') + "`"$nl")
    [void]$sb.Append("`t`t`"label`"`t`t`"`"$nl")
    [void]$sb.Append("`t`t`"contentid`"`t`t`"$ContentId`"$nl")
    [void]$sb.Append("`t`t`"totalsize`"`t`t`"$TotalSize`"$nl")
    [void]$sb.Append("`t`t`"update_clean_bytes_tally`"`t`t`"0`"$nl")
    [void]$sb.Append("`t`t`"time_last_update_verified`"`t`t`"0`"$nl")
    [void]$sb.Append("`t`t`"apps`"$nl`t`t{$nl")
    [void]$sb.Append("`t`t`t`"$($script:AppId)`"`t`t`"$SizeOnDisk`"$nl")
    [void]$sb.Append("`t`t}$nl`t}$nl")
    return $sb.ToString()
}
function New-ContentId {
    $r = New-Object System.Random ((Get-Date).Ticks -band [int]::MaxValue)
    return [string]([int64]$r.Next(100000, 999999) * 1000000000L + [int64]$r.Next(100000000, 999999999))
}
function Test-VdfHasPath {
    param([string]$Text, [string]$LibPath)
    return ($Text.IndexOf('"' + $LibPath.Replace('\', '\\') + '"') -ge 0)
}
function Remove-VdfLibraryBlock {
    # удаляет блок {...}, содержащий "path" "<LibPath>"; возвращает новый текст
    param([string]$Text, [string]$LibPath)
    $needle = '"' + $LibPath.Replace('\', '\\') + '"'
    $i = $Text.IndexOf($needle)
    if ($i -lt 0) { return $Text }
    $open = $Text.LastIndexOf('{', $i)
    $lineStart = $Text.LastIndexOf("`n", $open) + 1
    $hdr = $Text.LastIndexOf("`n", [Math]::Max(0, $lineStart - 2)) + 1
    $depth = 0; $j = $open
    while ($j -lt $Text.Length) {
        $c = $Text[$j]
        if ($c -eq '{') { $depth++ } elseif ($c -eq '}') { $depth--; if ($depth -eq 0) { break } }
        $j++
    }
    $end = $Text.IndexOf("`n", $j) + 1
    if ($end -le 0) { $end = $Text.Length }
    return $Text.Remove($hdr, $end - $hdr)
}

# --- нативные вызовы для теста загрузки шимов (Add-Type, C# 2.0/3.5) ---
function Initialize-Native {
    if (-not ('KitNative' -as [type])) {
        Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class KitNative {
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    public static extern IntPtr LoadLibraryW(string lpFileName);
    [DllImport("kernel32.dll", SetLastError = true, CharSet = CharSet.Ansi, ExactSpelling = true)]
    public static extern IntPtr GetProcAddressA(IntPtr hModule, string lpProcName);
    [DllImport("kernel32.dll", SetLastError = true, ExactSpelling = true)]
    public static extern IntPtr GetProcAddressO(IntPtr hModule, IntPtr lpProcName);
    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern bool FreeLibrary(IntPtr hModule);
}
"@
    }
}
function Test-Exports {
    # грузит DLL и проверяет, что каждая функция/ординал резолвится (форварды разрешаются лоадером)
    param([string]$DllPath, [string[]]$Functions, [int[]]$Ordinals)
    $res = @()
    $h = [KitNative]::LoadLibraryW($DllPath)
    if ($h -eq [IntPtr]::Zero) {
        $err = [Runtime.InteropServices.Marshal]::GetLastWin32Error()
        return ,@(('FAIL|LoadLibrary: ошибка ' + $err + $(if ($err -eq 126) { ' (не найдена DLL-зависимость)' } else { '' })))
    }
    try {
        foreach ($f in $Functions) {
            $p = [KitNative]::GetProcAddressA($h, $f)
            if ($p -eq [IntPtr]::Zero) { $res += ('FAIL|' + $f + ': не найдена (ошибка ' + [Runtime.InteropServices.Marshal]::GetLastWin32Error() + ')') }
        }
        foreach ($o in $Ordinals) {
            $p = [KitNative]::GetProcAddressO($h, [IntPtr]$o)
            if ($p -eq [IntPtr]::Zero) { $res += ('FAIL|#' + $o + ': не найден') }
        }
    } finally { [void][KitNative]::FreeLibrary($h) }
    return ,@($res)
}
function Get-VerifyTables {
    $t = @{}
    $t['api-ms-win-eventing-classicprovider-l1-1-0.dll'] = @('RegisterTraceGuidsW', 'UnregisterTraceGuids', 'GetTraceLoggerHandle', 'GetTraceEnableLevel', 'GetTraceEnableFlags', 'TraceMessage')
    $t['api-ms-win-eventing-provider-l1-1-0.dll'] = @('EventRegister', 'EventUnregister', 'EventSetInformation', 'EventWriteTransfer')
    $t['api-ms-win-core-version-l1-1-0.dll'] = @('VerQueryValueW', 'GetFileVersionInfoSizeExW', 'GetFileVersionInfoExW')
    $t['api-ms-win-core-libraryloader-l1-2-0.dll'] = @('DisableThreadLibraryCalls')
    $t['api-ms-win-core-winrt-l1-1-0.dll'] = @('RoGetActivationFactory')
    $t['api-ms-win-core-winrt-string-l1-1-0.dll'] = @('WindowsCompareStringOrdinal', 'WindowsCreateString', 'WindowsCreateStringReference', 'WindowsDeleteString', 'WindowsDeleteStringBuffer', 'WindowsDuplicateString', 'WindowsGetStringLen', 'WindowsGetStringRawBuffer', 'WindowsIsStringEmpty', 'WindowsPreallocateStringBuffer', 'WindowsPromoteStringBuffer', 'WindowsStringHasEmbeddedNull', 'WindowsConcatString')
    return $t
}
function Get-Ws2fxImports {
    return @('WSARecvFrom', 'WSAIoctl', 'WSAGetOverlappedResult', 'WSASendTo', 'gethostname', 'socket', 'getaddrinfo', 'GetAddrInfoExW', 'GetAddrInfoExOverlappedResult', 'freeaddrinfo', 'FreeAddrInfoExW', 'setsockopt', 'WSACleanup', 'getsockname', 'ioctlsocket', 'closesocket', 'bind', 'WSAGetLastError', 'inet_ntop', 'WSAStartup', 'getsockopt')
}
function Get-Ws2fxOrdinals { return @(2, 3, 6, 7, 10, 21, 23, 57, 111, 115, 116) }

function Get-PartyWinBytes {
    # Патч имени импорта в PartyWin.dll: 12 байт "WS2_32.dll\0\0" -> "ws2fx.dll\0\0\0" (обратимо: указать -To 'WS2_32.dll').
    # Строка должна быть единственной в файле, иначе $null. Возвращает массив байт (файл не пишет).
    param([string]$Path, [string]$To)
    $bytes = [IO.File]::ReadAllBytes($Path)
    $s = [Text.Encoding]::GetEncoding(28591).GetString($bytes)
    # ВАЖНО: запятая в PowerShell приоритетнее "+", поэтому каждый элемент обязан быть в своих скобках
    $needles = @(('WS2_32.dll' + [char]0), ('ws2_32.dll' + [char]0), ('ws2fx.dll' + [char]0))
    $hit = -1; $from = $null
    foreach ($n in $needles) {
        $k = $s.IndexOf($n, [StringComparison]::Ordinal)
        if ($k -ge 0) { if ($hit -ge 0) { return $null }; $hit = $k; $from = $n }
    }
    if ($hit -lt 0 -or $hit + 12 -gt $bytes.Length) { return $null }
    if ($from -eq ($To + [char]0)) { return ,$bytes }
    $rep = [Text.Encoding]::ASCII.GetBytes($To + [char]0 + [char]0 + [char]0)
    [Array]::Copy($rep, 0, $bytes, $hit, 12)
    return ,$bytes
}
function Write-BytesKeepTime([string]$Path, [byte[]]$Bytes) {
    $t = (Get-Item -LiteralPath $Path).LastWriteTimeUtc
    [IO.File]::WriteAllBytes($Path, $Bytes)
    [IO.File]::SetLastWriteTimeUtc($Path, $t)
}

function Invoke-Verify {
    # Проверка установленного окружения. Возвращает число FAIL. Сообщения - через Add-Result (общий лог).
    param([string]$LibPath)
    $sys32 = Get-System32
    $game = Join-Path $LibPath $script:GameDirRel
    $nFail = 0
    Write-Log ''; Write-Log '=== ПРОВЕРКА ===' 'Cyan'
    try { Initialize-Native; $native = $true } catch { $native = $false; Add-Result 'WARN' ('Add-Type недоступен, тест загрузки пропущен: ' + $_.Exception.Message) }
    $tables = Get-VerifyTables
    foreach ($n in $script:ShimNames) {
        $p = Join-Path $sys32 $n
        $st = Test-FileHash $p $script:ShimHash[$n]
        $msg = ('System32\{0}: {1}' -f $n, $st)
        if ($st -ne 'OK') { Add-Result 'FAIL' $msg; $nFail++; continue }
        if ($native) {
            $bad = Test-Exports $p $tables[$n] @()
            if ($bad.Count -gt 0) { foreach ($b in $bad) { Add-Result 'FAIL' ($n + ': ' + $b); $nFail++ } }
            else { Add-Result 'OK' ($msg + ', функций ' + $tables[$n].Count + ' - все резолвятся') }
        } else { Add-Result 'OK' $msg }
    }
    $st = Test-FileHash (Join-Path $sys32 $script:WinrtOrigName) $script:HashWinrtOrig
    if ($st -eq 'OK') { Add-Result 'OK' ('System32\' + $script:WinrtOrigName + ': эталон (исходный WDDM2Win7-файл)') } else { Add-Result 'FAIL' ('System32\' + $script:WinrtOrigName + ': ' + $st); $nFail++ }
    $st = Test-FileHash (Join-Path $sys32 'p_olb.dll') $script:HashPolb
    if ($st -eq 'OK') { Add-Result 'OK' 'System32\p_olb.dll: Second System 3.4.5, эталон' } elseif ($st -eq 'DIFF') { Add-Result 'WARN' ('System32\p_olb.dll: другой версии (хеш ' + (Get-Sha256 (Join-Path $sys32 'p_olb.dll')).Substring(0, 16) + ')') } else { Add-Result 'FAIL' 'System32\p_olb.dll отсутствует'; $nFail++ }
    foreach ($d in 'ucrtbase.dll', 'api-ms-win-crt-runtime-l1-1-0.dll', 'msvcp140.dll', 'msvcp140_1.dll', 'concrt140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll') {
        if (Test-Path -LiteralPath (Join-Path $sys32 $d)) { Add-Result 'OK' ('System32\' + $d + ': есть') } else { Add-Result 'FAIL' ('System32\' + $d + ' отсутствует (нужны Universal CRT и VC++ 2015-2022 Redist x64)'); $nFail++ }
    }
    if ($native) {
        $bad = @()
        $bad += Test-Exports (Join-Path $sys32 'advapi32.dll') $tables['api-ms-win-eventing-classicprovider-l1-1-0.dll'] $tables['api-ms-win-eventing-provider-l1-1-0.dll'] @()
        $bad += Test-Exports (Join-Path $sys32 'version.dll') @('VerQueryValueW', 'GetFileVersionInfoSizeW', 'GetFileVersionInfoW') @()
        $bad += Test-Exports (Join-Path $sys32 'kernel32.dll') @('DisableThreadLibraryCalls') @()
        if ($bad.Count -gt 0) { foreach ($b in $bad) { Add-Result 'FAIL' ('системная функция: ' + $b); $nFail++ } } else { Add-Result 'OK' 'функции advapi32/version/kernel32 для форвардов: на месте' }
    }
    Add-Result 'INFO' ('графика: dxgi.dll v' + (Get-FileVersion (Join-Path $sys32 'dxgi.dll')) + ', d3d11.dll v' + (Get-FileVersion (Join-Path $sys32 'd3d11.dll')))

    # --- игра ---
    $exe = Join-Path $game 'AoE2DE_s.exe'
    $v = Get-FileVersion $exe
    if ($v -eq $script:GameVersion) { Add-Result 'OK' ('AoE2DE_s.exe: ' + $v) } else { Add-Result 'FAIL' ('AoE2DE_s.exe: ' + $(if ($v) { $v } else { 'НЕ НАЙДЕН' }) + ', ожидался ' + $script:GameVersion); $nFail++ }
    foreach ($f in 'steam_api64.dll', 'BugSplat64.dll', 'libHttpClient.Win32.dll', 'xinput1_4.dll', 'API-MS-WIN-CORE-WINRT-ERROR-L1-1-1.dll', 'BattleServer\BattleServer.exe') {
        if (Test-Path -LiteralPath (Join-Path $game $f)) { Add-Result 'OK' ('игра\' + $f + ': есть') } else { Add-Result 'FAIL' ('игра\' + $f + ' отсутствует (копия неполная?)'); $nFail++ }
    }
    $ws = Join-Path $game 'ws2fx.dll'
    $st = Test-FileHash $ws $script:HashWs2fx
    if ($st -eq 'OK') {
        $ok = $true
        if ($native) {
            $bad = Test-Exports $ws (Get-Ws2fxImports) (Get-Ws2fxOrdinals)
            if ($bad.Count -gt 0) { foreach ($b in $bad) { Add-Result 'FAIL' ('ws2fx.dll: ' + $b); $nFail++ }; $ok = $false }
        }
        if ($ok) { Add-Result 'OK' 'ws2fx.dll: эталон, все импорты PartyWin и ординалы WS2_32 резолвятся' }
    } else { Add-Result 'FAIL' ('ws2fx.dll: ' + $st); $nFail++ }
    $ai = Join-Path $game 'steam_appid.txt'
    if ((Test-Path -LiteralPath $ai) -and (([IO.File]::ReadAllText($ai)).Trim() -eq $script:AppId)) { Add-Result 'OK' 'steam_appid.txt: 813780' } else { Add-Result 'WARN' 'steam_appid.txt отсутствует или не 813780 (для запуска через Launch-файл не критично)' }
    $pw = Join-Path $game 'PartyWin.dll'
    $hp = Test-FileHash $pw $script:HashPartyPatched; $ho = Test-FileHash $pw $script:HashPartyOrig
    if ($hp -eq 'OK') { Add-Result 'OK' 'PartyWin.dll: пропатчен (ws2fx.dll), SHA-256 = эталон' }
    elseif ($ho -eq 'OK') { Add-Result 'FAIL' 'PartyWin.dll: НЕ патчен (импорт WS2_32.dll) - игра упадёт с 0xC0000139'; $nFail++ }
    else {
        $b = [Text.Encoding]::GetEncoding(28591).GetString([IO.File]::ReadAllBytes($pw))
        if ($b.IndexOf('ws2fx.dll' + [char]0) -ge 0 -and $b.IndexOf('WS2_32.dll' + [char]0) -lt 0) { Add-Result 'WARN' 'PartyWin.dll: патч применён, но файл другого билда (SHA-256 не эталон)' }
        else { Add-Result 'FAIL' 'PartyWin.dll: неизвестное состояние'; $nFail++ }
    }
    # --- библиотека ---
    $acf = Join-Path $LibPath ('steamapps\appmanifest_' + $script:AppId + '.acf')
    if (Test-Path -LiteralPath $acf) {
        $t = [IO.File]::ReadAllText($acf)
        $bid = 'есть'; if ($t -match '"buildid"\s+"(\d+)"') { $bid = 'buildid ' + $Matches[1] }
        if ($t -match '"AutoUpdateBehavior"\s+"1"') { Add-Result 'OK' ('манифест: ' + $bid + ', обновление только по запросу') }
        else { Add-Result 'WARN' ('манифест: ' + $bid + ', включено автообновление - при выходе нового билда Steam может перезаписать патч PartyWin.dll (запустите 01_install ещё раз)') }
    } else { Add-Result 'FAIL' 'манифест appmanifest_813780.acf отсутствует в библиотеке'; $nFail++ }
    $steam = Get-SteamDir
    $vdf = Join-Path $steam 'config\libraryfolders.vdf'
    if ((Test-Path -LiteralPath $vdf) -and (Test-VdfHasPath ([IO.File]::ReadAllText($vdf)) $LibPath)) { Add-Result 'OK' 'libraryfolders.vdf: библиотека прописана' } else { Add-Result 'WARN' 'libraryfolders.vdf: библиотека не прописана (запуск через Launch-файл работает и так; для запуска из клиента Steam добавьте папку: Хранилище -> Добавить папку)' }
    $kLm = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'
    try { $ui = (Get-ItemProperty -Path $kLm -Name DontShowUI -ErrorAction SilentlyContinue).DontShowUI } catch { $ui = $null }
    Add-Result 'INFO' ('WER: DontShowUI=' + $ui + '; папка дампов крашей: ' + (Join-Path $LibPath '_crashdumps'))
    Write-Log ('ПРОВЕРКА: ' + $(if ($nFail -eq 0) { 'ошибок нет' } else { 'ОШИБОК: ' + $nFail })) $(if ($nFail -eq 0) { 'Green' } else { 'Red' })
    return $nFail
}
