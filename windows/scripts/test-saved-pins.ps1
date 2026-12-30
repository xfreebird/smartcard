# Debug-only fictional wallet, saved PINs and saved cards: the Sign page does not jump, "Change saved PIN", and which
# settings page lists what. Never opens a real reader, credential or biometric prompt.
param([Parameter(Mandatory=$true)][string]$App,[Parameter(Mandatory=$true)][string]$Output,
 [ValidateSet('steady','pins','face','signed')][string[]]$Parts=@('steady','pins','face','signed'),[string]$OnlyLook='')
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
foreach($name in 'MSIGN_TEST_PREFERENCES','MSIGN_SCREENSHOT_CAPTURE','MSIGN_QA_NO_HARDWARE','MSIGN_UI_DIAGNOSTICS','MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_READY_FILE','MSIGN_DEMO_DARK','MSIGN_DEMO_SELECTED','MSIGN_DEMO_PIN_ONLY','MSIGN_DEMO_PIN_ROLE','MSIGN_DEMO_TOKEN_PINS','MSIGN_DEMO_SAVED_CARDS','MSIGN_DEMO_SIGNED','MSIGN_QA_STAMP_PREVIEW','MSIGN_QA_FILE_OPTIONS','MSIGN_DEMO_TOKEN_CHANGE','MSIGN_DEMO_PHONE','MSIGN_DEMO_PIN_SITE','MSIGN_DEMO_PIN_ATTEMPTS'){$original[$name]=[Environment]::GetEnvironmentVariable($name)}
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
function Settle([string]$language,[string]$theme){
 @{Language=$language;Theme=$theme;FirstRunDone=$true;BridgeEnabled=$false;DemoModeEnabled=$true;RememberPin=$false}|ConvertTo-Json|Set-Content $env:MSIGN_TEST_PREFERENCES -Encoding UTF8
 $env:MSIGN_DEMO_DARK=if($theme -eq 'dark'){'1'}else{'0'}
}
function Visible($parent,[string]$id){return @(Find $parent $id|Where-Object{-not$_.Current.IsOffscreen})}
# The page itself, not the list of documents in it.
function Scroll-Page{
 $scrollable=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.ScrollPattern]::VerticallyScrollableProperty,$true)
 foreach($area in $window.FindAll([System.Windows.Automation.TreeScope]::Descendants,$scrollable)){
  if($area.Current.AutomationId -eq 'SignQueue'){continue}
  $area.GetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern).SetScrollPercent([System.Windows.Automation.ScrollPattern]::NoScroll,100)
 }
 Start-Sleep -Milliseconds 600
}
function Reveal($element){
 $scroll=$null
 if($element.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$scroll)){$scroll.ScrollIntoView()}
 Start-Sleep -Milliseconds 250
}
function Enter-Digits([string]$id,[string]$text){
 (One $window $id).SetFocus();Start-Sleep -Milliseconds 120
 [System.Windows.Forms.SendKeys]::SendWait('^a{DEL}'+$text);Start-Sleep -Milliseconds 150
}
# The form with typed fictional digits: a mismatch cannot be saved, an equal pair closes it.
function Change-Saved([string]$name){
 $save=One $window 'PrimaryButton'
 if($save.Current.IsEnabled){throw 'An empty form must not be saved.'}
 [TokenSettingsInput]::SetForegroundWindow($handle)|Out-Null
 Enter-Digits 'SavedCardPin' '13572468';Enter-Digits 'SavedCardPinAgain' '13572460'
 if((One $window 'PrimaryButton').Current.IsEnabled){throw 'Two different entries must not be saved.'}
 Capture $handle ('modern-change-saved-'+$name)
 Enter-Digits 'SavedCardPinAgain' '13572468'
 Invoke (One $window 'PrimaryButton')
 for($i=0;$i -lt 40 -and (Visible $window 'SavedCardPin').Count;$i++){Start-Sleep -Milliseconds 100}
 if((Visible $window 'SavedCardPin').Count -or (Visible $window 'SavedPinNotSaved').Count){throw 'The saved form must close.'}
}
$looks=@(@('en-US','light'),@('ro-RO','light'),@('ru-RU','light'),@('ro-RO','dark'))|Where-Object{-not$OnlyLook -or ($_ -join '-') -eq $OnlyLook}
if($OnlyLook){$looks=@(,$looks)}
try{
 $env:MSIGN_TEST_PREFERENCES=Join-Path $fixtureDirectory 'preferences.json'
 $env:MSIGN_SCREENSHOT_CAPTURE='1';$env:MSIGN_QA_NO_HARDWARE='1';$env:MSIGN_UI_DIAGNOSTICS='1';$env:MSIGN_DEMO_SELECTED='0'
 foreach($name in 'MSIGN_DEMO_PIN_ONLY','MSIGN_DEMO_TOKEN_PINS','MSIGN_DEMO_TOKEN_CHANGE','MSIGN_DEMO_PHONE'){Set-TestEnvironmentVariable $name $null}
 # 1. What is under the card area stays where it is, whatever is inserted, removed or swiped to.
 $env:MSIGN_DEMO_PAGE='sign'
 if($Parts -contains 'steady'){foreach($look in $looks){
  Settle $look[0] $look[1]
  $tops=[ordered]@{}
  function Measure-Below([string]$state){$script:tops[$state]=[Math]::Round((One $window 'ChooseDocuments').Current.BoundingRectangle.Top-$window.Current.BoundingRectangle.Top,1)}
  foreach($scenario in 'none','empty','1','2','token-epass','token-company','tokens','saved','mixed'){
   $env:MSIGN_DEMO_CARDS=switch($scenario){'saved'{'none'}'mixed'{'token-epass'}default{$scenario}}
   Set-TestEnvironmentVariable 'MSIGN_DEMO_SAVED_CARDS' $(if($scenario -in 'saved','mixed'){'1'}else{$null})
   $null=Launch ('steady-'+$scenario+$look[0]+$look[1])
   Start-Sleep -Milliseconds 700
   Measure-Below $scenario
   Capture $handle ('modern-sign-'+$scenario+'-'+$look[0]+'-'+$look[1])
   for($page=2;$page -le 4;$page++){
    $dots=Visible $window ('CardPage'+$page)
    if($dots.Count -ne 1){break}
    Invoke $dots[0];Start-Sleep -Milliseconds 700
    Measure-Below ($scenario+'-page'+$page)
    if($scenario -eq 'mixed'){Capture $handle ('modern-sign-mixed-page'+$page+'-'+$look[0]+'-'+$look[1])}
   }
   Stop-Owned
  }
  Set-TestEnvironmentVariable 'MSIGN_DEMO_SAVED_CARDS' $null
  $range=($tops.Values|Measure-Object -Minimum -Maximum)
  $proof+=@{Language=$look[0];Theme=$look[1];Tops=$tops}
  Write-Output ('SIGN_TOP '+$look[0]+' '+$look[1]+' '+(($tops.GetEnumerator()|ForEach-Object{$_.Key+'='+$_.Value}) -join ' '))
  if($tops.Count -lt 12){throw 'Too few states were compared.'}
  if($range.Maximum-$range.Minimum -gt 1){throw 'The Sign page jumps.'}
 }}
 if($Parts -contains 'pins'){foreach($look in $looks){
  Settle $look[0] $look[1];$suffix=$look[0]+'-'+$look[1];$env:MSIGN_DEMO_TOKEN_PINS='1'
  # 2. The token's menu with a saved PIN.
  $env:MSIGN_DEMO_PAGE='sign';$env:MSIGN_DEMO_CARDS='token-safenet'
  $null=Launch ('menu-'+$suffix)
  Invoke (One $window 'TokenFaceOptions')
  $order='TokenPinChange','TokenPinNewWithPuk','TokenPinChangeSaved','TokenPinDelete','TokenPinHelp'
  $left=@($order|ForEach-Object{(One $window $_).Current.BoundingRectangle.Top})
  for($i=1;$i -lt $left.Count;$i++){if($left[$i] -le $left[$i-1]){throw 'Wrong order of the token menu.'}}
  if((Find $window 'TokenPinSave').Count){throw 'Save is offered although a PIN is saved.'}
  Capture $handle ('modern-token-menu-saved-'+$suffix)
  Invoke (One $window 'TokenPinChangeSaved')
  Change-Saved ('menu-'+$suffix)
  Stop-Owned
  # 3. The USB tokens page: one group for each token.
  $env:MSIGN_DEMO_PAGE='settings';$env:MSIGN_DEMO_CARDS='tokens'
  $null=Launch ('settings-'+$suffix)
  Invoke (One $window 'SettingsCardsAndDevices')
  Capture $handle ('modern-cards-and-devices-'+$suffix)
  Invoke (One $window 'SettingsUsbTokens')
  $null=One $window 'SettingsMpassSac'
  foreach($id in 'SavedTokenPin','SavedTokenPinChange','SavedTokenPinChangeSaved','SavedTokenPinDelete','SavedTokenPinDetails'){
   if((Find $window $id).Count -ne 3){throw "Every saved token needs its own $id."}
  }
  $details=(Find $window 'SavedTokenPinDetails')[0]
  $details.GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
  Reveal $details
  if((One $window 'SavedTokenFingerprint').Current.Name -cnotmatch '([0-9A-F]{8} ){7}[0-9A-F]{8}$'){throw 'The fingerprint must be complete.'}
  Capture $handle ('modern-saved-token-group-'+$suffix)
  Reveal (Find $window 'SavedTokenPinDelete')[2]
  Capture $handle ('modern-saved-token-signature-'+$suffix)
  Invoke (Find $window 'SavedTokenPinChangeSaved')[2]
  Change-Saved ('settings-'+$suffix)
  Stop-Owned
  # 4. The saved cards page: ID cards only, although tokens have saved PINs too.
  $env:MSIGN_DEMO_CARDS='2'
  $null=Launch ('cards-'+$suffix)
  Invoke (One $window 'SettingsCardsAndDevices')
  Invoke (One $window 'SettingsSavedCards')
  $null=One $window 'SavedCardsUnlockTime'
  if((Visible $window 'SavedTokenPin').Count){throw 'A USB token is listed under the saved cards.'}
  $cards=@(Find $window 'SavedCard')
  if($cards.Count -lt 1 -or @($cards|Where-Object{$_.Current.Name -match 'ePass|SafeNet|eToken|CryptoMate'}).Count){throw 'The saved cards page lists ID cards only.'}
  Capture $handle ('modern-saved-cards-'+$suffix)
  $cards[0].GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand();Start-Sleep -Milliseconds 500
  Capture $handle ('modern-saved-cards-open-'+$suffix)
  $change=(Find $window 'SavedCardPinChangeSaved')[0]
  Reveal $change
  Invoke $change
  Change-Saved ('card-'+$suffix)
  Capture $handle ('modern-saved-cards-pin-'+$suffix)
  Stop-Owned
  Set-TestEnvironmentVariable 'MSIGN_DEMO_TOKEN_PINS' $null
 }}
 if($Parts -contains 'face'){
 Set-TestEnvironmentVariable 'MSIGN_DEMO_SAVED_CARDS' '1'
 # A saved ID card's own face shows the photo once its details were opened.
 $env:MSIGN_DEMO_PAGE='sign';$env:MSIGN_DEMO_CARDS='none'
 Settle 'ro-RO' 'light'
 $null=Launch 'saved-face'
 Capture $handle 'modern-saved-face-locked'
 Invoke (One $window 'SignCardOptions')
 Invoke (One $window 'SignCardDetails')
 $null=One $window 'CardDetailsPhoto'
 Start-Sleep -Milliseconds 400
 Capture $handle 'modern-saved-face-details'
 Invoke (One $window 'CloseButton')
 for($i=0;$i -lt 40 -and (Find $window 'CardDetailsPhoto').Count;$i++){Start-Sleep -Milliseconds 100}
 Start-Sleep -Milliseconds 2500 # the dialog's shade fades
 Capture $handle 'modern-saved-face-unlocked'
 Stop-Owned
 Set-TestEnvironmentVariable 'MSIGN_DEMO_SAVED_CARDS' $null
 }
 # 5. Who already signed the document in the queue.
 $env:MSIGN_DEMO_PAGE='sign';$env:MSIGN_DEMO_CARDS='1';$env:MSIGN_QA_STAMP_PREVIEW='1';$env:MSIGN_QA_FILE_OPTIONS='1'
 if($Parts -contains 'signed'){foreach($look in $looks){
  Settle $look[0] $look[1];$suffix=$look[0]+'-'+$look[1]
  foreach($count in 0,1,3,5){
   $env:MSIGN_DEMO_SIGNED=[string]$count
   $null=Launch ("signed-$count-$suffix")
   for($i=0;$i -lt 60 -and -not(Find $window 'SignExistingSignatures').Count;$i++){Start-Sleep -Milliseconds 200}
   $rows=@(1..9|Where-Object{(Find $window "SignExistingSigner$_").Count})
   $wanted=switch($count){0{''}1{'1'}3{'1 2 3'}5{'2 4 5'}}
   if(($rows -join ' ') -ne $wanted){throw "Wrong signature rows for $count signatures: $rows"}
   if($count){Scroll-Page}
   Capture $handle ("modern-signed-$count-$suffix")
   if($count -eq 5){
    if((Find $window 'SignExistingSigner2')[0].Current.Name -match '1000000000000'){throw 'The IDNO is shown.'}
    Invoke (Find $window 'SignExistingAll')[0]
    if(@(1..9|Where-Object{(Find $window "SignExistingSigner$_").Count}).Count -ne 5){throw 'Show all does not show all.'}
    Invoke (Find $window 'SignExistingSigner2')[0]
    $null=One $window 'VerifyCertificateDetails'
    Start-Sleep -Milliseconds 400
    Capture $handle ("modern-signed-details-$suffix")
   }
   Stop-Owned
  }
 }}
 $proof|ConvertTo-Json -Depth 5|Set-Content (Join-Path $Output 'saved-pins-proof.json') -Encoding UTF8
 Write-Output ('WALLET_AND_SAVED_PINS PASS '+($Parts -join ',')+' '+(($looks|ForEach-Object{$_ -join '-'}) -join ' ')+' NO_HARDWARE')
}finally{
 Stop-Owned
 foreach($entry in $original.GetEnumerator()){Set-TestEnvironmentVariable $entry.Key $entry.Value}
 Remove-Item $fixtureDirectory -Recurse -Force -ErrorAction SilentlyContinue
}
