# Run with the Debug app from an interactive Windows desktop. -WebView exercises a local fixture
# with a running HTTPS bridge and installed Evergreen runtime; the standard journey needs neither.
param([Parameter(Mandatory)][string]$App, [Parameter(Mandatory)][string]$Output, [switch]$WebView)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'ui-automation.ps1')
. (Join-Path $PSScriptRoot 'test-environment.ps1')
Add-Type -AssemblyName UIAutomationClient
Add-Type -AssemblyName UIAutomationTypes
$profileDir = Join-Path $Output ('bookmarks-' + [Guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Force $profileDir | Out-Null
$original = @{}
foreach ($name in 'MSIGN_TEST_PREFERENCES','MSIGN_SCREENSHOT_CAPTURE','MSIGN_DEMO_CARDS','MSIGN_DEMO_PAGE','MSIGN_DEMO_PIN_ONLY','MSIGN_UI_TEST_SCENARIO') {
    $original[$name] = [Environment]::GetEnvironmentVariable($name)
    Set-TestEnvironmentVariable $name $null
}
$env:MSIGN_TEST_PREFERENCES = Join-Path $profileDir 'settings.json'
@{Language='en-US'; FirstRunDone=$true; BridgeEnabled=$false} | ConvertTo-Json | Set-Content $env:MSIGN_TEST_PREFERENCES -Encoding UTF8

function Wait-Node([string]$Id) {
    $deadline = [DateTime]::UtcNow.AddSeconds(45)
    $condition = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$Id)
    do {
        if ($process.HasExited) { throw "App exited while waiting for $Id" }
        $found = @(Find-AppAutomationElements $process $condition | Where-Object { -not $_.Current.IsOffscreen -and $_.Current.IsEnabled })
        if ($found.Count) { return $found[0] }
        Start-Sleep -Milliseconds 120
    } while ([DateTime]::UtcNow -lt $deadline)
    throw "Missing UI control $Id"
}
function Wait-Gone([string]$Id) {
    $deadline = [DateTime]::UtcNow.AddSeconds(25)
    $condition = [System.Windows.Automation.PropertyCondition]::new([System.Windows.Automation.AutomationElement]::AutomationIdProperty,$Id)
    while (@(Find-AppAutomationElements $process $condition).Count) {
        if ([DateTime]::UtcNow -ge $deadline) { throw "UI control $Id did not close" }
        Start-Sleep -Milliseconds 120
    }
    Start-Sleep -Milliseconds 300
}
function Invoke-Node([string]$Id) {
    $element = Wait-Node $Id
    $pattern = $null
    if ($element.TryGetCurrentPattern([System.Windows.Automation.InvokePattern]::Pattern,[ref]$pattern)) { $pattern.Invoke() }
    elseif ($element.TryGetCurrentPattern([System.Windows.Automation.SelectionItemPattern]::Pattern,[ref]$pattern)) { $pattern.Select() }
    else { throw "Missing Invoke or Select action on $Id" }
}
function Set-Field([string]$Id,[string]$Value) {
    (Wait-Node $Id).GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).SetValue($Value)
}
function Wait-Address([string]$Expected) {
    $deadline = [DateTime]::UtcNow.AddSeconds(25)
    do {
        $value = (Wait-Node 'BrowserAddress').GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($value -eq $Expected) { return }
        Start-Sleep -Milliseconds 120
    } while ([DateTime]::UtcNow -lt $deadline)
    throw 'The navigation-bar address did not follow page history.'
}
# Windows PowerShell 5.1 passes a JSON array down the pipeline as one object; emit its items one by one.
function Read-Marks { $marks = Get-Content (Join-Path $profileDir 'browser-bookmarks.json') -Raw | ConvertFrom-Json; $marks }
$process = $null
$server = $null
try {
    $process = Start-Process $App -PassThru -WorkingDirectory (Split-Path $App)
    Invoke-Node 'NavBrowser'
    [void](Wait-Node 'BrowserTile_mpass')
    foreach ($mode in 'BrowserExternal','BrowserEmbedded') {
        Invoke-Node $mode
        Invoke-Node 'BrowserTile_mpass'
        [void](Wait-Node 'PrimaryButton')
        Invoke-Node 'CloseButton'
        # The page opens nothing else until the cancelled question has faded out.
        Wait-Gone 'CloseButton'
        [void](Wait-Node 'BrowserAddress')
        if ((Get-Content $env:MSIGN_TEST_PREFERENCES -Raw | ConvertFrom-Json).BridgeEnabled) { throw 'Cancel started the bridge.' }
    }
    Invoke-Node 'BrowserBookmarks'
    Invoke-Node 'BrowserAdd'
    Set-Field 'BookmarkTitle' 'Review site'
    Set-Field 'BookmarkAddress' 'https://example.test/review'
    Invoke-Node 'PrimaryButton'
    Invoke-Node 'BrowserBookmarks'
    Invoke-Node 'BrowserManage'
    $id = (Read-Marks | Where-Object Title -eq 'Review site').Id
    if (!$id) { throw 'Bookmark was not persisted.' }
    Invoke-Node "BrowserEdit_$id"
    Set-Field 'BookmarkTitle' 'Renamed review site'
    Invoke-Node 'PrimaryButton'
    Invoke-Node "BrowserEdit_$id"
    Invoke-Node 'SecondaryButton'
    Invoke-Node 'PrimaryButton'
    Invoke-Node 'CloseButton'
    if (Read-Marks | Where-Object Id -eq $id) { throw 'Removed bookmark still exists.' }

    if ($WebView) {
        $portFile = Join-Path $profileDir 'fixture-port'
        $server = Start-Job -ArgumentList $portFile -ScriptBlock {
            param($portFile)
            $listener = [Net.Sockets.TcpListener]::new([Net.IPAddress]::Loopback,0)
            $listener.Start()
            try {
                $listener.LocalEndpoint.Port | Set-Content $portFile
                while ($true) {
                    $client = $listener.AcceptTcpClient()
                    try {
                        $stream = $client.GetStream()
                        $reader = [IO.StreamReader]::new($stream)
                        while ($reader.ReadLine()) {}
                        $body = '<html><title>Local browser fixture</title><body>Local browser fixture</body></html>'
                        $response = [Text.Encoding]::ASCII.GetBytes("HTTP/1.1 200 OK`r`nContent-Type: text/html`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n$body")
                        $stream.Write($response,0,$response.Length)
                    } finally { $client.Dispose() }
                }
            } finally { $listener.Stop() }
        }
        $deadline = [DateTime]::UtcNow.AddSeconds(15)
        while (!(Test-Path $portFile)) {
            if ([DateTime]::UtcNow -gt $deadline) { throw 'Local fixture did not start.' }
            Start-Sleep -Milliseconds 100
        }
        $url = "http://127.0.0.1:$(Get-Content $portFile)/"
        $keys = New-Object -ComObject WScript.Shell
        # Ctrl+L must move the keyboard to the address. The bookmark dialog has just closed, and a key sent
        # while another window has the keyboard goes to that window: the key is sent only with the keyboard
        # on the bookmarks button of this page, in this app, never on the address (Test-AppShortcut,
        # ui-automation.ps1).
        try {
            Test-AppShortcut -Process $process -Shell $keys -Shortcut '^l' -From 'BrowserBookmarks' -Target 'BrowserAddress'
        } catch {
            throw "Ctrl+L did not focus the navigation-bar address. $($_.Exception.Message)"
        }
        Set-Field 'BrowserAddress' $url
        $keys.SendKeys('{ENTER}')
        Invoke-Node 'PrimaryButton'
        [void](Wait-Node 'BrowserHome')
        # Source/title become available only after the WebView navigation commits.
        $deadline = [DateTime]::UtcNow.AddSeconds(25)
        do {
            $source = (Wait-Node 'BrowserAddress').GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
            $pageTitle = (Wait-Node 'BrowserAddress').Current.HelpText
            if ($source -eq $url -and $pageTitle -eq 'Local browser fixture') { break }
            if ([DateTime]::UtcNow -gt $deadline) { throw 'WebView did not reach the loopback fixture.' }
            Start-Sleep -Milliseconds 120
        } while ($true)
        Invoke-Node 'BrowserBookmarks'
        Invoke-Node 'BrowserSavePage'
        $savedUrl = (Wait-Node 'BookmarkAddress').GetCurrentPattern([System.Windows.Automation.ValuePattern]::Pattern).Current.Value
        if ($savedUrl -ne $url) { throw 'Save this page did not prefill the current URL.' }
        Invoke-Node 'PrimaryButton'
        Invoke-Node 'BrowserBookmarks'
        Invoke-Node 'BrowserEditCurrent'
        Invoke-Node 'CloseButton'
        $second = $url + 'second'
        Set-Field 'BrowserAddress' $second
        Invoke-Node 'BrowserGo'
        Invoke-Node 'Back'
        Wait-Address $url
        Invoke-Node 'Forward'
        Wait-Address $second
        Set-Field 'BrowserAddress' 'https://draft.example/'
        Invoke-Node 'Reload'
        Wait-Address 'https://draft.example/'
        Invoke-Node 'BrowserHome'
        Wait-Address ''
    }
    @{Bookmarks='passed'; LaunchCancel='passed'; LocalWebView=[bool]$WebView} | ConvertTo-Json | Set-Content (Join-Path $profileDir 'result.json')
} finally {
    if ($server) { Stop-Job $server; Remove-Job $server }
    if ($process -and !$process.HasExited) { Stop-Process -Id $process.Id -Force; $process.WaitForExit(5000) | Out-Null }
    foreach ($entry in $original.GetEnumerator()) { Set-TestEnvironmentVariable $entry.Key $entry.Value }
}
