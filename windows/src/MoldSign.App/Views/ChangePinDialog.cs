using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using MoldSign.App.Presentation;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Views;

/// <summary>
/// "Change PIN" for the card or USB token in a reader of this computer: the current PIN, the new one twice, then the
/// card's own steps. The dialog stays open while the card is at work and says in plain words how the change ended.
/// The PINs live only in its three boxes while it is open.
/// </summary>
internal sealed partial class ChangePinDialog : ContentDialog
{
    private readonly bool _token;
    private readonly PasswordBox _current;
    private readonly PasswordBox _new;
    private readonly PasswordBox _repeat;
    private readonly TextBlock _hint = new() { TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
    private readonly TextBlock _attempts = new() { TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
    private readonly ToggleButtonText _reveal = new();
    private readonly StackPanel _form = new() { Spacing = 12 };
    private readonly StackPanel _progress = new() { Orientation = Orientation.Horizontal, Spacing = 10, Visibility = Visibility.Collapsed };
    private readonly TextBlock _progressText = new() { VerticalAlignment = VerticalAlignment.Center, TextWrapping = TextWrapping.Wrap };
    private readonly InfoBar _result = new() { IsClosable = false, IsOpen = false };
    private readonly Button _saveNew = new() { Visibility = Visibility.Collapsed };
    private readonly (FontIcon Icon, TextBlock Text)[] _rules = [Rule("TokenChange_RuleFormat"), Rule("TokenChange_RuleDifferent"), Rule("TokenChange_RuleMatch")];
    private readonly CardPinChangeTarget _target;
    private TokenPinRetries? _retries;
    /// <summary>The PIN the token confirmed, only until the person saves it or closes the dialog.</summary>
    private string? _confirmed;
    private bool _running;
    private bool _finished;

    /// <summary>One Show/Hide for all boxes: hidden at first and again on submit.</summary>
    private sealed partial class ToggleButtonText : HyperlinkButton
    {
        public bool On { get; private set; }
        public event Action? Changed;
        public ToggleButtonText()
        {
            Padding = new Thickness(0, 4, 0, 4);
            AutomationProperties.SetAutomationId(this, "PinReveal");
            Click += (_, _) => Set(!On);
            Set(false);
        }
        public void Set(bool on)
        {
            On = on;
            Content = Loc.Get(on ? "Pin_Hide" : "Pin_Show");
            Changed?.Invoke();
        }
    }

    private ChangePinDialog(CardPinChangeTarget target)
    {
        _target = target;
        _token = target.IsToken;
        _current = Box(_token ? "TokenChange_Current" : "PinChange_Current", "PinChangeCurrent");
        _new = Box(_token ? "TokenChange_New" : "PinChange_New", "PinChangeNew");
        _repeat = Box(_token ? "TokenChange_Repeat" : "PinChange_Repeat", "PinChangeRepeat");
        // An ePass2003 user PIN may hold letters. The new one is digits for both families.
        if (_token && target.Certificate.IsEPass2003)
            _current.InputScope = new InputScope { Names = { new InputScopeName(InputScopeNameValue.Password) } };
        Title = Loc.Get(_token ? "TokenChange_Title" : "PinChange_Title");
        CloseButtonText = Loc.Get("Action_Cancel");
        DefaultButton = ContentDialogButton.Primary;
        AutomationProperties.SetAutomationId(this, "ChangePinDialog");
        AutomationProperties.SetAutomationId(_hint, "PinChangeHint");
        AutomationProperties.SetAutomationId(_attempts, "PinChangeAttempts");
        AutomationProperties.SetAutomationId(_progressText, "PinChangeProgress");
        AutomationProperties.SetLiveSetting(_progressText, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        AutomationProperties.SetAutomationId(_result, "PinChangeResult");
        AutomationProperties.SetAutomationId(_saveNew, "PinChangeSaveNew");
        _hint.Foreground = WindowHelpers.ThemeBrush("WarningBrush");
        _saveNew.Content = Loc.Get("TokenChange_SaveNew");
        _saveNew.Click += (_, _) => SaveNew();
        _reveal.Changed += () =>
        {
            foreach (var box in Boxes) box.PasswordRevealMode = _reveal.On ? PasswordRevealMode.Visible : PasswordRevealMode.Hidden;
        };

        if (!_token) _form.Children.Add(Caption(Loc.Get("PinChange_Intro")));
        else
        {
            _form.Children.Add(_attempts);
            _form.Children.Add(_hint);   // why nothing can be sent must not wait below the fold
        }
        foreach (var box in Boxes)
        {
            box.Paste += (_, e) => e.Handled = true;
            box.PasswordChanged += (_, _) => Refresh();
            _form.Children.Add(box);
        }
        _form.Children.Add(_reveal);
        if (_token)
        {
            var rules = new StackPanel { Spacing = 4 };
            AutomationProperties.SetAutomationId(rules, "PinChangeRules");
            foreach (var (icon, text) in _rules)
                rules.Children.Add(new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { icon, text } });
            _form.Children.Add(rules);
            _form.Children.Add(Caption(Loc.Get("TokenChange_Shared")));
        }
        else _form.Children.Add(_hint);
        _progress.Children.Add(new ProgressRing { IsActive = true, Width = 20, Height = 20 });
        _progress.Children.Add(_progressText);
        var body = new StackPanel { Spacing = 16, Width = 440 };
        if (_token) body.Children.Add(UsbTokenPresentation.Header(target.Certificate, target.Reader));
        body.Children.Add(_result);
        body.Children.Add(_saveNew);
        body.Children.Add(_form);
        body.Children.Add(_progress);
        Content = new ScrollViewer { Content = body, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled };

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
            _confirmed = null;
        };
        Opened += async (_, _) =>
        {
            AppState.Current.WalletChanged += OnWalletChanged;
            CheckTarget();
            if (_finished) return;
            _current.Focus(FocusState.Programmatic);
            if (_token) await ReadStatusAsync();
        };
        Refresh();
    }

    private PasswordBox[] Boxes => [_current, _new, _repeat];

    private static TextBlock Caption(string text) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Style = (Style)Application.Current.Resources["MsCaptionTextStyle"],
    };

    private static (FontIcon, TextBlock) Rule(string key) =>
        (new FontIcon { FontSize = 12, VerticalAlignment = VerticalAlignment.Center }, new TextBlock { Text = Loc.Get(key), TextWrapping = TextWrapping.Wrap });

    /// <summary>The public counter, off the UI thread. A token that does not answer changes nothing here.</summary>
    private async Task ReadStatusAsync()
    {
        var retries = await App.Current.Services.TokenPinStatusAsync(_target);
        if (_running || _finished) return;
        _retries = retries;
        Refresh();
    }

    private void OnWalletChanged(object? sender, EventArgs args) => CheckTarget();

    private void CheckTarget()
    {
        // A running operation may temporarily hide its own reader. Preserve its result.
        if (_running || _finished) return;
        var services = App.Current.Services;
        if (_target.Matches(AppState.Current.SelectedCard, AppState.Current.WalletCards, services.UsePhone, services.IsDemo)) return;
        if (_token) Show(new TokenPinChangeSummary(TokenPinEnd.CardChanged));
        else Show(new PinChangeOutcome(PinChangeEnd.Failed, Failure: CardErrorKind.CardChanged));
    }

    public static async Task ShowAsync(FrameworkElement owner, CardPinChangeTarget target)
    {
        // ContentDialog is hosted in a popup, so explicitly follow the window's selected theme.
        var dialog = new ChangePinDialog(target) { XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme };
#if DEBUG
        dialog.Opened += (_, _) => dialog.Preview(DemoMode.TokenChange);
#endif
        await dialog.ShowAsync();
    }

#if DEBUG
    /// <summary>Screenshots of one state with a fictional token. Nothing is read or sent.</summary>
    private void Preview(string? state)
    {
        if (state is null || !_token || !App.Current.Services.IsDemo) return;
        if (state is "form" or "wrong")
        {
            _current.Password = "00000000";
            _new.Password = "135724";
        }
        if (state == "progress")
        {
            _running = true;
            _progressText.Text = TokenPinChange.Step(TokenPinChangeStep.Changing, Text);
            Refresh();
        }
        else if (state is not ("form" or "low" or "empty"))
        {
            var summary = TokenPinChange.Simulate(state, null, TimeSpan.Zero);
            if (summary.Succeeded) _confirmed = "00000000";
            Show(summary);
        }
    }
#endif

    private PasswordBox Box(string label, string automationId)
    {
        var box = new PasswordBox
        {
            // A token PIN is never cut to a length: a truncated entry would be another PIN.
            Header = Loc.Get(label), MaxLength = _token ? 0 : CardPinRules.Length, PasswordRevealMode = PasswordRevealMode.Hidden,
            InputScope = new InputScope { Names = { new InputScopeName(InputScopeNameValue.NumericPin) } },
        };
        AutomationProperties.SetAutomationId(box, automationId);
        return box;
    }

    private static string Text(string key, object[] arguments) => arguments.Length == 0 ? Loc.Get(key) : Loc.Format(key, arguments);

    private void Clear()
    {
        foreach (var box in Boxes) box.Password = "";
    }

    private bool CanSubmit => _token
        ? !TokenPinChange.TooFewAttempts(_retries) && TokenPinOperation.Validate(App.Current.Services.Signing, _target.Certificate,
            _current.Password, _new.Password, _repeat.Password) is null
        : CardPinChange.CanSubmit(_current.Password, _new.Password, _repeat.Password);

    private void Refresh()
    {
        var hint = _token ? TokenPinChange.TooFewAttempts(_retries) ? "TokenChange_TooFew" : null
            : CardPinChange.Hint(_current.Password, _new.Password, _repeat.Password);
        _hint.Text = hint is null ? "" : Loc.Get(hint);
        _hint.Visibility = hint is null || _finished ? Visibility.Collapsed : Visibility.Visible;
        if (_token)
        {
            var attempts = TokenPinChange.Attempts(_retries, Text);
            _attempts.Text = attempts ?? "";
            _attempts.Visibility = attempts is null || _result.IsOpen ? Visibility.Collapsed : Visibility.Visible;
            _attempts.Foreground = WindowHelpers.ThemeBrush(_retries is { HasExactRemaining: true, Value: <= 2 } ? "WarningBrush" : "TextFillColorSecondaryBrush");
            var rules = TokenPinChecklist.For(_current.Password, _new.Password, _repeat.Password);
            foreach (var ((icon, text), check) in _rules.Zip([rules.Format, rules.Different, rules.Match]))
            {
                icon.Glyph = check switch { PinCheck.Met => "\uE73E", PinCheck.Unmet => "\uE711", _ => "\uE9AE" };
                icon.Foreground = WindowHelpers.ThemeBrush(check switch
                {
                    PinCheck.Met => "SuccessBrush", PinCheck.Unmet => "WarningBrush", _ => "TextFillColorSecondaryBrush",
                });
                AutomationProperties.SetItemStatus(text, check.ToString());
            }
        }
        _form.Visibility = _finished || _token && _running ? Visibility.Collapsed : Visibility.Visible;
        foreach (var box in Boxes) box.IsEnabled = !_running;
        _reveal.IsEnabled = !_running;
        _progress.Visibility = _running ? Visibility.Visible : Visibility.Collapsed;
        _saveNew.Visibility = _confirmed is not null && !_running ? Visibility.Visible : Visibility.Collapsed;
        PrimaryButtonText = _finished ? "" : Loc.Get(_token ? "TokenChange_Submit" : "PinChange_Title");
        IsPrimaryButtonEnabled = !_running && !_finished && CanSubmit;
        CloseButtonText = _token && _running ? "" : Loc.Get(_finished ? "saved_close" : "Action_Cancel");
    }

    private async Task StartAsync()
    {
        if (!CanSubmit) return;
        _running = true;
        _result.IsOpen = false;
        _reveal.Set(false);
        _progressText.Text = _token ? TokenPinChange.Step(TokenPinChangeStep.CheckingCard, Text)
            : CardPinChange.Step(new PinChangeStep(PinChangeStage.CheckingCard), Text);
        Refresh();
        if (_token)
        {
            TokenPinChangeSummary summary;
            var replacement = _new.Password;
            try
            {
                summary = await App.Current.Services.ChangeTokenPinAsync(_target, _current.Password, replacement, _repeat.Password,
                    step => _progressText.Text = TokenPinChange.Step(step, Text));
            }
            finally { _running = false; }
            if (summary.Succeeded) _confirmed = replacement;
            Show(summary);
        }
        else
        {
            PinChangeOutcome outcome;
            try
            {
                outcome = await App.Current.Services.ChangeCardPinAsync(_target, _current.Password, _new.Password,
                    step => _progressText.Text = CardPinChange.Step(step, Text));
            }
            finally { _running = false; }
            Show(outcome);
        }
        CheckTarget();
    }

    /// <summary>Only the person's own click keeps the new PIN here.</summary>
    private async void SaveNew()
    {
        if (_confirmed is not { } pin) return;
        _confirmed = null;
        _saveNew.IsEnabled = false;
        var saved = await App.Current.Services.SaveChangedTokenPinAsync(_target, pin);
        _result.Severity = saved ? InfoBarSeverity.Success : InfoBarSeverity.Warning;
        _result.Message = Loc.Get(saved ? "TokenChange_SaveNewDone" : "TokenChange_SaveNewFailed");
        Refresh();
    }

    private void Show(TokenPinChangeSummary summary)
    {
        if (summary.Remaining is { } left) _retries = new TokenPinRetries(TokenPinCounterMeaning.Remaining, left, _retries?.Maximum);
        Show(summary.Lines(Text), summary.IsFinal, summary.End == TokenPinEnd.WrongCurrent, summary.Succeeded, summary.End switch
        {
            TokenPinEnd.Changed => InfoBarSeverity.Success,
            TokenPinEnd.Blocked or TokenPinEnd.Unknown => InfoBarSeverity.Error,
            _ => InfoBarSeverity.Warning,
        });
    }

    private void Show(PinChangeOutcome outcome) =>
        Show(outcome.Lines(Text, kind => kind is { } known ? AppState.ErrorText(known) : Loc.Get("Error_Generic")), outcome.IsFinal,
            outcome.WrongCurrentPin, outcome.Succeeded, outcome.Succeeded ? InfoBarSeverity.Success : InfoBarSeverity.Warning);

    private void Show(IReadOnlyList<string> lines, bool final, bool wrongCurrent, bool succeeded, InfoBarSeverity severity)
    {
        _finished = final;
        if (_finished) Clear();
        else if (wrongCurrent) _current.Password = "";   // typed again, never sent again as it is
        if (!succeeded) _confirmed = null;
        _result.Severity = severity;
        _result.Title = lines.Count > 0 ? lines[0] : "";
        _result.Message = string.Join("\n", lines.Skip(1));
        _result.IsOpen = true;
        Refresh();
        if (!_finished && _current.Password.Length == 0) _current.Focus(FocusState.Programmatic);
    }
}
