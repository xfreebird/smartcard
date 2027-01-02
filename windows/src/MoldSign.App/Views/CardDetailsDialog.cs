using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using MoldSign.App.Controls;
using MoldSign.App.Presentation;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Core.PhoneSigner;
using MoldSign.Desktop;
using MoldSign.Desktop.Identity;
using Windows.System;

namespace MoldSign.App.Views;

/// <summary>Whose details: the card in a reader, the card on the phone, or a saved copy opened in Settings.</summary>
/// <param name="ReadChip">Start by reading the card in the reader, even when a saved copy could be opened.</param>
internal sealed record CardDetailsTarget(CertificateSummary Certificate, string? Reader = null, PhoneIdentityPreview.Card? Phone = null,
                                         SavedCard? Saved = null, PhoneDetailsAction? Requested = null, bool ReadChip = false)
{
    internal static CardDetailsTarget? FromPhone(AppServices services, PhoneDetailsOffer offer) =>
        services.CanOpenPhoneDetails && !offer.Busy && offer.Action != PhoneDetailsAction.Unavailable &&
        services.PhoneOffer(services.Phone.Certificate) == offer
            ? new CardDetailsTarget(offer.Card.Certificate, Phone: offer.Card, Requested: offer.Action) : null;

    /// <summary>The card that signs now, when its photo and details can be shown: in a reader, or live on a phone that shares them.</summary>
    internal static CardDetailsTarget? Current(AppServices services)
    {
        if (services.IsDemo)
            return AppState.Current.Certificate is { } fictional && MoldSign.Desktop.Identity.DemoIdentity.Person(fictional) is not null
                ? new CardDetailsTarget(fictional) : null;
        if (services.UsePhone)
            return services.PhoneOffer(services.Phone.Certificate) is { } offer ? FromPhone(services, offer) : null;
        return AppState.Current is { SelectedReader: { } reader, Certificate: { Der.Length: > 0, IsUsbToken: false } certificate }
            ? new CardDetailsTarget(certificate, Reader: reader) : null;
    }
}

/// <summary>
/// The photo and details of one card, apart from signing: asks for the three printed details and reads the chip, asks
/// the phone, or opens the saved copy. No signing PIN is asked. Closes when the card leaves or the computer locks.
/// A Romanian identity card is opened from the same place: it is read with the number printed on it (CAN), and its
/// handwritten signature comes with the photo, to be kept for the stamps of that card if the person wants.
/// Whether that card gives them through a reader is for the card to say: the read is one attempt with the number
/// and no PIN, and a card that refuses it is not asked again while this window is open (<see cref="_contactlessOnly"/>).
/// </summary>
internal sealed class CardDetailsDialog
{
    private const double ContentWidth = 500;
    internal static bool IsOpen { get; private set; }

    private readonly AppServices _services = App.Current.Services;
    private readonly CardDetailsTarget _target;
    private readonly ContentDialog _dialog;
    private readonly StackPanel _body = new() { Width = ContentWidth, Spacing = 16 };
    private Grid? _entryGrid;
    private readonly TextBox[] _fields;
    private readonly StackPanel _fieldColumn = new() { Spacing = 12 };
    /// <summary>The card is a Romanian identity card: one printed number opens its chip.</summary>
    private readonly bool _romanian;
    private readonly TextBox? _can;
    /// <summary>
    /// The card answered that it does not give its photo and handwritten signature through the reader. That is not
    /// a word about the number typed: the window says where they are read, and offers no read again while it is open.
    /// </summary>
    private bool _contactlessOnly;
    private RomanianCEIImages? _inkShown;
    private ImageSource? _inkPicture;
    private readonly CancellationTokenSource _closed = new();
    private readonly byte[] _certificate;
    private CancellationTokenSource? _work;
    private IdentityDocument? _local;
    private ImageSource? _localPortrait;
    private Action? _expired;
    private string? _progress;
    private string? _message;
    private string? _copied;
    private bool _entering;
    private bool _exported;

    private CardDetailsDialog(FrameworkElement owner, CardDetailsTarget target)
    {
        _target = target;
        _certificate = target.Certificate.Der;
        _romanian = target.Certificate.IsRomanianCEI;
        if (_romanian)
        {
            _body.Width = 360;
            _can = CreateCanField();
        }
        _fields = [.. Enumerable.Range(0, 3).Select(CreateField)];
        foreach (var field in _fields) _fieldColumn.Children.Add(field);
        _dialog = new ContentDialog
        {
            XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme, DefaultButton = ContentDialogButton.Close,
            Content = new ScrollViewer
            {
                Content = _body, MaxHeight = Math.Max(200, owner.XamlRoot.Size.Height - 200), Padding = new Thickness(0, 0, 14, 0),
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled,
            },
        };
        _dialog.Resources["ContentDialogMaxWidth"] = _romanian ? 460d : 620d;
        AutomationProperties.SetAutomationId(_dialog, "CardDetailsDialog");
        _dialog.PrimaryButtonClick += OnPrimary;
        _dialog.SecondaryButtonClick += OnSecondary;
    }

    /// <summary>What the button that opens this window says for a card: "View details" or "Photo and details".</summary>
    internal static string ActionLabel(AppServices services, string certificateSha1) =>
        Loc.Get(services.HasSavedDetails(certificateSha1) ? "card_document_view" : "card_photo_details");

    internal static async Task ShowAsync(FrameworkElement owner, CardDetailsTarget target)
    {
        var services = App.Current.Services;
        if (IsOpen || !services.IsDemo && target.Certificate.Der.Length == 0) return;
        if (target.Phone is { } phone && (!services.CanOpenPhoneDetails || !services.IsLivePhoneCard(phone) || services.Phone.Preview.Busy ||
            !target.Certificate.Der.AsSpan().SequenceEqual(phone.Certificate.Der))) return;
        var dialog = new CardDetailsDialog(owner, target);
        IsOpen = true;
        try { await dialog.RunAsync(); }
        finally { IsOpen = false; dialog.Dispose(); }
    }

    private async Task RunAsync()
    {
        _services.DetailsChanged += OnChanged;
        _services.DetailsLocked += Close;
        AppState.Current.WalletChanged += OnWalletChanged;
        WindowPrivacy.Changed += ShowPrivacy;
        _entering = _target is { Reader: not null } && (!HasSavedCopy || _target.ReadChip);
        if (_target.Saved is { } saved)
        {
            void Expired(string account) { if (account == saved.Id) Close(); }
            _services.Unlock.LocalCopyExpired += Expired;
            _expired = () => _services.Unlock.LocalCopyExpired -= Expired;
        }
        Show();
        // Opening the window is the person's action: a saved copy opens, and the phone is asked, once.
        _dialog.Opened += (_, _) =>
        {
            if (_target.Phone is not null && !IsPresent) { Close(); return; }
            if (Document is not null || _entering) return;
            // The card or saved-copy state may have changed during the dialog transition.
            // Never turn View or Unlock into a request to transfer data from the phone.
            if (HasSavedCopy && _target.Requested is null or PhoneDetailsAction.Unlock) _ = OpenSavedAsync();
            else if (!HasSavedCopy && _target.Phone is { SupportsImport: true } &&
                     _target.Requested is null or PhoneDetailsAction.Import) _ = AskPhoneAsync();
        };
        await _dialog.ShowAsync();
    }

    private void Dispose()
    {
        _closed.Cancel();
        _work?.Cancel();
        _services.DetailsChanged -= OnChanged;
        _services.DetailsLocked -= Close;
        AppState.Current.WalletChanged -= OnWalletChanged;
        WindowPrivacy.Changed -= ShowPrivacy;
        _expired?.Invoke();
        foreach (var field in _fields) field.Text = "";
        if (_can is not null) _can.Text = "";
        _inkShown = null;
        _inkPicture = null;
        _local = null;
        _localPortrait = null;
        _body.Children.Clear();
        _closed.Dispose();
    }

    private void Close() => _dialog.Hide();

    // MARK: - State

    private string Id => _target.Certificate.Sha1;
    private bool HasSavedCopy => _services.HasSavedDetails(Id);

    private bool IsPresent => _target.Reader is { } reader ? _services.ReaderHolding(Id) == reader
        : _target.Phone is not { } phone || _services.IsLivePhoneCard(phone);

    private IdentityDocument? Document => _target.Reader is { } reader ? _services.DetailsOf(reader, _certificate)?.Document
        : _target.Phone is not null ? (IsPresent ? _services.Phone.Preview.Document : null) : _local;

    private ImageSource? Portrait => _target.Saved is not null && !_services.IsDemo ? _localPortrait : _services.PortraitFor(_target.Reader, _target.Certificate);

    private string SourceKey => _services.IsDemo ? "demo_card_source" : _target.Reader is { } reader ? _services.DetailsOf(reader, _certificate) is { FromSavedCopy: false } ? "identity_chip" : "identity_preview_source"
        : _target.Phone is not null && _services.Phone.Preview.Source == PhoneIdentityPreview.Origin.Phone ? "phone_preview_source" : "identity_preview_source";

    private void OnWalletChanged(object? sender, EventArgs args)
    {
        // Another card took this one's place: its details must not stay on screen beside it.
        if (_romanian && _target.Reader is not null && !IsPresent && _work is null) { Close(); return; }
        if (_target.Reader is { } reader && AppState.Current.WalletItems.FirstOrDefault(item => item.Reader == reader)?.Certificate is { } now && now.Sha1 != Id) Close();
        else if (_work is null) ShowActions();
    }

    private bool _hadDocument;

    private void OnChanged()
    {
        if (_target.Phone is not null && !IsPresent) { Close(); return; }
        // The card left, or the time to keep it open ran out.
        if (_hadDocument && Document is null && _work is null) { Close(); return; }
        Show();
    }

    // MARK: - Content

    private static TextBlock Text(string text, bool caption = false) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Style = caption ? (Style)Application.Current.Resources["MsCaptionTextStyle"] : null,
    };

    private void Show()
    {
        var document = Document;
        _hadDocument |= document is not null;
        _dialog.Title = Loc.Get(_romanian ? "ro_images_title" : document is null ? "identity_title" : "identity_details");
        _body.Children.Clear();
        if (_progress is not null)
        {
            var progress = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 12, MinHeight = 88 };
            progress.Children.Add(new ProgressRing { IsActive = true, Width = 20, Height = 20, VerticalAlignment = VerticalAlignment.Center });
            var says = Text(Loc.Get(_progress));
            says.MaxWidth = 440;
            says.VerticalAlignment = VerticalAlignment.Center;
            AutomationProperties.SetLiveSetting(says, AutomationLiveSetting.Polite);
            AutomationProperties.SetAutomationId(says, "CardDetailsProgress");
            progress.Children.Add(says);
            _body.Children.Add(progress);
        }
        else if (document is not null && !ReadsAgain)
        {
            // A saved copy stays open under the sentence: the card refused the read, the copy is what there is.
            if (_contactlessOnly) ShowContactlessOnly();
            ShowDocument(document);
        }
        else if (_contactlessOnly) ShowContactlessOnly();
        else if (_entering) ShowEntry();
        else _body.Children.Add(Text(Loc.Get(HasSavedCopy ? "identity_preview_ready"
            : _target.Phone is { SupportsImport: false } ? "card_phone_no_import" : _romanian ? "ro_phone_images" : "phone_preview_hint")));
        if (_message is { } message)
        {
            var bar = new InfoBar { Severity = InfoBarSeverity.Warning, IsOpen = true, IsClosable = false, Message = Loc.Get(message) };
            AutomationProperties.SetAutomationId(bar, "CardDetailsMessage");
            _body.Children.Add(bar);
        }
        ShowActions();
        ShowPrivacy();
    }

    /// <summary>
    /// A Romanian card's saved copy is open and the person asked to read the chip: the number is typed again, it is
    /// not kept with the copy.
    /// </summary>
    private bool ReadsAgain => _romanian && _entering && _target.Reader is not null;

    /// <summary>The sentence that stands where the number was asked, after the card refused the read through the reader.</summary>
    private void ShowContactlessOnly()
    {
        var note = Text(Loc.Get("ro_images_nfc_only"));
        AutomationProperties.SetLiveSetting(note, AutomationLiveSetting.Polite);
        AutomationProperties.SetAutomationId(note, "CardDetailsNfcOnly");
        _body.Children.Add(note);
    }

    private void ShowActions()
    {
        var document = ReadsAgain ? null : Document;
        // Nothing is left to cancel where the window only says where the photo is read.
        _dialog.CloseButtonText = Loc.Get(document is null && !_contactlessOnly ? "Action_Cancel" : "ui_done");
        _dialog.PrimaryButtonText = _dialog.SecondaryButtonText = "";
        _dialog.IsPrimaryButtonEnabled = _dialog.IsSecondaryButtonEnabled = IsPresent;
        if (_progress is not null) return;
        if (document is not null)
        {
            // A saved face keeps showing what was opened: the same button hides it there.
            if (!_services.IsDemo && (_target.Saved is null || _services.IsSavedFaceOpen(_target.Certificate))) _dialog.SecondaryButtonText = Loc.Get("identity_clear");
            _dialog.IsSecondaryButtonEnabled = true;
            if (_target.Reader is not null && !_contactlessOnly && SourceKey == "identity_preview_source") _dialog.PrimaryButtonText = Loc.Get(_romanian ? "ro_read_images" : "identity_read");
        }
        else if (_entering)
        {
            _dialog.PrimaryButtonText = Loc.Get(_romanian ? "ro_read_images" : "identity_read");
            _dialog.IsPrimaryButtonEnabled = IsPresent && (_romanian ? EnteredCan is not null : Entered is not null) && !AppState.Current.IsBusy;
        }
        else if (HasSavedCopy)
        {
            _dialog.PrimaryButtonText = Loc.Get("identity_preview_open");
            // A Romanian card has nothing to type but the number printed on it, asked when the card is read: never
            // again of a card that refused the read.
            if (_target.Reader is not null) _dialog.SecondaryButtonText = _contactlessOnly ? "" : Loc.Get(_romanian ? "ro_read_images" : "identity_manual");
            else if (_target.Phone is { SupportsImport: true }) _dialog.SecondaryButtonText = Loc.Get(_romanian ? "ro_read_images" : "phone_preview_get");
        }
        else if (_target.Phone is { SupportsImport: true }) _dialog.PrimaryButtonText = Loc.Get(_romanian ? "ro_read_images" : "phone_preview_get");
        _dialog.DefaultButton = document is null && _dialog.PrimaryButtonText.Length > 0 ? ContentDialogButton.Primary : ContentDialogButton.Close;
    }

    /// <summary>Names and numbers are not shown while another program is in front.</summary>
    private void ShowPrivacy() => _body.Opacity = WindowPrivacy.IsActive || Document is null && !_entering ? 1 : 0;

    private void OnPrimary(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        args.Cancel = true;
        if (_work is not null) return;
        if (_romanian && _entering) { if (EnteredCan is { } can) _ = ReadRomanianAsync(can); }
        else if (Document is { } document)
        {
            // Read the chip again with the details of the opened copy.
            if (_contactlessOnly) return;
            if (_romanian) { _message = null; _entering = true; Show(); _can?.Focus(FocusState.Programmatic); }
            else if (IdentityDocumentFields.From(document, _certificate) is { } fields) _ = ReadAsync(fields);
            else { _message = "identity_failed"; Show(); }
        }
        else if (_entering) { if (Entered is { } fields) _ = ReadAsync(fields); }
        else if (HasSavedCopy) _ = OpenSavedAsync();
        else if (_target.Phone is not null) _ = AskPhoneAsync();
    }

    private void OnSecondary(ContentDialog sender, ContentDialogButtonClickEventArgs args)
    {
        if (Document is not null && !ReadsAgain)
        {
            // Hides what is open; the window closes. A saved copy is deleted only with its own button or in Settings.
            _hadDocument = false;
            _services.HideDetails(Id);
            return;
        }
        args.Cancel = true;
        if (_target.Phone is { SupportsImport: true }) { _ = AskPhoneAsync(); return; }
        if (_contactlessOnly) return;
        _message = null;
        _entering = true;
        Show();
        (_can ?? _fields[0]).Focus(FocusState.Programmatic);
    }

    // MARK: - Work

    private async Task WorkAsync(string progress, Func<CancellationToken, Task<string?>> work)
    {
        if (_work is not null) return;
        using var cancel = CancellationTokenSource.CreateLinkedTokenSource(_closed.Token);
        _work = cancel;
        (_progress, _message) = (progress, null);
        Show();
        string? message = null;
        try { message = await work(cancel.Token); }
        catch (OperationCanceledException) { }
        catch (Exception error)
        {
            // Only the kind of failure: a description could carry personal data.
            System.Diagnostics.Debug.WriteLine($"card details: {error.GetType().Name}");
            message = Failure(error);
        }
        _work = null;
        if (_closed.IsCancellationRequested) return;
        (_progress, _message) = (null, message);
        Show();
    }

    private string Failure(Exception error) => error switch
    {
        TravelDocumentException { Failure: TravelDocumentFailure.ReaderBusy } => "identity_reader_busy",
        // One sentence for a Romanian card: the card, the number typed, or what the chip holds.
        _ when _romanian && _progress == "identity_reading" => "ro_images_failed",
        TravelDocumentException read => read.Failure switch
        {
            TravelDocumentFailure.WrongCard => "identity_mismatch",
            TravelDocumentFailure.AuthenticationFailed or TravelDocumentFailure.InvalidInput => "identity_auth_failed",
            TravelDocumentFailure.ReaderBusy => "identity_reader_busy",
            TravelDocumentFailure.ApplicationUnavailable => "identity_unavailable",
            TravelDocumentFailure.FileUnavailable => "identity_missing_data",
            TravelDocumentFailure.IntegrityFailed or TravelDocumentFailure.InvalidDocument or TravelDocumentFailure.InvalidResponse => "identity_integrity",
            _ => "identity_failed",
        },
        _ when _progress == "identity_preview_progress" => "identity_preview_failed",
        PhoneSignerException phone => phone.Code switch
        {
            PhoneSignerFailureCode.Declined or PhoneSignerFailureCode.Cancelled => "phone_preview_declined",
            PhoneSignerFailureCode.NoCard => "phone_preview_missing",
            PhoneSignerFailureCode.Busy => "phone_preview_busy",
            PhoneSignerFailureCode.CardChanged => "phone_preview_mismatch",
            _ => "phone_preview_failed",
        },
        _ => _target.Phone is not null ? "phone_preview_failed" : "identity_failed",
    };

    private Task ReadAsync(IdentityDocumentFields fields) => WorkAsync("identity_reading", async cancelled =>
    {
        await _services.ReadDetailsAsync(_target.Reader!, _certificate, fields, cancelled);
        _entering = false;
        foreach (var field in _fields) field.Text = "";
        return null;
    });

    // The number is taken out of the field before the card is asked: a second attempt is typed by the person.
    private Task ReadRomanianAsync(string can)
    {
        if (_contactlessOnly) return Task.CompletedTask;
        _can!.Text = "";
        return WorkAsync("identity_reading", async cancelled =>
        {
            try { await _services.ReadRomanianDetailsAsync(_target.Reader!, _certificate, can, cancelled); }
            catch (CardException refused) when (refused.Kind == CardErrorKind.ContactlessOnly)
            {
                // The card's answer about the reader, not about the number: no warning, and the form goes for the
                // sentence. Whatever was open or saved stays as it is.
                _contactlessOnly = true;
            }
            _entering = false;
            return null;
        });
    }

    private Task AskPhoneAsync() => WorkAsync("phone_preview_wait", async cancelled =>
    {
        if (!_services.CanOpenPhoneDetails || !IsPresent) return "phone_preview_busy";
        await _services.Phone.ImportPreviewAsync(_target.Phone!, cancelled);
        return null;
    });

    private Task OpenSavedAsync() => WorkAsync("identity_preview_progress", async cancelled =>
    {
        if (_services.IsDemo) { _local = await _services.OpenDemoDetailsAsync(_target.Certificate); return null; }
        if (_target.Reader is { } reader)
            return await _services.OpenSavedDetailsAsync(reader, _certificate, silent: false, cancelled) ? null : await RefusedAsync();
        if (_target.Phone is { } phone) { await _services.OpenSavedPhoneDetailsAsync(phone, cancelled); return null; }
        if (await _services.OpenLocalCopyAsync(_target.Saved!, cancelled) is not { } opened) return await RefusedAsync();
        (_local, _localPortrait) = opened;
        return null;
    });

    private static async Task<string> RefusedAsync() =>
        await WindowsHello.IsAvailableAsync() ? "identity_preview_failed" : "identity_unlock_unavailable";

    // MARK: - The three printed details

    private static readonly string[] s_names = ["identity_number", "identity_birth", "identity_expiry"];
    private static readonly string[] s_hints = ["identity_number_hint", "identity_birth_hint", "identity_expiry_hint"];

    private TextBox CreateField(int index)
    {
        var field = new TextBox
        {
            Header = $"{index + 1}. {Loc.Get(s_names[index])}", MaxLength = 32, IsSpellCheckEnabled = false,
            PlaceholderText = index == 0 ? "E12345678" : Loc.Get("identity_date_hint"),
            CharacterCasing = index == 0 ? CharacterCasing.Upper : CharacterCasing.Normal,
            Description = Text(Loc.Get(s_hints[index]), caption: true),
        };
        AutomationProperties.SetName(field, Loc.Get(s_names[index]));
        AutomationProperties.SetHelpText(field, Loc.Get(s_hints[index]));
        AutomationProperties.SetAutomationId(field, $"CardDetailsField{index + 1}");
        field.TextChanged += (_, _) => { if (_entering && _progress is null) ShowActions(); };
        field.KeyDown += (_, args) =>
        {
            if (args.Key != VirtualKey.Enter) return;
            args.Handled = true;
            if (index < 2) _fields[index + 1].Focus(FocusState.Keyboard);
            else if (_dialog.IsPrimaryButtonEnabled && Entered is { } entered) _ = ReadAsync(entered);
        };
        return field;
    }

    private IdentityDocumentFields? Entered => IdentityEntry.Manual(_fields[0].Text, _fields[1].Text, _fields[2].Text);

    // MARK: - The number printed on a Romanian identity card

    private TextBox CreateCanField()
    {
        var field = new TextBox
        {
            Header = Loc.Get("ro_can"), MaxLength = 6, IsSpellCheckEnabled = false, HorizontalAlignment = HorizontalAlignment.Stretch,
            InputScope = new Microsoft.UI.Xaml.Input.InputScope { Names = { new Microsoft.UI.Xaml.Input.InputScopeName(Microsoft.UI.Xaml.Input.InputScopeNameValue.Number) } },
            Description = Text(Loc.Get("ro_can_hint"), caption: true),
        };
        AutomationProperties.SetName(field, Loc.Get("ro_can"));
        AutomationProperties.SetHelpText(field, Loc.Get("ro_can_hint"));
        AutomationProperties.SetAutomationId(field, "CardDetailsCan");
        field.TextChanged += (_, _) => { if (_entering && _progress is null) ShowActions(); };
        field.KeyDown += (_, args) =>
        {
            if (args.Key != VirtualKey.Enter) return;
            args.Handled = true;
            if (_dialog.IsPrimaryButtonEnabled && EnteredCan is { } can) _ = ReadRomanianAsync(can);
        };
        return field;
    }

    private string? EnteredCan => _can is { Text: { Length: 6 } text } && text.All(char.IsAsciiDigit) ? text : null;

    private Task ScanAsync(bool camera) => WorkAsync("identity_scanning", async cancel =>
    {
        try
        {
            var owner = _dialog.XamlRoot.ContentIslandEnvironment.AppWindowId;
            if (_romanian)
            {
                var number = await PrintedCardScan.ReadCanAsync(owner, camera, cancel);
                cancel.ThrowIfCancellationRequested();
                if (number is not null)
                {
                    _can!.Text = number;
                    _can.Description = Text(Loc.Get("ro_can_compare"), caption: true);
                }
                return null;
            }
            var scan = await PrintedCardScan.ReadAsync(owner, camera, cancel);
            cancel.ThrowIfCancellationRequested();
            if (scan is null) return null;
            // Review only. A separate, explicit Read card starts the reader session.
            _fields[0].Text = scan.DocumentNumber;
            _fields[1].Text = IdentityDates.Printed(scan.BirthDate, separator: " ");
            _fields[2].Text = IdentityDates.Printed(scan.ExpiryDate, expiry: true, separator: " ");
            return null;
        }
        catch (OperationCanceledException) { throw; }
        catch (NotSupportedException) { return "identity_scan_unavailable"; }
        catch (Exception) { return _romanian ? "ro_scan_failed" : "identity_scan_failed"; }
    });

    private Button ScanButton(bool camera)
    {
        var title = Loc.Get(camera ? "identity_camera" : "identity_choose_photo");
        var button = new Button { Content = title };
        if (_romanian)
        {
            var content = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
            content.Children.Add(new FontIcon { Glyph = camera ? "\uE722" : "\uEB9F", FontSize = 16 });
            content.Children.Add(Text(title));
            button.Content = content;
            button.HorizontalAlignment = HorizontalAlignment.Stretch;
            AutomationProperties.SetName(button, title);
        }
        AutomationProperties.SetAutomationId(button, camera ? "CardDetailsCamera" : "CardDetailsChoosePhoto");
        button.Click += async (_, _) => await ScanAsync(camera);
        return button;
    }

    private void ShowEntry()
    {
        if (_romanian)
        {
            var holder = Text(_target.Certificate.CommonName);
            holder.TextAlignment = TextAlignment.Center;
            holder.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
            _body.Children.Add(holder);
            _body.Children.Add(Text(Loc.Get("ro_images_hint")));
            _body.Children.Add(_can!);
            var scan = new Grid { ColumnSpacing = 8 };
            scan.ColumnDefinitions.Add(new ColumnDefinition());
            scan.ColumnDefinitions.Add(new ColumnDefinition());
            scan.Children.Add(ScanButton(camera: true));
            var file = ScanButton(camera: false);
            Grid.SetColumn(file, 1);
            scan.Children.Add(file);
            _body.Children.Add(scan);
            if (!IsPresent) _body.Children.Add(Text(Loc.Get("identity_reinsert"), caption: true));
            return;
        }
        _body.Children.Add(Text(Loc.Get("identity_introduction")));
        var actions = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        actions.Children.Add(ScanButton(camera: true));
        actions.Children.Add(ScanButton(camera: false));
        _body.Children.Add(actions);
        _body.Children.Add(Text(Loc.Get("identity_front"), caption: true));
        var columns = new Grid { ColumnSpacing = 20 };
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var example = new StackPanel { Spacing = 8 };
        example.Children.Add(new PrintedCardGuide(index => _fields[index].Focus(FocusState.Programmatic)));
        example.Children.Add(Text(Loc.Get("identity_example"), caption: true));
        columns.Children.Add(example);
        // WinUI may return a null Parent while the previous form is unloaded,
        // even though it still owns the fields. Detach from the owning collection.
        _entryGrid?.Children.Remove(_fieldColumn);
        _entryGrid = columns;
        Grid.SetColumn(_fieldColumn, 1);
        columns.Children.Add(_fieldColumn);
        _body.Children.Add(columns);
        _body.Children.Add(Text(Loc.Get(IsPresent ? "identity_private" : "identity_reinsert"), caption: true));
    }

    // MARK: - The document

    private void ShowDocument(IdentityDocument document)
    {
        if (_romanian)
        {
            ShowRomanianDocument(document);
            return;
        }
        var status = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        var glyph = SourceKey switch
        {
            "demo_card_source" => "\uE779",
            "identity_chip" => "\uE73E",
            "phone_preview_source" => "\uE8EA",
            _ => "\uE785",
        };
        status.Children.Add(new FontIcon { Glyph = glyph, FontSize = 14 });
        var source = Text(Loc.Get(SourceKey));
        AutomationProperties.SetAutomationId(source, "CardDetailsSource");
        status.Children.Add(source);
        _body.Children.Add(status);

        var columns = new Grid { ColumnSpacing = 20 };
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(144) });
        columns.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var photo = new StackPanel { Spacing = 10 };
        var portrait = Portrait;
        FrameworkElement picture = portrait is not null ? new Image { Source = portrait, Stretch = Stretch.Uniform }
            : new FontIcon { Glyph = "\uE77B", FontSize = 48, Foreground = new SolidColorBrush(Microsoft.UI.Colors.Gray) };
        AutomationProperties.SetAutomationId(picture, "CardDetailsPhoto");
        AutomationProperties.SetName(picture, Loc.Get(portrait is null ? "identity_photo_unavailable" : "identity_photo_filename"));
        photo.Children.Add(new Border
        {
            Width = 136, Height = 170, CornerRadius = new CornerRadius(8), HorizontalAlignment = HorizontalAlignment.Left,
            Background = new SolidColorBrush(Microsoft.UI.Colors.White),
            Child = picture,
        });
        var export = new Button { Content = Loc.Get(_exported ? "identity_exported" : "identity_export"), IsEnabled = portrait is not null };
        AutomationProperties.SetAutomationId(export, "CardDetailsExport");
        export.Click += async (_, _) => await ExportAsync(export);
        photo.Children.Add(export);
        columns.Children.Add(photo);

        var rows = new StackPanel { Spacing = 2 };
        foreach (var (key, value) in Rows(document)) rows.Children.Add(Row(key, value));
        Grid.SetColumn(rows, 1);
        columns.Children.Add(rows);
        _body.Children.Add(columns);
        if (_services.IsDemo) return;
        if (_target.Saved is null) ShowSavedCopy(document);
        else _body.Children.Add(Text(Loc.Get("identity_export_privacy"), caption: true));
    }

    private void ShowRomanianDocument(IdentityDocument document)
    {
        var holder = Text(document.FullName ?? $"{document.Surname} {document.GivenNames}".Trim());
        holder.TextAlignment = TextAlignment.Center;
        holder.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        _body.Children.Add(holder);
        var preview = new Grid { ColumnSpacing = 12 };
        preview.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        _body.Children.Add(preview);
        if (Portrait is { } portrait)
        {
            var picture = new Image { Source = portrait, MaxHeight = 108, Stretch = Stretch.Uniform };
            AutomationProperties.SetAutomationId(picture, "CardDetailsPhoto");
            AutomationProperties.SetName(picture, Loc.Get("identity_photo_filename"));
            preview.Children.Add(picture);
        }
        else preview.Children.Add(Text(Loc.Get("identity_photo_unavailable")));
        var details = new StackPanel { Spacing = 2 };
        foreach (var (key, value) in Rows(document)) details.Children.Add(Row(key, value));
        _body.Children.Add(new Expander
        {
            Header = Loc.Get("identity_details"), Content = details, HorizontalAlignment = HorizontalAlignment.Stretch,
            HorizontalContentAlignment = HorizontalAlignment.Stretch,
        });
        if (!_services.IsDemo)
        {
            var actions = new StackPanel { Spacing = 8 };
            var saved = HasSavedCopy;
            var menu = new MenuFlyout();
            ShowHandwriting(preview, actions, menu);
            if (saved) _body.Children.Add(Text(Loc.Get(_services.HasSavedInk(Id) ? "ro_both_saved" : "ro_photo_saved"), caption: true));
            AddCopyAction(actions, menu, saved, "ro_save_photo", "ro_delete_photo", "CardDetailsSaveCopy", "CardDetailsDeleteCopy",
                () => saved ? _services.Cards.DeleteDetails(Id) :
                    ReferenceEquals(Document, document) && _services.SaveDetails(document, _certificate));
            if (menu.Items.Count > 0)
                actions.Children.Add(new DropDownButton { Content = Loc.Get("ro_manage"), Flyout = menu, HorizontalAlignment = HorizontalAlignment.Stretch });
            _body.Children.Add(actions);
        }
    }

    /// <summary>
    /// The handwritten signature that came with a Romanian card's photo: shown while it is open, with one button to
    /// keep a protected copy for the stamps of this card, or to delete that copy.
    /// </summary>
    private void ShowHandwriting(Grid preview, StackPanel actions, MenuFlyout menu)
    {
        var card = _target.Certificate;
        var open = _services.OpenInk(card);
        var saved = _services.HasSavedInk(Id);
        if (open is null && !saved)
        {
            // Read from the chip just now, and the chip holds none.
            if (SourceKey == "identity_chip") _body.Children.Add(Text(Loc.Get("ro_no_handwriting"), caption: true));
            return;
        }
        var shown = new StackPanel { Spacing = 8 };
        var title = Text(Loc.Get("ro_handwriting"));
        title.TextAlignment = TextAlignment.Center;
        title.FontWeight = Microsoft.UI.Text.FontWeights.SemiBold;
        shown.Children.Add(title);
        if (open is not null)
        {
            if (!ReferenceEquals(_inkShown, open))
            {
                _inkShown = open;
                _inkPicture = null;
                _ = DecodeInkAsync(open);
            }
            if (_inkPicture is not null)
            {
                var picture = new Image { Source = _inkPicture, MaxHeight = 66, Stretch = Stretch.Uniform, HorizontalAlignment = HorizontalAlignment.Center };
                AutomationProperties.SetAutomationId(picture, "CardDetailsInk");
                AutomationProperties.SetName(picture, Loc.Get("ro_handwriting"));
                shown.Children.Add(new Border
                {
                    Background = new SolidColorBrush(Microsoft.UI.Colors.White), CornerRadius = new CornerRadius(8), Padding = new Thickness(8),
                    HorizontalAlignment = HorizontalAlignment.Center, Child = picture,
                });
            }
        }
        if (saved && !HasSavedCopy) shown.Children.Add(Text(Loc.Get("ro_ink_saved"), caption: true));
        if (saved && open is null)
        {
            var unlock = new Button { Content = Loc.Get("ro_unlock"), HorizontalAlignment = HorizontalAlignment.Stretch };
            unlock.Click += async (_, _) => await WorkAsync("identity_preview_progress", async cancel =>
                await _services.UnlockInkAsync(card, cancel) is null ? "ro_saved_error" : null);
            actions.Children.Add(unlock);
        }
        preview.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(2, GridUnitType.Star) });
        Grid.SetColumn(shown, 1);
        shown.VerticalAlignment = VerticalAlignment.Center;
        preview.Children.Add(shown);
        if (!saved) _body.Children.Add(Text(Loc.Get("ro_private"), caption: true));
        AddCopyAction(actions, menu, saved, "ro_save_ink", "ro_delete_ink", "CardDetailsSaveInk", "CardDetailsDeleteInk",
            () => saved ? _services.DeleteInk(Id) : _services.SaveInk(card));
    }

    private void AddCopyAction(StackPanel actions, MenuFlyout menu, bool saved, string save, string delete,
                               string saveId, string deleteId, Func<bool> perform)
    {
        void Apply(object sender, RoutedEventArgs args)
        {
            _message = perform() ? null : "ro_saved_error";
            Show();
        }
        if (saved)
        {
            var remove = new MenuFlyoutItem { Text = Loc.Get(delete), Icon = new SymbolIcon(Symbol.Delete) };
            AutomationProperties.SetAutomationId(remove, deleteId);
            remove.Click += Apply;
            menu.Items.Add(remove);
        }
        else
        {
            var button = new Button { Content = Loc.Get(save), HorizontalAlignment = HorizontalAlignment.Stretch };
            AutomationProperties.SetAutomationId(button, saveId);
            button.Click += Apply;
            actions.Children.Add(button);
        }
    }

    private async Task DecodeInkAsync(RomanianCEIImages images)
    {
        try
        {
            using var stream = await CardPortrait.StreamAsync(images.Handwriting!);
            var bitmap = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage();
            await bitmap.SetSourceAsync(stream);
            if (_closed.IsCancellationRequested || !ReferenceEquals(_inkShown, images)) return;
            _inkPicture = bitmap;
            Show();
        }
        // Only the kind of failure: the picture is personal data.
        catch (Exception error) { System.Diagnostics.Debug.WriteLine($"card signature: {error.GetType().Name}"); }
    }

    private IEnumerable<(string Key, string Value)> Rows(IdentityDocument document)
    {
        yield return ("identity_name", document.FullName ?? $"{document.Surname} {document.GivenNames}".Trim());
        if (document.PersonalNumber is { } number) yield return (document.IssuingState == "ROU" ? "ro_cnp" : "identity_personal", number);
        yield return ("identity_number", document.DocumentNumber);
        yield return ("identity_birth", IdentityDates.Printed(document.FullBirthDate ?? document.BirthDate, separator: " "));
        yield return ("identity_expiry", IdentityDates.Printed(document.ExpiryDate, expiry: true, separator: " "));
        yield return ("identity_certificate", _target.Certificate.NotAfter.ToLocalTime().ToString("dd MM yyyy", System.Globalization.CultureInfo.InvariantCulture));
        yield return ("identity_nationality", document.Nationality);
        yield return ("identity_state", document.IssuingState);
        if (document.Sex is "M" or "F") yield return ("identity_sex", document.Sex);
        if (document.BirthPlace is { } place) yield return ("identity_place", place);
        if (document.Address is { } address) yield return ("identity_address", address);
    }

    private Grid Row(string key, string value)
    {
        var row = new Grid { ColumnSpacing = 8, MinHeight = 40 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        var texts = new StackPanel();
        texts.Children.Add(Text(Loc.Get(key), caption: true));
        var shown = Text(value);
        shown.IsTextSelectionEnabled = false; // the copy button keeps it out of the clipboard history
        AutomationProperties.SetAutomationId(shown, "CardDetails_" + key["identity_".Length..]);
        texts.Children.Add(shown);
        row.Children.Add(texts);
        var copied = _copied == key;
        var copy = new Button
        {
            Content = new FontIcon { Glyph = copied ? "\uE73E" : "\uE8C8", FontSize = 14 }, Padding = new Thickness(8, 6, 8, 6),
            Style = (Style)Application.Current.Resources["SubtleButtonStyle"], VerticalAlignment = VerticalAlignment.Center,
        };
        var name = Loc.Format(copied ? "identity_copied" : "identity_copy_value", Loc.Get(key));
        AutomationProperties.SetName(copy, name);
        ToolTipService.SetToolTip(copy, name);
        copy.Click += async (_, _) =>
        {
            var icon = (FontIcon)copy.Content;
            if (Document is null || !SecretClipboard.Copy(value)) { _message = "identity_copy_error"; Show(); return; }
            _copied = key;
            icon.Glyph = "\uE73E";
            AutomationProperties.SetName(copy, Loc.Format("identity_copied", Loc.Get(key)));
            await Task.Delay(1600);
            if (_copied == key) _copied = null;
            icon.Glyph = "\uE8C8";
            AutomationProperties.SetName(copy, Loc.Format("identity_copy_value", Loc.Get(key)));
        };
        Grid.SetColumn(copy, 1);
        row.Children.Add(copy);
        return row;
    }

    private void ShowSavedCopy(IdentityDocument document)
    {
        var saved = HasSavedCopy;
        var row = new Grid { ColumnSpacing = 12 };
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        row.Children.Add(Text(Loc.Get(saved ? "identity_preview_ready" : "identity_preview_explain"), caption: true));
        var button = new Button { Content = Loc.Get(saved ? "identity_preview_delete" : "identity_preview_save"), VerticalAlignment = VerticalAlignment.Center };
        AutomationProperties.SetAutomationId(button, saved ? "CardDetailsDeleteCopy" : "CardDetailsSaveCopy");
        button.Click += (_, _) =>
        {
            // Only the stored copy goes; what is on screen stays until the window closes.
            var done = saved ? _services.Cards.DeleteDetails(Id) : ReferenceEquals(Document, document) && _services.SaveDetails(document, _certificate);
            _message = done ? null : saved ? "identity_access_delete_failed" : "identity_preview_error";
            Show();
        };
        Grid.SetColumn(button, 1);
        row.Children.Add(button);
        _body.Children.Add(row);
        if (!saved) _body.Children.Add(Text(Loc.Get(_target.Phone is null ? "identity_export_privacy" : "phone_preview_privacy"), caption: true));
    }

    private async Task ExportAsync(Button button)
    {
        if (Document is not { } document) return;
        button.IsEnabled = false;
        var failed = false;
        try
        {
            var png = await CardPortrait.PngAsync(document);
            // The card may have left while the picture was made or the place was chosen.
            failed = png is null;
            if (png is not null)
                _exported = await WindowHelpers.SaveFileAsync(_dialog.XamlRoot, Loc.Get("identity_photo_filename") + ".png", png,
                    stillAllowed: () => ReferenceEquals(Document, document));
        }
        catch (Exception error) when (error is IOException or UnauthorizedAccessException or System.Runtime.InteropServices.COMException) { failed = true; }
        if (_closed.IsCancellationRequested) return;
        _message = failed ? "identity_export_error" : _message == "identity_export_error" ? null : _message;
        Show();
    }
}
