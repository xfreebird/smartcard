# Sign one PDF with esemnbun. The person types the PIN in a window of this computer.
# The program that started this script never receives the PIN.
param(
    [Parameter(Mandatory)][string]$Certificate,
    [Parameter(Mandatory)][string]$In,
    [Parameter(Mandatory)][string]$Out,
    [ValidateSet('', 'epass2003', 'safenet')][string]$Token = '',
    [string]$Reader = '',
    [string]$Stamp = ''
)
Set-PSDebug -Off
$ErrorActionPreference = 'Stop'
Remove-Item Env:MSIGN_PIN -ErrorAction SilentlyContinue

function Fail([string]$Message, [int]$Code = 12) {
    [Console]::Error.WriteLine("sign.ps1: $Message")
    exit $Code
}

if ($Certificate -notmatch '^[0-9A-Fa-f]{64}$') { Fail 'give the full SHA-256 fingerprint with -Certificate' }
if (-not (Test-Path -LiteralPath $In -PathType Leaf)) { Fail 'the input file does not exist' }
$In = (Resolve-Path -LiteralPath $In).ProviderPath
$Out = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Out)
if (Test-Path -LiteralPath $Out) { Fail 'the output file already exists' }
if (-not (Test-Path -LiteralPath (Split-Path -Parent $Out) -PathType Container)) { Fail 'the output folder does not exist' }
if ("$Reader$Stamp".Contains('"')) { Fail 'quotation marks are not allowed in -Reader or -Stamp' }
if (-not (Get-Command esemnbun -ErrorAction SilentlyContinue)) { Fail 'esemnbun is not installed' }
if ($Token -and -not $Reader) { Fail 'a USB token needs -Reader' }
if (-not [Environment]::UserInteractive) { Fail 'no window can be shown here; run esemnbun sign in your own terminal' 11 }

$device = @()
if ($Token) { $device += "--$Token" }
if ($Reader) { $device += '--reader', $Reader }
$options = @()
if ($Stamp) { $options += '--stamp', $Stamp }

function Hash([string]$Path) { (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant() }

# What the person sees is what gets signed, even if the original changes while the window is open.
$private = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $private | Out-Null
$code = 1
try {
    $copy = Join-Path $private 'document.pdf'
    Copy-Item -LiteralPath $In -Destination $copy
    $digest = Hash $copy

    $identity = @(& esemnbun cert @device)
    if ($LASTEXITCODE -ne 0) { $code = $LASTEXITCODE; return }
    $holder = ''; $name = ''
    foreach ($line in $identity) {
        if ($line -match '^Holder:\s*(.*)$') { $name = $Matches[1] }
        elseif ($line -match '^SHA-256:\s*([0-9A-Fa-f]{64})\s*$' -and $Matches[1] -eq $Certificate) { $holder = $name; break }
    }
    if (-not $holder) {
        [Console]::Error.WriteLine('sign.ps1: the connected device does not have this certificate')
        $code = 12; return
    }

    Add-Type -AssemblyName System.Windows.Forms, System.Drawing
    [Windows.Forms.Application]::EnableVisualStyles()
    $shownStamp = if ($Stamp) { $Stamp } else { 'none' }
    $form = New-Object Windows.Forms.Form -Property @{
        Text = 'eSemnBun'; ClientSize = '560,330'; StartPosition = 'CenterScreen'; FormBorderStyle = 'FixedDialog'
        MaximizeBox = $false; MinimizeBox = $false; TopMost = $true; Font = (New-Object Drawing.Font 'Segoe UI', 9.5)
    }
    $text = New-Object Windows.Forms.TextBox -Property @{
        Multiline = $true; ReadOnly = $true; BorderStyle = 'None'; ScrollBars = 'Vertical'; TabStop = $false
        Location = '16,14'; Size = '528,216'; BackColor = $form.BackColor
        Text = (@('A program on this computer asks for your signature.', '', "File: $In", "SHA-256: $digest", "Certificate: $holder",
            "New file: $Out", "Visible stamp: $shownStamp", '', 'Enter the PIN only if you asked for this. A wrong PIN costs an attempt.') -join "`r`n")
    }
    $label = New-Object Windows.Forms.Label -Property @{ Text = 'PIN'; Location = '16,244'; AutoSize = $true }
    $box = New-Object Windows.Forms.TextBox -Property @{ UseSystemPasswordChar = $true; Location = '60,240'; Size = '200,26' }
    $sign = New-Object Windows.Forms.Button -Property @{ Text = 'Sign'; DialogResult = 'OK'; Location = '340,284'; Size = '98,32' }
    $cancel = New-Object Windows.Forms.Button -Property @{ Text = 'Cancel'; DialogResult = 'Cancel'; Location = '446,284'; Size = '98,32' }
    $form.Controls.AddRange(@($box, $sign, $cancel, $label, $text))
    $form.AcceptButton = $sign
    $form.CancelButton = $cancel
    $timer = New-Object Windows.Forms.Timer -Property @{ Interval = 300000 }
    $timer.Add_Tick({ $form.DialogResult = 'Cancel' })
    $form.Add_Shown({ $timer.Start(); $form.Activate(); $box.Focus() | Out-Null })
    $answer = $form.ShowDialog()
    $timer.Dispose()
    if ($answer -ne 'OK' -or -not $box.Text) {
        [Console]::Error.WriteLine('sign.ps1: declined')
        $code = 10; return
    }

    # Through the pipe, never as an argument.
    $OutputEncoding = [Text.Encoding]::ASCII
    $box.Text | & esemnbun sign $copy $Out @device --signing-certificate $Certificate @options --pin-stdin
    $code = $LASTEXITCODE
    $box.Text = ''
    $form.Dispose()
    if ($code -eq 0) { "Signed: $Out"; "SHA-256: $(Hash $Out)" }
} finally {
    Remove-Item -LiteralPath $private -Recurse -Force -ErrorAction SilentlyContinue
    exit $code
}
