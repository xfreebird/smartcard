@echo off
setlocal EnableExtensions DisableDelayedExpansion
if /i "%~1"=="package" goto package
if not "%~1"=="" exit /b 2
pushd "%~dp0" || exit /b 1
if exist out goto exists
if exist work goto exists
mkdir work || goto failed
mkdir out || goto failed
set "COMPLUS_Version=v4.0.30319"
call jobs.cmd || goto failed
echo Verified local unsigned MSI packages in out.
popd
exit /b 0

:exists
echo Copy the installer kit to a fresh writable directory first.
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
  "%SystemRoot%\Microsoft.NET\Framework\v4.0.30319\csc.exe" /nologo /target:winexe /platform:%arch% /optimize+ /out:"%cleanup%" ShellCleanup.cs || exit /b 1
)
tools\candle.exe -nologo -arch %arch% -dArch=%arch% -dProductVersion=%version% -dProductCode=%~4 -dUpgradeCode=%~5 -out "%obj%" Package.wxs || exit /b 1
tools\light.exe -nologo -ext tools\WixUIExtension.dll -cultures:en-us -spdb -out "%msi%" "%obj%" || exit /b 1
"%SystemRoot%\System32\cscript.exe" //nologo verify.vbs "%msi%" %arch% %version% %~4 %~5 %~6 || exit /b 1
"%SystemRoot%\System32\certutil.exe" -hashfile "%msi%" SHA256 >"%msi%.sha256" || exit /b 1
exit /b 0
