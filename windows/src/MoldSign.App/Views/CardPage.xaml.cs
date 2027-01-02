using System.Globalization;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;
using MoldSign.Desktop.PhoneSigner;

namespace MoldSign.App.Views;

/// <summary>
/// Card page: the selected wallet card's details follow the wallet selection. While "Phone" is chosen (PS-13)
/// the page shows the phone and the card it signs with instead of the readers' cards.
/// </summary>
public sealed partial class CardPage : Page
{
    /// <summary>Debug screenshots of the phone states (<c>MSIGN_DEMO_PHONE</c>).</summary>
    private readonly PhonePanelState? _phonePreview = PhonePreview.Panel;
    /// <summary>The phone this page listens to while it is shown (the services are replaced when the demo is switched).</summary>
    private AppServices? _services;

    /// <summary>
    /// "Connect a phone…" was pressed. The page lives in a dialog and the connection code is a dialog too, so its
    /// host closes first and opens the code (one ContentDialog at a time per window).
    /// </summary>
    public event EventHandler? ConnectPhoneRequested;

    /// <summary>"Change PIN" was pressed: a dialog too, so the host closes first and opens it.</summary>
    internal event EventHandler<CardPinChangeTarget>? ChangePinRequested;
    private CardPinChangeTarget? _pinChangeTarget;
    /// <summary>A PIN action of the token, or of a saved PIN, was chosen: its dialog opens after the host has closed.</summary>
    internal event Action<Func<FrameworkElement, Task>>? TokenActionRequested;

    /// <summary>The photo and details of the card shown were asked for; the host closes this dialog and opens that window.</summary>
    internal event EventHandler<CardDetailsTarget>? DetailsRequested;

    private void OnCardDetails(object sender, RoutedEventArgs e)
    {
        if (!UsePhone && !State.IsBusy && CardDetailsTarget.Current(App.Current.Services) is { } target) DetailsRequested?.Invoke(this, target);
    }

    public CardPage()
    {
        InitializeComponent();
        Wallet.TokenOptionsFactory = () => TokenFaceMenu.Create(State.SelectedReader,
            action => TokenActionRequested?.Invoke(action), () => CertificateProperties.StartBringIntoView());
        NewPinPukLabel.Text = Loc.Get(TokenPinMenu.NewWithPuk.TextKey);
        ForgetPinLabel.Text = Loc.Get("CardForgetPin/Content");
        ChangeSavedPinLabel.Text = Loc.Get("Token_ActionChangeSavedPin");
        ChangePinLabel.Text = Loc.Get("PinChange_Title");
        ForgetPinButton.IsEnabled = !App.Current.Services.IsDemo;
        PhonePinText.Text = Loc.Get("phone_pin_on_phone");
        PhoneCard.ConnectRequested += (_, _) => { if (!State.IsBusy) ConnectPhoneRequested?.Invoke(this, EventArgs.Empty); };
        PhoneCard.ForgetRequested += (_, phone) => App.Current.Services.Phone.Forget(phone);
        PhoneCard.DetailsRequested += (_, offer) =>
        {
            if (CardDetailsTarget.FromPhone(App.Current.Services, offer) is { } target) DetailsRequested?.Invoke(this, target);
        };
        CardScroll.AddHandler(KeyDownEvent, new KeyEventHandler(OnScrollKeyDown), handledEventsToo: true);
        Loaded += (_, _) =>
        {
            State.WalletChanged += OnWalletChanged;
            _services = App.Current.Services;
            _services.Phone.Changed += ShowSelectedCard;
            _services.DetailsChanged += ShowSelectedCard;
            ShowSelectedCard();
        };
        Unloaded += (_, _) =>
        {
            State.WalletChanged -= OnWalletChanged;
            if (_services is null) return;
            _services.Phone.Changed -= ShowSelectedCard;
            _services.DetailsChanged -= ShowSelectedCard;
            _services = null;
        };
    }

    /// <summary>"Phone" is chosen: the card is on a paired phone, which asks for the PIN itself.</summary>
    private bool UsePhone => _phonePreview is not null || App.Current.Services.UsePhone;

    private void OnCardSelected(object? sender, string reader) => App.Current.Services.SelectCard(reader);

    public AppState State => AppState.Current;

    private void OnWalletChanged(object? sender, EventArgs e) => ShowSelectedCard();

    private void ShowSelectedCard()
    {
        var services = App.Current.Services;
        var phone = UsePhone ? _phonePreview ?? PhonePanelState.From(services.Phone) : null;
        var onPhone = phone is not null;
        Wallet.Visibility = onPhone ? Visibility.Collapsed : Visibility.Visible;
        PhoneCard.Visibility = onPhone ? Visibility.Visible : Visibility.Collapsed;
        // What belongs to a reader: re-reading its card, a PIN saved here, re-inserting the card.
        RereadButton.Visibility = onPhone ? Visibility.Collapsed : Visibility.Visible;
        StatusPill.Visibility = onPhone ? Visibility.Collapsed : Visibility.Visible; // the panel's own line says it
        var showEidActions = !onPhone &&
                             State.SelectedItem?.Card?.Certificates.Any(c => c.IsUsbToken) != true;
        PinActions.Visibility = showEidActions ? Visibility.Visible : Visibility.Collapsed;
        TipsHeader.Visibility = showEidActions ? Visibility.Visible : Visibility.Collapsed;
        TipsText.Visibility = showEidActions ? Visibility.Visible : Visibility.Collapsed;
        // Said about a card that is shown; without one the panel's own words are enough.
        PhonePinNote.Visibility = phone?.Certificate is not null ? Visibility.Visible : Visibility.Collapsed;
        ReaderLabel.Text = onPhone ? Loc.Get("phone_source_phone") : Loc.Get("CardReader/Text");
        if (phone is not null) PhoneCard.Show(phone, _phonePreview is null ? services.Phone.Phones : [], State.IsBusy,
            _phonePreview is null ? "CardPhotoDetails" : null);
        else PhoneCard.Clear();

        var target = onPhone ? null : CardDetailsTarget.Current(services);
        CardDetailsButton.Visibility = target is null ? Visibility.Collapsed : Visibility.Visible;
        if (target is not null) CardDetailsLabel.Text = CardDetailsDialog.ActionLabel(services, target.Certificate.Sha1);
        CertificateSummary? certificate = phone is not null ? phone.Certificate : State.Certificate;
        CertificateProperties.Visibility = certificate is null ? Visibility.Collapsed : Visibility.Visible;
        HolderText.Text = certificate?.CommonName ?? "—";
        OrganizationLabel.Text = Loc.Get("cert_label_organization");
        OrganizationText.Text = certificate?.Organization ?? "";
        OrganizationText.Visibility = OrganizationLabel.Visibility = certificate?.Organization is null ? Visibility.Collapsed : Visibility.Visible;
        IssuerText.Text = certificate?.Issuer ?? "—";
        ValidityText.Text = certificate is null
            ? "—"
            : string.Create(CultureInfo.CurrentCulture,
                $"{certificate.NotBefore.ToLocalTime():dd MM yyyy} – {certificate.NotAfter.ToLocalTime():dd MM yyyy}");
        SerialText.Text = certificate?.SerialNumber ?? "—";
        Sha1Text.Text = certificate?.Sha1 ?? "—";
        ReaderText.Text = phone is not null ? (phone.Phone.Length > 0 ? phone.Phone : "—") : State.SelectedReader ?? "—";
        ForgetPinButton.IsEnabled = showEidActions && !services.IsDemo && certificate is not null && services.Pins.Contains(certificate.Sha1);
        ChangeSavedPinButton.Visibility = ForgetPinButton.IsEnabled || services.IsDemo && DemoMode.SavedPins ? Visibility.Visible : Visibility.Collapsed;
        ChangeSavedPinButton.IsEnabled = !services.IsOperationActive;
        _pinChangeTarget = CardPinChangeTarget.Capture(State.SelectedCard, UsePhone, services.IsDemo);
        ChangePinButton.Visibility = _pinChangeTarget is null ? Visibility.Collapsed : Visibility.Visible;
        NewPinPukButton.Visibility = ChangePinButton.Visibility;
        ChangePinButton.IsEnabled = !State.IsBusy && _pinChangeTarget is not null;
    }

    private void OnScrollKeyDown(object sender, KeyRoutedEventArgs e)
    {
        double? offset = e.Key switch
        {
            VirtualKey.End => CardScroll.ScrollableHeight,
            VirtualKey.Home => 0,
            VirtualKey.PageDown => Math.Min(CardScroll.ScrollableHeight, CardScroll.VerticalOffset + CardScroll.ViewportHeight * 0.85),
            VirtualKey.PageUp => Math.Max(0, CardScroll.VerticalOffset - CardScroll.ViewportHeight * 0.85),
            _ => null,
        };
        if (offset is null) return;
        CardScroll.ChangeView(null, offset.Value, null, disableAnimation: true);
        e.Handled = true;
    }

    private void OnRereadClick(object sender, RoutedEventArgs e) => App.Current.Services.RereadCards();

    private void OnChangePinClick(object sender, RoutedEventArgs e)
    {
        var services = App.Current.Services;
        if (!services.IsOperationActive && _pinChangeTarget is { } target && target.Matches(State.SelectedCard, UsePhone, services.IsDemo))
            ChangePinRequested?.Invoke(this, target);
    }

    private void OnChangeSavedPinClick(object sender, RoutedEventArgs e)
    {
        if (UsePhone || State.Certificate is not { IsUsbToken: false } certificate) return;
        TokenActionRequested?.Invoke(owner => SavedPinDialog.ChangeAsync(owner, certificate.Sha1, certificate.CommonName, certificate.IsRomanianCEI));
    }

    private void OnForgetClick(object sender, RoutedEventArgs e)
    {
        if (!SavedPinActions.ForgetSelected(App.Current.Services.Pins, State.Certificate?.Sha1, App.Current.Services.IsDemo)) return;
        ShowSelectedCard();
        Result.Severity = InfoBarSeverity.Success;
        Result.Message = Loc.Get("Card_PinForgotten");
        Result.IsOpen = true;
    }
}
