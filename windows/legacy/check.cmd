@echo off
setlocal EnableExtensions DisableDelayedExpansion
set "arch=x86"
if /i "%PROCESSOR_ARCHITECTURE%"=="AMD64" set "arch=x64"
if /i "%PROCESSOR_ARCHITEW6432%"=="AMD64" set "arch=x64"
if not "%~2"=="" goto usage
if "%~1"=="" goto build
if /i "%~1"=="x86" (set "arch=x86") else if /i "%~1"=="x64" (set "arch=x64") else goto usage
:build
if not defined TEMP exit /b 1
set "work=%TEMP%\eSemnBun-%RANDOM%-%RANDOM%"
mkdir "%work%" || exit /b 1
xcopy /e /i /q "%~dp0payload" "%work%" >nul || exit /b 1
cd /d "%work%" || exit /b 1
echo Compiling %arch% with desktop Roslyn. Use .NET Framework 4.8 for this check.
if not exist "out\cli" mkdir "out\cli" || exit /b 1
for %%p in (Core App FrameworkSmoke Cli) do (
  compiler\csc.exe /noconfig /parallel- /platform:%arch% @%%p.rsp || exit /b 1
)
copy /b /y "out\MoldSign.Legacy.Core.dll" "out\cli\MoldSign.Legacy.Core.dll" >nul || exit /b 1
mkdir "out\native" || exit /b 1
copy /b /y "pdfium\%arch%\native\pdfium.dll" "out\native\pdfium.dll" >nul || exit /b 1
xcopy /i /q /y "pdfium\%arch%\licenses" "out\licenses" >nul || exit /b 1
cd out || exit /b 1
.\MoldSign.Legacy.FrameworkSmoke.exe --out synthetic.pdf || exit /b 1
.\MoldSign.Legacy.FrameworkSmoke.exe --preview || exit /b 1
.\cli\esemnbun.exe help >nul || exit /b 1
.\cli\esemnbun.exe --version || exit /b 1
echo Offline signing passed. Test binaries and synthetic.pdf are in "%CD%"
endlocal & cd /d "%CD%"
exit /b 0
:usage
echo Usage: check.cmd [x86 or x64]
exit /b 2
