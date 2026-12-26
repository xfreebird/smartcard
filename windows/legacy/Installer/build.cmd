@echo off
setlocal EnableExtensions DisableDelayedExpansion
if /i "%~1"=="package" goto package
if /i "%~1"=="prepare" goto prepare
if /i "%~1"=="signed" goto signed
if not "%~1"=="" exit /b 2
pushd "%~dp0" || exit /b 1
if exist out goto exists
if not exist work (
  call build.cmd prepare || goto failed
)
mkdir out || goto failed
set "COMPLUS_Version=v4.0.30319"
call jobs.cmd || goto failed
echo Verified local unsigned MSI packages in out.
popd
exit /b 0

:prepare
if not "%~2"=="" exit /b 2
pushd "%~dp0" || exit /b 1
if exist work goto exists
mkdir work || goto failed
for %%a in (x86 x64) do (
  "%SystemRoot%\Microsoft.NET\Framework\v4.0.30319\csc.exe" /nologo /target:winexe /platform:%%a /optimize+ /out:"work\ShellCleanup-%%a.exe" ShellCleanup.cs || goto failed
)
echo Prepared both cleanup actions. Sign payload EXE/DLL files and these actions before linking a signed-payload MSI.
popd
exit /b 0

:signed
if "%~2"=="" exit /b 2
if not "%~3"=="" exit /b 2
pushd "%~dp0" || exit /b 1
if exist out goto exists
if not exist work goto failed
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -File verify-signatures.ps1 -ExpectedSignerSha256 "%~2" || goto failed
mkdir out || goto failed
set "COMPLUS_Version=v4.0.30319"
call jobs.cmd || goto failed
echo Verified signed-payload MSI packages in out. The final MSIs still require local Certum signing.
popd
exit /b 0

:exists
echo Use a fresh installer output directory. Prepare may run only once per kit.
:failed
popd
exit /b 1

:package
set "arch=%~2"
set "version=%~3"
set "msi=out\eSemnBun-Windows7-%version%-%arch%.msi"
set "obj=work\Package-%version%-%arch%.wixobj"
set "cleanup=work\ShellCleanup-%arch%.exe"
echo Packaging eSemnBun %version% %arch%
if not exist "%cleanup%" (
  echo A prepared cleanup action is required before packaging.
  exit /b 1
)
tools\candle.exe -nologo -arch %arch% -dArch=%arch% -dProductVersion=%version% -dProductCode=%~4 -dUpgradeCode=%~5 -out "%obj%" Package.wxs || exit /b 1
tools\light.exe -nologo -ext tools\WixUIExtension.dll -cultures:en-us -spdb -out "%msi%" "%obj%" || exit /b 1
"%SystemRoot%\System32\cscript.exe" //nologo verify.vbs "%msi%" %arch% %version% %~4 %~5 %~6 || exit /b 1
"%SystemRoot%\System32\certutil.exe" -hashfile "%msi%" SHA256 >"%msi%.sha256" || exit /b 1
exit /b 0
