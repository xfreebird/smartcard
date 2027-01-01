using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Services;
using MoldSign.Core;

namespace MoldSign.App.Views;

public sealed partial class BrowserPage
{
    private CancellationTokenSource? _hub;
    private string? _loadedHub;
    private WalletCard[] HubReaders => AppState.Current.WalletCards
        .Where(slot => slot.Problem == null && slot.Certificate?.IsRomanianCEI == true).ToArray();
    private MoldSign.Core.PhoneSigner.PhoneSignerComputerSession? HubPhone =>
        Services.Phone.LiveSession is { SupportsHub: true } session ? session : null;
    private bool HasHub => !Services.IsDemo && (HubReaders.Length > 0 || HubPhone != null);
    private void HubPhoneChanged()
    {
        DrawTiles();
        RefreshHub();
    }
    private void RefreshHub()
    {
        HubLogin.Visibility = _loadedHub != null && HasHub ? Visibility.Visible : Visibility.Collapsed;
        ShowService();
    }
    private void WalletForHub(object? sender, EventArgs args)
    {
        CancelHub();
        DrawTiles();
        RefreshHub();
    }

    private void CancelHub() => _hub?.Cancel();

    private async void OnHubLogin(object sender, RoutedEventArgs args)
    {
        if (_hub != null || !HasHub || Services.IsOperationActive || _loadedHub is not { } page ||
            _web?.CoreWebView2 is not { } tab || tab.Source != page) return;
        using var request = new CancellationTokenSource(TimeSpan.FromMinutes(5));
        _hub = request;
        bool Current() => !request.IsCancellationRequested && IsLoaded && _web?.CoreWebView2 == tab &&
                          tab.Source == page && _loadedHub == page;
        async Task<bool> Approve(ContentDialog dialog)
        {
            using var cancel = request.Token.Register(() => DispatcherQueue.TryEnqueue(() => dialog.Hide()));
            return Current() && await dialog.ShowAsync() == ContentDialogResult.Primary && Current();
        }
        HubLogin.IsEnabled = false;
        var pin = new PasswordBox { Header = T("hub_pin"), MaxLength = 12 };
        var identified = false;
        try
        {
            var readers = HubReaders;
            var phone = HubPhone;
            var options = readers.Select(r => r.Reader).ToList();
            if (phone != null) options.Add(T("phone_source_phone") + " · " + phone.PhoneName);
            var index = 0;
            if (options.Count > 1)
            {
                var choice = new ComboBox { ItemsSource = options, SelectedIndex = 0,
                    HorizontalAlignment = HorizontalAlignment.Stretch };
                var picker = Dialog("hub_cei_login");
                picker.Content = choice;
                picker.PrimaryButtonText = T("hub_identify");
                if (!await Approve(picker)) return;
                index = choice.SelectedIndex;
            }
            if (index == readers.Length && phone != null)
            {
                if (HubPhone != phone) return;
                identified = true;
                var destination = await phone.RequestHubLoginAsync(request.Token);
                if (Current() && phone == HubPhone) tab.Navigate(destination.AbsoluteUri);
                return;
            }
            if (index < 0 || index >= readers.Length) return;
            var reader = readers[index].Reader;
            var card = await Task.Run(() => Services.Signing.ReadHubIdentity(reader), request.Token);
            if (!Current()) return;
            identified = true;
            var consent = Dialog("hub_cei_login");
            var fields = new StackPanel { Spacing = 12 };
            foreach (var text in new[] { RomanianHub.Host, reader, card.CommonName })
                fields.Children.Add(new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap });
            fields.Children.Add(pin);
            fields.Children.Add(new TextBlock { Text = T("hub_pin_hint"), TextWrapping = TextWrapping.Wrap });
            consent.Content = fields;
            consent.PrimaryButtonText = T("hub_cei_login");
            consent.CloseButtonText = T("Action_Cancel");
            consent.IsPrimaryButtonEnabled = false;
            pin.PasswordChanged += (_, _) => consent.IsPrimaryButtonEnabled = RomanianHub.AcceptsPin(pin.Password);
            if (!await Approve(consent)) return;
            var value = pin.Password;
            pin.Password = "";
            var next = await Task.Run(() => Services.Signing.LoginToHub(reader, card, value, request.Token), request.Token);
            if (Current()) tab.Navigate(next.AbsoluteUri);
        }
        catch (Exception error)
        {
            if (Current()) ShowError(error switch
            {
                CardException { Kind: CardErrorKind.WrongPin, RemainingAttempts: { } left } =>
                    AppState.ErrorText(CardErrorKind.WrongPin) + " " + Loc.Format("Pin_Attempts", left),
                CardException { Kind: CardErrorKind.PinBlocked } => T("hub_pin_blocked"),
                _ => T(identified ? "hub_failed" : "hub_certificate_failed")
            });
        }
        finally
        {
            pin.Password = "";
            _hub = null;
            HubLogin.IsEnabled = true;
        }
    }
}
