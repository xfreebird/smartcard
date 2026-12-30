# Native proof of "Change PIN" with fictional cards: the Card page offers it, the dialog checks its three boxes,
# runs the simulated steps and says how the change ended. No reader, card, saved credential or real PIN is used.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Output)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'test-environment.ps1')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing
if(-not ('PinChangeInput' -as [type])) {
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class PinChangeInput {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left,Top,Right,Bottom; }
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int w,int h,uint flags);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect rect);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
}
[PinChangeInput]::SetProcessDPIAware()|Out-Null
New-Item -ItemType Directory -Force $Output|Out-Null
$original=@{}
foreach($name in 'MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_DARK','MSIGN_DEMO_SELECTED','MSIGN_DEMO_READY_FILE','MSIGN_DEMO_PIN_ONLY') {$original[$name]=[Environment]::GetEnvironmentVariable($name)}
$process=$null
function Find-Optional($parent,[string]$id) {
    $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$id)
    return $parent.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
}
function Wait-Id($parent,[string]$id,[int]$seconds=10) {
    for($attempt=0;$attempt -lt $seconds*10;$attempt++) {
        $element=Find-Optional $parent $id
        if($null -ne $element -and -not $element.Current.IsOffscreen) {return $element}
        Start-Sleep -Milliseconds 100
    }
    throw "Missing native UI element: $id"
}
function Wait-Gone($parent,[string]$id,[int]$seconds=10) {
    for($attempt=0;$attempt -lt $seconds*10;$attempt++) {
        $element=Find-Optional $parent $id
        if($null -eq $element -or $element.Current.IsOffscreen) {return}
        Start-Sleep -Milliseconds 100
    }
    throw "Native UI element stayed: $id"
}
function Invoke-Element($element) {$element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()}
# Synthetic digits only: the app runs with fictional cards and sends nothing anywhere.
function Set-Box($window,[string]$id,[string]$value) {
    (Wait-Id $window $id).GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($value)
    Start-Sleep -Milliseconds 200
}
function Capture([IntPtr]$window,[string]$name) {
    $rect=New-Object PinChangeInput+Rect
    [PinChangeInput]::GetWindowRect($window,[ref]$rect)|Out-Null
    $bitmap=New-Object System.Drawing.Bitmap(($rect.Right-$rect.Left),($rect.Bottom-$rect.Top))
    $graphics=[System.Drawing.Graphics]::FromImage($bitmap)
    try {$graphics.CopyFromScreen($rect.Left,$rect.Top,0,0,$bitmap.Size);$bitmap.Save((Join-Path $Output ($name+'.png')),[System.Drawing.Imaging.ImageFormat]::Png)}
    finally {$graphics.Dispose();$bitmap.Dispose()}
}
try {
    $ready=Join-Path $env:TEMP ('pin-change-ready-'+[Guid]::NewGuid().ToString('N')+'.json')
    $env:MSIGN_DEMO_CARDS='2';$env:MSIGN_DEMO_PAGE='settings';$env:MSIGN_DEMO_SELECTED='1';$env:MSIGN_DEMO_DARK='0'
    $env:MSIGN_DEMO_READY_FILE=$ready;$env:MSIGN_DEMO_PIN_ONLY=$null
    $process=Start-Process $App -PassThru
    for($attempt=0;$attempt -lt 150 -and -not (Test-Path $ready);$attempt++) {
        if($process.HasExited) {throw 'App exited before readiness'};Start-Sleep -Milliseconds 200
    }
    if(-not (Test-Path $ready)) {throw 'Settings did not become ready'}
    $state=Get-Content $ready -Raw|ConvertFrom-Json
    $handle=[IntPtr]([long]$state.Window)
    [PinChangeInput]::SetForegroundWindow($handle)|Out-Null
    [PinChangeInput]::SetWindowPos($handle,[IntPtr]::Zero,0,0,1100,760,0x0006)|Out-Null
    Start-Sleep -Milliseconds 700
    $window=[System.Windows.Automation.AutomationElement]::FromHandle($handle)

    Invoke-Element (Wait-Id $window 'SettingsCardsAndDevices')
    Invoke-Element (Wait-Id $window 'SettingsCardDetails')
    $null=Wait-Id $window 'CardScroll'
    # The PIN actions sit below the card's details: bring them into view as a user scrolling would.
    $change=Find-Optional $window 'CardChangePin'
    if($null -eq $change) {throw 'Missing native UI element: CardChangePin'}
    $scrollItem=$null
    if($change.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scrollItem)) {$scrollItem.ScrollIntoView()}
    $change=Wait-Id $window 'CardChangePin'
    if(-not $change.Current.IsEnabled) {throw 'Change PIN is not offered for a card in a reader'}
    Capture $handle 'card-page'
    Invoke-Element $change

    # One dialog at a time: the card's dialog closes, then the change dialog opens.
    $null=Wait-Id $window 'PinChangeCurrent'
    $primary=Wait-Id $window 'PrimaryButton'
    if($primary.Current.IsEnabled) {throw 'An empty form can be sent'}
    Set-Box $window 'PinChangeCurrent' '12345678'
    Set-Box $window 'PinChangeNew' '87651234'
    Set-Box $window 'PinChangeRepeat' '87651235'
    $null=Wait-Id $window 'PinChangeHint'
    if((Wait-Id $window 'PrimaryButton').Current.IsEnabled) {throw 'A new PIN that was not repeated identically can be sent'}
    Capture $handle 'pin-change-mismatch'
    Set-Box $window 'PinChangeRepeat' '87651234'
    $primary=Wait-Id $window 'PrimaryButton'
    if(-not $primary.Current.IsEnabled) {throw 'A valid form cannot be sent'}
    Invoke-Element $primary

    $null=Wait-Id $window 'PinChangeResult' 20
    Wait-Gone $window 'PinChangeCurrent'
    Start-Sleep -Milliseconds 400
    Capture $handle 'pin-change-done'
    $close=Wait-Id $window 'CloseButton'
    Invoke-Element $close
    Wait-Gone $window 'PinChangeResult'
    @{Offered=$true;EmptyRefused=$true;MismatchRefused=$true;Finished=$true;Closed=$true}|ConvertTo-Json|
        Set-Content (Join-Path $Output 'pin-change-proof.json') -Encoding UTF8
} finally {
    if($null -ne $process -and -not $process.HasExited) {Stop-Process -Id $process.Id -Force}
    if($null -ne $process) {$null=$process.WaitForExit(10000);$process.Dispose()}
    if($ready) {Remove-Item $ready -ErrorAction SilentlyContinue}
    foreach($name in $original.Keys) {Set-TestEnvironmentVariable $name $original[$name]}
}
