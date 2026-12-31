# Debug-only fictional wallet menus. Never opens a real reader, credential or biometric prompt.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Output,[switch]$DarkOnly)
$ErrorActionPreference='Stop'
. (Join-Path $PSScriptRoot 'test-environment.ps1')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Windows.Forms
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class TokenSettingsInput {
 [StructLayout(LayoutKind.Sequential)] public struct Rect {public int Left,Top,Right,Bottom;}
 [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@
[TokenSettingsInput]::SetProcessDPIAware()|Out-Null
$App=(Resolve-Path $App).Path
$assembly=[IO.Path]::ChangeExtension($App,'.dll')
$marker=[BitConverter]::ToString([Text.Encoding]::Unicode.GetBytes('MSIGN_TEST_PREFERENCES'))
if(-not(Test-Path $assembly) -or -not[BitConverter]::ToString([IO.File]::ReadAllBytes($assembly)).Contains($marker)){throw 'An isolated Debug build is required.'}
New-Item -ItemType Directory -Force $Output|Out-Null
$fixtureDirectory=Join-Path $env:TEMP ('usb-settings-'+[Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory $fixtureDirectory|Out-Null
$original=@{}
foreach($name in 'MSIGN_TEST_PREFERENCES','MSIGN_SCREENSHOT_CAPTURE','MSIGN_QA_NO_HARDWARE','MSIGN_UI_DIAGNOSTICS','MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_READY_FILE','MSIGN_DEMO_DARK','MSIGN_DEMO_SELECTED','MSIGN_DEMO_PIN_ONLY','MSIGN_DEMO_PIN_ROLE','MSIGN_DEMO_TOKEN_PINS','MSIGN_DEMO_TOKEN_CHANGE','MSIGN_DEMO_PHONE','MSIGN_DEMO_PIN_SITE','MSIGN_DEMO_PIN_ATTEMPTS'){$original[$name]=[Environment]::GetEnvironmentVariable($name)}
$process=$null
$proof=@()
function Find($parent,[string]$id){
 $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$id)
 return $parent.FindAll([System.Windows.Automation.TreeScope]::Descendants,$condition)
}
function One($parent,[string]$id){
 $deadline=[DateTime]::UtcNow.AddSeconds(10)
 do{
  $items=Find $parent $id
  if($items.Count -ne 0){break}
  Start-Sleep -Milliseconds 100
 }while([DateTime]::UtcNow -lt $deadline -and -not$process.HasExited)
 if($items.Count -ne 1){throw "Expected one $id; found $($items.Count)."}
 return $items[0]
}
function Invoke($element){
 $scroll=$null
 if($element.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}
 $element.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
 Start-Sleep -Milliseconds 180
}
function Capture([IntPtr]$handle,[string]$name){
 for($i=0;$i -lt 8 -and [TokenSettingsInput]::GetForegroundWindow() -ne $handle;$i++){
  [TokenSettingsInput]::SetForegroundWindow($handle)|Out-Null;Start-Sleep -Milliseconds 120
 }
 if([TokenSettingsInput]::GetForegroundWindow() -ne $handle){throw 'Refusing to capture an obscured fixture.'}
 Start-Sleep -Milliseconds 350
 $rect=New-Object TokenSettingsInput+Rect
 [TokenSettingsInput]::GetWindowRect($handle,[ref]$rect)|Out-Null
 $bitmap=New-Object System.Drawing.Bitmap(($rect.Right-$rect.Left),($rect.Bottom-$rect.Top))
 $graphics=[System.Drawing.Graphics]::FromImage($bitmap)
 try{$graphics.CopyFromScreen($rect.Left,$rect.Top,0,0,$bitmap.Size);$bitmap.Save((Join-Path $Output ($name+'.png')),[System.Drawing.Imaging.ImageFormat]::Png)}
 finally{$graphics.Dispose();$bitmap.Dispose()}
}
function Launch([string]$name){
 $ready=Join-Path $fixtureDirectory ($name+'-ready.json')
 $env:MSIGN_DEMO_READY_FILE=$ready
 $script:process=Start-Process $App -PassThru
 for($i=0;$i -lt 900 -and -not(Test-Path $ready);$i++){
  if($process.HasExited){throw 'Fictional app exited before readiness.'};Start-Sleep -Milliseconds 200
 }
 if(-not(Test-Path $ready)){
  $process.Refresh()
  @{Pid=$process.Id;Window=$process.MainWindowHandle.ToInt64();Title=$process.MainWindowTitle}|ConvertTo-Json|Set-Content (Join-Path $Output ('not-ready-'+$name+'.json'))
  $trace=Join-Path $env:TEMP 'esemnbun-ui-startup.log'
  if(Test-Path $trace){Get-Content $trace -Tail 60|Set-Content (Join-Path $Output ('startup-'+$name+'.log'))}
  throw 'Fictional app did not become ready.'
 }
 $state=Get-Content $ready -Raw|ConvertFrom-Json
 if($state.ProcessId -ne $process.Id){throw 'Readiness came from another process.'}
 $script:handle=[IntPtr]([long]$state.Window)
 $script:window=[System.Windows.Automation.AutomationElement]::FromHandle($handle)
 return $state
}
function Stop-Owned{
 if($process -and -not$process.HasExited){Stop-Process -Id $process.Id -Force;$process.WaitForExit(5000)|Out-Null}
 $script:process=$null
}
try{
 $env:MSIGN_TEST_PREFERENCES=Join-Path $fixtureDirectory 'preferences.json'
 $env:MSIGN_SCREENSHOT_CAPTURE='1';$env:MSIGN_QA_NO_HARDWARE='1';$env:MSIGN_UI_DIAGNOSTICS='1'
 $env:MSIGN_DEMO_PAGE='sign';$env:MSIGN_DEMO_DARK='0';$env:MSIGN_DEMO_SELECTED='0'
 Set-TestEnvironmentVariable 'MSIGN_DEMO_PIN_ONLY' $null
 foreach($language in $(if($DarkOnly){@()}else{'en-US','ro-RO','ru-RU'})){
  foreach($scenario in 'tokens','token-epass','token-company'){
   @{Language=$language;Theme='light';FirstRunDone=$true;BridgeEnabled=$false;DemoModeEnabled=$true;RememberPin=$false}|ConvertTo-Json|Set-Content $env:MSIGN_TEST_PREFERENCES -Encoding UTF8
   $env:MSIGN_DEMO_CARDS=$scenario
   $name=$language+'-'+$scenario
   $state=Launch $name
   if($state.ActualPage -ne 'SignPage'){throw 'Wrong fictional page.'}
   $options=One $window 'TokenFaceOptions'
   $face=One $window 'WalletCard1'
   $o=$options.Current.BoundingRectangle;$f=$face.Current.BoundingRectangle
   if(-not$options.Current.IsEnabled -or $options.Current.IsOffscreen -or [string]::IsNullOrWhiteSpace($options.Current.Name) -or
      $o.Left -lt $f.Left -or $o.Right -gt $f.Right -or $o.Top -lt $f.Top -or $o.Bottom -gt $f.Bottom){throw 'Token menu is not independently visible on the face.'}
   $below=Find $window 'SignCardOptions'
   if(@($below|Where-Object{-not$_.Current.IsOffscreen}).Count){throw 'Duplicate below-token menu is visible.'}
   $options.SetFocus()
   Invoke $options
   $change=One $window 'TokenPinChange';$puk=One $window 'TokenPinNewWithPuk';$save=One $window 'TokenPinSave';$null=One $window 'TokenPinHelp'
   if(-not$change.Current.IsEnabled -or $puk.Current.IsEnabled -or -not$save.Current.IsEnabled -or $change.Current.Name -like 'Token_*' -or $puk.Current.Name -like 'Token_*'){
    throw 'The token menu must offer change, a disabled PUK entry, save and help.'
   }
   Capture $handle ('modern-token-face-'+$name)
   $proof+=@{Language=$language;Scenario=$scenario;MenuName=$options.Current.Name;MenuBounds=$o.ToString();FaceBounds=$f.ToString();ChangeName=$change.Current.Name;PukName=$puk.Current.Name;PukDisabled=$true;Duplicate=$false;RealHardware=$false}
   # The production dialog with typed fictional digits: rules, one submission, and saving only on request.
   Invoke $change
   $submit=One $window 'PrimaryButton'
   if($submit.Current.IsEnabled){throw 'An empty form must not be submitted.'}
   [TokenSettingsInput]::SetForegroundWindow($handle)|Out-Null
   foreach($entry in @(@('PinChangeCurrent','00000000'),@('PinChangeNew','13572468'),@('PinChangeRepeat','13572468'))){
    (One $window $entry[0]).SetFocus();Start-Sleep -Milliseconds 120
    [System.Windows.Forms.SendKeys]::SendWait($entry[1]);Start-Sleep -Milliseconds 120
   }
   Invoke (One $window 'PinReveal')
   Capture $handle ('modern-token-change-typed-'+$name)
   if(-not$submit.Current.IsEnabled){throw 'A complete form must be submittable.'}
   Invoke $submit
   $keep=One $window 'PinChangeSaveNew'
   Invoke $keep
   if(@(Find $window 'PinChangeSaveNew'|Where-Object{-not$_.Current.IsOffscreen}).Count){throw 'Saving is offered once.'}
   Capture $handle ('modern-token-change-saved-'+$name)
   Stop-Owned
  }
 }
 # Every state of the change dialog, the saved list, the prompts and the phone choice. States come from the Debug previews.
 function Settle([string]$language,[string]$theme){
  @{Language=$language;Theme=$theme;FirstRunDone=$true;BridgeEnabled=$false;DemoModeEnabled=$true;RememberPin=$false}|ConvertTo-Json|Set-Content $env:MSIGN_TEST_PREFERENCES -Encoding UTF8
  $env:MSIGN_DEMO_DARK=if($theme -eq 'dark'){'1'}else{'0'}
 }
 foreach($look in @(@('en-US','light'),@('ro-RO','light'),@('ru-RU','light'),@('en-US','dark'))){
  if($DarkOnly -and $look[1] -ne 'dark'){continue}
  Settle $look[0] $look[1]
  $suffix=$look[0]+'-'+$look[1]
  foreach($family in 'token-safenet','token-epass'){
   $env:MSIGN_DEMO_CARDS=$family
   foreach($state in 'empty','form','low','progress','changed','wrong','blocked','unknown'){
    if($look[0] -ne 'en-US' -and $state -notin 'form','changed','unknown'){continue}
    if($look[1] -eq 'dark' -and $state -notin 'form','low','wrong','changed'){continue}
    $env:MSIGN_DEMO_TOKEN_CHANGE=$state
    $null=Launch ('change-'+$family+$state+$suffix)
    $null=One $window 'TokenHeader'
    if($state -in 'changed','wrong','blocked','unknown'){$null=One $window 'PinChangeResult'}
    if($state -eq 'low' -and $family -eq 'token-safenet' -and (One $window 'PrimaryButton').Current.IsEnabled){throw 'One attempt left must not be spent here.'}
    Capture $handle ('modern-change-'+$family+'-'+$state+'-'+$suffix)
    Stop-Owned
   }
  }
  Set-TestEnvironmentVariable 'MSIGN_DEMO_TOKEN_CHANGE' $null
  $env:MSIGN_DEMO_CARDS='tokens';$env:MSIGN_DEMO_TOKEN_PINS='1';$env:MSIGN_DEMO_PAGE='settings'
  $null=Launch ('list-'+$suffix)
  Invoke (One $window 'SettingsCardsAndDevices')
  Invoke (One $window 'SettingsUsbTokens')
  $null=One $window 'SettingsMpassSac'
  Capture $handle ('modern-usb-settings-'+$suffix)
  $rows=Find $window 'SavedTokenPinChange'
  if($rows.Count -ne 3 -or -not$rows[0].Current.IsEnabled -or -not$rows[1].Current.IsEnabled -or $rows[2].Current.IsEnabled){throw 'Connected tokens come first and only they can change a PIN.'}
  $scroll=$null
  if($rows[2].TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}else{$rows[2].SetFocus()}
  Capture $handle ('modern-saved-tokens-'+$suffix)
  Stop-Owned
  Set-TestEnvironmentVariable 'MSIGN_DEMO_TOKEN_PINS' $null
  $env:MSIGN_DEMO_PAGE='sign';$env:MSIGN_DEMO_PHONE='intro'
  $null=Launch ('phone-'+$suffix)
  Capture $handle ('modern-phone-'+$suffix)
  Stop-Owned
  foreach($state in 'token','safenet','token-away'){
   $env:MSIGN_DEMO_PHONE=$state
   $null=Launch ('phone-'+$state+'-'+$suffix)
   Capture $handle ('modern-phone-'+$state+'-'+$suffix)
   Stop-Owned
  }
  Set-TestEnvironmentVariable 'MSIGN_DEMO_PHONE' $null
  $env:MSIGN_DEMO_PIN_ONLY='1';$env:MSIGN_DEMO_PIN_SITE='mpass.gov.md';$env:MSIGN_DEMO_PIN_ATTEMPTS='2'
  foreach($role in 'user','epass','signature'){
   $env:MSIGN_DEMO_PIN_ROLE=$role
   $null=Launch ('pin-'+$role+$suffix)
   $null=One $window 'PinReveal'
   if((One $window 'PinSubmit').Current.IsEnabled){throw 'An empty PIN must not be submitted.'}
   Capture $handle ('modern-pin-'+$role+'-'+$suffix)
   Stop-Owned
  }
  foreach($name in 'MSIGN_DEMO_PIN_ONLY','MSIGN_DEMO_PIN_SITE','MSIGN_DEMO_PIN_ATTEMPTS','MSIGN_DEMO_PIN_ROLE'){Set-TestEnvironmentVariable $name $null}
 }
 $proof|ConvertTo-Json -Depth 4|Set-Content (Join-Path $Output 'token-face-proof.json') -Encoding UTF8
 if($DarkOnly){Write-Output 'TOKEN_FACE_OPTIONS PASS DARK_ONLY';return}
 Write-Output 'TOKEN_FACE_OPTIONS PASS THREE_TOKEN_PROFILES THREE_LANGUAGES ON_FACE CHANGE_DIALOG_STATES SAVED_LIST PROMPTS PHONE NO_HARDWARE'
}finally{
 Stop-Owned
 foreach($entry in $original.GetEnumerator()){Set-TestEnvironmentVariable $entry.Key $entry.Value}
 Remove-Item $fixtureDirectory -Recurse -Force -ErrorAction SilentlyContinue
}
