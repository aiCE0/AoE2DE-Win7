@setlocal DisableDelayedExpansion
@echo off
cd /d "%SystemRoot%\System32"
if not exist sle.dll exit /b 1
if not exist "%~dp0bbe.exe" exit /b 1

net stop BITS /y 2>nul
net stop TrustedInstaller /y 2>nul
net stop wuauserv /y 2>nul
sc stop wuauserv 2>nul
set _wufile=wuaueng.dll
if exist wuaueng2.dll set _wufile=wuaueng2.dll

set "_z="
if exist kerneles.dll set "_z=-e "s/KERNEL32/KERNELES/""
"%~dp0bbe.exe" %_z% -e "s/\x73\x00\x6C\x00\x63\x00\x2E\x00\x64\x00\x6C\x00\x6C\x00/\x73\x00\x6C\x00\x65\x00\x2E\x00\x64\x00\x6C\x00\x6C\x00/" -o wuaueng3.dll %_wufile%
if not exist wuaueng3.dll exit /b 3
reg add "HKLM\SYSTEM\CurrentControlSet\services\wuauserv\Parameters" /f /v ServiceDll /t REG_EXPAND_SZ /d ^%%SystemRoot^%%\System32\wuaueng3.dll

set "_sku="
if exist "%~dp0SKU.tag" (
for /f %%# in ('type "%~dp0SKU.tag"') do set "_sku=%%#"
) else (
for /f "tokens=2 delims==" %%# in ('"wmic OS Get OperatingSystemSKU /value" 2^>nul') do set "_sku=%%#"
)
if "%_sku%"=="" exit /b 2
set _EsuWU=0
if not exist "%~dp0EXT.tag" for %%# in (
4 27 70 1 28 71 48 49 69 7 8 10 12 13 14 36 37 38 39 40 41 65
) do (
if %_sku% equ %%# set _EsuWU=1
)
if %_EsuWU% equ 1 exit /b 0

set "_POS=HKLM\SOFTWARE\Microsoft\POSReady"
set "_EDT=HKLM\SOFTWARE\Microsoft\Windows NT\CurrentVersion"
set "_ebak="
for /f "skip=2 tokens=2*" %%a in ('reg query "%_EDT%" /v EditionID 2^>nul') do set "_ebak=%%b"
reg query "%_EDT%" /v EditionID_bak 2>nul && for /f "skip=2 tokens=2*" %%a in ('reg query "%_EDT%" /v EditionID_bak 2^>nul') do set "_ebak=%%b"
if exist "%~dp0EXT.tag" (
set _eid=ServerEnterprise
reg query "%_EDT%" /v EditionID | find /i "ServerStandard" 1>nul && set _eid=ServerStandard
) else (
set _eid=Professional
for %%# in (5 26 47) do if %_sku% equ %%# set _eid=ProfessionalN
for %%# in (66 67 68) do if %_sku% equ %%# set _eid=ProfessionalE
)
if exist "%SystemRoot%\Servicing\Packages\Microsoft-Windows-Server-LanguagePack-Package~*.mum" if defined _ebak (set _eid=%_ebak%)
if exist "wbem\slw.dll" (
if defined _ebak reg add "%_EDT%" /f /v EditionID /d %_ebak%
reg delete "%_EDT%" /f /v EditionID_bak 2>nul
reg add %_POS% /f /v Version /t REG_SZ /d "7.0"
) else (
reg add "%_EDT%" /f /v EditionID /d %_eid%
if defined _ebak reg add "%_EDT%" /f /v EditionID_bak /d %_ebak%
if not exist "%SystemRoot%\Servicing\Packages\WinEmb-Branding-Embedded-*.mum" reg delete %_POS% /f
)

exit /b 0
