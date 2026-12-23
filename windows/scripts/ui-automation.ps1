# Query only the tested process's windows, including its separate dialog/popup roots.
# A desktop-wide descendant search can wait on unrelated accessibility providers
# while the app is starting. Keep the caller's conditions, assertions and deadlines.
function Find-AppAutomationElements {
    param(
        [System.Diagnostics.Process]$Process,
        [System.Windows.Automation.Condition]$Condition
    )
    $owner = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::ProcessIdProperty, $Process.Id)
    $windows = [System.Windows.Automation.AutomationElement]::RootElement.FindAll(
        [System.Windows.Automation.TreeScope]::Children, $owner)
    foreach ($window in $windows) {
        foreach ($element in $window.FindAll([System.Windows.Automation.TreeScope]::Subtree, $Condition)) {
            $element
        }
    }
}

# The AutomationId of the control that has the keyboard, when that control belongs to the tested process.
# $null otherwise: another program has the keyboard, or Windows has no focused element to report (a window
# is closing).
function Get-AppFocusedId {
    param([System.Diagnostics.Process]$Process)
    try {
        $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
        if ($focused -and $focused.Current.ProcessId -eq $Process.Id) { return [string]$focused.Current.AutomationId }
    } catch { }
    return $null
}

# For a failure message: the process and the control that have the keyboard. Names of controls only.
function Get-FocusDescription {
    try {
        $focused = [System.Windows.Automation.AutomationElement]::FocusedElement
        if (!$focused) { return 'no control' }
        $id = $focused.Current.ProcessId
        $name = 'an unknown process'
        try { $name = (Get-Process -Id $id -ErrorAction Stop).ProcessName } catch { }
        return "control '$($focused.Current.AutomationId)' ($($focused.Current.ControlType.ProgrammaticName)) of $name ($id)"
    } catch { return 'a control that cannot be read' }
}

# Puts the keyboard on a control of the app through UI Automation, which brings the control's window
# forward first. Answers whether Windows then reports the keyboard there, in the tested process.
function Set-AppFocus {
    param([System.Diagnostics.Process]$Process, [string]$Id, [int]$Milliseconds = 2000)
    $condition = [System.Windows.Automation.PropertyCondition]::new(
        [System.Windows.Automation.AutomationElement]::AutomationIdProperty, $Id)
    $deadline = [DateTime]::UtcNow.AddMilliseconds($Milliseconds)
    do {
        try {
            $element = @(Find-AppAutomationElements $Process $condition | Where-Object { -not $_.Current.IsOffscreen -and $_.Current.IsEnabled })
            if ($element.Count) { $element[0].SetFocus() }
        } catch { }
        if ((Get-AppFocusedId $Process) -eq $Id) { return $true }
        Start-Sleep -Milliseconds 100
    } while ([DateTime]::UtcNow -lt $deadline)
    return $false
}

# Checks that a keyboard shortcut of the app moves the keyboard to the control $Target.
#
# A key goes to whichever program has the keyboard: sent while the app's window is not the one in front
# (on a hosted runner the window that has just closed a dialog is not always), it is lost for the check
# and lands in another program. So the key is sent only while Windows reports the keyboard on $From, a
# control of the same page that is not the target, in the tested process; until then the check keeps
# putting the keyboard there and sends nothing. It passes only when a key was sent and the keyboard is
# then on $Target in that process: a target that had the keyboard beforehand does not count. A failure
# says how many keys were sent and where the keyboard is.
#
# $Shell is a WScript.Shell; $Shortcut is in its SendKeys form ('^l' is Ctrl+L).
function Test-AppShortcut {
    param([System.Diagnostics.Process]$Process, $Shell, [string]$Shortcut, [string]$From, [string]$Target, [int]$Seconds = 30)
    $deadline = [DateTime]::UtcNow.AddSeconds($Seconds)
    $sent = 0
    while ($true) {
        if ($Process.HasExited) { throw "App exited while waiting for the shortcut to focus $Target" }
        if ([DateTime]::UtcNow -gt $deadline) {
            $tried = "sent $sent times, each with the keyboard on $From"
            if ($sent -eq 0) { $tried = "never sent: the keyboard could not be put on $From" }
            throw "The shortcut did not focus $Target ($tried). The keyboard is on $(Get-FocusDescription)."
        }
        # AppActivate answers False on the hosted runner also when the window has the keyboard, so its
        # answer decides nothing here.
        [void]$Shell.AppActivate($Process.Id)
        if (-not (Set-AppFocus $Process $From)) { continue }
        # Asked again right before the key: nothing is sent unless the keyboard is on $From in this process.
        if ((Get-AppFocusedId $Process) -ne $From) { continue }
        $Shell.SendKeys($Shortcut)
        $sent++
        $landed = [DateTime]::UtcNow.AddSeconds(2)
        do {
            if ((Get-AppFocusedId $Process) -eq $Target) { return }
            Start-Sleep -Milliseconds 100
        } while ([DateTime]::UtcNow -lt $landed)
    }
}
