@echo off
setlocal
set "arch=x64"
if /I "%~3"=="ARM64" set "arch=arm64"
set "vcarch=x64"
if /I "%arch%"=="arm64" set "vcarch=x64_arm64"
for /f "usebackq tokens=*" %%V in (`"%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "tools=%%V"
if not defined tools exit /b 1
call "%tools%\VC\Auxiliary\Build\vcvarsall.bat" %vcarch% >nul
if errorlevel 1 exit /b 1
cl /nologo /std:c11 /wd4068 /O2 /MT /LD /guard:cf /DOPENSSL_SUPPRESS_DEPRECATED /I"%~1\include" /I"%~2\include" "%~2\hub_tls.c" "%~2\cei_crypto.c" /link /OUT:eSemnBun.Hub.dll /EXPORT:esb_hub_login /LIBPATH:"%~1\lib\win-%arch%\native" libssl_static_v143.lib libcrypto_static_v143.lib ws2_32.lib crypt32.lib advapi32.lib user32.lib bcrypt.lib
exit /b %errorlevel%
