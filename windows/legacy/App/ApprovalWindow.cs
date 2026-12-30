using System.Globalization;
using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>One modal decision for the immutable selection supplied by LegacyBatchConsent.</summary>
internal static class ApprovalWindow
{
    private static readonly HashSet<string> Offered = [];

    /// <summary>"Save PIN…": the token's next approval has the choice to save ticked, once.</summary>
    internal static void OfferToRemember(LegacyCertificate cert)
    {
        if (LegacyPinVault.IsEligible(cert)) Offered.Add(LegacyPinVault.Account(cert));
    }

    internal static string? Request(Window owner, LegacyCertificate cert, IReadOnlyList<LegacyBatchItem> items,
        string outputDirectory, string requester = "Tu", LegacyPinVault? vault = null,
        CancellationToken cancellation = default, string? trustScope = null, IBiometricVerifier? biometrics = null, bool usesMpassSac = false)
    {
        if (usesMpassSac)
        {
            if (!cert.UsesMpassSacPin) return null; // Provider credentials can never use the native user-PIN account.
            trustScope = null;
        }
        var documents = items.ToArray();
        if (documents.Length == 0 || cancellation.IsCancellationRequested || string.IsNullOrWhiteSpace(requester) ||
            string.IsNullOrWhiteSpace(outputDirectory)) return null;
        var perDocument = cert.UsesSignaturePin || cert.Family is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64;
        if (perDocument && documents.Length != 1) return null;
        var supportsRemember = LegacyPinVault.IsEligible(cert);
        var canRemember = vault?.Available == true && supportsRemember;
        var authority = canRemember ? vault!.BeginApproval(cert, cancellation) : null;
        if (canRemember && authority?.IsCurrent != true) return null;
        var hasSaved = canRemember && vault!.HasSaved(cert);
        var hasTrust = canRemember && vault!.IsTrusted(cert, trustScope);
        var title = T("Confirmă semnarea", "Confirm signing", "Подтвердите подписание");
        var work = SystemParameters.WorkArea;
        var window = new Window
        {
            Owner = owner, Title = "eSemnBun · " + title, Icon = owner.Icon,
            WindowStartupLocation = WindowStartupLocation.CenterOwner, ShowInTaskbar = false,
            Width = Math.Min(620, work.Width), MaxHeight = work.Height, SizeToContent = SizeToContent.Height,
            ResizeMode = ResizeMode.NoResize, Background = Ui.Canvas, Foreground = Ui.Ink,
            FontFamily = new FontFamily("Segoe UI"), FontSize = 14, UseLayoutRounding = true
        };
        AutomationProperties.SetAutomationId(window, "SigningApproval");
        var settled = requester == "Tu" ? () => true : ForegroundWindow.Present(window);
        var origin = requester == "Tu" ? T("Tu · eSemnBun", "You · eSemnBun", "Вы · eSemnBun") : requester;
        var heading = new StackPanel();
        heading.Children.Add(Ui.Text(title, 22, bold: true));
        // Whose PIN comes first: the picture and the name on the card or token.
        var whose = TokenHeader.Create(cert.Family, cert.SigningHolder);
        whose.Margin = new Thickness(0, 10, 0, 6);
        heading.Children.Add(whose);
        heading.Children.Add(Field(T("Solicitant", "Requested by", "Запрос от"), origin, "SigningRequester"));
        var review = Ui.Stack(Files(documents, outputDirectory), Identity(cert));
        var (label, hint) = usesMpassSac
            ? (Get("Token_MpassSacPinLabel"), Get("Token_MpassSacPinHint")) : PinPrompt(cert);
        var pin = new PasswordBox
        {
            MaxLength = 0, FontSize = 22, MinHeight = 44, Padding = new Thickness(12, 5, 12, 5),
            HorizontalContentAlignment = HorizontalAlignment.Center, VerticalContentAlignment = VerticalAlignment.Center,
            Background = Ui.Surface, Foreground = Ui.Ink, CaretBrush = Ui.Ink, BorderBrush = Ui.Outline,
            Margin = new Thickness(0, 6, 0, 0), AllowDrop = false, ContextMenu = null
        };
        var entry = new PinField(pin);
        var (reveal, hide) = PinField.Toggle(entry);
        reveal.VerticalAlignment = VerticalAlignment.Stretch;
        reveal.Margin = new Thickness(8, 6, 0, 0);
        reveal.MinWidth = 84;
        DockPanel.SetDock(reveal, Dock.Right);
        var input = new DockPanel { Children = { reveal, entry } };
        DataObject.AddPastingHandler(pin, (_, e) =>
        {
            if (cert.Family is not (TokenFamily.EPass2003 or TokenFamily.SafeNetJava or TokenFamily.CryptoMate64)) e.CancelCommand();
        });
        AutomationProperties.SetAutomationId(pin, "SigningPin");
        AutomationProperties.SetName(pin, label);
        AutomationProperties.SetHelpText(pin, hint);
        CheckBox Check(string text, string id, bool selected = false)
        {
            var box = new CheckBox { Content = Ui.Text(text, 13), IsChecked = selected, Foreground = Ui.Ink,
                Margin = new Thickness(0, 9, 0, 0), VerticalContentAlignment = VerticalAlignment.Center };
            AutomationProperties.SetAutomationId(box, id);
            AutomationProperties.SetName(box, text);
            return box;
        }
        var useSaved = Check(hasSaved ? T("Folosește PIN-ul salvat", "Use the saved PIN", "Использовать сохранённый PIN-код") :
            T("Folosește PIN-ul autorizat pentru această sesiune", "Use the PIN authorized for this session",
                "Использовать PIN-код, разрешённый для этого сеанса"), "UseSavedPin", hasSaved || hasTrust);
        useSaved.Visibility = hasSaved || hasTrust ? Visibility.Visible : Visibility.Collapsed;
        var remember = Check(T("Salvează PIN-ul pentru acest certificat în contul meu Windows",
            "Save this certificate's PIN for my Windows account", "Сохранить PIN-код этого сертификата в моей учётной записи Windows"),
            "RememberSigningPin", hasSaved || canRemember && Offered.Remove(LegacyPinVault.Account(cert)));
        remember.Visibility = supportsRemember ? Visibility.Visible : Visibility.Collapsed;
        var accountOnly = Check(T("Fără senzor înscris, permite deblocarea PIN-ului salvat doar prin contul Windows",
            "Without an enrolled sensor, allow saved PIN unlocking through the Windows account only",
            "Без зарегистрированного датчика разрешить разблокировку PIN-кода только через учётную запись Windows"),
            "AllowAccountOnlyPin");
        accountOnly.Visibility = hasSaved ? Visibility.Visible : Visibility.Collapsed;
        var trust = Check(T("Autorizează folosirea PIN-ului pentru această sursă timp de 10 minute",
            "Authorize PIN reuse for this source for 10 minutes", "Разрешить использование PIN-кода для этого источника на 10 минут"),
            "TrustSigningPin");
        trust.Visibility = canRemember && !cert.UsesSignaturePin && !cert.UsesProviderPin && !string.IsNullOrEmpty(trustScope) ? Visibility.Visible : Visibility.Collapsed;
        trust.IsEnabled = !hasTrust;
        var storageHint = Ui.Text(T(
            "PIN-ul este criptat cu DPAPI pentru contul Windows. Amprenta îl deblochează dacă există un senzor înscris. Fără el, alege explicit protecția doar prin contul Windows sau introdu PIN-ul manual. Fiecare document necesită în continuare confirmare.",
            "DPAPI encrypts the PIN for your Windows account. An enrolled fingerprint unlocks it when available. Without an enrolled sensor, choose account-only protection explicitly or enter the PIN manually. Every document still needs approval.",
            "DPAPI шифрует PIN-код для вашей учётной записи Windows. Зарегистрированный отпечаток разблокирует его. Без датчика явно выберите защиту только учётной записью Windows или введите PIN-код вручную. Каждый документ требует подтверждения."), 12, Ui.Muted);
        storageHint.Margin = new Thickness(0, 6, 0, 0);
        if (!canRemember) storageHint.Text = Get("Token_PinStorageUnavailable");
        storageHint.Visibility = supportsRemember ? Visibility.Visible : Visibility.Collapsed;
        var warning = Ui.Text("", 13, Ui.Danger);
        warning.Margin = new Thickness(0, 6, 0, 0);
        warning.Visibility = Visibility.Collapsed;
        AutomationProperties.SetAutomationId(warning, "PinFormatError");
        var form = Ui.Stack(Ui.Text(label, 15, bold: true), Ui.Text(hint, 13, Ui.Muted),
            useSaved, input, warning, remember, accountOnly, trust, storageHint);
        if (usesMpassSac) form.Children.Add(Ui.Text(Get("Token_MpassSacPinSource"), 12, Ui.Muted));
        form.Margin = new Thickness(0, 14, 0, 0);
        review.Children.Add(form);
        var scroll = new ScrollViewer { Content = review, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalContentAlignment = HorizontalAlignment.Stretch };
        using var lifetime = CancellationTokenSource.CreateLinkedTokenSource(cancellation);
        var verifier = biometrics ?? new WindowsBiometricVerifier();
        string? approved = null;
        bool closed = false, checking = false, accepted = false, finishing = false;
        Button sign = null!;
        void Refresh()
        {
            hasTrust = canRemember && vault!.IsTrusted(cert, trustScope);
            input.Visibility = useSaved.IsChecked == true ? Visibility.Collapsed : Visibility.Visible;
            useSaved.IsEnabled = !checking;
            remember.IsEnabled = canRemember && !checking;
            accountOnly.IsEnabled = !checking && useSaved.IsChecked == true;
            trust.IsEnabled = !checking && !hasTrust;
            pin.IsEnabled = !checking;
            sign.IsEnabled = !checking && (useSaved.IsChecked == true || cert.IsValidPin(pin.Password));
        }
        void Notice(string text)
        {
            warning.Text = text;
            warning.Visibility = Visibility.Visible;
        }
        async void Submit()
        {
            if (checking || closed || lifetime.IsCancellationRequested || !settled()) return;
            string? candidate = null;
            var manual = useSaved.IsChecked != true;
            var grantManualTrust = false;
            var invalidFormat = false;
            checking = true;
            hide();
            Refresh();
            try
            {
                if (manual)
                {
                    candidate = pin.Password;
                    if (!cert.IsValidPin(candidate))
                    {
                        invalidFormat = true;
                        pin.Clear();
                        Notice(T("Format incorect. Nicio comandă PIN nu a fost trimisă.",
                            "Invalid format. No PIN command was sent.", "Неверный формат. Команда проверки PIN-кода не отправлена."));
                        return;
                    }
                    if (canRemember && trust.IsChecked == true)
                    {
                        Notice(T("Autorizează deblocarea folosind senzorul de amprentă, dacă este disponibil.",
                            "Authorize unlocking with the fingerprint reader when available.",
                            "Разрешите разблокировку с помощью датчика отпечатков, если он доступен."));
                        var availability = await verifier.AvailabilityAsync(lifetime.Token);
                        if (availability is not (BiometricAvailability.Available or BiometricAvailability.NoDevice or BiometricAvailability.NotEnrolled))
                        {
                            Notice(T("Autorizarea de 10 minute nu este disponibilă. Debifeaz-o și introdu PIN-ul manual pentru acest document.",
                                "Ten-minute authorization is unavailable. Clear it and enter the PIN manually for this document.",
                                "Разрешение на 10 минут недоступно. Отключите его и введите PIN-код вручную для этого документа."));
                            return;
                        }
                        if (availability == BiometricAvailability.Available && !await verifier.VerifyAsync(lifetime.Token))
                        {
                            Notice(T("Amprenta nu a fost confirmată. Debifează autorizarea de 10 minute pentru a continua cu PIN manual.",
                                "The fingerprint was not confirmed. Clear ten-minute authorization to continue with manual PIN entry.",
                                "Отпечаток не подтверждён. Отключите разрешение на 10 минут, чтобы продолжить с ручным вводом PIN-кода."));
                            return;
                        }
                        // The card must still prove that this manually supplied PIN was accepted.
                        grantManualTrust = true;
                    }
                }
                else
                {
                    Notice(T("Autorizează deblocarea folosind senzorul de amprentă, dacă este disponibil.",
                        "Authorize unlocking with the fingerprint reader when available.",
                        "Разрешите разблокировку с помощью датчика отпечатков, если он доступен."));
                    candidate = await vault!.UnlockForReviewAsync(cert, trustScope, trust.IsChecked == true,
                        verifier, lifetime.Token, allowAccountOnly: accountOnly.IsChecked == true);
                    if (candidate == null)
                    {
                        Notice(T("PIN-ul salvat nu a fost deblocat. Debifează folosirea lui și introdu PIN-ul manual. Nicio comandă PIN nu a fost trimisă.",
                            "The saved PIN was not unlocked. Clear its use and enter the PIN manually. No PIN command was sent.",
                            "Сохранённый PIN-код не разблокирован. Отключите его использование и введите PIN-код вручную. Команда проверки PIN-кода не отправлена."));
                        return;
                    }
                }
                if (closed || lifetime.IsCancellationRequested) return;
                if (canRemember && authority!.Stage(candidate!, remember.IsChecked == true,
                    trustScope, trust.IsChecked == true && (!manual || grantManualTrust)) != true)
                {
                    finishing = true;
                    window.DialogResult = false;
                    return;
                }
                approved = candidate;
                finishing = true;
                window.DialogResult = true;
            }
            catch (OperationCanceledException) { }
            catch (Exception)
            {
                Notice(T("PIN-ul salvat nu este disponibil. Introdu PIN-ul manual.",
                    "The saved PIN is unavailable. Enter it manually.", "Сохранённый PIN-код недоступен. Введите его вручную."));
            }
            finally
            {
                candidate = null;
                checking = false;
                if (!closed)
                {
                    Refresh();
                    if (invalidFormat) pin.Focus();
                }
            }
        }
        var cancel = Ui.Button(Get("Action_Cancel"), () => { finishing = true; window.DialogResult = false; });
        cancel.IsCancel = true;
        sign = Ui.Button(documents.Length == 1 ? Get("Action_Sign") : Format("Sign_ButtonCount", documents.Length), Submit, primary: true);
        sign.IsDefault = true;
        cancel.MinWidth = sign.MinWidth = 112;
        AutomationProperties.SetAutomationId(sign, "PinSubmit");
        AutomationProperties.SetAutomationId(cancel, "PinCancel");
        pin.PasswordChanged += (_, _) =>
        {
            warning.Visibility = Visibility.Collapsed;
            // Every PIN has at least four characters: before that nothing is wrong yet.
            if (!checking && pin.Password.Length >= 4 && !cert.IsValidPin(pin.Password)) Notice(Get("Pin_FormatError"));
            Refresh();
        };
        useSaved.Click += (_, _) => { pin.Clear(); warning.Visibility = Visibility.Collapsed; Refresh(); if (useSaved.IsChecked != true) pin.Focus(); };
        var actions = Ui.Row(cancel, sign);
        actions.Margin = new Thickness(0, 16, 0, 0);
        var body = new DockPanel { Margin = new Thickness(24, 18, 24, 20) };
        DockPanel.SetDock(actions, Dock.Bottom);
        DockPanel.SetDock(heading, Dock.Top);
        heading.Margin = new Thickness(0, 0, 0, 12);
        body.Children.Add(actions); body.Children.Add(heading); body.Children.Add(scroll); window.Content = body;
        window.Loaded += (_, _) => { Refresh(); if (useSaved.IsChecked != true) pin.Focus(); else sign.Focus(); };
        window.Deactivated += (_, _) =>
        {
            if (!checking || closed || finishing) return;
            lifetime.Cancel();
            finishing = true;
            window.DialogResult = false;
        };
        window.Closed += (_, _) => { closed = true; lifetime.Cancel(); };
        using var registration = cancellation.Register(() => window.Dispatcher.BeginInvoke(new Action(() =>
        { if (!closed && window.IsVisible) { finishing = true; window.DialogResult = false; } })));
        try
        {
            accepted = window.ShowDialog() == true && !cancellation.IsCancellationRequested;
            return accepted ? approved : null;
        }
        finally
        {
            lifetime.Cancel(); pin.Clear(); approved = null;
            if (!accepted) vault?.ClearPending(cert);
        }
    }

    private static (string Label, string Hint) PinPrompt(LegacyCertificate cert) => cert.Family switch
    {
        null => (Get("Pin_Title"), T("Carte de identitate · 4–8 cifre (0–9)",
            "Identity card · 4–8 digits (0–9)", "Удостоверение личности · 4–8 цифр (0–9)")),
        TokenFamily.EPass2003 => (Get("Token_EpassPinHint"), Get("Token_EpassPinDescription")),
        TokenFamily.IdPrime when cert.UsesSignaturePin =>
            (Get("Token_SafenetSignaturePinHint"), "IDPrime · " + Get("Token_SafenetSignaturePinDescription")),
        TokenFamily.IdPrime => (Get("Token_SafenetPinHint"), "IDPrime · " + Get("Token_SafenetPinDescription")),
        TokenFamily.SafeNetJava => (Get("Token_SafenetClientPinHint"),
            "SafeNet eToken 5110 Java · " + Get("Token_SafenetClientPinDescription")),
        TokenFamily.CryptoMate64 => (Get("Token_CryptoMateClientPinHint"),
            T("ACS CryptoMate64 · 4–64 de caractere ASCII imprimabile. Un PIN greșit consumă o încercare.",
              "ACS CryptoMate64 · 4–64 printable ASCII characters. A wrong PIN consumes an attempt.",
              "ACS CryptoMate64 · 4–64 печатных символа ASCII. Неверный PIN-код расходует попытку.")),
        _ => throw new ArgumentOutOfRangeException(nameof(cert))
    };

    private static Border Files(LegacyBatchItem[] documents, string directory)
    {
        var list = new StackPanel();
        foreach (var document in documents)
        {
            var options = document.Options;
            var format = options.Format switch
            {
                LegacySignatureFormat.PadesT => "PAdES-T",
                LegacySignatureFormat.XadesBes => "XAdES-BES",
                LegacySignatureFormat.XadesT => "XAdES-T",
                LegacySignatureFormat.XadesC => "XAdES-C",
                _ => throw new ArgumentOutOfRangeException(nameof(documents))
            };
            var detail = options.Format == LegacySignatureFormat.PadesT
                ? Get(options.Stamp == null ? "file_stamp_off" : "Stamp_Title")
                : Get(options.Packaging == XadesPackaging.Enveloping ? "Packaging_Enveloping" : "Packaging_Detached");
            var name = Ui.Text("", 14, bold: true);
            var path = document.Path;
            var split = Math.Max(path.LastIndexOf('/'), path.LastIndexOf('\\')) + 1;
            name.Text = Display(path.Substring(split));
            name.ToolTip = Display(path);
            AutomationProperties.SetAutomationId(name, "ApprovalDocument");
            var labels = new StackPanel { Children = { name } };
            if (split > 0)
            {
                var parentFolder = Ui.Text("", 12, Ui.Muted);
                parentFolder.Text = Display(path.Substring(0, split));
                labels.Children.Add(parentFolder);
            }
            labels.Children.Add(Ui.Text(detail, 12, Ui.Muted));
            var row = Ui.Row(labels, Ui.Chip(format));
            if (list.Children.Count > 0) row.Margin = new Thickness(0, 8, 0, 0);
            list.Children.Add(row);
        }
        var viewport = new ScrollViewer
        {
            MaxHeight = 142, Content = list, VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, HorizontalContentAlignment = HorizontalAlignment.Stretch
        };
        AutomationProperties.SetName(viewport, Ui.Translate("Documente de semnat"));
        var folder = Field(T("Dosar de salvare", "Output folder", "Папка для сохранения"), directory, "ApprovalOutputFolder");
        return Ui.Card(new StackPanel { Children = { viewport, folder } });
    }

    private static Border Identity(LegacyCertificate cert)
    {
        var validity = $"{cert.NotBefore:dd MM yyyy} – {cert.NotAfter:dd MM yyyy}";
        var details = new StackPanel();
        details.Children.Add(Field(Get("CardIssuer.Text"), cert.Issuer, "ApprovalIssuer"));
        details.Children.Add(Field(Get("CardReader.Text"), cert.Reader, "ApprovalReader"));
        details.Children.Add(Field(Get("CardValidity.Text"), validity, "ApprovalValidity"));
        details.Children.Add(Field("SHA-256", MoldSign.Desktop.CertificateFingerprint.Full(cert.Sha256), "ApprovalSha256", mono: true));
        var disclosure = new Expander
        {
            Header = Ui.Text(Get("cert_label_certificate_details"), 13, Ui.Brand),
            IsExpanded = false, Margin = new Thickness(0, 6, 0, 0), Foreground = Ui.Ink,
            HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = details
        };
        return Ui.Card(new StackPanel
        {
            Children = { Field(Get("CardHolder.Text"), cert.SigningHolder, "ApprovalHolder"), disclosure }
        });
    }

    private static Grid Field(string label, string text, string id, bool mono = false)
    {
        var line = new Grid { Margin = new Thickness(0, 4, 0, 0) };
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        line.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(3, GridUnitType.Star) });
        var key = Ui.Text(label, 13, Ui.Muted);
        key.VerticalAlignment = VerticalAlignment.Top;
        key.Margin = new Thickness(0, 0, 10, 0);
        var value = Ui.Text("", 13);
        value.Text = Display(text);
        if (mono) value.FontFamily = new FontFamily("Consolas");
        AutomationProperties.SetAutomationId(value, id);
        Grid.SetColumn(value, 1);
        line.Children.Add(key);
        line.Children.Add(value);
        return line;
    }

    // Never pass external names through the translation table. Make formatting and bidi controls visible.
    private static string Display(string text) => string.Concat(text.Select(c =>
        char.IsControl(c) || char.GetUnicodeCategory(c) is UnicodeCategory.Format or UnicodeCategory.LineSeparator
            or UnicodeCategory.ParagraphSeparator ? $"\\u{(int)c:X4}" : c.ToString()));
}
