# uninstall.ps1 - полный откат установки, сделанной 01_install.cmd, по журналу в C:\AoE2Kit-backup\state.txt.
# Возвращает исходные файлы из бэкапа, снимает патч PartyWin.dll, убирает запись библиотеки из libraryfolders.vdf,
# откатывает параметры WER. Копию игры не удаляет (только с ключом -RemoveLib).
param(
    [switch]$Yes,
    [switch]$RemoveLib,
    [switch]$Elevated,
    [switch]$Pause
)
$KitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $KitRoot 'lib\kit_lib.ps1')
$script:KitHome = $KitRoot
Start-Log 'uninstall'

if (-not (Test-IsAdmin)) {
    if ($Elevated) { Write-Log 'Права администратора не получены - откат невозможен.' 'Red'; exit 1 }
    $code = Restart-Elevated $MyInvocation.MyCommand.Path $PSBoundParameters
    exit $code
}

$sys32 = Get-System32
$st = Get-CurrentState
if (-not $st['_dir']) {
    Write-Log 'Запись об установке не найдена (нет ' + (Get-BackupStatePath) + '). Откатывать нечего.' 'Yellow'
    if ($Pause) { Read-Host 'Нажмите Enter' }; exit 1
}
$bk = $st['_dir']; $LibPath = $st['lib']
if (-not $LibPath) { Write-Log 'В журнале нет пути библиотеки. Остановка.' 'Red'; exit 1 }
$LibPath = $LibPath.TrimEnd('\')
$game = Join-Path $LibPath $script:GameDirRel
$steam = Get-SteamDir
$vdf = $null; if ($steam) { $vdf = Join-Path $steam 'config\libraryfolders.vdf' }

Write-Log '' 'Cyan'
Write-Log '=== ОТКАТ окружения AoE2DE 57257 ===' 'Cyan'
Write-Log ('Журнал установки: ' + $bk)
Write-Log ('Библиотека: ' + $LibPath + $(if ($RemoveLib) { '  (БУДЕТ УДАЛЕНА ЦЕЛИКОМ вместе с копией игры)' } else { '  (копия игры остаётся на месте)' }))

if (-not $Yes) {
    $a = Read-Host 'Выполнить откат? Введите YES'
    if ($a -ne 'YES') { Write-Log 'Отменено пользователем.' 'Yellow'; if ($Pause) { Read-Host 'Нажмите Enter' }; exit 3 }
}

# Steam должен быть закрыт, если правим libraryfolders.vdf
$editVdf = $st.ContainsKey('vdf') -and $st['vdf'] -ne 'kept'
if ($editVdf) {
    $run = Get-RunningGameProcesses | Where-Object { $_ -ne 'steamservice' }
    if ($run) {
        Write-Log ('Запущены: ' + ($run -join ', ') + ' - закрываю Steam штатно...') 'Yellow'
        Start-Process -FilePath (Join-Path $steam 'steam.exe') -ArgumentList '-shutdown' -Wait | Out-Null
        $w = 0
        while ($w -lt 60 -and (Get-RunningGameProcesses | Where-Object { $_ -ne 'steamservice' })) { Start-Sleep -Seconds 2; $w += 2 }
        if (Get-RunningGameProcesses | Where-Object { $_ -ne 'steamservice' }) { Write-Log 'Steam не закрылся. Закройте его вручную и повторите. Остановка.' 'Red'; exit 1 }
    }
}

$warn = 0
# ---------- System32 ----------
Write-Log ''; Write-Log '--- System32 ---' 'Cyan'
$keys = @($st.Keys | Where-Object { $_ -like 'sys32:*' -and $_ -ne ('sys32:' + $script:WinrtOrigName) }) + @(('sys32:' + $script:WinrtOrigName))
foreach ($k in $keys) {
    $name = $k.Substring(6); $dst = Join-Path $sys32 $name
    $expected = $null
    if ($script:ShimHash.ContainsKey($name)) { $expected = $script:ShimHash[$name] }
    elseif ($name -eq $script:WinrtOrigName) { $expected = $script:HashWinrtOrig }
    elseif ($name -eq 'p_olb.dll') { $expected = $script:HashPolb }
    $recs = @($st[$k] -split ';')
    $mode = $recs[0]
    $replaced = $null
    foreach ($r in $recs) { if ($r -like 'replaced:*') { $replaced = $r.Substring(9); break } }
    $exists = Test-Path -LiteralPath $dst -PathType Leaf
    $isOurs = ($exists -and $expected -and ((Test-FileHash $dst $expected) -eq 'OK'))
    if ($replaced -and (Test-Path -LiteralPath $replaced -PathType Leaf)) {
        if ($isOurs -or -not $exists) {
            try { Copy-Safe $replaced $dst } catch { Invoke-TakeOwnership $dst; Copy-Safe $replaced $dst }
            Write-Log ('  {0,-50} восстановлен исходный файл из бэкапа' -f $name)
        } else { Write-Log ('  {0,-50} ВНИМАНИЕ: файл изменён вне комплекта - не трогаю (исходный сохранён: {1})' -f $name, $replaced) 'Yellow'; $warn++ }
    }
    elseif ($mode -eq 'renamed' -and $name -eq $script:WinrtStringName) {
        $orig = Join-Path $sys32 $script:WinrtOrigName
        if ($isOurs) {
            Remove-Item -LiteralPath $dst -Force
            if (Test-Path -LiteralPath $orig) { Move-Item -LiteralPath $orig -Destination $dst -Force; Write-Log ('  {0,-50} шим удалён, исходный файл возвращён на место' -f $name) }
            else { Write-Log ('  {0,-50} шим удалён (исходный ...-orig.dll не найден!)' -f $name) 'Yellow'; $warn++ }
        } else { Write-Log ('  {0,-50} уже не наш шим - не трогаю' -f $name) }
    }
    elseif ($mode -eq 'added') {
        if ($isOurs) { Remove-Item -LiteralPath $dst -Force; Write-Log ('  {0,-50} удалён' -f $name) }
        elseif (-not $exists) { Write-Log ('  {0,-50} уже отсутствует' -f $name) }
        else { Write-Log ('  {0,-50} ВНИМАНИЕ: файл изменён вне комплекта - не трогаю' -f $name) 'Yellow'; $warn++ }
    }
    else { Write-Log ('  {0,-50} не устанавливался комплектом - оставлен' -f $name) }
}

# ---------- файлы игры ----------
Write-Log ''; Write-Log ('--- Библиотека ' + $LibPath + ' ---') 'Cyan'
if ($st.ContainsKey('game:ws2fx.dll') -and $st['game:ws2fx.dll'] -eq 'added') {
    $f = Join-Path $game 'ws2fx.dll'
    if ((Test-FileHash $f $script:HashWs2fx) -eq 'OK') { Remove-Item -LiteralPath $f -Force; Write-Log '  ws2fx.dll: удалён' } else { Write-Log '  ws2fx.dll: отсутствует или изменён - не трогаю' }
}
if ($st.ContainsKey('game:steam_appid.txt') -and $st['game:steam_appid.txt'] -eq 'added') {
    $f = Join-Path $game 'steam_appid.txt'
    if ((Test-Path -LiteralPath $f) -and ([IO.File]::ReadAllText($f)).Trim() -eq $script:AppId) { Remove-Item -LiteralPath $f -Force; Write-Log '  steam_appid.txt: удалён' }
}
if ($st.ContainsKey('game:PartyWin.patched')) {
    $pw = Join-Path $game 'PartyWin.dll'; $pwOrig = $pw + '.orig'
    if (Test-Path -LiteralPath $pw -PathType Leaf) {
        if (Test-Path -LiteralPath $pwOrig -PathType Leaf) {
            Copy-Safe $pwOrig $pw; Write-Log '  PartyWin.dll: восстановлен из PartyWin.dll.orig'
            if ($st['game:PartyWin.orig'] -eq 'created') { Remove-Item -LiteralPath $pwOrig -Force; Write-Log '  PartyWin.dll.orig: удалён' }
        } else {
            $b = Get-PartyWinBytes $pw 'WS2_32.dll'
            if ($null -ne $b) {
                Write-BytesKeepTime $pw $b
                if ((Test-FileHash $pw $script:HashPartyOrig) -eq 'OK') { Write-Log '  PartyWin.dll: патч снят, файл побайтно равен оригиналу' 'Green' } else { Write-Log '  PartyWin.dll: патч снят (импорт возвращён на WS2_32.dll)' }
            } else { Write-Log '  PartyWin.dll: строка импорта не найдена однозначно - не трогаю' 'Yellow'; $warn++ }
        }
        if ((Test-FileHash $pw $script:HashPartyPatched) -eq 'OK') { Write-Log '  PartyWin.dll: ВНИМАНИЕ - всё ещё патченый' 'Yellow'; $warn++ }
    }
}
if (-not $RemoveLib) {
    if ($st['acf'] -eq 'created') { $f = Join-Path $LibPath ('steamapps\appmanifest_' + $script:AppId + '.acf'); if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Log '  манифест: удалён' } }
    elseif ($st['acf'] -like 'modified:*') { $f0 = $st['acf'].Substring(9); $f = Join-Path $LibPath ('steamapps\appmanifest_' + $script:AppId + '.acf'); if (Test-Path -LiteralPath $f0) { Copy-Safe $f0 $f; Write-Log '  манифест: восстановлен из бэкапа' } }
    if ($st['libvdf'] -eq 'created') { $f = Join-Path $LibPath 'libraryfolder.vdf'; if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Log '  libraryfolder.vdf: удалён' } }
    if ($st['steamdll'] -eq 'added') { $f = Join-Path $LibPath 'steam.dll'; if (Test-Path -LiteralPath $f) { Remove-Item -LiteralPath $f -Force; Write-Log '  steam.dll (маркер библиотеки): удалён' } }
} else {
    if (-not (Test-Path -LiteralPath $game)) { Write-Log '  Папка библиотеки не найдена - нечего удалять.' 'Yellow' }
    elseif ($LibPath.Length -lt 4 -or -not (Test-Path -LiteralPath (Join-Path $LibPath 'steamapps'))) { Write-Log ('  ' + $LibPath + ' не похожа на библиотеку комплекта - НЕ удалена.') 'Red' }
    else { Remove-Item -LiteralPath $LibPath -Recurse -Force; Write-Log ('  Папка ' + $LibPath + ' удалена целиком.') }
}

# ---------- libraryfolders.vdf ----------
if ($st.ContainsKey('vdf')) {
    if ($st['vdf'] -eq 'created' -and $vdf -and (Test-Path -LiteralPath $vdf)) { Remove-Item -LiteralPath $vdf -Force; Write-Log 'libraryfolders.vdf: удалён (созданный комплектом; Steam создаст заново при запуске)' }
    elseif ($st['vdf'] -like 'block-added:*') {
        $before = $st['vdf'].Substring(12)
        if ($vdf -and (Test-Path -LiteralPath $vdf)) {
            $txt = [IO.File]::ReadAllText($vdf)
            if (Test-VdfHasPath $txt $LibPath) { [IO.File]::WriteAllText($vdf, (Remove-VdfLibraryBlock $txt $LibPath), (New-Object Text.UTF8Encoding $false)); Write-Log ('libraryfolders.vdf: запись библиотеки убрана (файл до установки сохранён: ' + $before + ')') }
            else { Write-Log 'libraryfolders.vdf: записи уже нет.' }
        }
    }
}

# ---------- WER ----------
if ($st['wer'] -eq '1') {
    foreach ($pair in @(@('wer_hklm.reg', 'HKLM'), @('wer_hkcu.reg', 'HKCU'))) {
        $f = Join-Path $bk $pair[0]
        if (Test-Path -LiteralPath $f) { & reg.exe import $f | Out-Null; Write-Log ('WER: восстановлен куст ' + $pair[1] + ' из ' + $pair[0]) }
        elseif (Test-Path -LiteralPath ($f + '.absent')) {
            if ($pair[1] -eq 'HKCU') { Remove-ItemProperty -Path 'HKCU:\SOFTWARE\Microsoft\Windows\Windows Error Reporting' -Name DontShowUI -ErrorAction SilentlyContinue }
            Write-Log ('WER: куст ' + $pair[1] + ' до установки не существовал - наши параметры удалены')
        }
    }
}
# ---------- запуск ----------
if ($st['launch'] -and (Test-Path -LiteralPath $st['launch'])) { Remove-Item -LiteralPath $st['launch'] -Force; Write-Log 'Launch-файл удалён' }
if ($st['desktop_lnk'] -and (Test-Path -LiteralPath $st['desktop_lnk'])) { Remove-Item -LiteralPath $st['desktop_lnk'] -Force; Write-Log 'Ярлык удалён' }

# ---------- завершение ----------
$cur = Get-BackupStatePath
if (Test-Path -LiteralPath $cur) { Remove-Item -LiteralPath $cur -Force }
Rename-Item -LiteralPath (Join-Path $bk 'state.txt') -NewName ('state.uninstalled.' + (Get-Date -Format 'yyyyMMdd_HHmmss') + '.txt') -ErrorAction SilentlyContinue
Write-Log ''; Write-Log '=== ИТОГ ===' 'Cyan'
if ($warn -eq 0) { Write-Log 'Откат выполнен полностью. Запись об установке удалена; файлы бэкапа и логи сохранены.' 'Green' }
else { Write-Log ('Откат выполнен с замечаниями (' + $warn + ') - см. строки ВНИМАНИЕ выше.') 'Yellow' }
Write-Log ('Лог: ' + $script:LogFile)
if ($Pause) { Read-Host 'Нажмите Enter для выхода' }
exit 0
