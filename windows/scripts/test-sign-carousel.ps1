# Native UI Automation checks for the Sign carousel using fictional cards only.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Output,
      [switch]$WithDocuments,[switch]$WithoutReader)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'test-environment.ps1')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
if(-not ('SignCarouselInput' -as [type])) {
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class SignCarouselInput {
    [StructLayout(LayoutKind.Sequential)] public struct Rect { public int Left,Top,Right,Bottom; }
    [DllImport("user32.dll")] public static extern bool SetWindowPos(IntPtr hwnd,IntPtr after,int x,int y,int w,int h,uint flags);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hwnd,out Rect rect);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr hwnd);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
}
[SignCarouselInput]::SetProcessDPIAware()|Out-Null
New-Item -ItemType Directory -Force $Output|Out-Null
$App=(Resolve-Path $App).Path
$assembly=[IO.Path]::ChangeExtension($App,'.dll')
$marker=[BitConverter]::ToString([Text.Encoding]::Unicode.GetBytes('MSIGN_DEMO_SAVED_CARDS'))
if(-not (Test-Path $assembly) -or -not [BitConverter]::ToString([IO.File]::ReadAllBytes($assembly)).Contains($marker)){
    throw 'A Debug build with the fictional Sign carousel fixture is required.'
}
$profileDir=Join-Path $env:TEMP ('sign-carousel-'+[Guid]::NewGuid().ToString('N'))
$original=@{}
foreach($name in 'MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_DARK','MSIGN_DEMO_SELECTED','MSIGN_DEMO_READY_FILE','MSIGN_DEMO_SAVED_CARDS','MSIGN_QA_STAMP_PREVIEW','MSIGN_QA_FILE_OPTIONS','MSIGN_QA_STAMP_FILE','MSIGN_TEST_PREFERENCES','MSIGN_SCREENSHOT_CAPTURE','MSIGN_QA_NO_HARDWARE') {$original[$name]=[Environment]::GetEnvironmentVariable($name)}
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
function Assert-Selected($window,[int]$page,[string]$holder) {
    for($attempt=0;$attempt -lt 30;$attempt++) {
        $active=Find-Optional $window "CardPage$page"
        if ($active -and $active.Current.ItemStatus -and $active.Current.Name -like "*$holder*") {
            Start-Sleep -Milliseconds 350
            return
        }
        Start-Sleep -Milliseconds 100
    }
    throw "Wrong selected card, expected page $page"
}
function Capture([IntPtr]$window,[string]$name) {
    $rect=New-Object SignCarouselInput+Rect
    [SignCarouselInput]::GetWindowRect($window,[ref]$rect)|Out-Null
    $bitmap=New-Object System.Drawing.Bitmap(($rect.Right-$rect.Left),($rect.Bottom-$rect.Top))
    $graphics=[System.Drawing.Graphics]::FromImage($bitmap)
    try {$graphics.CopyFromScreen($rect.Left,$rect.Top,0,0,$bitmap.Size);$bitmap.Save((Join-Path $Output ($name+'.png')),[System.Drawing.Imaging.ImageFormat]::Png)}
    finally {$graphics.Dispose();$bitmap.Dispose()}
}
try {
    $ready=Join-Path $env:TEMP ('sign-carousel-ready-'+[Guid]::NewGuid().ToString('N')+'.json')
    $env:MSIGN_DEMO_CARDS='1';$env:MSIGN_DEMO_PAGE='sign';$env:MSIGN_DEMO_SELECTED='0';$env:MSIGN_DEMO_DARK='0'
    if ($WithoutReader) {$env:MSIGN_DEMO_CARDS='none'}
    $env:MSIGN_DEMO_READY_FILE=$ready;$env:MSIGN_DEMO_SAVED_CARDS='1'
    New-Item -ItemType Directory $profileDir|Out-Null
    $env:MSIGN_TEST_PREFERENCES=Join-Path $profileDir 'preferences.json'
    @{Language='en-US';BridgeEnabled=$false;DemoModeEnabled=$true;FirstRunDone=$true} | ConvertTo-Json | Set-Content $env:MSIGN_TEST_PREFERENCES -Encoding UTF8
    $env:MSIGN_SCREENSHOT_CAPTURE='1';$env:MSIGN_QA_NO_HARDWARE='1'
    $env:MSIGN_QA_STAMP_PREVIEW=$null;$env:MSIGN_QA_FILE_OPTIONS=$null;$env:MSIGN_QA_STAMP_FILE=$null
    if ($WithDocuments) {$env:MSIGN_QA_STAMP_PREVIEW='1';$env:MSIGN_QA_FILE_OPTIONS='1'}
    $process=Start-Process $App -PassThru
    for($attempt=0;$attempt -lt 150 -and -not (Test-Path $ready);$attempt++) {
        if($process.HasExited) {throw 'App exited before readiness'};Start-Sleep -Milliseconds 200
    }
    if(-not (Test-Path $ready)) {throw 'Sign did not become ready'}
    $state=Get-Content $ready -Raw|ConvertFrom-Json
    $handle=[IntPtr]([long]$state.Window)
    [SignCarouselInput]::SetForegroundWindow($handle)|Out-Null
    [SignCarouselInput]::SetWindowPos($handle,[IntPtr]::Zero,100,30,1650,1010,0)|Out-Null
    Start-Sleep -Milliseconds 700
    $window=[System.Windows.Automation.AutomationElement]::FromHandle($handle)

    $null=Wait-Id $window 'SignPageTitle'
    $null=Wait-Id $window 'CardPage3'
    if (Find-Optional $window 'CardPage4') {throw 'A connected certificate appeared twice'}
    Assert-Selected $window 1 'POPESCU'
    if ($WithoutReader) {
        $null=Wait-Id $window 'SignInsertCard'
        Wait-Gone $window 'SignCardDetails'
        Invoke-Element (Wait-Id $window 'CardPage2')
        Assert-Selected $window 2 'RUSU'
        $null=Wait-Id $window 'SignInsertCard'
        if ($WithDocuments -and (Wait-Id $window 'SignDocuments').Current.IsEnabled) {throw 'Signing is enabled without a reader'}
        Capture $handle 'no-reader'
        @{WithoutReader=$true;SavedOnly=$true;DocumentsQueued=$WithDocuments.IsPresent}|ConvertTo-Json|
            Set-Content (Join-Path $Output 'sign-carousel-proof.json') -Encoding UTF8
        return
    }
    $null=Wait-Id $window 'SignCardDetails'
    if ($WithDocuments -and -not (Wait-Id $window 'SignDocuments').Current.IsEnabled) {throw 'Cannot sign a demo document with the inserted card'}
    Capture $handle 'after-connected'
    Invoke-Element (Wait-Id $window 'CardNext')
    Assert-Selected $window 2 'RUSU'
    $null=Wait-Id $window 'SignInsertCard'
    Wait-Gone $window 'SignCardDetails'
    if ($WithDocuments -and (Wait-Id $window 'SignDocuments').Current.IsEnabled) {throw 'A saved preview can sign with another card'}
    if (-not $WithDocuments) {Wait-Gone $window 'SignDocuments'}
    Capture $handle 'after-saved'
    Invoke-Element (Wait-Id $window 'CardPage3')
    Assert-Selected $window 3 'MUNTEANU'
    Wait-Gone $window 'CardNext'
    (Wait-Id $window 'CardPage3').SetFocus()
    if ([SignCarouselInput]::GetForegroundWindow() -ne $handle) {throw 'Lost focus on the test window'}
    [System.Windows.Forms.SendKeys]::SendWait('{LEFT}')
    Assert-Selected $window 2 'RUSU'
    Invoke-Element (Wait-Id $window 'CardPrevious')
    Assert-Selected $window 1 'POPESCU'
    Wait-Gone $window 'SignInsertCard'
    $null=Wait-Id $window 'SignCardDetails'
    if ($WithDocuments -and -not (Wait-Id $window 'SignDocuments').Current.IsEnabled) {throw 'Returning to the connected card did not restore Sign'}
    @{Deduplicated=$true;Arrows=$true;Dots=$true;Keyboard=$true;SavedGuidance=$true;ReaderDetailsRestored=$true;DocumentsQueued=$WithDocuments.IsPresent;PreviewSigningDisabled=$true}|ConvertTo-Json|
        Set-Content (Join-Path $Output 'sign-carousel-proof.json') -Encoding UTF8
} finally {
    if($null -ne $process -and -not $process.HasExited) {Stop-Process -Id $process.Id -Force}
    if($null -ne $process) {$null=$process.WaitForExit(10000);$process.Dispose()}
    if(Test-Path $profileDir) {Remove-Item -LiteralPath $profileDir -Recurse -Force}
    if($ready) {Remove-Item $ready -ErrorAction SilentlyContinue}
    foreach($name in $original.Keys) {Set-TestEnvironmentVariable $name $original[$name]}
}
