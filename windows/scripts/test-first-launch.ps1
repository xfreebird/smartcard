# Native app first/manual launch with fresh isolated storage, no mock/force-show switches, no signing actions.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Output)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'test-environment.ps1')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
. (Join-Path $PSScriptRoot 'ui-automation.ps1')
Add-Type -AssemblyName System.Drawing
if (-not ('CaptureWindow' -as [type])) {
    Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class CaptureWindow {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left, Top, Right, Bottom; }
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd, out Rect rect);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
}
[CaptureWindow]::SetProcessDPIAware() | Out-Null
$presentReaders=@(Get-PnpDevice -Class SmartCardReader -PresentOnly -ErrorAction SilentlyContinue)
if($presentReaders.Count -gt 0) {throw 'Detach smart-card readers before the isolated ordinary-launch test.'}
$labels=@()
Get-ChildItem (Join-Path $PSScriptRoot '..\src\MoldSign.App\Strings\*\Resources.resw') | ForEach-Object {
    $strings=New-Object System.Xml.XmlDocument
    $strings.Load($_.FullName)
    $node=$strings.SelectSingleNode("/root/data[@name='DropTitle.Text']/value")
    if($null -ne $node) {$labels += $node.InnerText}
}
$original=@{}
foreach($name in 'MSIGN_TEST_PREFERENCES','MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_PIN_ONLY','MSIGN_DEMO_READY_FILE','MSIGN_DEMO_SELECTED','MSIGN_DEMO_DARK','MSIGN_UI_TEST_SCENARIO','MSIGN_SCREENSHOT_CAPTURE','MSIGN_UI_DIAGNOSTICS') {
    $original[$name]=[Environment]::GetEnvironmentVariable($name)
    Set-TestEnvironmentVariable $name $null
}
$testProfile=Join-Path $Output ('fresh-profile-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $testProfile | Out-Null
$preferences=Join-Path $testProfile 'settings.json'
# Network listener off; FirstRunDone is absent (fresh false default), no instruction to open a window.
'{"BridgeEnabled":false}' | Set-Content $preferences -Encoding UTF8
$env:MSIGN_TEST_PREFERENCES=$preferences
$process=$null
$second=$null
function Wait-MainWindow([System.Diagnostics.Process]$started) {
    for($i=0;$i -lt 150;$i++) {
        $started.Refresh()
        if($started.HasExited) {return $false}
        if($started.MainWindowHandle -ne 0) {return $true}
        Start-Sleep -Milliseconds 200
    }
    return $false
}
try {
    for($launch=0;$launch -lt 2;$launch++) {
        $process=Start-Process -FilePath $App -PassThru
        for($i=0;$i -lt 100;$i++) {
            Start-Sleep -Milliseconds 200
            $process.Refresh()
            if($process.HasExited) {throw 'Ordinary app launch exited before presenting its main window.'}
            if($process.MainWindowHandle -ne 0) {break}
        }
        if($process.MainWindowHandle -eq 0) {throw 'Ordinary launch did not show a main window.'}
        $window=[System.Windows.Automation.AutomationElement]::FromHandle($process.MainWindowHandle)
        if($launch -eq 0) {
            # The first run shows the onboarding dialog; dismiss it so the page itself is checked.
            $dismissed=$false
            # ContentDialog is hosted in a popup and can take longer to initialize on ARM emulation.
            # Search the process's desktop accessibility tree, not only the main window subtree.
            for($i=0;$i -lt 150;$i++) {
                $idCondition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,'PrimaryButton')
                $processCondition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ProcessIdProperty,$process.Id)
                $condition=[System.Windows.Automation.AndCondition]::new($idCondition,$processCondition)
                $button=Find-AppAutomationElements $process $condition | Select-Object -First 1
                if($null -ne $button) {
                    [void]$button.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
                    $dismissed=$true
                    break
                }
                if($dismissed) {break}
                Start-Sleep -Milliseconds 100
            }
            if(-not $dismissed) {throw 'First-run onboarding was not presented for dismissal.'}
            Start-Sleep -Milliseconds 300
        }
        $ready=$false
        for($i=0;$i -lt 50;$i++) {
            foreach($label in $labels) {
                $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty,$label)
                $text=$window.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
                if($null -ne $text -and -not $text.Current.IsOffscreen) {$ready=$true;break}
            }
            if($ready) {break}
            Start-Sleep -Milliseconds 100
        }
        if(-not $ready) {throw 'The ordinary first launch did not render the Sign page.'}
        if($launch -eq 0) {
            [CaptureWindow]::SetForegroundWindow($process.MainWindowHandle) | Out-Null
            Start-Sleep -Milliseconds 150
            if([CaptureWindow]::GetForegroundWindow() -ne $process.MainWindowHandle) {throw 'First-launch window is obscured.'}
            $rect=New-Object CaptureWindow+Rect
            [CaptureWindow]::GetWindowRect($process.MainWindowHandle,[ref]$rect) | Out-Null
            $bitmap=New-Object System.Drawing.Bitmap(($rect.Right-$rect.Left),($rect.Bottom-$rect.Top))
            $graphics=[System.Drawing.Graphics]::FromImage($bitmap)
            try {
                $graphics.CopyFromScreen($rect.Left,$rect.Top,0,0,$bitmap.Size)
                $bitmap.Save((Join-Path $Output 'ordinary-first-launch.png'),[System.Drawing.Imaging.ImageFormat]::Png)
            } finally {$graphics.Dispose();$bitmap.Dispose()}
        }
        $persisted=$false
        for($i=0;$i -lt 30;$i++) {
            # The onboarding persists completion asynchronously once dismissed; allow that save to land.
            $state=Get-Content $preferences -Raw | ConvertFrom-Json
            if($state.FirstRunDone) {$persisted=$true;break}
            Start-Sleep -Milliseconds 100
        }
        if(-not $persisted) {throw 'First launch did not persist completion in the isolated profile.'}
        Stop-Process -Id $process.Id -Force
        $process.WaitForExit(3000) | Out-Null
    }
    # Settings > General > "Show the window when the app starts", turned off: an ordinary start stays in the
    # notification area, a second start opens the running app's window, and Sign from the taskbar still opens it.
    $state=Get-Content $preferences -Raw | ConvertFrom-Json
    $state | Add-Member -NotePropertyName ShowWindowAtLaunch -NotePropertyValue $false -Force
    $state | ConvertTo-Json | Set-Content $preferences -Encoding UTF8
    # The startup trace names what the start decided, once its notification-area icon exists.
    $stages=Join-Path ([IO.Path]::GetTempPath()) 'esemnbun-ui-startup.log'
    Remove-Item $stages -ErrorAction SilentlyContinue
    $env:MSIGN_UI_DIAGNOSTICS='1'
    $process=Start-Process -FilePath $App -PassThru
    $decision=$null
    for($i=0;$i -lt 150 -and $null -eq $decision;$i++) {
        Start-Sleep -Milliseconds 200
        $process.Refresh()
        if($process.HasExited) {throw 'The app exited instead of staying in the notification area.'}
        if(Test-Path $stages) {$decision=@(Get-Content $stages) -match ' launch (opens the window|stays in the notification area)$' | Select-Object -First 1}
    }
    if($null -eq $decision) {throw 'The app did not finish starting.'}
    Start-Sleep -Seconds 1
    $process.Refresh()
    if($process.HasExited) {throw 'The app exited instead of staying in the notification area.'}
    if($decision -notmatch 'stays in the notification area$' -or $process.MainWindowHandle -ne 0 -or
       (@(Get-Content $stages) -match ' before main window$')) {
        throw 'An ordinary start opened the window although the setting is off.'
    }
    $second=Start-Process -FilePath $App -PassThru
    if(-not $second.WaitForExit(30000)) {throw 'A second start did not hand over to the running app.'}
    if(-not (Wait-MainWindow $process)) {throw 'A second start did not open the window of the running app.'}
    Stop-Process -Id $process.Id -Force
    $process.WaitForExit(3000) | Out-Null
    $process=Start-Process -FilePath $App -ArgumentList '--sign' -PassThru
    if(-not (Wait-MainWindow $process)) {throw 'Sign from the taskbar did not open the window while the setting is off.'}
    Stop-Process -Id $process.Id -Force
    $process.WaitForExit(3000) | Out-Null
    @{FreshProfileShowsWindow=$true;SubsequentOrdinaryLaunchShowsWindow=$true;NoForcedUiArguments=$true;
      NoDemoOrPinPreviewFlags=$true;IsolatedStorage=$true;SigningOrPinActions=$false;
      TurnedOffOrdinaryLaunchStaysInNotificationArea=$true;TurnedOffSecondLaunchOpensWindow=$true;
      TurnedOffSignLaunchOpensWindow=$true} |
        ConvertTo-Json | Set-Content (Join-Path $Output 'ordinary-first-launch-proof.json') -Encoding UTF8
} finally {
    if($null -ne $second -and -not $second.HasExited) {Stop-Process -Id $second.Id -Force}
    if($null -ne $process -and -not $process.HasExited) {Stop-Process -Id $process.Id -Force}
    foreach($name in $original.Keys) {Set-TestEnvironmentVariable $name $original[$name]}
    Remove-Item -Recurse -Force $testProfile -ErrorAction SilentlyContinue
}
