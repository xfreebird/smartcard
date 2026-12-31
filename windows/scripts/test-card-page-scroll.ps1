# Native Settings category navigation proof. No card, PIN, credential or signing action is invoked.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Output)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'test-environment.ps1')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing
if(-not ('CardScrollInput' -as [type])) {
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class CardScrollInput {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left,Top,Right,Bottom; }
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int w,int h,uint flags);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect rect);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
}
[CardScrollInput]::SetProcessDPIAware()|Out-Null
New-Item -ItemType Directory -Force $Output|Out-Null
$App=(Resolve-Path $App).Path
$assembly=[IO.Path]::ChangeExtension($App,'.dll')
$marker=[BitConverter]::ToString([Text.Encoding]::Unicode.GetBytes('MSIGN_TEST_PREFERENCES'))
if(-not (Test-Path $assembly) -or -not [BitConverter]::ToString([IO.File]::ReadAllBytes($assembly)).Contains($marker)){
    throw 'A Debug app with isolated preference support is required.'
}
$profileDir=Join-Path $env:TEMP ('settings-profile-'+[Guid]::NewGuid().ToString('N'))
$original=@{}
foreach($name in 'MSIGN_TEST_PREFERENCES','MSIGN_SCREENSHOT_CAPTURE','MSIGN_UI_TEST_SCENARIO','MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_DARK','MSIGN_DEMO_SELECTED','MSIGN_DEMO_READY_FILE','MSIGN_DEMO_PIN_ONLY') {$original[$name]=[Environment]::GetEnvironmentVariable($name)}
$proof=@()
$process=$null
function Find-Id($parent,[string]$id,[switch]$Visible,[switch]$Gone) {
    $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$id)
    # Some sections create their controls when the category is opened.
    $deadline=[DateTime]::UtcNow.AddSeconds(10)
    do {
        $element=$parent.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
        if($Gone -and $null -eq $element) {return}
        if(-not $Gone -and $null -ne $element -and (-not $Visible -or -not $element.Current.IsOffscreen)) {return $element}
        Start-Sleep -Milliseconds 100
    } while(-not $process.HasExited -and [DateTime]::UtcNow -lt $deadline)
    # Keep the actual failed layout, including whether the control was absent or offscreen.
    if ($null -ne $process -and -not $process.HasExited) {
        try {
            Capture $handle ('failure-' + $id)
            $elements=$parent.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition)
            $rows=foreach($entry in $elements) {
                try { @{Id=$entry.Current.AutomationId;Name=$entry.Current.Name;Offscreen=$entry.Current.IsOffscreen;Bounds=$entry.Current.BoundingRectangle.ToString()} } catch {}
            }
            $rows|ConvertTo-Json|Set-Content (Join-Path $Output ('failure-'+$id+'.json')) -Encoding UTF8
        } catch { Write-Warning 'Unable to retain the failed Settings layout.' }
    }
    throw "Unexpected native UI state for $id (visible=$Visible, dismissed=$Gone)"
}
function Open-Row([string]$id) {
    $item=Find-Id $window $id
    $scrollItem=$null
    if($item.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scrollItem)) {$scrollItem.ScrollIntoView()}
    $item.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
}
function Go-Back {(Find-Id $window 'SettingsBack' -Visible).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()}
function Capture([IntPtr]$window,[string]$name) {
    # A scheduled desktop session can leave the launching console in front
    # while WinUI finishes starting. Never capture another window.
    for($retry=0;$retry -lt 8 -and [CardScrollInput]::GetForegroundWindow() -ne $window;$retry++) {
        [CardScrollInput]::SetForegroundWindow($window)|Out-Null
        Start-Sleep -Milliseconds 150
    }
    if([CardScrollInput]::GetForegroundWindow() -ne $window) {throw 'Capture window is obscured.'}
    $rect=New-Object CardScrollInput+Rect
    [CardScrollInput]::GetWindowRect($window,[ref]$rect)|Out-Null
    $bitmap=New-Object System.Drawing.Bitmap(($rect.Right-$rect.Left),($rect.Bottom-$rect.Top))
    $graphics=[System.Drawing.Graphics]::FromImage($bitmap)
    try {$graphics.CopyFromScreen($rect.Left,$rect.Top,0,0,$bitmap.Size);$bitmap.Save((Join-Path $Output ($name+'.png')),[System.Drawing.Imaging.ImageFormat]::Png)}
    finally {$graphics.Dispose();$bitmap.Dispose()}
}
# Retained script name for CI compatibility: Card is now removed from navigation.
# Verify its replacement Settings route, category selection, and top-level Demo access.
try {
    New-Item -ItemType Directory $profileDir|Out-Null
    Set-TestEnvironmentVariable 'MSIGN_SCREENSHOT_CAPTURE' $null
    Set-TestEnvironmentVariable 'MSIGN_UI_TEST_SCENARIO' $null
    foreach($theme in 'light','dark') {
        $env:MSIGN_TEST_PREFERENCES=Join-Path $profileDir "$theme.json"
        @{Language='en-US';Theme=$theme;FirstRunDone=$true;BridgeEnabled=$false;DemoModeEnabled=$true;InsertionHelperEnabled=$false} |
            ConvertTo-Json | Set-Content $env:MSIGN_TEST_PREFERENCES -Encoding UTF8
        $ready=Join-Path $env:TEMP ('settings-ready-'+[Guid]::NewGuid().ToString('N')+'.json')
        $env:MSIGN_DEMO_CARDS='3';$env:MSIGN_DEMO_PAGE='settings';$env:MSIGN_DEMO_SELECTED='1'
        $env:MSIGN_DEMO_DARK=if($theme -eq 'dark') {'1'} else {'0'}
        $env:MSIGN_DEMO_READY_FILE=$ready;$env:MSIGN_DEMO_PIN_ONLY=$null
        $process=Start-Process $App -PassThru
        try {
            for($attempt=0;$attempt -lt 150 -and -not (Test-Path $ready);$attempt++) {
                if($process.HasExited) {throw 'App exited before readiness'};Start-Sleep -Milliseconds 200
            }
            if(-not (Test-Path $ready)) {throw 'Settings did not become ready'}
            $state=Get-Content $ready -Raw|ConvertFrom-Json
            if($state.ProcessId -ne $process.Id -or $state.ActualPage -ne 'SettingsPage') {throw 'Wrong process or page'}
            $handle=[IntPtr]([long]$state.Window)
            [CardScrollInput]::SetForegroundWindow($handle)|Out-Null
            $window=[System.Windows.Automation.AutomationElement]::FromHandle($handle)
            foreach($size in @(@{Width=1100;Height=720},@{Width=900;Height=580})) {
                if(-not [CardScrollInput]::SetWindowPos($handle,[IntPtr]::Zero,0,0,$size.Width,$size.Height,0x0006)) {
                    throw 'Unable to resize the Settings test window'
                }
                # Modal dismissal intentionally preserves root scroll position. Reset through
                # category Back before testing the top of Settings at the next window size.
                Open-Row 'SettingsGeneral'
                Go-Back
                $null=Find-Id $window 'DemoModeToggle' -Visible
                Capture $handle ("settings-root-$($size.Height)-$theme")
                # Saved cards owns PIN preferences now. It and USB tokens are one level down, in Cards and devices.
                foreach($category in 'General','Browser','CardsAndDevices','SavedCards','UsbTokens','Stamp','Automation','Diagnostics') {
                    $nested=$category -in 'SavedCards','UsbTokens'
                    if($nested) {Open-Row 'SettingsCardsAndDevices'}
                    Open-Row ('Settings'+$category)
                    $null=Find-Id $window 'SettingsBack' -Visible
                    if($category -eq 'CardsAndDevices') {
                        foreach($row in 'SettingsCardDetails','SettingsSavedCards','SettingsUsbTokens') {$null=Find-Id $window $row -Visible}
                    }
                    if($category -eq 'UsbTokens') {$null=Find-Id $window 'SettingsNativeTokens' -Visible}
                    if($category -eq 'SavedCards') {
                        $null=Find-Id $window 'SavedCard' -Visible
                        if((Find-Id $window 'RememberPin').Current.IsEnabled) {throw 'PIN storage must be disabled in demo mode'}
                    }
                    if($category -eq 'Stamp') {$null=Find-Id $window 'SettingsStampPicture' -Visible}
                    if($category -eq 'Diagnostics') {$null=Find-Id $window 'SettingsDiagnosticLog' -Visible}
                    Capture $handle ("settings-$category-$($size.Height)-$theme")
                    Go-Back
                    if($nested) {
                        $null=Find-Id $window ('Settings'+$category) -Visible
                        Go-Back
                    }
                    $null=Find-Id $window 'DemoModeToggle' -Visible
                    $proof+=@{Theme=$theme;Width=$size.Width;Height=$size.Height;Category=$category;Opened=$true;BackVisible=$true}
                }
                # Card details and About are the two modal tasks available with fictional cards.
                foreach($category in 'CardDetails','About') {
                    if($category -eq 'CardDetails') {Open-Row 'SettingsCardsAndDevices'}
                    Open-Row ('Settings'+$category)
                    $dialogId=if($category -eq 'CardDetails') {'CardScroll'} else {'SettingsAboutDialog'}
                    $null=Find-Id $window $dialogId -Visible
                    $captureName=if($category -eq 'CardDetails') {'card-details'} else {'About-dialog'}
                    Capture $handle ("settings-$captureName-$($size.Height)-$theme")
                    (Find-Id $window 'CloseButton' -Visible).GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                    Find-Id $window $dialogId -Gone
                    $null=Find-Id $window ('Settings'+$category) -Visible
                    if($category -eq 'CardDetails') {Go-Back}
                    $proof+=@{Theme=$theme;Width=$size.Width;Height=$size.Height;Category=$category;Opened=$true;Modal=$true;ReturnedToRow=$true}
                }
            }
        } finally {
            if(-not $process.HasExited) {Stop-Process -Id $process.Id -Force}
            $null=$process.WaitForExit(10000);$process.Dispose();$process=$null
            Remove-Item $ready -ErrorAction SilentlyContinue
        }
    }
    $proof|ConvertTo-Json|Set-Content (Join-Path $Output 'settings-navigation-proof.json') -Encoding UTF8
} finally {
    if($null -ne $process -and -not $process.HasExited) {Stop-Process -Id $process.Id -Force}
    foreach($name in $original.Keys) {Set-TestEnvironmentVariable $name $original[$name]}
    Remove-Item -LiteralPath $profileDir -Recurse -Force -ErrorAction SilentlyContinue
}
