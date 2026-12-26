using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Views;

/// <summary>
/// "Change PIN" for the card in a reader of this computer: the current PIN, the new one twice, then the card's own
/// steps. The dialog stays open while the card is at work and says in plain words how the change ended. The PINs
/// live only in its three boxes while it is open.
/// </summary>
internal sealed partial class ChangePinDialog : ContentDialog
{
    private readonly PasswordBox _current = Box("PinChange_Current", "PinChangeCurrent");
    private readonly PasswordBox _new = Box("PinChange_New", "PinChangeNew");
    private readonly PasswordBox _repeat = Box("PinChange_Repeat", "PinChangeRepeat");
    private readonly TextBlock _hint = new() { TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
    private readonly StackPanel _form = new() { Spacing = 12 };
    private readonly StackPanel _progress = new() { Orientation = Orientation.Horizontal, Spacing = 10, Visibility = Visibility.Collapsed };
    private readonly TextBlock _progressText = new() { VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
    private readonly InfoBar _result = new() { IsClosable = false, IsOpen = false };
    private bool _running;
    private bool _finished;

    private readonly CardPinChangeTarget _target;

    private ChangePinDialog(CardPinChangeTarget target)
    {
        _target = target;
        Title = Loc.Get("PinChange_Title");
        PrimaryButtonText = Loc.Get("PinChange_Title");
        CloseButtonText = Loc.Get("Action_Cancel");
        DefaultButton = ContentDialogButton.Primary;
        AutomationProperties.SetAutomationId(this, "ChangePinDialog");
        AutomationProperties.SetAutomationId(_hint, "PinChangeHint");
        AutomationProperties.SetAutomationId(_progressText, "PinChangeProgress");
        AutomationProperties.SetAutomationId(_result, "PinChangeResult");
        _hint.Foreground = WindowHelpers.ThemeBrush("WarningBrush");

        _form.Children.Add(new TextBlock
        {
            Text = Loc.Get("PinChange_Intro"), TextWrapping = TextWrapping.Wrap,
            Style = (Style)Application.Current.Resources["MsCaptionTextStyle"],
        });
        foreach (var box in new[] { _current, _new, _repeat })
        {
            box.Paste += (_, e) => e.Handled = true;
            box.PasswordChanged += (_, _) => Refresh();
            _form.Children.Add(box);
        }
        _form.Children.Add(_hint);
        _progress.Children.Add(new ProgressRing { IsActive = true, Width = 20, Height = 20 });
        _progress.Children.Add(_progressText);
        var body = new StackPanel { Spacing = 16, Width = 440 };
        body.Children.Add(_result);
        body.Children.Add(_form);
        body.Children.Add(_progress);
        Content = body;

        PrimaryButtonClick += async (_, args) =>
        {
            args.Cancel = true;   // the dialog stays open and shows how the change went
            if (!_running && !_finished) await StartAsync();
        };
        Closing += (_, args) => { if (_running) args.Cancel = true; };
        Closed += (_, _) =>
        {
            AppState.Current.WalletChanged -= OnWalletChanged;
            Clear();
        };
        Opened += (_, _) =>
        {
            AppState.Current.WalletChanged += OnWalletChanged;
            CheckTarget();
            if (!_finished) _current.Focus(FocusState.Programmatic);
        };
        Refresh();
    }

    private void OnWalletChanged(object? sender, EventArgs args) => CheckTarget();

    private void CheckTarget()
    {
        // A running operation may temporarily hide its own reader. Preserve its result.
        if (_running || _finished) return;
        var services = App.Current.Services;
        if (!_target.Matches(AppState.Current.SelectedCard, services.UsePhone, services.IsDemo))
            Show(new PinChangeOutcome(PinChangeEnd.Failed, Failure: CardErrorKind.CardChanged));
    }

    public static async Task ShowAsync(FrameworkElement owner, CardPinChangeTarget target)
    {
        // ContentDialog is hosted in a popup, so explicitly follow the window's selected theme.
        var dialog = new ChangePinDialog(target) { XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme };
        await dialog.ShowAsync();
    }

    private static PasswordBox Box(string label, string automationId)
    {
        var box = new PasswordBox
        {
            Header = Loc.Get(label), MaxLength = CardPinRules.Length,
            InputScope = new InputScope { Names = { new InputScopeName(InputScopeNameValue.NumericPin) } },
        };
        AutomationProperties.SetAutomationId(box, automationId);
        return box;
    }

    private static string Text(string key, object[] arguments) => arguments.Length == 0 ? Loc.Get(key) : Loc.Format(key, arguments);

    private void Clear()
    {
        _current.Password = "";
        _new.Password = "";
        _repeat.Password = "";
    }

    private void Refresh()
    {
        var hint = CardPinChange.Hint(_current.Password, _new.Password, _repeat.Password);
        _hint.Text = hint is null ? "" : Loc.Get(hint);
        _hint.Visibility = hint is null || _finished ? Visibility.Collapsed : Visibility.Visible;
        _form.Visibility = _finished ? Visibility.Collapsed : Visibility.Visible;
        foreach (var box in new[] { _current, _new, _repeat }) box.IsEnabled = !_running;
        _progress.Visibility = _running ? Visibility.Visible : Visibility.Collapsed;
        PrimaryButtonText = _finished ? "" : Loc.Get("PinChange_Title");
        IsPrimaryButtonEnabled = !_running && !_finished
            && CardPinChange.CanSubmit(_current.Password, _new.Password, _repeat.Password);
        CloseButtonText = Loc.Get(_finished ? "saved_close" : "Action_Cancel");
    }

    private async Task StartAsync()
    {
        if (!CardPinChange.CanSubmit(_current.Password, _new.Password, _repeat.Password)) return;
        _running = true;
        _result.IsOpen = false;
        _progressText.Text = CardPinChange.Step(new PinChangeStep(PinChangeStage.CheckingCard), Text);
        Refresh();
        PinChangeOutcome outcome;
        try
        {
            outcome = await App.Current.Services.ChangeCardPinAsync(_target, _current.Password, _new.Password,
                step => _progressText.Text = CardPinChange.Step(step, Text));
        }
        finally
        {
            _running = false;
        }
        Show(outcome);
        CheckTarget();
    }

    private void Show(PinChangeOutcome outcome)
    {
        _finished = outcome.IsFinal;
        if (_finished) Clear();
        else if (outcome.WrongCurrentPin) _current.Password = "";   // typed again, never sent again as it is
        var lines = outcome.Lines(Text, kind => kind is { } known ? AppState.ErrorText(known) : Loc.Get("Error_Generic"));
        _result.Severity = outcome.Succeeded ? InfoBarSeverity.Success : InfoBarSeverity.Warning;
        _result.Title = lines.Count > 0 ? lines[0] : "";
        _result.Message = string.Join("\n", lines.Skip(1));
        _result.IsOpen = true;
        Refresh();
        if (!_finished && _current.Password.Length == 0) _current.Focus(FocusState.Programmatic);
    }
}
