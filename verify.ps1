# verify.ps1 - проверка установленного окружения (только чтение; права администратора не нужны).
# Проверяет хеши, реально грузит шимы и резолвит все нужные функции (в т.ч. форварды на p_olb / ...-orig / ws2_32),
# состояние PartyWin.dll, манифест и запись библиотеки.
param(
    [string]$LibPath = '',
    [switch]$Pause
)
$KitRoot = Split-Path -Parent $MyInvocation.MyCommand.Path
. (Join-Path $KitRoot 'lib\kit_lib.ps1')
$script:KitHome = $KitRoot
Start-Log 'verify'
if (-not $LibPath) {
    $st = Get-CurrentState
    if ($st['lib']) { $LibPath = $st['lib'] } else { $LibPath = Join-Path $env:SystemDrive 'AoE2Lib' }
}
$LibPath = $LibPath.TrimEnd('\')
Write-Log '' 'Cyan'
Write-Log ('=== ПРОВЕРКА окружения AoE2DE 57257 (только чтение) - библиотека ' + $LibPath + ' ===') 'Cyan'
$nFail = Invoke-Verify $LibPath
Write-Log ''
if ($nFail -eq 0) { Write-Log 'ИТОГ: замечаний нет - можно запускать (Steam должен быть запущен, вход в аккаунт выполнен).' 'Green' }
else { Write-Log ('ИТОГ: проблем: ' + $nFail + '. См. строки FAIL выше.') 'Red' }
Write-Log ('Лог: ' + $script:LogFile)
if ($Pause) { Read-Host 'Нажмите Enter для выхода' }
if ($nFail -gt 0) { exit 1 }
exit 0
