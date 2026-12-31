# Runs in the desktop session of the Windows test VM: starts the patched app once per scene and takes its window.
param([string]$Languages = 'en,ro,ru', [string]$Scenes)
$ErrorActionPreference = 'Stop'
$root = $PSScriptRoot
$shots = Join-Path $root 'shots'
New-Item -ItemType Directory $shots -Force | Out-Null
$log = New-Object System.Collections.Generic.List[string]
try {
    Add-Type -AssemblyName System.Drawing, System.Windows.Forms
    Add-Type @'
using System; using System.Runtime.InteropServices;
public static class GuideDesktop {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x, int y);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern void keybd_event(byte key, byte scan, uint flags, IntPtr extra);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
}
'@
    [GuideDesktop]::SetProcessDPIAware() | Out-Null
    $exe = Get-ChildItem "$root\windows\src\MoldSign.App\bin\ARM64\Debug" -Recurse -Filter *.exe | Where-Object Name -match '^(eSemnBun|MoldSign\.App)\.exe$' | Select-Object -First 1
    if (-not $exe) { throw 'The app is not built.' }
    $env:DOTNET_ROOT = $env:DOTNET_ROOT_ARM64 = "$HOME\dotnet-ci-arm64"
    $culture = @{ en = 'en-GB'; ro = 'ro-RO'; ru = 'ru-RU' }
    $tag = @{ en = 'en-US'; ro = 'ro-RO'; ru = 'ru-RU' }
    $saved = @{ en = 'contract-semnat.pdf;invoice-semnat.pdf;report-semnat.xml'; ro = 'contract-semnat.pdf;factura-semnat.pdf;raport-semnat.xml'
        ru = "contract-semnat.pdf;$([char]0x0441)$([char]0x0447)$([char]0x0451)$([char]0x0442)-semnat.pdf;$([char]0x043E)$([char]0x0442)$([char]0x0447)$([char]0x0451)$([char]0x0442)-semnat.xml" }
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    # A plain sheet over the desktop. Nothing of it shows through the thin transparent frame of a window.
    $sheet = New-Object System.Windows.Forms.Form -Property @{ FormBorderStyle = 'None'; StartPosition = 'Manual'; ShowInTaskbar = $false
        Bounds = $screen; BackColor = [System.Drawing.Color]::FromArgb(225, 225, 225) }
    foreach ($language in $Languages -split ',') {
        New-Item -ItemType Directory "$shots\$language" -Force | Out-Null
        foreach ($scene in $Scenes -split ',') {
            Get-ChildItem Env: | Where-Object Name -like 'MSIGN_*' | ForEach-Object { Remove-Item "Env:$($_.Name)" }
            $profile = Join-Path $root 'profile'
            Remove-Item $profile -Recurse -Force -ErrorAction SilentlyContinue
            New-Item -ItemType Directory $profile | Out-Null
            [IO.File]::WriteAllText("$profile\settings.json", (@{ Language = $tag[$language]; Theme = 'light'; FirstRunDone = $true; BridgeEnabled = $false } | ConvertTo-Json))
            $ready = "$profile\ready.json"
            $env:MSIGN_GUIDE_SCENE = $scene
            $env:MSIGN_GUIDE_CULTURE = $culture[$language]
            $env:MSIGN_GUIDE_CONTRACT = "$root\docs\user-guide\samples\contract-$language.pdf"
            $env:MSIGN_GUIDE_SAVED = $saved[$language]
            $env:MSIGN_TEST_PREFERENCES = "$profile\settings.json"
            $env:MSIGN_DEMO_READY_FILE = $ready
            $env:MSIGN_SCREENSHOT_CAPTURE = '1'
            $env:MSIGN_DEMO_CARDS = switch -Regex ($scene) { '^connect$' { 'none' } '^cards$' { '2' } '^(sign-token|tokens|pin-change|pin-changed)$' { 'token-epass' } default { '1' } }
            switch -Regex ($scene) {
                '^sign-signers$' { $env:MSIGN_DEMO_SIGNED = '2' }
                '^sign-phone$' { $env:MSIGN_DEMO_PHONE = 'connected' }
                '^phone-(scan|code)$' { $env:MSIGN_DEMO_PAIRING = $Matches[1]; $env:MSIGN_DEMO_PHONE = 'intro' }
                '^(verify|verify-details|details|documents)$' { $env:MSIGN_DEMO_VERIFY = 'valid' }
                '^verify-invalid$' { $env:MSIGN_DEMO_VERIFY = 'invalid' }
                '^(cards|card-details|tokens)$' { $env:MSIGN_DEMO_TOKEN_PINS = '1' }
                '^pin-change$' { $env:MSIGN_DEMO_TOKEN_CHANGE = 'form' }
                '^pin-changed$' { $env:MSIGN_DEMO_TOKEN_CHANGE = 'changed' }
                '^sign-failure$' { $env:MSIGN_UI_TEST_SCENARIO = 'sign-network' }
                '^protect-' { $env:MSIGN_CAPTURE_DIALOG = $scene }
            }
            [GuideDesktop]::SetCursorPos($screen.Width - 1, $screen.Height - 1) | Out-Null
            $sheet.Show(); $sheet.Activate(); [System.Windows.Forms.Application]::DoEvents()
            [GuideDesktop]::SetForegroundWindow($sheet.Handle) | Out-Null
            $process = Start-Process $exe.FullName -WorkingDirectory $exe.DirectoryName -PassThru
            try {
                for ($i = 0; $i -lt 1500 -and -not (Test-Path $ready); $i++) {
                    if ($process.HasExited) { throw "$scene ended before its picture" }
                    if (Test-Path "$ready.error") { throw (Get-Content "$ready.error" -Raw) }
                    Start-Sleep -Milliseconds 200; [System.Windows.Forms.Application]::DoEvents()
                }
                if (-not (Test-Path $ready)) { throw "$scene did not get ready" }
                $info = Get-Content $ready -Raw -Encoding UTF8 | ConvertFrom-Json
                if ([GuideDesktop]::GetForegroundWindow() -ne [IntPtr]$info.Window) {
                    # Windows gives the front away after a key press. F24 does nothing in the app.
                    [GuideDesktop]::keybd_event(0x87, 0, 0, [IntPtr]::Zero); [GuideDesktop]::keybd_event(0x87, 0, 2, [IntPtr]::Zero)
                    [GuideDesktop]::SetForegroundWindow([IntPtr]$info.Window) | Out-Null
                    Start-Sleep -Milliseconds 900
                }
                if ($scene -in 'pin', 'browser-consent', 'pin-change') {
                    # The End key puts the text cursor behind the typed dots.
                    [GuideDesktop]::keybd_event(0x23, 0, 1, [IntPtr]::Zero); [GuideDesktop]::keybd_event(0x23, 0, 3, [IntPtr]::Zero)
                    Start-Sleep -Milliseconds 500
                }
                $front = [GuideDesktop]::GetForegroundWindow() -eq [IntPtr]$info.Window
                $bitmap = New-Object System.Drawing.Bitmap($info.Width, $info.Height)
                $graphics = [System.Drawing.Graphics]::FromImage($bitmap)
                $graphics.CopyFromScreen($info.Left, $info.Top, 0, 0, $bitmap.Size)
                $bitmap.Save("$shots\$language\$scene.png", [System.Drawing.Imaging.ImageFormat]::Png)
                $graphics.Dispose(); $bitmap.Dispose()
                Copy-Item $ready "$shots\$language\$scene.json" -Force
                $log.Add("$language $scene $($info.Width)x$($info.Height)$(if (-not $front) { ' NOT IN FRONT' })")
            } catch { $log.Add("$language $scene FAILED $($_.Exception.Message)") }
            finally { if (-not $process.HasExited) { Stop-Process -Id $process.Id -Force }; $process.WaitForExit(5000) | Out-Null }
        }
    }
    Get-ChildItem $env:TEMP -Directory -Filter 'eSemnBun-Demo-*' | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
} catch { $log.Add("FAILED $($_ | Out-String)") }
finally { [IO.File]::WriteAllLines("$shots\done.txt", $log) }
