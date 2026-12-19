# diagnose.ps1 - ТОЛЬКО ЧТЕНИЕ. Собирает факты о системе и сравнивает с эталоном (рабочий гость ВМ, 19.12.2026).
# Ничего не изменяет. Отчёт пишется в logs\diagnose_<дата>.txt - его можно прислать для разбора.
param(
    [string]$LibPath = '',
    [string]$SrcPath = '',
    [switch]$Quiet
)
$KitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $KitRoot 'lib\kit_lib.ps1')
$script:KitHome = $KitRoot
Start-Log 'diagnose'
$sys32 = Get-System32
$problems = New-Object System.Collections.ArrayList
$warnings = New-Object System.Collections.ArrayList

Write-Log '' 'Cyan'
Write-Log '=== ДИАГНОСТИКА Windows 7 для AoE2DE 57257 (только чтение, ничего не меняется) ===' 'Cyan'
Write-Log ('Комплект ' + $script:KitVersion + ', папка: ' + $KitRoot)

# --- 1. система ---
$os = Get-WmiObject Win32_OperatingSystem
$is64 = ([IntPtr]::Size -eq 8)
Write-Log ('ОС: {0} {1}, версия {2}, 64-разрядная: {3}' -f $os.Caption, $os.CSDVersion, $os.Version, $is64)
Write-Log ('PowerShell: ' + $PSVersionTable.PSVersion.ToString() + '; пользователь: ' + $env:USERNAME + '; права администратора сейчас: ' + (Test-IsAdmin))
if (-not ($os.Version -like '6.1.*')) { [void]$problems.Add('ОС не Windows 7 (NT 6.1): шимы и патч проверялись только на Win7 SP1 x64.') }
if (-not $is64) { [void]$problems.Add('Система не 64-разрядная: комплект содержит только x64-шимы.') }

# --- 2. Steam ---
$steam = Get-SteamDir
if ($steam) { Write-Log ('Steam: ' + $steam) } else { Write-Log 'Steam: НЕ НАЙДЕН (нет HKCU\Software\Valve\Steam\SteamPath)' 'Red'; [void]$problems.Add('Steam-клиент не найден.') }
$vdf = $null; $vdfText = $null
if ($steam) {
    $vdf = Join-Path $steam 'config\libraryfolders.vdf'
    if (Test-Path -LiteralPath $vdf) { $vdfText = [IO.File]::ReadAllText($vdf) }
    foreach ($n in 'steam.exe', 'steam.dll', 'steamclient64.dll') {
        Write-Log ('  {0,-20} {1}' -f $n, $(if (Test-Path -LiteralPath (Join-Path $steam $n)) { 'есть' } else { 'НЕТ' }))
    }
}

# --- цель и источник игры ---
if (-not $LibPath) { $LibPath = Get-DefaultLibPath }
$LibPath = $LibPath.TrimEnd('\')
$gameDst = Join-Path $LibPath $script:GameDirRel
$cands = New-Object System.Collections.ArrayList
foreach ($c0 in @($SrcPath, 'D:\SteamLibrary\steamapps\common\AoE2DE', $(if ($steam) { Join-Path $steam 'steamapps\common\AoE2DE' }), (Join-Path $env:SystemDrive 'AoE2Lib\steamapps\common\AoE2DE'))) {
    if ($c0 -and -not ($cands -contains $c0)) { [void]$cands.Add($c0) }
}
if ($vdfText) {
    foreach ($m in [regex]::Matches($vdfText, '"path"\s+"([^"]+)"')) {
        $c0 = ($m.Groups[1].Value.Replace('\\', '\')) + '\steamapps\common\AoE2DE'
        if (-not ($cands -contains $c0)) { [void]$cands.Add($c0) }
    }
}
$src = $null; $inPlace = $false
Write-Log ''; Write-Log '--- Копии игры ---'
foreach ($c in $cands) {
    $exe = Join-Path $c 'AoE2DE_s.exe'
    if (Test-Path -LiteralPath $exe) {
        $ver = Get-FileVersion $exe
        $pw = Join-Path $c 'PartyWin.dll'; $hp = Test-FileHash $pw $script:HashPartyPatched
        $st = 'PartyWin.dll: оригинал'; if ($hp -eq 'OK') { $st = 'PartyWin.dll: УЖЕ ПАТЧЕНЫЙ (копия для Win7)' }
        $tag = ''; if ($c -eq $gameDst) { $tag = '  <- это целевая библиотека' }
        Write-Log ('  {0}{1}' -f $c, $tag)
        Write-Log ('      AoE2DE_s.exe {0}; {1}; ws2fx.dll: {2}' -f $ver, $st, $(if (Test-Path -LiteralPath (Join-Path $c 'ws2fx.dll')) { 'есть' } else { 'нет' }))
        if ($ver -eq $script:GameVersion -and -not $src) { if ($c -eq $gameDst) { $inPlace = $true; $src = $c } else { $src = $c } }
    }
}
if (-not $src) {
    $any = $false
    foreach ($c in $cands) { if (Test-Path -LiteralPath (Join-Path $c 'AoE2DE_s.exe')) { $any = $true } }
    if (-not $any) { [void]$problems.Add('Игра AoE2DE не найдена. Укажите путь: 00_diagnose.cmd -SrcPath "<папка с AoE2DE_s.exe>".') }
    else { [void]$problems.Add('Найденная копия игры - не билд 101.103.57257.0. Шимы собраны под импорты именно этого билда.') }
} elseif ($inPlace) { Write-Log 'Игра уже находится в целевой библиотеке - копирование не требуется.' 'Green' }
else { Write-Log ('Источник для копии: ' + $src) 'Green' }
$srcRoot = $null; $acfSrc = $null; $sizeOnDisk = 0; $buildId = '?'
if ($src) {
    $srcRoot = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $src))
    $acfSrc = Join-Path $srcRoot ('steamapps\appmanifest_' + $script:AppId + '.acf')
    if (Test-Path -LiteralPath $acfSrc) {
        $t = [IO.File]::ReadAllText($acfSrc)
        $m = [regex]::Match($t, '"SizeOnDisk"\s+"(\d+)"'); if ($m.Success) { $sizeOnDisk = [int64]$m.Groups[1].Value }
        $m = [regex]::Match($t, '"buildid"\s+"(\d+)"'); if ($m.Success) { $buildId = $m.Groups[1].Value }
        Write-Log ('Манифест: {0} (buildid {1}, {2:N1} ГБ)' -f $acfSrc, $buildId, ($sizeOnDisk / 1GB))
    } else { Write-Log 'Манифест appmanifest_813780.acf не найден - будет использован шаблон из комплекта' 'Yellow' }
}

# --- 4. System32 ---
Write-Log ''; Write-Log '--- System32: наши шимы (0 = ещё не установлены) ---'
try { Initialize-Native; $native = $true } catch { $native = $false; Write-Log ('Add-Type недоступен: ' + $_.Exception.Message) 'Yellow' }
foreach ($n in $script:ShimNames) {
    $s = Test-FileHash (Join-Path $sys32 $n) $script:ShimHash[$n]
    $extra = ''
    if ($s -eq 'DIFF') { $extra = ' (чужой файл, хеш ' + (Get-Sha256 (Join-Path $sys32 $n)).Substring(0, 16) + ' - будет сохранён в бэкап)' }
    Write-Log ('  {0,-50} {1}{2}' -f $n, $s, $extra)
}
Write-Log '--- System32: зависимости ---'
$rows = @(
    @($script:WinrtOrigName, $script:HashWinrtOrig, 'исходный WDDM2Win7 api-ms-win-core-winrt-string (цель форвардов шима)'),
    @('p_olb.dll', $script:HashPolb, 'Second System 3.4.5 (RoGetActivationFactory, WindowsConcatString)'),
    @('ucrtbase.dll', $null, 'Universal CRT'),
    @('api-ms-win-crt-runtime-l1-1-0.dll', $null, 'Universal CRT'),
    @('msvcp140.dll', $null, 'VC++ 2015-2022'),
    @('msvcp140_1.dll', $null, 'VC++ 2015-2022'),
    @('concrt140.dll', $null, 'VC++ 2015-2022'),
    @('vcruntime140.dll', $null, 'VC++ 2015-2022'),
    @('vcruntime140_1.dll', $null, 'VC++ 2015-2022'),
    @('advapi32.dll', $null, 'системная'),
    @('version.dll', $null, 'системная'),
    @('k32wrp.dll', $null, 'стек WDDM2Win7'),
    @('ntwrp.dll', $null, 'стек WDDM2Win7'),
    @('d3dst.dll', $null, 'стек WDDM2Win7'),
    @('vrwrp.dll', $null, 'стек WDDM2Win7'),
    @('msvcwr.dll', $null, 'стек WDDM2Win7')
)
foreach ($r in $rows) {
    $p = Join-Path $sys32 $r[0]
    $st = 'MISSING'; $note = ''
    if (Test-Path -LiteralPath $p) {
        $st = 'есть'
        if ($r[1]) { $h = Test-FileHash $p $r[1]; if ($h -eq 'OK') { $note = ' = эталон' } else { $note = ' , хеш ' + (Get-Sha256 $p).Substring(0, 16) + ' (не эталон)' } }
        else { $v = Get-FileVersion $p; if ($v) { $note = ' v' + $v } }
    }
    Write-Log ('  {0,-42} {1,-8}{2}   ; {3}' -f $r[0], $st, $note, $r[2])
    $req = @('ucrtbase.dll', 'api-ms-win-crt-runtime-l1-1-0.dll', 'msvcp140.dll', 'msvcp140_1.dll', 'concrt140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll', 'advapi32.dll', 'version.dll')
    if ($st -eq 'MISSING' -and ($req -contains $r[0])) { [void]$problems.Add('В System32 нет ' + $r[0] + ' - без него игра не загрузится (нужны Universal CRT и VC++ 2015-2022 Redist для x64).') }
}
$dx = Get-FileVersion (Join-Path $sys32 'dxgi.dll'); $d11 = Get-FileVersion (Join-Path $sys32 'd3d11.dll')
Write-Log ('  dxgi.dll v{0}; d3d11.dll v{1}' -f $dx, $d11)
if (-not ($dx -like '10.*')) { [void]$warnings.Add('dxgi.dll не версии 10.x: графический стек отличается от эталона ВМ (там WDDM2Win7). Игра использует D3D11 - возможны свои особенности рендера.') }
if ($native) {
    $fx = Test-Exports (Join-Path $sys32 'advapi32.dll') @('EventRegister', 'EventUnregister', 'EventSetInformation', 'EventWriteTransfer', 'RegisterTraceGuidsW', 'UnregisterTraceGuids', 'GetTraceLoggerHandle', 'GetTraceEnableLevel', 'GetTraceEnableFlags', 'TraceMessage') @()
    $fv = Test-Exports (Join-Path $sys32 'version.dll') @('VerQueryValueW', 'GetFileVersionInfoSizeW', 'GetFileVersionInfoW') @()
    $fk = Test-Exports (Join-Path $sys32 'kernel32.dll') @('DisableThreadLibraryCalls') @()
    $all = @($fx) + @($fv) + @($fk)
    if ($all.Count -eq 0) { Write-Log '  функции advapi32/version/kernel32, нужные шимам: все на месте' 'Green' }
    else { foreach ($x in $all) { Write-Log ('  ' + $x) 'Red'; [void]$problems.Add('Системная функция отсутствует: ' + $x) } }
    if (Test-Path -LiteralPath (Join-Path $sys32 'p_olb.dll')) {
        $fp = Test-Exports (Join-Path $sys32 'p_olb.dll') @('RoGetActivationFactory', 'WindowsConcatString') @()
        if ($fp.Count -eq 0) { Write-Log '  p_olb.dll: RoGetActivationFactory и WindowsConcatString резолвятся' 'Green' }
        else { foreach ($x in $fp) { Write-Log ('  p_olb.dll ' + $x) 'Red'; [void]$problems.Add('p_olb.dll в System32 не содержит нужных функций. Установлен ли Second System 3.4.5?') } }
    }
}
$ssDir = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'SecondSystem'
$ssPath = $null
try { $ssPath = (Get-ItemProperty -Path 'HKCU:\Software\LSC\SecondSystem' -Name SecondSystemPath -ErrorAction SilentlyContinue).SecondSystemPath } catch { }
Write-Log ('Second System: папка {0} {1}; запись HKCU\Software\LSC\SecondSystem: {2}' -f $ssDir, $(if (Test-Path -LiteralPath (Join-Path $ssDir 'SecondSystem.exe')) { 'есть' } else { 'НЕТ' }), $(if ($ssPath) { 'есть' } else { 'НЕТ' }))
if (-not (Test-Path -LiteralPath (Join-Path $sys32 'p_olb.dll'))) { [void]$warnings.Add('p_olb.dll отсутствует в System32 - будет скопирован из комплекта (модуль Second System 3.4.5). Steam-клиент в Win7 без Second System, скорее всего, не работает - тогда сначала установите SS.') }

# --- 5. процессы, место, цель ---
Write-Log ''
$run = Get-RunningGameProcesses
Write-Log ('Запущены: ' + $(if ($run) { ($run -join ', ') + '  <- перед установкой закройте Steam и игру' } else { 'Steam и игра не запущены (можно устанавливать)' }))
Write-Log ('Папка отдельной библиотеки Win7: ' + $LibPath + '  (сейчас ' + $(if (Test-Path -LiteralPath $LibPath) { 'существует' } else { 'не существует' }) + ')')
$drv = Get-DriveInfo $LibPath
if ($inPlace -or -not $src) {
    if ($inPlace) { Write-Log 'Копирование игры не требуется: она уже в целевой библиотеке.' }
} else {
    if (-not $sizeOnDisk) { Write-Log 'Подсчёт размера игры...'; $sizeOnDisk = Get-DirSize $src }
    $need = [int64]($sizeOnDisk * 1.05) + 1GB
    if ($drv) {
        Write-Log ('Диск {0}: свободно {1:N1} ГБ, нужно около {2:N1} ГБ ({3})' -f $drv.Name, ($drv.AvailableFreeSpace / 1GB), ($need / 1GB), $drv.DriveFormat)
        if ($drv.DriveType -ne 'Fixed') { [void]$problems.Add('Целевой диск не фиксированный (съёмный/сетевой): ' + $drv.Name) }
        if ($drv.AvailableFreeSpace -lt $need) { [void]$problems.Add(('Не хватает места на {0}: свободно {1:N1} ГБ, нужно {2:N1} ГБ. Укажите другой диск: -LibPath "X:\AoE2Lib".' -f $drv.Name, ($drv.AvailableFreeSpace / 1GB), ($need / 1GB))) }
    } else { [void]$warnings.Add('Не удалось определить диск для ' + $LibPath) }
}

# --- итог ---
Write-Log ''; Write-Log '=== ИТОГ ДИАГНОСТИКИ ===' 'Cyan'
if (-not (Test-IsAdmin)) { Write-Log 'Права администратора сейчас отсутствуют - это нормально: 01_install.cmd сам запросит повышение (UAC).' 'Yellow' }
if ($problems.Count -eq 0) { Write-Log ('ГОТОВО К УСТАНОВКЕ: ' + $LibPath) 'Green' }
else { foreach ($p in $problems) { Write-Log ('ПРОБЛЕМА: ' + $p) 'Red' } }
foreach ($w in $warnings) { Write-Log ('ВНИМАНИЕ: ' + $w) 'Yellow' }
if ($vdfText) { Write-Log ''; Write-Log '--- libraryfolders.vdf (как есть) ---'; foreach ($ln in ($vdfText -split "`r?`n")) { Write-Log ('  ' + $ln) } }
Write-Log ''; Write-Log ('Отчёт сохранён: ' + $script:LogFile)
if ($problems.Count -gt 0) { exit 2 }
exit 0
