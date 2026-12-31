# Build on a supported Windows host. This never signs or publishes a file.
[CmdletBinding(DefaultParameterSetName = 'Build')]
param(
    [Parameter(ParameterSetName = 'Build')][switch] $PrepareOnly,
    [Parameter(ParameterSetName = 'Build')][string] $BridgeIdentity,
    [Parameter(Mandatory = $true, ParameterSetName = 'SignedPayload')][string] $PreparedKit,
    [Parameter(Mandatory = $true, ParameterSetName = 'SignedPayload')][string] $ExpectedSignerSha256,
    [string] $Output
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest
if ($env:OS -ne 'Windows_NT') { throw 'Legacy desktop packaging requires a supported Windows build host.' }
$root = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '../..'))
$windows = Join-Path $root 'windows'
$installer = Join-Path $PSScriptRoot 'Installer'
if (-not $Output) { $Output = Join-Path $root 'dist/windows-legacy' }
$Output = [IO.Path]::GetFullPath($Output)
if (Test-Path -LiteralPath $Output) { throw 'Output must be a new directory.' }
if ($PreparedKit) { $PreparedKit = [IO.Path]::GetFullPath($PreparedKit) }
if ($BridgeIdentity) { $BridgeIdentity = [IO.Path]::GetFullPath($BridgeIdentity) }
if ($PSCmdlet.ParameterSetName -eq 'SignedPayload' -and $ExpectedSignerSha256 -notmatch '^[0-9a-fA-F]{64}$') {
    throw 'Supply the intended publisher certificate SHA-256.'
}

function Invoke-Tool([string] $File, [string[]] $Arguments = @()) {
    & $File @Arguments
    if ($LASTEXITCODE -ne 0) { throw ($File + ' failed with exit code ' + $LASTEXITCODE + '.') }
}

function Invoke-Kit([string] $Kit, [string[]] $Arguments = @()) {
    Push-Location $Kit
    try { Invoke-Tool 'cmd.exe' (@('/d', '/c', 'build.cmd') + $Arguments) }
    finally { Pop-Location }
}

function Invoke-Check([string] $File, [string[]] $Arguments, [string] $Name, [int] $TimeoutSeconds = 180) {
    $stdout = Join-Path $Output ('evidence/' + $Name + '.stdout.txt')
    $stderr = Join-Path $Output ('evidence/' + $Name + '.stderr.txt')
    $options = @{FilePath = $File; PassThru = $true; RedirectStandardOutput = $stdout; RedirectStandardError = $stderr}
    if ($Arguments.Count) {
        $options.ArgumentList = ($Arguments | ForEach-Object { '"' + $_.Replace('"', '\"') + '"' }) -join ' '
    }
    $process = Start-Process @options
    if (-not $process.WaitForExit($TimeoutSeconds * 1000)) {
        # PowerShell 7 uses the current .NET runtime and can terminate worker descendants.
        $process.Kill($true)
        $process.WaitForExit()
        throw ($Name + ' exceeded its bounded deadline.')
    }
    $process.WaitForExit()
    if ($process.ExitCode -ne 0) { throw ($Name + ' failed. Inspect the retained synthetic test evidence.') }
    $script:provenance.checks += $Name
}

function Hashes([string] $Folder) {
    $result = [ordered]@{}
    Get-ChildItem -LiteralPath $Folder -Recurse -File | Sort-Object FullName | ForEach-Object {
        $relative = [IO.Path]::GetRelativePath($Folder, $_.FullName).Replace('\', '/')
        $result[$relative] = (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    return $result
}

New-Item -ItemType Directory -Path (Join-Path $Output 'evidence') -Force | Out-Null
$provenance = [ordered]@{
    format = 1
    source_commit = ''
    source_has_tracked_changes = $false
    version = ''
    configuration = 'Release'
    target_framework = 'net461'
    architectures = @('x86', 'x64')
    host_os = [Environment]::OSVersion.Version.ToString()
    host_architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
    runner_image = $env:ImageOS
    runner_image_version = $env:ImageVersion
    github_run_id = $env:GITHUB_RUN_ID
    github_run_attempt = $env:GITHUB_RUN_ATTEMPT
    sdk = ''
    msbuild = ''
    framework_release = (Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full').Release
    compatibility_note = 'Hosted Framework smoke is not Windows 7/8/8.1 runtime or physical hardware acceptance.'
    bridge_identity_included = [bool]$BridgeIdentity
    checks = @()
    state = 'started'
    packages = @{}
}
Push-Location $windows
try {
    if ($PSCmdlet.ParameterSetName -eq 'SignedPayload') {
        $sourceKit = (Resolve-Path -LiteralPath $PreparedKit).Path
        $original = Join-Path $sourceKit 'build-provenance.json'
        if (-not (Test-Path -LiteralPath $original)) { throw 'Use a kit with its original build provenance.' }
        $provenance = Get-Content -LiteralPath $original -Raw | ConvertFrom-Json -AsHashtable
        if ($provenance.state -ne 'prepared') { throw 'Use a kit with its original prepared-input provenance.' }
        $provenance.state = 'checking_signed_payload'
        $provenance.packaging_host_os = [Environment]::OSVersion.Version.ToString()
        $provenance.packaging_host_architecture = [System.Runtime.InteropServices.RuntimeInformation]::OSArchitecture.ToString()
        # CI may already have linked an unsigned validation MSI. Reuse the exact
        # built payload in a fresh kit, retaining only the prepared cleanup EXEs
        # from work; never rebuild or reuse earlier WiX objects or MSI outputs.
        $kit = Join-Path $Output 'kit'
        New-Item -ItemType Directory -Path $kit | Out-Null
        Get-ChildItem -LiteralPath $sourceKit | Where-Object { $_.Name -notin @('out', 'work') } |
            Copy-Item -Destination $kit -Recurse
        New-Item -ItemType Directory -Path (Join-Path $kit 'work') | Out-Null
        foreach ($arch in @('x86', 'x64')) {
            Copy-Item -LiteralPath (Join-Path $sourceKit ('work/ShellCleanup-' + $arch + '.exe')) -Destination (Join-Path $kit 'work')
        }
        $manifestHash = (Get-FileHash -LiteralPath (Join-Path $kit 'prepared-inputs.json') -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($manifestHash -ne $provenance.prepared_inputs_sha256) { throw 'The prepared input manifest differs from the build provenance.' }
        # Only Authenticode fields, its certificate table, and alignment may differ
        # from the exact prepared build. Resources and file membership stay bound.
        Invoke-Tool 'python' @((Join-Path $installer 'seal.py'), 'verify', '--kit', $kit)
        Invoke-Kit $kit @('signed', $ExpectedSignerSha256)
        $provenance.payload_signer_certificate_sha256 = $ExpectedSignerSha256.ToLowerInvariant()
        $provenance.state = 'signed_payload_unsigned_msi'
    } else {
        $provenance.source_commit = (& git -C $root rev-parse HEAD).Trim()
        if ($LASTEXITCODE -ne 0 -or $provenance.source_commit -notmatch '^[0-9a-f]{40}$') { throw 'Cannot identify the source commit.' }
        & git -C $root diff --quiet HEAD --
        if ($LASTEXITCODE -notin @(0, 1)) { throw 'Cannot inspect tracked source changes.' }
        $provenance.source_has_tracked_changes = $LASTEXITCODE -eq 1
        $provenance.sdk = (& dotnet --version).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'The project-pinned .NET SDK is required.' }
        $provenance.msbuild = ((& dotnet msbuild -nologo -version) | Select-Object -Last 1).Trim()
        if ($LASTEXITCODE -ne 0) { throw 'Cannot identify the build engine.' }
        [xml] $props = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'Directory.Build.props')
        $provenance.version = [string]$props.Project.PropertyGroup.Version
        Invoke-Tool 'dotnet' @('--info')
        Invoke-Tool 'dotnet' @('test', (Join-Path $PSScriptRoot 'Tests'), '-c', 'Release', '--logger', 'trx',
            '--results-directory', (Join-Path $Output 'evidence/tests'))
        $provenance.checks += 'net10 offline legacy tests'
        Invoke-Tool 'python' @((Join-Path $PSScriptRoot 'fetch-pdfium.py'))
        foreach ($arch in $provenance.architectures) {
            foreach ($project in @('App', 'Cli', 'FrameworkSmoke')) {
                Invoke-Tool 'dotnet' @('build', (Join-Path $PSScriptRoot $project), '-c', 'Release', '-f', 'net461',
                    ('-p:Platform=' + $arch), ('-p:PlatformTarget=' + $arch))
            }
            $smoke = Join-Path $PSScriptRoot ('FrameworkSmoke/bin/' + $arch + '/Release/net461/MoldSign.Legacy.FrameworkSmoke.exe')
            $cli = Join-Path $PSScriptRoot ('Cli/bin/' + $arch + '/Release/net461/esemnbun.exe')
            # The smoke harness uses only fixtures and loopback services. None of
            # these modes discovers readers, opens a real token, or submits a PIN.
            Invoke-Check $smoke @('--out', (Join-Path $Output ('evidence/synthetic-' + $arch + '.pdf'))) ($arch + '-framework-smoke')
            Invoke-Check $smoke @('--preview') ($arch + '-pdfium-preview')
            Invoke-Check $smoke @('--app-ui') ($arch + '-wpf-app-journey') 150
            Invoke-Check $smoke @('--app-ui-documents') ($arch + '-wpf-documents-journey') 150
            Invoke-Check $smoke @('--app-ui-services') ($arch + '-wpf-services-journey') 150
            Invoke-Check $smoke @('--app-ui-security') ($arch + '-wpf-security-journey') 150
            Invoke-Check $smoke @('--app-ui-shell') ($arch + '-wpf-shell-journey') 150
            Invoke-Check $smoke @('--app-ui-validation') ($arch + '-wpf-validation-journey') 150
            Invoke-Check $smoke @('--app-ui-token-settings') ($arch + '-wpf-token-settings-journey') 200
            Invoke-Check $smoke @('--app-ui-token-pins') ($arch + '-wpf-token-pins-journey') 200
            Invoke-Check $smoke @('--app-ui-token-menu') ($arch + '-wpf-token-menu-journey') 200
            Invoke-Check $smoke @('--app-ui-token-change') ($arch + '-wpf-token-change-journey') 300
            Invoke-Check $smoke @('--app-ui-gallery') ($arch + '-wpf-gallery-journey') 200
            Invoke-Check $smoke @('--app-ui-foundations') ($arch + '-native-foundations') 150
            Invoke-Check $smoke @('--bluetooth-no-vendor') ($arch + '-missing-bluetooth-client')
            Invoke-Check $cli @('help') ($arch + '-cli-help') 30
            Invoke-Check $cli @('--version') ($arch + '-cli-version') 30
        }
        $kit = Join-Path $Output 'kit'
        $stage = @((Join-Path $installer 'stage.py'), '--version', $provenance.version, '--out', $kit)
        if ($BridgeIdentity) {
            $identity = Get-Item -LiteralPath $BridgeIdentity
            if ($identity.PSIsContainer -or $identity.Length -lt 1 -or $identity.Length -gt 1048576) { throw 'Invalid bridge resource input.' }
            $payload = Join-Path $Output 'payload'
            foreach ($arch in $provenance.architectures) {
                foreach ($role in @('App', 'Cli')) {
                    $to = Join-Path $payload ($arch + '/' + $role.ToLowerInvariant())
                    New-Item -ItemType Directory -Path $to -Force | Out-Null
                    Copy-Item -Path (Join-Path $PSScriptRoot ($role + '/bin/' + $arch + '/Release/net461/*')) -Destination $to -Recurse
                }
                Copy-Item -LiteralPath $identity.FullName -Destination (Join-Path $payload ($arch + '/app/localhost.p12'))
            }
            $stage += @('--payload', $payload, '--include-tls')
        }
        Invoke-Tool 'python' $stage
        Invoke-Kit $kit @('prepare')
        Invoke-Tool 'python' @((Join-Path $installer 'seal.py'), 'record', '--kit', $kit)
        $provenance.prepared_inputs_sha256 = (Get-FileHash -LiteralPath (Join-Path $kit 'prepared-inputs.json') -Algorithm SHA256).Hash.ToLowerInvariant()
        $provenance.state = 'prepared'
        $provenance | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $kit 'build-provenance.json') -Encoding utf8
        if ($PrepareOnly) {
            Write-Output 'Prepared the exact build inputs for local signing.'
        } else {
            Invoke-Kit $kit @()
            $provenance.state = 'unsigned_validation_only'
        }
    }
    if ($provenance.state -ne 'prepared') {
        $packages = Join-Path $Output 'packages'
        Invoke-Tool 'python' @((Join-Path $installer 'collect.py'), '--input', (Join-Path $kit 'out'),
            '--version', $provenance.version, '--out', $packages)
        $provenance.packages = Hashes $packages
    }
    Write-Output ('Build output: ' + $Output + '. State: ' + $provenance.state + '. No signing or publication was performed.')
} catch {
    $provenance.state = 'failed'
    throw
} finally {
    $provenance | ConvertTo-Json -Depth 12 | Set-Content -LiteralPath (Join-Path $Output 'build-provenance.json') -Encoding utf8
    Pop-Location
}
