# Debug-only fictional Settings/PIN forms. Never opens a real reader, credential or biometric prompt.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Output)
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
foreach($name in 'MSIGN_TEST_PREFERENCES','MSIGN_SCREENSHOT_CAPTURE','MSIGN_QA_NO_HARDWARE','MSIGN_UI_DIAGNOSTICS','MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_READY_FILE','MSIGN_DEMO_DARK','MSIGN_DEMO_SELECTED','MSIGN_DEMO_PIN_ONLY','MSIGN_DEMO_PIN_ROLE','MSIGN_DEMO_TOKEN_PINS'){$original[$name]=[Environment]::GetEnvironmentVariable($name)}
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
 for($i=0;$i -lt 300 -and -not(Test-Path $ready);$i++){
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
 @{Language='en-US';Theme='light';FirstRunDone=$true;BridgeEnabled=$false;DemoModeEnabled=$true;RememberPin=$true}|ConvertTo-Json|Set-Content $env:MSIGN_TEST_PREFERENCES -Encoding UTF8
 $env:MSIGN_SCREENSHOT_CAPTURE='1';$env:MSIGN_QA_NO_HARDWARE='1';$env:MSIGN_UI_DIAGNOSTICS='1';$env:MSIGN_DEMO_CARDS='none';$env:MSIGN_DEMO_PAGE='settings';$env:MSIGN_DEMO_DARK='0';$env:MSIGN_DEMO_SELECTED='0'
 Set-TestEnvironmentVariable 'MSIGN_DEMO_PIN_ONLY' $null
 foreach($saved in $false,$true){
  Set-TestEnvironmentVariable 'MSIGN_DEMO_TOKEN_PINS' $(if($saved){'1'}else{$null})
  $name=if($saved){'saved'}else{'empty'}
  $state=Launch $name
  if($state.ActualPage -ne 'SettingsPage'){throw 'Wrong fictional page.'}
  Invoke (One $window 'SettingsCardsAndDevices')
  Capture $handle ('modern-cards-devices-'+$name)
  Invoke (One $window 'SettingsUsbTokens')
  $native=One $window 'SettingsNativeTokens'
  if($native.Current.IsEnabled){throw 'Fictional support switch must be disabled.'}
  $panel=$window
  if((Find $panel 'SavedCardsAdd').Count -or (Find $panel 'SavedCardsUnlockTime').Count){throw 'eID-only controls reached the USB page.'}
  $rows=Find $panel 'SavedTokenPin'
  if($rows.Count -ne $(if($saved){3}else{0})){throw 'Wrong fictional role count.'}
  if(-not$saved){$null=One $panel 'SavedTokenPinsEmpty'}
  Capture $handle ('modern-usb-tokens-'+$name)
  if((Find $panel 'SavedTokenPinChangeSaved').Count -ne $rows.Count){throw 'Every saved native PIN can be changed.'}
  if($saved){
   $details=(Find $panel 'SavedTokenPinDetails')[2]
   $details.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
   $scroll=$null
   if($details.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}
   Start-Sleep -Milliseconds 180
   Capture $handle 'modern-usb-saved-signature-role'
  }
  $clients=One $window 'TokenInstalledClients'
  $clients.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
  $client=One $window 'SettingsCryptoMateClient'
  $scroll=$null
  if($client.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}
  Start-Sleep -Milliseconds 180
  Capture $handle ('modern-usb-clients-'+$name)
  $proof+=@{State=$name;NativeSwitches=1;SavedRoleNames=@($rows|ForEach-Object{$_.Current.Name});EidControls=$false;RealHardware=$false}
  Invoke (One $window 'SettingsBack')
  $null=One $window 'SettingsUsbTokens'
  Invoke (One $window 'SettingsBack')
  Invoke (One $window 'SettingsDiagnostics')
  if(@(Find $window 'SettingsNativeTokens'|Where-Object{-not$_.Current.IsOffscreen}).Count){throw 'Native switch is duplicated in Diagnostics.'}
  Stop-Owned
 }
 $env:MSIGN_DEMO_PIN_ONLY='1'
 foreach($role in 'epass','user','signature','client','cryptomate','mpass'){
  $env:MSIGN_DEMO_PIN_ROLE=$role
  $state=Launch ('pin-'+$role)
  if(-not$state.BlankPin){throw 'PIN fixture was not empty.'}
  $pin=One $window 'SigningPin';$cancel=One $window 'PinCancel';$sign=One $window 'PinSubmit'
  $bounds=$window.Current.BoundingRectangle
  $work=[System.Windows.Forms.Screen]::FromHandle($handle).WorkingArea
  foreach($button in $cancel,$sign){
   $b=$button.Current.BoundingRectangle
   if($button.Current.IsOffscreen -or $b.Top -lt $bounds.Top -or $b.Bottom -gt $bounds.Bottom -or $b.Top -lt $work.Top -or $b.Bottom -gt $work.Bottom){throw 'PIN actions are outside the visible work area.'}
  }
  $remember=Find $window 'RememberSigningPin'
  if($remember.Count -ne 1){throw 'Every supported token credential must offer Remember.'}
  if($remember[0].GetCurrentPattern([System.Windows.Automation.TogglePattern]::Pattern).Current.ToggleState -ne [System.Windows.Automation.ToggleState]::Off){throw 'A new credential must not preselect Remember.'}
  if($sign.Current.IsEnabled -or $pin.Current.IsOffscreen -or [string]::IsNullOrWhiteSpace($pin.Current.Name)){throw 'Invalid empty PIN form.'}
  foreach($resource in 'Token_ProviderPinSaveHint','Token_ProviderPinRole','Pin_Description','Pin_FormatError'){
   $rawKey=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty,$resource)
   if($window.FindAll([System.Windows.Automation.TreeScope]::Descendants,$rawKey).Count){throw 'A PIN resource was not compiled into the native PRI.'}
  }
  Capture $handle ('modern-pin-'+$role)
  $proof+=@{Role=$role;BlankPin=$true;InputName=$pin.Current.Name;HelpText=$pin.Current.HelpText;CancelVisible=$true;SignVisible=$true;RememberOff=$true;WindowBounds=$bounds.ToString();RealHello=$false}
  Invoke $cancel
  $process.WaitForExit(5000)|Out-Null
  Stop-Owned
 }
 $env:MSIGN_DEMO_PIN_ROLE='review'
 $state=Launch 'saved-review'
 if(-not$state.NoCredentialLookup){throw 'Review fixture unexpectedly released a credential.'}
 $origin=One $window 'TokenReviewOrigin';$identity=One $window 'TokenReviewIdentity'
 $role=One $window 'TokenReviewRole';$certificate=One $window 'TokenReviewCertificate'
 $document=One $window 'TokenReviewDocument'
 if($origin.Current.Name -notlike '*example.test*' -or $role.Current.Name -notlike '*SafeNet*' -or
    $certificate.Current.Name -cnotmatch '([0-9A-F]{8} ){7}[0-9A-F]{8}' -or $document.Current.Name -ne 'authentication.txt'){
  throw 'Saved PIN review omits the origin, exact certificate, role or document.'
 }
 Capture $handle 'modern-saved-token-review'
 $proof+=@{State='saved-review';Origin=$origin.Current.Name;Identity=$identity.Current.Name;Role=$role.Current.Name;
  Certificate=$certificate.Current.Name;Document=$document.Current.Name;NoCredentialLookup=$true}
 $cancelCondition=[System.Windows.Automation.AndCondition]::new(
  [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::NameProperty,'Cancel'),
  [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::ControlTypeProperty,[System.Windows.Automation.ControlType]::Button))
 $cancel=$window.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$cancelCondition)
 if(-not$cancel){throw 'Saved review cancellation is missing.'}
 Invoke $cancel
 $process.WaitForExit(5000)|Out-Null
 Stop-Owned
 $proof|ConvertTo-Json -Depth 5|Set-Content (Join-Path $Output 'usb-settings-proof.json') -Encoding UTF8
 Write-Output 'USB_SETTINGS PASS HIERARCHY NATIVE_SWITCH SAVED_ROLES CLIENTS PIN_FORMS VISIBLE_CANCEL NO_HARDWARE'
}finally{
 Stop-Owned
 foreach($entry in $original.GetEnumerator()){Set-TestEnvironmentVariable $entry.Key $entry.Value}
 Remove-Item $fixtureDirectory -Recurse -Force -ErrorAction SilentlyContinue
}
