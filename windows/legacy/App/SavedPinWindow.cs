using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using MoldSign.Core;
using MoldSign.Desktop;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>"Change saved PIN": typed twice and kept by Windows. The card or token is not asked, so no attempt is spent.</summary>
internal static class SavedPinWindow
{
    /// <returns>Invalid when the person cancelled.</returns>
    internal static SavedPinOutcome Show(Window owner, SavedPinReplacement change, LegacyCardDetails card, CancellationToken session)
    {
        var kind = change.Kind;
        var outcome = SavedPinOutcome.Invalid;
        if (session.IsCancellationRequested) { change.Withdraw(); return SavedPinOutcome.Withdrawn; }
        var dialog = PhoneController.WindowFor(owner, Get("SavedPin_ChangeTitle"), "SavedPinWindow", 536);
        PinField Entry(string label, string id)
        {
            var box = new PasswordBox
            {
                MaxLength = kind == SavedPinKind.IdentityCard ? 8 : 0, MinHeight = 34, FontSize = 15, Padding = new Thickness(8, 4, 8, 4),
                Background = Ui.Surface, Foreground = Ui.Ink, CaretBrush = Ui.Ink, BorderBrush = Ui.Outline, AllowDrop = false,
                VerticalContentAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 6, 0, 0)
            };
            AutomationProperties.SetAutomationId(box, id);
            AutomationProperties.SetName(box, Get(label));
            return new PinField(box);
        }
        var pin = Entry(SavedPinForm.LabelKey(kind), "SavedPinNew");
        var again = Entry("card_pin_confirm", "SavedPinAgain");
        var (reveal, hide) = PinField.Toggle(pin, again);
        reveal.Margin = new Thickness(0, 8, 0, 0);
        // Keeps its line, so the form does not move while typing.
        var problem = Ui.Text("", 13, Ui.Danger);
        problem.MinHeight = 18;
        problem.Margin = new Thickness(0, 8, 0, 0);
        AutomationProperties.SetAutomationId(problem, "SavedPinProblem");
        void Clear() { pin.Box.Clear(); again.Box.Clear(); hide(); }

        Action? submit = null;
        var close = Ui.Button(Get("Action_Cancel"), dialog.Close);
        close.IsCancel = true;
        AutomationProperties.SetAutomationId(close, "SavedPinCancel");
        var save = Ui.Button(Get("card_pin_save"), () => submit?.Invoke(), primary: true);
        save.IsDefault = true;
        AutomationProperties.SetAutomationId(save, "SavedPinSave");
        void Check()
        {
            problem.Foreground = pin.Box.Password.Length == 0 ? Ui.Muted : Ui.Danger; // before typing it is a hint
            problem.Text = SavedPinForm.ProblemKey(kind, pin.Box.Password, again.Box.Password) is { } key ? Get(key) : "";
            save.IsEnabled = SavedPinForm.CanSave(kind, pin.Box.Password, again.Box.Password);
        }
        pin.Box.PasswordChanged += (_, _) => Check();
        again.Box.PasswordChanged += (_, _) => Check();
        Check();
        submit = () =>
        {
            var result = change.Save(pin.Box.Password, again.Box.Password);
            Clear();
            if (result is SavedPinOutcome.Saved or SavedPinOutcome.Withdrawn) { outcome = result; dialog.Close(); return; }
            if (result == SavedPinOutcome.Failed)
            {
                problem.Foreground = Ui.Danger;
                problem.Text = Get("card_pin_save_failed");
            }
            pin.Box.Focus();
        };

        TokenFamily? family = kind switch
        {
            SavedPinKind.IdentityCard => null, SavedPinKind.EPass2003 => TokenFamily.EPass2003, _ => TokenFamily.IdPrime
        };
        string[] lines = family == null ? [] : [Get(kind == SavedPinKind.SafeNetSignature ? "Token_SignaturePin" : "Token_UserPin")];
        StackPanel Labeled(string key, PinField field) => new() { Children = { Ui.Text(Get(key), 13), field } };
        var body = Ui.Stack(TokenHeader.Create(family, card.SigningHolder, lines),
            Ui.Text(Get("Token_ActionChangeSavedPinDetail"), 13, Ui.Muted),
            Labeled(SavedPinForm.LabelKey(kind), pin), Labeled("card_pin_confirm", again),
            new StackPanel { Children = { reveal, problem } });
        PhoneController.Content(dialog, body, close, save);
        dialog.Loaded += (_, _) => pin.Box.Focus();
        using var withdrawn = session.Register(() => dialog.Dispatcher.BeginInvoke(new Action(() =>
        {
            outcome = SavedPinOutcome.Withdrawn;
            Clear();
            dialog.Close();
        })));
        try { dialog.ShowDialog(); }
        finally { change.Withdraw(); Clear(); }
        return outcome;
    }
}
