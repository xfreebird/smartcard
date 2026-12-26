param([Parameter(Mandatory = $true)][string] $ExpectedSignerSha256)
$ErrorActionPreference = 'Stop'
if ($ExpectedSignerSha256 -notmatch '^[0-9a-fA-F]{64}$') { throw 'Supply the intended publisher certificate SHA-256.' }
$kit = $PSScriptRoot
$files = @(Get-ChildItem -LiteralPath (Join-Path $kit 'payload') -Recurse |
    Where-Object { -not $_.PSIsContainer -and $_.Extension -match '^\.(exe|dll)$' })
foreach ($arch in @('x86', 'x64')) {
    $files += Get-Item -LiteralPath (Join-Path $kit ('work/ShellCleanup-' + $arch + '.exe'))
}
if ($files.Count -lt 8) { throw 'Missing prepared executable payload.' }
$sha = [System.Security.Cryptography.SHA256]::Create()
try {
    foreach ($file in $files) {
        $signature = Get-AuthenticodeSignature -LiteralPath $file.FullName
        if ($signature.Status -ne 'Valid' -or $null -eq $signature.SignerCertificate -or
            $null -eq $signature.TimeStamperCertificate) {
            throw ('A valid timestamped Authenticode signature is required: ' + $file.Name)
        }
        # Existing third-party signatures may remain. Every product binary and
        # the embedded cleanup action must belong to the explicitly bound publisher.
        if ($file.Name -match '^(eSemnBun\.exe|MoldSign\.Legacy\.Core\.dll|ShellCleanup-(x86|x64)\.exe)$') {
            $fingerprint = [BitConverter]::ToString($sha.ComputeHash($signature.SignerCertificate.RawData)).Replace('-', '')
            if ($fingerprint -ne $ExpectedSignerSha256) {
                throw ('The prepared binary has another publisher certificate: ' + $file.Name)
            }
        }
    }
} finally { $sha.Dispose() }
Write-Output ('Verified timestamped Authenticode for ' + $files.Count + ' prepared EXE/DLL files.')
