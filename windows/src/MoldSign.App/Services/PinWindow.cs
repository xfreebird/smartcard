using System.Runtime.InteropServices;
using Microsoft.UI.Text;
using MoldSign.Core;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.Graphics;
using Windows.System;

namespace MoldSign.App.Services;

/// <summary>
/// PIN window (docs/10 §4.3), the Windows twin of the macOS auth panel: a small always-on-top window centered on
/// the screen under the pointer, so it never depends on where (or whether) the main window is shown and never hides
/// behind the browser that asked for the signature. Enter signs; Escape or close cancels.
/// </summary>
internal sealed partial class PinWindow : Window
{
    private const double ContentWidth = 480;
    private readonly TokenFamily? _tokenFamily;
    private readonly bool _romanian;

    private readonly TaskCompletionSource<(string? Pin, bool Remember)> _result =
        new(TaskCreationOptions.RunContinuationsAsynchronously);
    private readonly Grid _root = new() { Padding = new Thickness(28, 20, 28, 24), RowSpacing = 16 };
    private readonly PasswordBox _box = new()
    {
        // Validate the complete entry; never truncate an overlong entry into a different valid PIN.
        MaxLength = 0,
        FontSize = 28,
        MinHeight = 56,
        Padding = new Thickness(20, 10, 20, 10),
        HorizontalContentAlignment = HorizontalAlignment.Center,
        PlaceholderText = "",
        HorizontalAlignment = HorizontalAlignment.Stretch,
        InputScope = new InputScope { Names = { new InputScopeName(InputScopeNameValue.NumericPin) } },
    };
    private readonly CheckBox _remember = new() { Content = Loc.Get("Pin_Remember") };
    private readonly Button _sign = new() { Content = Loc.Get("Action_Sign"), IsEnabled = false, MinWidth = 120 };

    /// <param name="heading">Which site or program asks; null when the person signs in the app.</param>
    public PinWindow(CertificateSummary holder, string? heading, IReadOnlyList<string> details, bool remember, int? attemptsLeft,
                     ElementTheme? appearance = null, TokenFamily? tokenFamily = null, bool usesSignaturePin = false, bool usesMpassSac = false)
    {
        _tokenFamily = tokenFamily;
        _romanian = holder.IsRomanianCEI;
        if (tokenFamily is not null)
        {
            _box.PlaceholderText = "";
            if (tokenFamily is TokenFamily.EPass2003 or TokenFamily.SafeNetJava or TokenFamily.CryptoMate64)
            {
                _box.InputScope = new InputScope { Names = { new InputScopeName(InputScopeNameValue.Password) } };
                _box.HorizontalContentAlignment = HorizontalAlignment.Left;
            }
            _box.FontSize = 22;
        }
        // A Romanian signing PIN is six digits as issued and may hold letters and signs once its holder changed
        // it: the window looks as it always did, and a touch keyboard offers every character.
        else if (_romanian) _box.InputScope = new InputScope { Names = { new InputScopeName(InputScopeNameValue.Password) } };
        _root.RequestedTheme = appearance ?? (App.Current.Services.Settings.Theme switch
        {
            "light" => ElementTheme.Light,
            "dark" => ElementTheme.Dark,
            _ => ElementTheme.Default,
        });
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(_box, "SigningPin");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(_sign, "PinSubmit");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(_remember, "RememberSigningPin");
        var title = _romanian ? Loc.Get("ro_signing_pin") : usesMpassSac ? Loc.Get("Token_MpassSacPinLabel") : Loc.Get(tokenFamily switch
        {
            TokenFamily.CryptoMate64 => "Token_CryptoMateClientPinHint",
            TokenFamily.SafeNetJava => "Token_SafenetClientPinHint",
            TokenFamily.IdPrime when usesSignaturePin => "Token_SafenetSignaturePinHint",
            TokenFamily.IdPrime => "Token_SafenetPinHint",
            TokenFamily.EPass2003 => "Token_EpassPinHint",
            null => "Pin_Title",
            _ => throw new ArgumentOutOfRangeException(nameof(tokenFamily)),
        });
        Title = title;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(_box, title);
        AppWindow.Title = title;
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "AppIcon.ico"));
        AppWindow.IsShownInSwitchers = true;
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.IsResizable = false;
            presenter.IsMaximizable = false;
            presenter.IsMinimizable = false;
            presenter.IsAlwaysOnTop = true;
        }
        WindowHelpers.ApplyMica(this);

        var text = new StackPanel { Spacing = 6 };
        // Whose PIN comes first: the picture and the name on the card or token.
        text.Children.Add(holder.IsUsbToken ? Presentation.UsbTokenPresentation.Header(holder) : CardHeader(holder));
        text.Children.Add(new TextBlock
        {
            Text = title, FontSize = 20, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Left,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        });
        if (heading is not null) text.Children.Add(new TextBlock
        {
            Text = heading, TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Left,
            HorizontalAlignment = HorizontalAlignment.Stretch,
        });
        var documentDetails = new StackPanel { Spacing = 6 };
        foreach (var line in details)
        {
            documentDetails.Children.Add(new TextBlock
            {
                Text = SignatureLabels.Human(line), TextWrapping = TextWrapping.Wrap, TextAlignment = TextAlignment.Left,
                HorizontalAlignment = HorizontalAlignment.Stretch, Opacity = 0.75,
            });
        }

        if (details.Count > 0) text.Children.Add(new ScrollViewer
        {
            MaxHeight = 180, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, Content = documentDetails,
        });

        // Printable PINs (a token's, a Romanian card's) can be pasted exactly; validation never trims or truncates them.
        _box.Paste += (_, e) => e.Handled = !_romanian && tokenFamily is not
            (TokenFamily.EPass2003 or TokenFamily.SafeNetJava or TokenFamily.CryptoMate64);
        var canRemember = tokenFamily is (null or TokenFamily.EPass2003 or TokenFamily.IdPrime or TokenFamily.SafeNetJava or TokenFamily.CryptoMate64);
        _remember.IsChecked = canRemember && remember;

        var form = new StackPanel { Spacing = 10 };
        {
            var description = _romanian ? Loc.Get("ro_pin_hint") : usesMpassSac ? Loc.Get("Token_MpassSacPinHint") : Loc.Get(tokenFamily switch
            {
                TokenFamily.CryptoMate64 => "Token_CryptoMateClientPinDescription",
                TokenFamily.SafeNetJava => "Token_SafenetClientPinDescription",
                TokenFamily.IdPrime when usesSignaturePin => "Token_SafenetSignaturePinDescription",
                TokenFamily.IdPrime => "Token_SafenetPinDescription",
                TokenFamily.EPass2003 => "Token_EpassPinDescription",
                null => "Pin_Description",
                _ => throw new ArgumentOutOfRangeException(nameof(tokenFamily)),
            });
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetHelpText(_box, description);
            form.Children.Add(new TextBlock
            {
                Text = description,
                TextWrapping = TextWrapping.Wrap,
                TextAlignment = TextAlignment.Left,
            });
        }
        // One Show/Hide beside the field; hidden at first and again on submit.
        _box.PasswordRevealMode = PasswordRevealMode.Hidden;
        var reveal = new Button { Content = Loc.Get("Pin_Show"), VerticalAlignment = VerticalAlignment.Stretch, MinWidth = 88 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(reveal, "PinReveal");
        reveal.Click += (_, _) =>
        {
            var show = _box.PasswordRevealMode == PasswordRevealMode.Hidden;
            _box.PasswordRevealMode = show ? PasswordRevealMode.Visible : PasswordRevealMode.Hidden;
            reveal.Content = Loc.Get(show ? "Pin_Hide" : "Pin_Show");
        };
        var entry = new Grid { ColumnSpacing = 8 };
        entry.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        entry.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        entry.Children.Add(_box);
        Grid.SetColumn(reveal, 1);
        entry.Children.Add(reveal);
        form.Children.Add(entry);
        var formatError = new TextBlock
        {
            Text = Loc.Get("Pin_FormatError"), TextWrapping = TextWrapping.Wrap,
            Foreground = WindowHelpers.ThemeBrush("DangerBrush"), Visibility = Visibility.Collapsed,
        };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(formatError, "PinFormatError");
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetLiveSetting(formatError,
            Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        var showFormatError = false;
        void RefreshInput()
        {
            _sign.IsEnabled = IsValid;
            formatError.Visibility = showFormatError && _box.Password.Length > 0 && !IsValid
                ? Visibility.Visible : Visibility.Collapsed;
        }
        _box.PasswordChanged += (_, _) => RefreshInput();
        _box.LostFocus += (_, _) => { showFormatError = true; RefreshInput(); };
        form.Children.Add(formatError);
        if (attemptsLeft is { } left)
        {
            var attempts = new TextBlock
            {
                Text = Loc.Format("Pin_Attempts", left),
                Foreground = WindowHelpers.ThemeBrush(left <= 2 ? "WarningBrush" : "TextFillColorSecondaryBrush"),
            };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(attempts, "PinAttempts");
            form.Children.Add(attempts);
        }
        if (canRemember)
        {
            form.Children.Add(_remember);
            if (tokenFamily is not null) form.Children.Add(new TextBlock
            {
                Text = Loc.Get(usesMpassSac || tokenFamily is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64
                    ? "Token_ProviderPinSaveHint" : "Token_PinSaveHint"), TextWrapping = TextWrapping.Wrap,
                TextAlignment = TextAlignment.Left, Opacity = 0.75,
            });
        }
        if (usesMpassSac) form.Children.Add(new TextBlock
        {
            Text = Loc.Get("Token_MpassSacPinSource"), TextWrapping = TextWrapping.Wrap,
            TextAlignment = TextAlignment.Left, Opacity = 0.75,
        });

        var cancel = new Button { Content = Loc.Get("Action_Cancel"), MinWidth = 120 };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetAutomationId(cancel, "PinCancel");
        cancel.Click += (_, _) => Finish(null);
        _sign.Style = WindowHelpers.ButtonStyle(accent: true);
        _sign.Click += (_, _) => Submit();
        var buttons = new Grid { ColumnSpacing = 12 };
        buttons.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        buttons.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        buttons.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        buttons.Children.Add(cancel);
        Grid.SetColumn(_sign, 2);
        buttons.Children.Add(_sign);

        _root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        _root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        var body = new StackPanel { Spacing = 16, Children = { text, form } };
        _root.Children.Add(new ScrollViewer
        {
            Content = body, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            HorizontalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
        });
        Grid.SetRow(buttons, 1);
        _root.Children.Add(buttons);
        _root.Width = ContentWidth;
        _root.HorizontalAlignment = HorizontalAlignment.Center;
        _root.VerticalAlignment = VerticalAlignment.Stretch;
        _root.PreviewKeyDown += OnKeyDown;
        _root.Loaded += (_, _) =>
        {
            FitAndCenter();
            _box.Focus(FocusState.Programmatic);
        };
        Content = _root;

        AppWindow.Closing += (_, _) => _result.TrySetResult((null, false));
    }

    private static Grid CardHeader(CertificateSummary holder)
    {
        var row = new Grid { ColumnSpacing = 14 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.Children.Add(new FontIcon { Glyph = "\uE779", FontSize = 28, Foreground = WindowHelpers.ThemeBrush("BrandBrush") });
        var name = new TextBlock
        {
            Text = holder.SigningLabel, FontWeight = FontWeights.SemiBold, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center,
        };
        Grid.SetColumn(name, 1);
        row.Children.Add(name);
        return row;
    }

#if DEBUG
    internal bool HasEmptyPin => _box.Password.Length == 0;
    internal void ClearPreviewPlaceholder() => _box.PlaceholderText = " ";
#endif

    private bool IsValid => _tokenFamily switch
    {
        TokenFamily.CryptoMate64 => TokenRecognizer.IsValidCryptoMatePin(_box.Password),
        TokenFamily.SafeNetJava => TokenRecognizer.IsValidSafeNetClientPin(_box.Password),
        TokenFamily.IdPrime => TokenRecognizer.IsValidIDPrimePin(_box.Password),
        TokenFamily.EPass2003 => TokenRecognizer.IsValidEPass2003Pin(_box.Password),
        // The core's own rule for the signing PIN of a Romanian card: 6 to 12 characters, letters and signs included.
        null when _romanian => RomanianCEIProfile.AcceptsSigningPin(_box.Password),
        null => _box.Password.Length is >= 4 and <= 8 && _box.Password.All(char.IsAsciiDigit),
        _ => false,
    };

    /// <summary>Shows the window centered and in front; completes with the PIN, or null when cancelled.</summary>
    public async Task<(string? Pin, bool Remember)> ShowAsync(CancellationToken cancellationToken)
    {
        FitAndCenter(estimatedHeight: 360);
        using var registration = cancellationToken.Register(() => DispatcherQueue.TryEnqueue(() => Finish(null)));
        AppWindow.Show();
        Activate();
        _ = SetForegroundWindow(WindowHelpers.Handle(this));
        return await _result.Task;
    }

    private void OnKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key == VirtualKey.Escape)
        {
            e.Handled = true;
            Finish(null);
        }
        else if (e.Key == VirtualKey.Enter && IsValid)
        {
            e.Handled = true;
            Submit();
        }
    }

    private void Submit()
    {
        if (IsValid) Finish(_box.Password);
    }

    private void Finish(string? pin)
    {
        if (!_result.TrySetResult(pin is null ? (null, false) : (pin, _remember.IsChecked == true))) return;
        _box.Password = "";
        Close();
    }

    /// <summary>Client size from the measured content, window centered in the work area of the display under the pointer.</summary>
    private void FitAndCenter(double? estimatedHeight = null)
    {
        var scale = WindowHelpers.Scale(this);
        _ = GetCursorPos(out var cursor);
        var area = DisplayArea.GetFromPoint(new PointInt32(cursor.X, cursor.Y), DisplayAreaFallback.Primary).WorkArea;
        _root.Width = Math.Min(ContentWidth, Math.Max(1, area.Width / scale - 16));
        // Leave room for the title bar and work-area margins. Actions stay outside the scrollable body.
        var height = Math.Min(estimatedHeight ?? MeasuredHeight(), Math.Max(1, area.Height / scale - 72));
        _root.Height = height;
        AppWindow.ResizeClient(new SizeInt32((int)Math.Ceiling(_root.Width * scale), (int)Math.Ceiling(height * scale)));
        var size = AppWindow.Size;
        AppWindow.Move(new PointInt32(area.X + (area.Width - size.Width) / 2, area.Y + (area.Height - size.Height) / 2));
    }

    private double MeasuredHeight()
    {
        _root.Height = double.NaN;
        _root.Measure(new Windows.Foundation.Size(_root.Width, double.PositiveInfinity));
        return Math.Max(_root.DesiredSize.Height, 240);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct NativePoint
    {
        public int X;
        public int Y;
    }

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetCursorPos(out NativePoint point);

    [LibraryImport("user32.dll")]
    private static partial int SetForegroundWindow(nint hwnd);
}
