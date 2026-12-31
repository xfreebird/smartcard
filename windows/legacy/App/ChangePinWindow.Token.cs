using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using MoldSign.Core;
using MoldSign.Desktop;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>What the token variant of the dialog asks the core for. Previews replace all of it.</summary>
internal sealed record TokenPinOperations(
    Func<CancellationToken, TokenPinRetries?> Status,
    Func<string, string, string, Action<TokenPinChangeStep>, CancellationToken, TokenPinChangeSummary> Change,
    Func<string, bool> SaveNew)
{
    internal static TokenPinOperations For(LegacySigningService service, LegacyCertificate selected) => new(
        token => { try { return service.TokenPinStatus(selected, token); } catch (Exception error) when (error is not OutOfMemoryException) { return null; } },
        (current, replacement, repeated, step, token) => service.RunTokenPinChange(current, replacement, repeated, selected, step, token),
        pin => service.SaveConfirmedTokenPin(selected, pin));
}

internal static partial class ChangePinWindow
{
    /// <summary>The user PIN of the selected USB token: one submission, and the dialog says how it ended.</summary>
    internal static void ShowToken(Window owner, LegacySigningService service, SigningPage page, LegacyCertificate selected, CancellationToken session)
    {
        if (!LegacySigningService.CanManageTokenPin(selected) || page.UsesPhone || session.IsCancellationRequested ||
            page.SelectedReaderEvent(selected) is not { } insertion) return;
        ShowToken(owner, selected, TokenPinOperations.For(service, selected), session,
            () => !page.UsesPhone && page.SelectedReaderEvent(selected) == insertion,
            token => page.ConfirmReaderAsync(selected, insertion, token), changed =>
            {
                if (changed == null) page.WatchIdentity(null);
                else page.WatchIdentity(changed);
            });
    }

    /// <param name="live">The same insertion is still selected.</param>
    /// <param name="confirm">A fresh look at the readers before the token is opened.</param>
    /// <param name="watch">Calls back when the token is removed or replaced; null stops.</param>
    /// <param name="preview">Screenshots and interface checks with a fictional token.</param>
    internal static void ShowToken(Window owner, LegacyCertificate selected, TokenPinOperations operations, CancellationToken session,
        Func<bool> live, Func<CancellationToken, Task<bool>> confirm, Action<Action?> watch, Action<Window>? preview = null)
    {
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(session);
        var token = lifetime.Token;
        var dialog = PhoneController.WindowFor(owner, Get("TokenChange_Title"), "ChangePinDialog", 536);
        bool busy = false, finished = false, open = true;
        string? confirmed = null;
        TokenPinRetries? retries = null;
        // The current PIN is never cut to a length: a truncated entry would be another PIN.
        var current = new PinField(Box("TokenChange_Current", "PinChangeCurrent", 0));
        var replacement = new PinField(Box("TokenChange_New", "PinChangeNew", 0));
        var repeated = new PinField(Box("TokenChange_Repeat", "PinChangeRepeat", 0));
        var boxes = new[] { current.Box, replacement.Box, repeated.Box };
        var (reveal, hide) = PinField.Toggle(current, replacement, repeated);
        reveal.Margin = new Thickness(0, 8, 0, 0);
        var attempts = Ui.Text("", 13, Ui.Muted);
        var hint = Ui.Text("", 13, Ui.Warning);
        var result = Ui.Text("", 14, bold: true);
        var progress = Ui.Text("", 14, Ui.Brand);
        AutomationProperties.SetAutomationId(attempts, "PinChangeAttempts");
        AutomationProperties.SetAutomationId(hint, "PinChangeHint");
        AutomationProperties.SetAutomationId(result, "PinChangeResult");
        AutomationProperties.SetAutomationId(progress, "PinChangeProgress");
        var rules = new[] { "TokenChange_RuleFormat", "TokenChange_RuleDifferent", "TokenChange_RuleMatch" }.Select(key =>
        {
            var line = Ui.Text("", 13, Ui.Muted);
            AutomationProperties.SetAutomationId(line, key);
            return (Key: key, Line: line);
        }).ToArray();
        var checklist = new StackPanel { Margin = new Thickness(0, 8, 0, 0) };
        foreach (var rule in rules) checklist.Children.Add(rule.Line);

        var close = Ui.Button(Get("Action_Cancel"), dialog.Close);
        close.IsCancel = true;
        AutomationProperties.SetAutomationId(close, "PinChangeClose");
        Action? execute = null;
        var submit = Ui.Button(Get("TokenChange_Submit"), () => execute?.Invoke(), true);
        submit.IsDefault = true;
        AutomationProperties.SetAutomationId(submit, "PinChangeSubmit");
        Button saveNew = null!;
        StackPanel form = null!;
        saveNew = Ui.Button(Get("TokenChange_SaveNew"), () =>
        {
            if (confirmed is not { } pin) return;
            confirmed = null;
            var saved = false;
            try { saved = operations.SaveNew(pin); }
            catch (Exception error) when (error is not OutOfMemoryException) { }
            result.Text += "\n" + Get(saved ? "TokenChange_SaveNewDone" : "TokenChange_SaveNewFailed");
            Refresh();
            close.Focus();
        }, true);
        AutomationProperties.SetAutomationId(saveNew, "PinChangeSaveNew");

        form = Ui.Stack(attempts, Labeled(current), Labeled(replacement), Labeled(repeated), reveal, checklist,
            Ui.Text(Get("TokenChange_Shared"), 13, Ui.Muted), hint);
        var header = TokenHeader.Create(selected.Family, selected.SigningHolder, selected.Reader);
        header.Margin = new Thickness(0, 0, 0, 12);
        PhoneController.Content(dialog, Ui.Stack(header, result, progress, form), close, saveNew, submit);

        bool Live() => open && !token.IsCancellationRequested && live();
        bool CanSubmit() => !TokenPinChange.TooFewAttempts(retries) &&
            LegacySigningService.ValidateTokenPinChange(selected, current.Box.Password, replacement.Box.Password, repeated.Box.Password) == null;
        void Clear() { foreach (var box in boxes) box.Clear(); }

        void Refresh()
        {
            var tooFew = TokenPinChange.TooFewAttempts(retries);
            attempts.Text = TokenPinChange.Attempts(retries, Format) ?? "";
            attempts.Visibility = attempts.Text.Length == 0 || result.Text.Length != 0 ? Visibility.Collapsed : Visibility.Visible;
            attempts.Foreground = retries is { HasExactRemaining: true, Value: <= 2 } ? Ui.Warning : Ui.Muted;
            hint.Text = tooFew ? Get("TokenChange_TooFew") : "";
            hint.Visibility = tooFew ? Visibility.Visible : Visibility.Collapsed;
            var state = TokenPinChecklist.For(current.Box.Password, replacement.Box.Password, repeated.Box.Password);
            foreach (var (rule, check) in rules.Zip(new[] { state.Format, state.Different, state.Match }, (rule, check) => (rule, check)))
            {
                rule.Line.Text = check switch { PinCheck.Met => "✓  ", PinCheck.Unmet => "✗  ", _ => "•  " } + Get(rule.Key);
                rule.Line.Foreground = check switch { PinCheck.Met => Ui.Success, PinCheck.Unmet => Ui.Warning, _ => Ui.Muted };
            }
            form.Visibility = finished || busy ? Visibility.Collapsed : Visibility.Visible;
            submit.Visibility = finished ? Visibility.Collapsed : Visibility.Visible;
            saveNew.Visibility = confirmed == null ? Visibility.Collapsed : Visibility.Visible;
            progress.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
            result.Visibility = result.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            close.IsEnabled = !busy;
            close.Content = Get(finished ? "saved_close" : "Action_Cancel");
            submit.IsEnabled = !busy && !finished && Live() && CanSubmit();
        }

        void Show(TokenPinChangeSummary summary)
        {
            finished = summary.IsFinal;
            if (finished) Clear();
            else if (summary.End == TokenPinEnd.WrongCurrent) current.Box.Clear(); // typed again, never sent again as it is
            if (summary.Remaining is { } left) retries = new(TokenPinCounterMeaning.Remaining, left, retries?.Maximum);
            result.Text = string.Join("\n", summary.Lines(Format));
            result.Foreground = summary.Succeeded ? Ui.Success : Ui.Danger;
            Refresh();
            result.BringIntoView();
            if (finished) (confirmed == null ? close : saveNew).Focus();
            else current.Box.Focus();
        }

        void Invalidate()
        {
            if (!open || finished) return;
            lifetime.Cancel();
            if (busy) return; // the running change reports its own result
            confirmed = null;
            Show(new TokenPinChangeSummary(TokenPinEnd.CardChanged));
        }

        async Task RunAsync()
        {
            if (busy || finished || !Live() || !CanSubmit()) return;
            var (old, next, again) = (current.Box.Password, replacement.Box.Password, repeated.Box.Password);
            busy = true;
            hide();
            result.Text = "";
            progress.Text = TokenPinChange.Step(TokenPinChangeStep.CheckingCard, Format);
            Refresh();
            TokenPinChangeSummary summary;
            try
            {
                void Step(TokenPinChangeStep step) => dialog.Dispatcher.BeginInvoke(new Action(() =>
                {
                    if (open && busy) progress.Text = TokenPinChange.Step(step, Format);
                }));
                summary = !await confirm(token) || !Live() ? new(TokenPinEnd.CardChanged)
                    : await Task.Run(() => operations.Change(old, next, again, Step, token), CancellationToken.None); // the change itself reports a cancellation
            }
            // The core turns every ending into a summary: what still arrives here is not known.
            catch (Exception error) when (error is not OutOfMemoryException) { summary = new(TokenPinEnd.Unknown); }
            finally { busy = false; }
            if (summary.Succeeded) confirmed = next;
            old = next = again = "";
            Show(summary);
        }

        async Task ReadStatusAsync()
        {
            var read = await Task.Run(() => operations.Status(token), CancellationToken.None);
            if (!open || busy || finished) return;
            retries = read;
            Refresh();
        }

        execute = async () => await RunAsync();
        foreach (var box in boxes) box.PasswordChanged += (_, _) => { if (!busy && !finished && open) Refresh(); };
        dialog.Closing += (_, args) => { if (busy) args.Cancel = true; };
        dialog.Loaded += async (_, _) =>
        {
            if (Live()) current.Box.Focus();
            await ReadStatusAsync();
            preview?.Invoke(dialog);
        };
        watch(Invalidate);
        using var registration = session.Register(() => dialog.Dispatcher.BeginInvoke(new Action(Invalidate)));
        try
        {
            Refresh();
            if (Live()) dialog.ShowDialog();
        }
        finally
        {
            open = false;
            confirmed = null;
            watch(null);
            Clear();
        }
    }
}
