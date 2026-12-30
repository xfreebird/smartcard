using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using MoldSign.Core;
using MoldSign.Desktop;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>One selected insertion and one manual submission. Never offered for a saved or remote identity.</summary>
internal static partial class ChangePinWindow
{
    internal static void Show(Window owner, LegacySigningService service, SigningPage page,
        LegacyCertificate selected, CancellationToken session)
    {
        if (!LegacySigningService.CanManagePin(selected) || page.UsesPhone || session.IsCancellationRequested ||
            page.SelectedReaderEvent(selected) is not { } insertion) return;
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(session);
        var token = lifetime.Token;
        var dialog = PhoneController.WindowFor(owner, Get("PinChange_Title"), "ChangePinDialog", 536);
        var busy = false;
        var finished = false;
        var open = true;
        var current = Box("PinChange_Current", "PinChangeCurrent");
        var replacement = Box("PinChange_New", "PinChangeNew");
        var repeated = Box("PinChange_Repeat", "PinChangeRepeat");
        PinField[] fields = [new(current), new(replacement), new(repeated)];
        var (reveal, hide) = PinField.Toggle(fields);
        reveal.Margin = new Thickness(0, 8, 0, 0);
        var hint = Ui.Text("", 13, Ui.Warning);
        var result = Ui.Text("", 14, bold: true);
        var progress = Ui.Text("", 14, Ui.Brand);
        AutomationProperties.SetAutomationId(hint, "PinChangeHint");
        AutomationProperties.SetAutomationId(result, "PinChangeResult");
        AutomationProperties.SetAutomationId(progress, "PinChangeProgress");
        var close = Ui.Button(Get("Action_Cancel"), dialog.Close);
        close.IsCancel = true;
        Action<bool>? execute = null;
        var counters = Ui.Button(T("Verifică încercările", "Check attempts", "Проверить попытки"),
            () => execute?.Invoke(false));
        var submit = Ui.Button(Get("PinChange_Title"), () => execute?.Invoke(true), true);
        AutomationProperties.SetAutomationId(counters, "PinStatusButton");
        AutomationProperties.SetAutomationId(submit, "PinChangeSubmit");
        var heading = Ui.Text("", 16, bold: true);
        heading.Text = CardDetailsView.Display(selected.Holder);
        var reader = Ui.Text("", 12, Ui.Muted);
        reader.Text = CardDetailsView.Display(selected.Reader) + "\n" + MoldSign.Desktop.CertificateFingerprint.Labelled(selected.Sha256);
        reader.Margin = new Thickness(0, 4, 0, 0);
        var form = Ui.Stack(Ui.Text(Get("PinChange_Intro"), 13, Ui.Muted),
            Labeled(fields[0]), Labeled(fields[1]), Labeled(fields[2]), reveal, hint);
        var vault = service.PinVault;
        if (vault?.HasRecord(selected) == true)
        {
            var info = Ui.Text(T("PIN-ul salvat va fi șters înainte de verificarea PIN-ului curent.",
                "The saved PIN will be removed before your current PIN is checked.",
                "Сохранённый PIN-код будет удалён до проверки текущего PIN-кода."), 13, Ui.Muted);
            info.Margin = new Thickness(0, 10, 0, 0);
            form.Children.Add(info);
        }
        var body = Ui.Stack(new StackPanel { Children = { heading, reader } }, result, progress, form);
        PhoneController.Content(dialog, body, close, counters, submit);

        bool Live() => open && !token.IsCancellationRequested && !page.UsesPhone &&
            page.SelectedReaderEvent(selected) == insertion;

        void Clear()
        {
            current.Clear();
            replacement.Clear();
            repeated.Clear();
        }

        void Refresh()
        {
            var problem = !busy && !finished ? CardPinChange.Hint(current.Password, replacement.Password, repeated.Password) : null;
            hint.Text = problem == null ? "" : Get(problem);
            hint.Visibility = problem == null ? Visibility.Collapsed : Visibility.Visible;
            form.Visibility = counters.Visibility = submit.Visibility = finished ? Visibility.Collapsed : Visibility.Visible;
            progress.Visibility = busy ? Visibility.Visible : Visibility.Collapsed;
            result.Visibility = result.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;
            close.IsEnabled = !busy;
            form.IsEnabled = counters.IsEnabled = !busy && !finished && Live();
            submit.IsEnabled = form.IsEnabled && CardPinChange.CanSubmit(current.Password, replacement.Password, repeated.Password);
        }

        void Finish(string message, bool success = false)
        {
            finished = true;
            Clear();
            result.Text = message;
            result.Foreground = success ? Ui.Success : Ui.Danger;
            close.Content = Get("saved_close");
            Refresh();
            close.Focus();
        }

        void Invalidate()
        {
            if (!open || finished) return;
            lifetime.Cancel();
            Clear();
            if (!busy) Finish(Get("PinChange_CardChanged"));
        }

        void Changed()
        {
            if (!Live()) Invalidate();
        }

        void Step(PinChangeStep step)
        {
            dialog.Dispatcher.BeginInvoke(new Action(() =>
            {
                if (open && busy) progress.Text = CardPinChange.Step(step, Format);
            }));
        }

        async Task RunAsync(bool change)
        {
            if (busy || finished || !Live()) return;
            if (change && !CardPinChange.CanSubmit(current.Password, replacement.Password, repeated.Password)) return;
            busy = true;
            progress.Text = Get("PinChange_StepCard");
            result.Text = "";
            Refresh();
            var saved = change && vault?.HasRecord(selected) == true;
            var oldPin = "";
            var newPin = "";
            try
            {
                if (!await page.ConfirmReaderAsync(selected, insertion, token) || !Live())
                {
                    Finish(Get("PinChange_CardChanged"));
                    return;
                }
                var der = selected.Details.ExportDer();
                var sha1 = selected.Details.Sha1;
                if (!change)
                {
                    var status = await Task.Run(() => service.PinStatus(selected.Reader, sha1, der, token), token);
                    if (!Live()) { Finish(Get("PinChange_CardChanged")); return; }
                    var text = Format("PinChange_Attempts", status.TriesLeft, status.MaxTries);
                    if (status.PukTriesLeft is int left && status.PukMaxTries is int max)
                        text += "\n" + T($"Încercări PUK rămase: {left} din {max}", $"PUK attempts left: {left} of {max}",
                            $"Осталось попыток PUK-кода: {left} из {max}");
                    if (status.IsBlocked) Finish(text + "\n" + Get("PinChange_Blocked"));
                    else { result.Text = text; result.Foreground = status.TriesLeft <= 2 ? Ui.Warning : Ui.Ink; }
                    return;
                }

                oldPin = current.Password;
                newPin = replacement.Password;
                hide();
                Clear();
                var updated = await Task.Run(() =>
                    service.ChangePin(oldPin, newPin, selected.Reader, sha1, Step, der, token), token);
                ShowOutcome(new PinChangeOutcome(PinChangeEnd.Changed, Counters: updated));
            }
            catch (PinChangeException stopped)
            {
                ShowOutcome(new PinChangeOutcome(PinChangeEnd.Stopped, Stop: stopped));
            }
            catch (SavedPinRemovalException)
            {
                Finish(T("Șterge PIN-ul salvat din Setări înainte de a-l schimba.",
                    "Remove the saved PIN in Settings before changing it.",
                    "Перед изменением PIN-кода удалите сохранённый PIN-код в настройках."));
            }
            catch (Exception error)
            {
                Finish(error switch
                {
                    CardException { InnerException: ReaderBusyException } => Get("identity_reader_busy"),
                    CardException { Kind: CardErrorKind.CardStateStuck } => Get("Error_CardStuck"),
                    CardException { Kind: CardErrorKind.NoReader or CardErrorKind.NoCard or CardErrorKind.CardChanged
                        or CardErrorKind.UnsupportedToken } or OperationCanceledException => Get("PinChange_CardChanged"),
                    _ => T("Cardul nu a răspuns. Operația nu a fost repetată.",
                        "The card did not respond. The operation was not repeated.",
                        "Карта не ответила. Операция не повторялась.")
                });
            }
            finally
            {
                oldPin = newPin = "";
                busy = false;
                Refresh();
                if (finished) close.Focus();
                result.BringIntoView();
            }

            void ShowOutcome(PinChangeOutcome outcome)
            {
                if (saved && vault?.HasRecord(selected) == false)
                    outcome = outcome with { Saved = SavedPinAction.Delete };
                Finish(string.Join("\n", outcome.Lines(Format, _ => Get("Error_Generic"))), outcome.Succeeded);
            }
        }

        execute = async change => await RunAsync(change);
        foreach (var box in new[] { current, replacement, repeated })
            box.PasswordChanged += (_, _) => { if (!busy && !finished && open) Refresh(); };
        dialog.Closing += (_, args) => { if (busy) args.Cancel = true; };
        dialog.Loaded += (_, _) => { if (Live()) current.Focus(); };
        page.SignerChanged += Changed;
        page.WatchIdentity(Invalidate);
        using var registration = session.Register(Invalidate);
        try
        {
            Refresh();
            if (Live()) dialog.ShowDialog();
        }
        finally
        {
            open = false;
            page.SignerChanged -= Changed;
            page.WatchIdentity(null);
            Clear();
        }
    }

    private static StackPanel Labeled(PinField field) =>
        new() { Margin = new Thickness(0, 8, 0, 0), Children = { Ui.Text(AutomationProperties.GetName(field.Box), 13, bold: true), field } };

    private static PasswordBox Box(string label, string id, int length = CardPinRules.Length)
    {
        var box = new PasswordBox
        {
            AllowDrop = false, ContextMenu = null, MaxLength = length,
            Background = Ui.Surface, Foreground = Ui.Ink, BorderBrush = Ui.Outline, CaretBrush = Ui.Ink,
            FontSize = 18, Padding = new Thickness(10, 5, 10, 5), Margin = new Thickness(0, 4, 0, 0)
        };
        DataObject.AddPastingHandler(box, (_, args) => args.CancelCommand());
        AutomationProperties.SetName(box, Get(label));
        AutomationProperties.SetAutomationId(box, id);
        return box;
    }
}
