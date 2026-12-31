param(
 [Parameter(Mandatory=$true)][string]$RootPath,
 [string]$App,
 [string[]]$Languages = @('en-US','ro-RO','ru-RU'),
 [string[]]$Stages,
 [switch]$VerificationOnly,
 [switch]$RefreshOnly,
 [switch]$Resume
)
$ErrorActionPreference='Stop'
$root=(Resolve-Path $RootPath).Path
if(!$App){$App=Join-Path $root 'publish\eSemnBun.exe'}
$app=(Resolve-Path $App).Path
if(Get-Process eSemnBun -ErrorAction SilentlyContinue){throw 'An app is already running on this test desktop.'}
$env:DOTNET_PROCESSOR_COUNT='1'
$out=Join-Path $root 'captures';New-Item -ItemType Directory -Force $out|Out-Null
Remove-Item "$root\capture-status.txt" -ErrorAction SilentlyContinue
$env:MSIGN_TEST_PREFERENCES=Join-Path $root 'profile\settings.json';New-Item -ItemType Directory -Force (Split-Path $env:MSIGN_TEST_PREFERENCES)|Out-Null
$env:MSIGN_SCREENSHOT_CAPTURE='1'
Add-Type -AssemblyName System.Drawing;Add-Type -AssemblyName UIAutomationClient;Add-Type -AssemblyName UIAutomationTypes
Add-Type -ReferencedAssemblies System.Drawing @'
using System;using System.Runtime.InteropServices;
public static class CaptureNative {
 [StructLayout(LayoutKind.Sequential)] public struct Rect {public int Left,Top,Right,Bottom;}
 [DllImport("dwmapi.dll")]public static extern int DwmGetWindowAttribute(IntPtr h,int attribute,out Rect r,int size);
 [DllImport("user32.dll")]public static extern bool GetWindowRect(IntPtr h,out Rect r);
 [DllImport("user32.dll")]public static extern bool MoveWindow(IntPtr h,int x,int y,int w,int z,bool p);
 [DllImport("user32.dll")]public static extern bool SetForegroundWindow(IntPtr h);
 [DllImport("user32.dll")]public static extern IntPtr GetForegroundWindow();
 [DllImport("user32.dll")]public static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int z,uint f);
 [DllImport("kernel32.dll")]public static extern uint GetCurrentThreadId();
 [DllImport("user32.dll")]public static extern uint GetWindowThreadProcessId(IntPtr h,IntPtr p);
 [DllImport("user32.dll")]public static extern bool AttachThreadInput(uint a,uint b,bool attach);
 [DllImport("user32.dll")]public static extern bool SetProcessDPIAware();
 [DllImport("user32.dll")]public static extern bool SetCursorPos(int x,int y);
 [DllImport("user32.dll")]public static extern IntPtr WindowFromPoint(System.Drawing.Point p);
 [DllImport("user32.dll")]public static extern IntPtr GetAncestor(IntPtr hwnd,uint flags);
 [DllImport("user32.dll")]public static extern IntPtr GetWindow(IntPtr hwnd,uint cmd);
 [DllImport("user32.dll")]public static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr e);
 public static void Focus(IntPtr h){uint own=GetCurrentThreadId(),other=GetWindowThreadProcessId(GetForegroundWindow(),IntPtr.Zero);bool a=own!=other&&AttachThreadInput(own,other,true);try{SetForegroundWindow(h);}finally{if(a)AttachThreadInput(own,other,false);}}
 public static void Click(int x,int y){SetCursorPos(x,y);mouse_event(2,0,0,0,UIntPtr.Zero);mouse_event(4,0,0,0,UIntPtr.Zero);}
}
'@
[CaptureNative]::SetProcessDPIAware()|Out-Null
Add-Type -AssemblyName System.Windows.Forms
. (Join-Path $root 'windows\scripts\ui-automation.ps1')
$bounds=[System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
$width=[Math]::Min(1368,$bounds.Width-60)
$height=[Math]::Min(930,$bounds.Height-60)
$hash=(Get-FileHash ([IO.Path]::ChangeExtension($app,'.dll')) -Algorithm SHA256).Hash
$records=[Collections.Generic.List[object]]::new()
if(Test-Path "$out\manifest.json"){(Get-Content "$out\manifest.json" -Raw|ConvertFrom-Json).records|ForEach-Object{$records.Add($_)}}
function Id([string]$id){
 $condition=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$id)
 $deadline=[DateTime]::UtcNow.AddSeconds(20)
 do{
  $node=$ui.FindFirst([System.Windows.Automation.TreeScope]::Descendants,$condition)
  if(!$node){$node=Find-AppAutomationElements $process $condition|Select-Object -First 1}
  if($node){return $node}
  Start-Sleep -Milliseconds 150
 }while(!$process.HasExited -and [DateTime]::UtcNow -lt $deadline)
 throw "Missing $id in $jobName"
}
function Invoke([string]$id){
 $node=Id $id
 $pat=$null
 if($node.TryGetCurrentPattern([System.Windows.Automation.ScrollItemPattern]::Pattern,[ref]$pat)){$pat.ScrollIntoView()}
 if($node.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pat)){$pat.Invoke()}
 elseif($node.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pat)){$pat.Select()}
 else{throw "No action on $id"}
 Start-Sleep -Milliseconds 300
}
function Expand([string]$id){
 (Id $id).GetCurrentPattern([System.Windows.Automation.ExpandCollapsePattern]::Pattern).Expand()
 Start-Sleep -Milliseconds 400
}
function Focus {
 for($i=0;$i -lt 8;$i++){
  if([CaptureNative]::GetForegroundWindow() -eq $hwnd){return}
  [CaptureNative]::Focus($hwnd)
  if($i -ge 2){
   $rect=New-Object CaptureNative+Rect
   if([CaptureNative]::GetWindowRect($hwnd,[ref]$rect)){
    $x=[int](($rect.Left+$rect.Right)/2)
    $y=$rect.Top+18
    $at=[CaptureNative]::WindowFromPoint([Drawing.Point]::new($x,$y))
    if($at -ne [IntPtr]::Zero -and [System.Windows.Automation.AutomationElement]::FromHandle($at).Current.ProcessId -eq $process.Id){
     [CaptureNative]::Click($x,$y)
    }
   }
  }
  Start-Sleep -Milliseconds 250
 }
 throw "Task window could not take foreground at $jobName"
}
function Open-StampSettings {
 Invoke 'SettingsStamp'
 # Category changes can send keyboard focus back to the navigation toggle.
 # Place it on the picture selector without opening its menu or editing settings.
 $picture=Id 'SettingsStampPicture'
 $picture.SetFocus()
 Start-Sleep -Milliseconds 350
 # Clear the keyboard focus ring in the empty margin above the picture selector.
 $point=$picture.Current.BoundingRectangle
 $x=[int]$point.Left+10
 $y=[int]$point.Top-85
 $at=[CaptureNative]::WindowFromPoint([Drawing.Point]::new($x,$y))
 if($at -ne [IntPtr]::Zero -and [System.Windows.Automation.AutomationElement]::FromHandle($at).Current.ProcessId -eq $process.Id){
  [CaptureNative]::Click($x,$y)
 }
}
function Shot([string]$suffix='') {
 $name=$jobName+$suffix
 Focus
 # Move the pointer off the app after foreground activation so a title bar
 # tooltip cannot cover a settings heading on a slow VM.
 [CaptureNative]::SetCursorPos(1,($bounds.Bottom-2))|Out-Null
 Start-Sleep -Milliseconds 1800
 Focus
 if($ui.Current.ProcessId -ne $process.Id){throw 'Not our window'}
 $r=New-Object CaptureNative+Rect
 if([CaptureNative]::DwmGetWindowAttribute($hwnd,9,[ref]$r,16) -ne 0){throw 'Window bounds unavailable'}
 if($r.Left -lt 0 -or $r.Top -lt 0 -or $r.Right -gt $bounds.Right -or $r.Bottom -gt $bounds.Bottom){throw "Window offscreen: $name"}
 $bmp=New-Object Drawing.Bitmap(($r.Right-$r.Left),($r.Bottom-$r.Top));$g=[Drawing.Graphics]::FromImage($bmp)
 try{$g.CopyFromScreen($r.Left,$r.Top,0,0,$bmp.Size);$bmp.Save("$out\$name.png",[Drawing.Imaging.ImageFormat]::Png)}finally{$g.Dispose();$bmp.Dispose()}
 $record=@{nativeWindowTitle=$ui.Current.Name;file="$name.png";platform='windows';form=$form;theme=$theme;reader=$reader;page=$page;stage=$stage;width=$r.Right-$r.Left;height=$r.Bottom-$r.Top;processId=$process.Id;simulated=$true;bannerHidden=$true;binarySHA256=$hash;language=$locale;readiness=$ready}
 $record|ConvertTo-Json -Depth 8|Set-Content "$out\$name.json" -Encoding UTF8;for($i=$records.Count-1;$i -ge 0;$i--){if($records[$i].file -eq $record.file){$records.RemoveAt($i)}};$records.Add($record)
 @{platform='windows';language=$locale;records=$records.ToArray()}|ConvertTo-Json -Depth 9|Set-Content "$out\manifest.json" -Encoding UTF8
 Write-Output $name
}
$failures=[Collections.Generic.List[string]]::new()
function Run-Job([string]$reader,[string]$page,[string]$stage='baseline') {
 try {Capture-Job $reader $page $stage}
 catch {
  $message="$locale-$reader-$page-$stage - $_ "+$_.ScriptStackTrace
  $failures.Add($message)
  Write-Output $message
 }
}
function Capture-Job([string]$reader,[string]$page,[string]$stage='baseline') {
 $jobName="$locale-$reader-$page-$stage"
 if($Stages -and $stage -notin $Stages){return}

 $expected=switch($stage){
  'queue'{'identity','queue','success','documents','document-details'}
  'verify-valid'{'baseline','verify-valid-summary','verify-valid-expanded-details'}
  'categories'{'baseline','saved-cards','stamp-settings','mcp','settings-lower','card-reader','about'}
  default{$stage}
 }
 if($Resume -and !($expected|Where-Object {
  $file="$locale-$reader-$page-$_.png"
  !(Test-Path "$out\$file") -or !($records|Where-Object {$_.file -eq $file -and $_.binarySHA256 -eq $hash})
 })){return}
 $jobName|Set-Content "$root\last-job.txt"
 $env:MSIGN_DEMO_CARDS=$reader
 $env:MSIGN_DEMO_PAGE=$page
 $env:MSIGN_DEMO_DARK=if($theme -eq 'dark'){'1'}else{'0'}
 $env:MSIGN_DEMO_PIN_ONLY=if($stage -eq 'pin'){'1'}else{$null}
 $env:MSIGN_DEMO_VERIFY='valid'
 $env:MSIGN_CAPTURE_DIALOG=if($stage.StartsWith('protect-')){$stage}else{$null}
 $env:MSIGN_QA_STAMP_PREVIEW=if($stage -eq 'stamp'){'1'}else{$null}
 $env:MSIGN_QA_FILE_OPTIONS=$null
 $env:MSIGN_QA_STAMP_FILE=$null
 @{Language=$locale;Theme=$theme;FirstRunDone=$true;BridgeEnabled=$false;DemoModeEnabled=$true;InsertionHelperEnabled=$false}|ConvertTo-Json|Set-Content $env:MSIGN_TEST_PREFERENCES
 $env:MSIGN_DEMO_READY_FILE="$root\ready-"+[Guid]::NewGuid().ToString('N')+'.json'
 $process=Start-Process $app -WorkingDirectory (Split-Path $app) -PassThru
 try{
  for($i=0;$i -lt 1200;$i++){Start-Sleep -Milliseconds 150;if($process.HasExited){throw "App exited before readiness: $jobName"};if(Test-Path $env:MSIGN_DEMO_READY_FILE){break}}
  if(!(Test-Path $env:MSIGN_DEMO_READY_FILE)){throw "No fresh readiness marker: $jobName"}
  $ready=Get-Content $env:MSIGN_DEMO_READY_FILE -Raw|ConvertFrom-Json
  if($ready.ProcessId -ne $process.Id -or !$ready.CarouselsCentered -or $ready.Page -ne $page){throw "Wrong process or page: $jobName"}
  $hwnd=[IntPtr]([long]$ready.Window)
  $ui=[System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
  if($stage -eq 'stamp'){
   $editor=Id 'StampCancel'
   # Derive the editor HWND from its own automation tree, even if the test task
   # starts outside the foreground or a different app owns keyboard focus.
   $hwnd=[IntPtr]::Zero
   while($editor -and $editor.Current.ProcessId -eq $process.Id){
    if($editor.Current.NativeWindowHandle){
     $hwnd=[CaptureNative]::GetAncestor([IntPtr]$editor.Current.NativeWindowHandle,2)
     if($hwnd -ne [IntPtr]::Zero -and $hwnd.ToInt64() -ne $ready.Window){break}
    }
    $editor=[System.Windows.Automation.TreeWalker]::RawViewWalker.GetParent($editor)
   }
   if($hwnd -eq [IntPtr]::Zero -or $hwnd.ToInt64() -eq $ready.Window){
    # A disabled owner may expose both XAML trees through the same automation root.
    $hwnd=[CaptureNative]::GetWindow([IntPtr]([long]$ready.Window),6)
   }
   if($hwnd -eq [IntPtr]::Zero -or $hwnd.ToInt64() -eq $ready.Window){throw 'Stamp editor missing'}
  }
  $ui=[System.Windows.Automation.AutomationElement]::FromHandle($hwnd)
  if($ui.Current.ProcessId -ne $process.Id){throw 'Unexpected foreground process'}
  if($stage -ne 'pin'){[CaptureNative]::MoveWindow($hwnd,30,30,$width,$height,$true)|Out-Null}
  elseif(!$ready.BlankPin){throw 'Nonempty PIN preview'}
  [CaptureNative]::SetWindowPos($hwnd,[IntPtr](-1),0,0,0,0,0x43)|Out-Null
  Focus
  Start-Sleep -Milliseconds 600
  if($stage.StartsWith('landing-') -and $reader -eq '1'){
   Invoke 'ChooseDocuments'
   $null=Id 'SignFileOptions'
  }
  switch($stage){
   'categories'{
    $stage='baseline';$jobName="$locale-$reader-$page-$stage";Shot
    foreach($category in 'saved-cards','stamp-settings','mcp','settings-lower','card-reader','about'){
     $stage=$category
     $jobName="$locale-$reader-$page-$stage"
     $jobName|Set-Content "$root\last-job.txt"
     switch($category){
      'saved-cards'{Invoke 'SettingsCardsAndDevices';Invoke 'SettingsSavedCards';Expand 'SavedCard';$null=Id 'SavedCardPreview'}
      'stamp-settings'{Open-StampSettings}
      'mcp'{Invoke 'SettingsAutomation'}
      'settings-lower'{Invoke 'SettingsBrowser'}
      'card-reader'{Invoke 'SettingsCardsAndDevices';Invoke 'SettingsCardDetails';$null=Id 'CardScroll'}
      'about'{Invoke 'SettingsAbout';$null=Id 'SettingsAboutDialog'}
     }
     Shot
     if($category -eq 'card-reader'){Invoke 'CloseButton';Invoke 'SettingsBack'}
     elseif($category -eq 'saved-cards'){Invoke 'SettingsBack';Invoke 'SettingsBack'}
     elseif($category -ne 'about'){Invoke 'SettingsBack'}
    }
    return
   }
   'card-reader'{Invoke 'SettingsCardsAndDevices';Invoke 'SettingsCardDetails';$null=Id 'CardScroll'}
   'about'{Invoke 'SettingsAbout';$null=Id 'SettingsAboutDialog'}
   'settings-lower'{Invoke 'SettingsBrowser'}
   'mcp'{Invoke 'SettingsAutomation'}
   'stamp-settings'{Open-StampSettings}
   'saved-cards'{Invoke 'SettingsCardsAndDevices';Invoke 'SettingsSavedCards';Expand 'SavedCard';$null=Id 'SavedCardPreview'}

   'queue'{
    $stage='identity';$jobName="$locale-$reader-$page-$stage"
    Invoke 'SignCardOptions';Invoke 'SignCardDetails';$null=Id 'CardDetailsPhoto';Shot
    Invoke 'CloseButton';Start-Sleep -Milliseconds 300
    $stage='queue';$jobName="$locale-$reader-$page-$stage"
    Invoke 'ChooseDocuments';$null=Id 'SignFileOptions';Shot
    Invoke 'SignDocuments';$null=Id 'SignedOutput'
    $stage='success';$jobName="$locale-$reader-$page-$stage";Shot
    Invoke 'NavDocuments';$null=Id 'SavedDocumentName'
    $stage='documents';$jobName="$locale-$reader-$page-$stage";Shot
    $savedNames=[System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,'SavedDocumentName')
    $row=$ui.FindAll([System.Windows.Automation.TreeScope]::Descendants,$savedNames)|Where-Object {$_.Current.Name -like '*.pdf'}|Select-Object -First 1
    if(!$row){throw 'Missing PDF in the demo documents'}
    while($row -and $row.Current.ControlType -ne [System.Windows.Automation.ControlType]::ListItem){
     $row=[System.Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($row)
    }
    $row.GetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern).Invoke()
    $null=Id 'SignatureDetailsDialog';$null=Id 'VerificationOutcome'
    $stage='document-details';$jobName="$locale-$reader-$page-$stage"
   }
   'verify-valid'{
    $jobName="$locale-$reader-$page-baseline";Shot
    $jobName="$locale-$reader-$page-$stage"
    Invoke 'ChooseDocuments';$null=Id 'VerificationOutcome';Shot '-summary'
    Expand 'VerifyCertificateDetails';Expand 'VerifyTechnicalDetails'
    $parent=Id 'VerifyTechnicalDetails'
    $pattern=$null
    while($parent -and $parent.Current.ProcessId -eq $process.Id){
     if($parent.TryGetCurrentPattern([System.Windows.Automation.ScrollPattern]::Pattern,[ref]$pattern) -and $pattern.Current.VerticallyScrollable){
      $pattern.SetScrollPercent(-1,100);break
     }
     $parent=[System.Windows.Automation.TreeWalker]::RawViewWalker.GetParent($parent)
    }
    if(!$pattern){throw 'No scrollable verification details'}
    Start-Sleep -Milliseconds 500
    Shot '-expanded-details';return
   }
  }
  Shot
 }finally{
  if(!$process.HasExited){Stop-Process -Id $process.Id -Force}
  $null=$process.WaitForExit(10000)
  $process.Dispose()
  Remove-Item $env:MSIGN_DEMO_READY_FILE -ErrorAction SilentlyContinue
 }
}
try {
 $form='desktop';$theme='light'
 foreach($locale in $Languages) {
  if($VerificationOnly){Run-Job 'multiple' 'verify' 'verify-valid';continue}
  if($RefreshOnly){Run-Job 'multiple' 'sign' 'stamp';Run-Job 'multiple' 'settings';Run-Job 'multiple' 'settings' 'settings-lower';Run-Job 'multiple' 'settings' 'about';continue}
  if($Stages -and 'categories' -notin $Stages){
   foreach($panel in 'baseline','saved-cards','stamp-settings','mcp','settings-lower','card-reader','about'){
    Run-Job 'multiple' 'settings' $panel
   }
  }else{
   Run-Job 'multiple' 'settings' 'categories'
  }
  Run-Job 'multiple' 'sign' 'queue'
  Run-Job 'multiple' 'sign' 'stamp'
  Run-Job 'multiple' 'pin' 'pin'
  Run-Job 'multiple' 'verify' 'verify-valid'
  foreach($protection in 'password','certificate','decrypt','certificate-decrypt','remove'){Run-Job 'multiple' 'activity' "protect-$protection"}
  Run-Job 'none' 'settings' 'card-reader'
  if($locale -eq 'en-US'){
   foreach($theme in 'light','dark'){
    foreach($readerName in 'none','empty','1'){Run-Job $readerName 'sign' "landing-$theme"}
   }
   $theme='light'
  }
 }
 if($failures.Count){throw ($failures -join [Environment]::NewLine)}
 'COMPLETE'|Set-Content "$root\capture-status.txt"
} catch {($_|Out-String)+$_.ScriptStackTrace|Set-Content "$root\capture-status.txt";throw}
