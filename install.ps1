# install.ps1 - перенос рабочего окружения AoE2DE 57257 (Win7 SP1 x64) на эту машину.
# Делает (всё откатывается через 03_uninstall.cmd):
#   1) 6 shim-DLL в System32 (+ сохранение исходного api-ms-win-core-winrt-string-l1-1-0.dll как ...-orig.dll, + p_olb.dll если нет)
#   2) отдельную библиотеку Steam с копией игры: ws2fx.dll, steam_appid.txt, патч PartyWin.dll (WS2_32.dll -> ws2fx.dll), манифест
#   3) запись библиотеки в libraryfolders.vdf клиента Steam (Steam должен быть закрыт - закрывается сам)
#   4) диагностику крашей WER (LocalDumps для AoE2DE_s.exe + DontShowUI) - отключается ключом -NoWer
#   5) Launch-файл в корне библиотеки и ярлык на рабочем столе (-NoDesktop - без ярлыка)
# Исходная установка игры (D:\SteamLibrary) НЕ изменяется.
param(
    [string]$LibPath = '',
    [string]$SrcPath = '',
    [switch]$SkipCopy,
    [switch]$NoWer,
    [switch]$NoDesktop,
    [switch]$DryRun,
    [switch]$Yes,
    [switch]$Elevated,
    [switch]$Pause
)
$KitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $KitRoot 'lib\kit_lib.ps1')
$script:KitHome = $KitRoot
Start-Log 'install'

if (-not (Test-IsAdmin)) {
    if ($Elevated) { Write-Log 'Права администратора не получены - установка невозможна.' 'Red'; exit 1 }
    $code = Restart-Elevated $MyInvocation.MyCommand.Path $PSBoundParameters
    exit $code
}

$sys32 = Get-System32
$fail = New-Object System.Collections.ArrayList
$state = @{}

function Save-State([string]$Dir) {
    Write-State (Join-Path $Dir 'state.txt') $state
    [IO.File]::WriteAllText((Get-BackupStatePath), $Dir, [Text.Encoding]::UTF8)
}

function Set-SystemFile {
    param([string]$Source, [string]$Dest, [string]$Expected, [string]$BackupDir, [string]$Key, [string]$Adopt)   # Adopt: 'added' | 'renamed'
    $leaf = Split-Path -Leaf $Dest
    $st = Test-FileHash $Dest $Expected
    if ($st -eq 'OK') {
        if (-not $state.ContainsKey($Key)) { $state[$Key] = $Adopt; $script:stateChanged = $true }
        Write-Log ('  {0,-50} уже установлен' -f $leaf)
        return $true
    }
    if ($DryRun) { Write-Log ('  {0,-50} будет: {1}' -f $leaf, $(if ($st -eq 'MISSING') { 'добавлен' } else { 'заменён (исходный - в бэкап)' })); return $true }
    $rec = 'added'
    if ($st -eq 'DIFF') {
        if (-not (Test-Path -LiteralPath $BackupDir)) { New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null }
        $bkf = Join-Path $BackupDir ($leaf + '.' + (Get-Date -Format 'HHmmss') + '.orig')
        Copy-Safe $Dest $bkf
        $rec = 'replaced:' + $bkf
        Write-Log ('  исходный файл сохранён: ' + $bkf)
    }
    try { Copy-Safe $Source $Dest }
    catch {
        Write-Log ('  отказан доступ к ' + $leaf + ' - снимаю владельца только для этого файла') 'Yellow'
        Invoke-TakeOwnership $Dest
        Copy-Safe $Source $Dest
    }
    if ($state.ContainsKey($Key)) { $state[$Key] = $state[$Key] + ';' + $rec } else { $state[$Key] = $rec }
    $script:stateChanged = $true
    $chk = Test-FileHash $Dest $Expected
    Write-Log ('  {0,-50} {1}: {2}' -f $leaf, $(if ($rec -eq 'added') { 'добавлен' } else { 'заменён' }), $chk)
    return ($chk -eq 'OK')
}

Write-Log '' 'Cyan'
Write-Log '=== УСТАНОВКА окружения AoE2DE 57257 для Windows 7 ===' 'Cyan'
Write-Log ('Комплект ' + $script:KitVersion + '  |  режим: ' + $(if ($DryRun) { 'ПРОВЕРКА БЕЗ ИЗМЕНЕНИЙ (DryRun)' } else { 'установка' }))

# ---------- предусловия ----------
$os = Get-WmiObject Win32_OperatingSystem
if (-not ($os.Version -like '6.1.*') -or [IntPtr]::Size -ne 8) { Write-Log ('ОС: {0} - нужна Windows 7 x64. Остановка.' -f $os.Caption) 'Red'; exit 1 }
$steam = Get-SteamDir
if (-not $steam) { Write-Log 'Steam-клиент не найден (HKCU\Software\Valve\Steam\SteamPath). Остановка.' 'Red'; exit 1 }
$vdf = Join-Path $steam 'config\libraryfolders.vdf'
if (-not $LibPath) { $LibPath = Get-DefaultLibPath }
$LibPath = $LibPath.TrimEnd('\')
$gameDst = Join-Path $LibPath $script:GameDirRel

$cands = New-Object System.Collections.ArrayList
if ($SrcPath) { [void]$cands.Add($SrcPath.TrimEnd('\')) }
[void]$cands.Add('D:\SteamLibrary\steamapps\common\AoE2DE')
[void]$cands.Add((Join-Path $steam 'steamapps\common\AoE2DE'))
if (Test-Path -LiteralPath $vdf) {
    $t0 = [IO.File]::ReadAllText($vdf)
    foreach ($m in [regex]::Matches($t0, '"path"\s+"([^"]+)"')) { [void]$cands.Add(($m.Groups[1].Value.Replace('\\', '\')) + '\steamapps\common\AoE2DE') }
}
$src = $null; $srcVer = $null
foreach ($c in $cands) {
    $exe = Join-Path $c 'AoE2DE_s.exe'
    if (Test-Path -LiteralPath $exe) {
        $v = Get-FileVersion $exe
        if ($v -eq $script:GameVersion -and -not $src -and $c -ne $gameDst) { $src = $c }
        if ($c -eq $gameDst) { $srcVer = $v }
    }
}
if (-not $src -and -not (Test-Path -LiteralPath (Join-Path $gameDst 'AoE2DE_s.exe'))) {
    Write-Log 'Не найдена копия игры билда 101.103.57257.0. Укажите источник: 01_install.cmd -SrcPath "<папка с AoE2DE_s.exe>". Остановка.' 'Red'
    exit 1
}
$sizeOnDisk = 0; $acfText = $null
if ($src) {
    $acfSrc = Join-Path (Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $src))) ('steamapps\appmanifest_' + $script:AppId + '.acf')
    if (-not (Test-Path -LiteralPath $acfSrc)) { $acfSrc = Join-Path $KitRoot ('bin\templates\appmanifest_' + $script:AppId + '.acf') }
    if (Test-Path -LiteralPath $acfSrc) {
        $acfText = [IO.File]::ReadAllText($acfSrc)
        $m = [regex]::Match($acfText, '"SizeOnDisk"\s+"(\d+)"'); if ($m.Success) { $sizeOnDisk = [int64]$m.Groups[1].Value }
    }
}
Write-Log ('Steam: ' + $steam)
Write-Log ('Источник игры: ' + $(if ($src) { $src } else { '(копирование пропущено - используется папка назначения)' }))
Write-Log ('Библиотека Win7: ' + $LibPath)
Write-Log ('Игра в ней: ' + $gameDst)

# процессы
$run = Get-RunningGameProcesses | Where-Object { $_ -ne 'steamservice' }
if ($run) {
    Write-Log ('Запущены: ' + ($run -join ', ') + ' - закрываю Steam штатно (steam.exe -shutdown)...') 'Yellow'
    if (-not $DryRun) {
        Start-Process -FilePath (Join-Path $steam 'steam.exe') -ArgumentList '-shutdown' -Wait | Out-Null
        $w = 0
        while ($w -lt 60 -and (Get-RunningGameProcesses | Where-Object { $_ -ne 'steamservice' })) { Start-Sleep -Seconds 2; $w += 2 }
    }
    $run = Get-RunningGameProcesses | Where-Object { $_ -ne 'steamservice' }
    if ($run) { Write-Log ('Не удалось закрыть: ' + ($run -join ', ') + '. Закройте Steam и игру вручную и повторите. Остановка.') 'Red'; exit 1 }
    Write-Log 'Steam закрыт.' 'Green'
}

# место
if ($src -and -not $SkipCopy) {
    if (-not $sizeOnDisk) { Write-Log 'Подсчёт размера игры...'; $sizeOnDisk = Get-DirSize $src }
    $drv = Get-DriveInfo $LibPath
    $free = $drv.AvailableFreeSpace
    if (Test-Path -LiteralPath $gameDst) { $free += [Math]::Min($sizeOnDisk, (Get-DirSize $gameDst)) }
    $need = [int64]($sizeOnDisk * 1.02) + 500MB
    Write-Log ('Копирование: {0:N1} ГБ; свободно на {1}: {2:N1} ГБ' -f ($sizeOnDisk / 1GB), $drv.Name, ($drv.AvailableFreeSpace / 1GB))
    if ($free -lt $need) { Write-Log ('Не хватает места: нужно около {0:N1} ГБ. Укажите другой диск: -LibPath "X:\AoE2Lib". Остановка.' -f ($need / 1GB)) 'Red'; exit 1 }
}

# ---------- план и подтверждение ----------
Write-Log ''
Write-Log 'Будет сделано:' 'Cyan'
Write-Log '  System32: 6 shim-DLL (существующие чужие файлы - в бэкап); api-ms-win-core-winrt-string-l1-1-0.dll -> ...-orig.dll; p_olb.dll (если нет)'
Write-Log ('  Библиотека ' + $LibPath + ': ' + $(if ($src -and -not $SkipCopy) { 'копия игры, ' } else { '' }) + 'ws2fx.dll, steam_appid.txt, манифест, патч PartyWin.dll')
Write-Log ('  Steam: запись библиотеки в libraryfolders.vdf; WER-диагностика: ' + $(if ($NoWer) { 'НЕТ' } else { 'да' }) + '; ярлык на рабочем столе: ' + $(if ($NoDesktop) { 'НЕТ' } else { 'да' }))
if ($DryRun) { Write-Log ''; Write-Log 'Режим DryRun: изменения не вносятся. Предусловия выполнены.' 'Green'; Write-Log ('Лог: ' + $script:LogFile); if ($Pause) { Read-Host 'Нажмите Enter' }; exit 0 }
if (-not $Yes) {
    $a = Read-Host 'Продолжить? Введите YES'
    if ($a -ne 'YES') { Write-Log 'Отменено пользователем.' 'Yellow'; if ($Pause) { Read-Host 'Нажмите Enter' }; exit 3 }
}

# ---------- бэкап-папка и state ----------
$bkRoot = Join-Path $env:SystemDrive $script:BackupRootName
$prev = Get-CurrentState
if ($prev['_dir'] -and $prev['lib'] -eq $LibPath) {
    $bk = $prev['_dir']; $state = $prev; Write-Log ('Продолжаю в существующей папке отката: ' + $bk) 'Yellow'
} else {
    $bk = Join-Path $bkRoot (Get-Date -Format 'yyyyMMdd_HHmmss')
}
$state['lib'] = $LibPath
$state['kit'] = $KitRoot
foreach ($d in $bk, (Join-Path $bk 'sys32')) { if (-not (Test-Path -LiteralPath $d)) { New-Item -ItemType Directory -Force -Path $d | Out-Null } }
Save-State $bk
Write-Log ('Папка отката: ' + $bk)

# ---------- 1. System32 ----------
Write-Log ''; Write-Log '--- System32: шимы ---' 'Cyan'
foreach ($n in $script:ShimNames) {
    $adopt = 'added'; if ($n -eq $script:WinrtStringName -and (Test-Path -LiteralPath (Join-Path $sys32 $script:WinrtOrigName))) { $adopt = 'renamed' }
    if (-not (Set-SystemFile (Join-Path $KitRoot ('bin\system32\' + $n)) (Join-Path $sys32 $n) $script:ShimHash[$n] (Join-Path $bk 'sys32') ('sys32:' + $n) $adopt)) { [void]$fail.Add($n) }
}
$orig = Join-Path $sys32 $script:WinrtOrigName
if (-not (Set-SystemFile (Join-Path $KitRoot ('bin\fallback\' + $script:WinrtOrigName)) $orig $script:HashWinrtOrig (Join-Path $bk 'sys32') ('sys32:' + $script:WinrtOrigName) 'kept')) { [void]$fail.Add($script:WinrtOrigName) }
$polb = Join-Path $sys32 'p_olb.dll'
if (-not (Test-Path -LiteralPath $polb)) {
    if ($DryRun) { Write-Log '  p_olb.dll: будет добавлен из комплекта (Second System 3.4.5)' }
    else { Copy-Safe (Join-Path $KitRoot 'bin\fallback\p_olb.dll') $polb; $state['sys32:p_olb.dll'] = 'added'; Write-Log ('  p_olb.dll: добавлен из комплекта: ' + (Test-FileHash $polb $script:HashPolb)) }
} else {
    if (-not $state.ContainsKey('sys32:p_olb.dll')) { $state['sys32:p_olb.dll'] = 'kept' }
    Write-Log ('  p_olb.dll: уже есть (хеш ' + (Test-FileHash $polb $script:HashPolb) + ')')
}
Save-State $bk

# ---------- 2. копия игры ----------
Write-Log ''; Write-Log ('--- Библиотека ' + $LibPath + ' ---') 'Cyan'
if ($src -and -not $SkipCopy) {
    if (-not (Test-Path -LiteralPath $gameDst)) { $state['gamedir'] = 'created' }
    Write-Log ('robocopy ' + $src + ' -> ' + $gameDst + ' (это может занять 10-30 минут)...')
    $rcLog = Join-Path $bk 'robocopy.log'
    $p = Start-Process -FilePath (Join-Path $sys32 'Robocopy.exe') -ArgumentList ('"{0}" "{1}" /E /COPY:DT /R:2 /W:2 /MT:8 /XJ /NFL /NDL /NP /LOG:"{2}"' -f $src, $gameDst, $rcLog) -Wait -PassThru -WindowStyle Hidden
    Write-Log ('robocopy exit=' + $p.ExitCode + ' (0-7 - нормально)')
    if ($p.ExitCode -ge 8) { Write-Log 'Копирование завершилось с ошибками. Остановка. Подробнее: robocopy.log в папке отката.' 'Red'; Save-State $bk; exit 1 }
} else { Write-Log 'Копирование игры пропущено (-SkipCopy или папка уже заполнена).' }
$exeDst = Join-Path $gameDst 'AoE2DE_s.exe'
$verDst = Get-FileVersion $exeDst
if ($verDst -ne $script:GameVersion) { Write-Log ('В папке назначения AoE2DE_s.exe версии ' + $verDst + ' - ожидается ' + $script:GameVersion + '. Остановка.') 'Red'; Save-State $bk; exit 1 }

# ws2fx.dll + steam_appid.txt
[void](Set-SystemFile (Join-Path $KitRoot 'bin\game\ws2fx.dll') (Join-Path $gameDst 'ws2fx.dll') $script:HashWs2fx (Join-Path $bk 'game') 'game:ws2fx.dll' 'added')
$appidFile = Join-Path $gameDst 'steam_appid.txt'   # не называть $appid: имена переменных PowerShell нечувствительны к регистру ($AppId из библиотеки)
if (-not (Test-Path -LiteralPath $appidFile)) {
    if (-not $state.ContainsKey('game:steam_appid.txt')) { $state['game:steam_appid.txt'] = 'added' }
    [IO.File]::WriteAllText($appidFile, $script:AppId + "`r`n", [Text.Encoding]::ASCII)
    Write-Log '  steam_appid.txt: создан'
} else {
    if (-not $state.ContainsKey('game:steam_appid.txt')) { $state['game:steam_appid.txt'] = 'added' }
    Write-Log '  steam_appid.txt: уже есть'
}

# PartyWin.dll
$pw = Join-Path $gameDst 'PartyWin.dll'; $pwOrig = $pw + '.orig'
$h = Get-Sha256 $pw
if ($h -eq $script:HashPartyPatched) {
    Write-Log '  PartyWin.dll: уже патчен (ws2fx.dll)'
} else {
    if (-not (Test-Path -LiteralPath $pwOrig)) {
        Copy-Safe $pw $pwOrig
        $state['game:PartyWin.orig'] = 'created'
        if ($h -ne $script:HashPartyOrig) { Write-Log ('  ВНИМАНИЕ: PartyWin.dll не эталонного билда (SHA-256 ' + $h.Substring(0, 16) + ') - оригинал сохранён как PartyWin.dll.orig') 'Yellow' }
    }
    $new = Get-PartyWinBytes $pw 'ws2fx.dll'
    if ($null -eq $new) { Write-Log '  PartyWin.dll: не найдена однозначная строка импорта WS2_32.dll - файл НЕ изменён. Остановка.' 'Red'; Save-State $bk; exit 1 }
    Write-BytesKeepTime $pw $new
    $h2 = Get-Sha256 $pw
    $state['game:PartyWin.patched'] = '1'
    if ($h2 -eq $script:HashPartyPatched) { Write-Log '  PartyWin.dll: пропатчен, SHA-256 совпал с эталоном' 'Green' }
    elseif ($h -eq $script:HashPartyOrig) { Write-Log ('  PartyWin.dll: результат патча не совпал с эталоном (' + $h2.Substring(0, 16) + ') - ОСТАНОВКА, файл будет восстановлен при удалении') 'Red'; Save-State $bk; exit 1 }
    else { Write-Log ('  PartyWin.dll: патч применён к неэталонному файлу (результат ' + $h2.Substring(0, 16) + ')') 'Yellow' }
}
if (-not $state.ContainsKey('game:PartyWin.patched')) { $state['game:PartyWin.patched'] = '1' }
Save-State $bk

# манифест
$acf = Join-Path $LibPath ('steamapps\appmanifest_' + $script:AppId + '.acf')
$needWrite = $false
if (-not (Test-Path -LiteralPath $acf)) {
    if (-not $acfText) { Write-Log ('Нет манифеста для игры (ни рядом с источником, ни в комплекте). Проверен путь: ' + $acf + ' Test-Path=' + (Test-Path -LiteralPath $acf) + ' AppId=' + $script:AppId) 'Red'; Save-State $bk; exit 1 }
    $state['acf'] = 'created'; $needWrite = $true
} else {
    $acfText = [IO.File]::ReadAllText($acf)
    if ($acfText -notmatch '"AutoUpdateBehavior"\s+"1"' -or $acfText -match '"FullValidateAfterNextUpdate"\s+"1"') {
        $acfBk = Join-Path $bk ('appmanifest_' + $script:AppId + '.' + (Get-Date -Format 'HHmmss') + '.before.acf')
        if (-not (Test-Path -LiteralPath $acfBk)) { Copy-Safe $acf $acfBk }
        $state['acf'] = 'modified:' + $acfBk; $needWrite = $true
    } else { if (-not $state.ContainsKey('acf')) { $state['acf'] = 'kept' } }
}
if ($needWrite) {
    $acfText = [regex]::Replace($acfText, '("LauncherPath"\s+")[^"]*(")', ('${1}' + (Join-Path $steam 'steam.exe').Replace('\', '\\') + '${2}'))
    $acfText = [regex]::Replace($acfText, '"AutoUpdateBehavior"\s+"[^"]*"', '"AutoUpdateBehavior"' + "`t`t" + '"1"')
    $acfText = [regex]::Replace($acfText, '"FullValidateAfterNextUpdate"\s+"[^"]*"', '"FullValidateAfterNextUpdate"' + "`t`t" + '"0"')
    [IO.File]::WriteAllText($acf, $acfText, (New-Object Text.UTF8Encoding $false))
    Write-Log ('Манифест: ' + $(if ($state['acf'] -eq 'created') { 'создан' } else { 'поля обновления приведены к безопасным' }) + ' (обновление только по запросу, без полной проверки файлов - иначе Steam перезапишет патч PartyWin.dll)')
}
# маркеры библиотеки
if (-not $state.ContainsKey('contentid')) { $state['contentid'] = New-ContentId }
$libvdf = Join-Path $LibPath 'libraryfolder.vdf'
if (-not (Test-Path -LiteralPath $libvdf)) {
    $nl = "`r`n"
    $txt = '"libraryfolder"' + $nl + '{' + $nl + "`t`"contentid`"`t`t`"" + $state['contentid'] + "`"$nl" + "`t`"label`"`t`t`"`"$nl" + "`t`"launcher`"`t`t`"" + (Join-Path $steam 'steam.exe').Replace('\', '\\') + "`"$nl" + '}'
    [IO.File]::WriteAllText($libvdf, $txt, (New-Object Text.UTF8Encoding $false))
    $state['libvdf'] = 'created'
}
$steamDll = Join-Path $LibPath 'steam.dll'
if (-not (Test-Path -LiteralPath $steamDll) -and (Test-Path -LiteralPath (Join-Path $steam 'steam.dll'))) {
    Copy-Safe (Join-Path $steam 'steam.dll') $steamDll; $state['steamdll'] = 'added'
}
Save-State $bk

# ---------- 3. libraryfolders.vdf ----------
Write-Log ''; Write-Log '--- Steam: libraryfolders.vdf ---' 'Cyan'
$drv = Get-DriveInfo $LibPath
if (-not $sizeOnDisk) { $sizeOnDisk = Get-DirSize $gameDst }
$total = '0'; if ($drv) { $total = [string]$drv.TotalSize }
if (-not (Test-Path -LiteralPath $vdf)) {
    $txt = '"libraryfolders"' + "`r`n{`r`n" + (New-LibraryBlock '0' $steam (New-ContentId) $total '0') + (New-LibraryBlock '1' $LibPath $state['contentid'] $total ([string]$sizeOnDisk)) + "}`r`n"
    [IO.File]::WriteAllText($vdf, $txt, (New-Object Text.UTF8Encoding $false))
    $state['vdf'] = 'created'
    Write-Log 'libraryfolders.vdf создан с записью новой библиотеки.'
} else {
    $txt = [IO.File]::ReadAllText($vdf)
    if (Test-VdfHasPath $txt $LibPath) {
        Write-Log 'Библиотека уже прописана в libraryfolders.vdf.'
        if (-not $state.ContainsKey('vdf')) { $state['vdf'] = 'kept' }
    } else {
        $bkBefore = Join-Path $bk 'libraryfolders.before.vdf'
        if (-not (Test-Path -LiteralPath $bkBefore)) { Copy-Safe $vdf $bkBefore }
        $n = ([regex]::Matches($txt, '"path"\s+')).Count
        $vnl = "`r`n"; if ($txt.IndexOf("`r`n") -lt 0) { $vnl = "`n" }   # стиль перевода строки - как в самом файле
        $body = $txt.TrimEnd()
        if (-not $body.EndsWith('}')) { Write-Log 'libraryfolders.vdf имеет неожиданный формат - не изменён. Добавьте библиотеку в Steam вручную: Хранилище -> Добавить папку.' 'Yellow'; [void]$fail.Add('libraryfolders.vdf') }
        else {
            $body = $body.Substring(0, $body.Length - 1).TrimEnd() + $vnl + (New-LibraryBlock ([string]$n) $LibPath $state['contentid'] $total ([string]$sizeOnDisk) $vnl) + '}' + $vnl
            [IO.File]::WriteAllText($vdf, $body, (New-Object Text.UTF8Encoding $false))
            $state['vdf'] = 'block-added:' + $bkBefore
            Write-Log ('В libraryfolders.vdf добавлена библиотека #' + $n + ' (исходный файл сохранён: ' + $bkBefore + ')')
        }
    }
}
Save-State $bk

# ---------- 4. WER ----------
if (-not $NoWer) {
    Write-Log ''; Write-Log '--- WER: диагностика крашей ---' 'Cyan'
    $kLm = 'HKLM:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'; $kCu = 'HKCU:\SOFTWARE\Microsoft\Windows\Windows Error Reporting'
    foreach ($pair in @(@('HKLM\SOFTWARE\Microsoft\Windows\Windows Error Reporting', 'wer_hklm.reg'), @('HKCU\SOFTWARE\Microsoft\Windows\Windows Error Reporting', 'wer_hkcu.reg'))) {
        $f = Join-Path $bk $pair[1]
        if (-not (Test-Path -LiteralPath $f)) {
            if (Invoke-RegExport $pair[0] $f) { Write-Log ('  экспортирован ' + $pair[0]) } else { Write-Log ('  ' + $pair[0] + ' отсутствует в реестре (экспорт не нужен)'); [IO.File]::WriteAllText($f + '.absent', '1') }
        }
    }
    New-ItemProperty -Path $kLm -Name DontShowUI -PropertyType DWord -Value 1 -Force | Out-Null
    if (-not (Test-Path $kCu)) { New-Item -Path $kCu -Force | Out-Null }
    New-ItemProperty -Path $kCu -Name DontShowUI -PropertyType DWord -Value 1 -Force | Out-Null
    $dumpKey = Join-Path $kLm 'LocalDumps\AoE2DE_s.exe'
    if (-not (Test-Path $dumpKey)) { New-Item -Path $dumpKey -Force | Out-Null }
    $dumpDir = Join-Path $LibPath '_crashdumps'
    New-ItemProperty -Path $dumpKey -Name DumpFolder -PropertyType ExpandString -Value $dumpDir -Force | Out-Null
    New-ItemProperty -Path $dumpKey -Name DumpType -PropertyType DWord -Value 2 -Force | Out-Null
    New-ItemProperty -Path $dumpKey -Name DumpCount -PropertyType DWord -Value 3 -Force | Out-Null
    $state['wer'] = '1'
    Write-Log ('  LocalDumps для AoE2DE_s.exe -> ' + $dumpDir + ' (полный дамп, не более 3); диалог WER отключён (DontShowUI=1)')
    Save-State $bk
}

# ---------- 5. запуск ----------
Write-Log ''; Write-Log '--- Запуск ---' 'Cyan'
$launch = Join-Path $LibPath 'Launch AoE2DE 57257.cmd'
$cmdTxt = "@echo off`r`nrem Прямой запуск AoE2DE 57257 (Steam должен быть запущен и выполнен вход в аккаунт)`r`nset ""SteamAppId=$($script:AppId)`"`r`nset ""SteamGameId=$($script:AppId)`"`r`nstart """" /D ""$gameDst"" ""$exeDst""`r`n"
[IO.File]::WriteAllText($launch, $cmdTxt, [Text.Encoding]::GetEncoding(866))
if (-not $state.ContainsKey('launch')) { $state['launch'] = $launch }
Write-Log ('Launch-файл: ' + $launch)
if (-not $NoDesktop) {
    try {
        $desk = [Environment]::GetFolderPath('Desktop')
        $lnk = Join-Path $desk 'AoE2DE 57257 (Win7).lnk'
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($lnk); $sc.TargetPath = $launch; $sc.WorkingDirectory = $LibPath; $sc.Description = 'Age of Empires II: DE 101.103.57257.0 - запуск напрямую (Win7)'; $sc.Save()
        $state['desktop_lnk'] = $lnk
        Write-Log ('Ярлык: ' + $lnk)
    } catch { Write-Log ('Ярлык не создан: ' + $_.Exception.Message) 'Yellow' }
}
Save-State $bk

# ---------- проверка ----------
$nFail = Invoke-Verify $LibPath

Write-Log ''; Write-Log '=== ИТОГ ===' 'Cyan'
if ($fail.Count -gt 0) { foreach ($f in $fail) { Write-Log ('НЕ ЗАВЕРШЕНО: ' + $f) 'Red' } }
if ($nFail -gt 0 -or $fail.Count -gt 0) { Write-Log 'Установка завершена с замечаниями - см. строки FAIL/WARN выше. Откат: 03_uninstall.cmd' 'Red' }
else { Write-Log 'Установка завершена. Порядок запуска: 1) Steam (вход в аккаунт) 2) ярлык "AoE2DE 57257 (Win7)" или Launch-файл в папке библиотеки.' 'Green' }
Write-Log ('Папка отката: ' + $bk)
Write-Log ('Лог: ' + $script:LogFile)
if ($Pause) { Read-Host 'Нажмите Enter для выхода' }
if ($nFail -gt 0 -or $fail.Count -gt 0) { exit 1 }
exit 0
