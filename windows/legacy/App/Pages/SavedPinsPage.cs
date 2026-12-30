using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>ID cards, or on the USB tokens page every other saved PIN. Public certificate metadata only; PIN values are never displayed or copied.</summary>
internal sealed class SavedPinsPage : StackPanel
{
    private readonly LegacyPinVault _vault;
    private readonly Action<string> _notify;
    private readonly Action<LegacyCardDetails>? _showCard;
    private readonly bool _tokensOnly;
    private readonly Func<IReadOnlyList<LegacyCertificate>> _connected;
    private readonly Action<LegacyCertificate>? _changePin;
    private readonly Action<LegacySavedPin>? _changeSaved;

    internal SavedPinsPage(LegacyPinVault vault, Action<string> notify, Action<LegacyCardDetails>? showCard = null,
        bool tokensOnly = false, Func<IReadOnlyList<LegacyCertificate>>? connected = null, Action<LegacyCertificate>? changePin = null,
        Action<LegacySavedPin>? changeSaved = null)
    {
        _vault = vault;
        _notify = notify;
        _showCard = showCard;
        _tokensOnly = tokensOnly;
        _connected = connected ?? (() => []);
        _changePin = changePin;
        _changeSaved = changeSaved;
        AutomationProperties.SetAutomationId(this, tokensOnly ? "SavedTokenPinsPanel" : "SavedPinsPage");
        Loaded += (_, _) => Refresh();
    }

    internal void Refresh()
    {
        Children.Clear();
        Children.Add(Ui.Text(_tokensOnly ? Get("Token_SavedPinsTitle") :
            T("PIN-uri salvate", "Saved PINs", "Сохранённые PIN-коды"), 18, bold: true));
        if (_tokensOnly) { Tokens(); return; }
        var guide = Ui.Text(T(
            "PIN-urile sunt criptate cu DPAPI pentru contul tău Windows și legate de certificatul complet și rolul PIN. Un senzor de amprentă înscris poate autoriza deblocarea. Fără el, alege explicit protecția doar prin contul Windows sau introdu PIN-ul manual. Confirmarea documentelor rămâne separată.",
            "DPAPI encrypts PINs for your Windows account, bound to the complete certificate and PIN role. An enrolled fingerprint can authorize unlocking. Without an enrolled sensor, choose account-only protection explicitly or enter the PIN manually. Document approval remains separate.",
            "DPAPI шифрует PIN-коды для вашей учётной записи Windows с привязкой к полному сертификату и роли PIN-кода. Зарегистрированный отпечаток может разрешить разблокировку. Без датчика явно выберите защиту только учётной записью Windows или введите PIN-код вручную. Подтверждение документов выполняется отдельно."), 13, Ui.Muted);
        guide.Margin = new Thickness(0, 12, 0, 12);
        Children.Add(guide);
        var entries = _vault.SavedPins().Where(entry => !IsToken(entry)).ToArray();
        if (entries.Length == 0)
        {
            Children.Add(Ui.Card(Ui.Text(T("Niciun PIN salvat. Poți salva un PIN eligibil după confirmarea unei semnături.",
                "No saved PINs. You can save an eligible PIN after approving a signature.",
                "Нет сохранённых PIN-кодов. Подходящий PIN-код можно сохранить после подтверждения подписи."), 14, Ui.Muted)));
            return;
        }
        foreach (var entry in entries)
        {
            var name = entry.Certificate == null ? T("Înregistrare indisponibilă", "Unavailable record", "Недоступная запись")
                : CardDetailsView.Display(entry.Certificate.Holder);
            var metadata = Ui.Stack(Ui.Text(name, 15, bold: true),
                Ui.Text(entry.Certificate == null ? entry.Account :
                    CardDetailsView.Display(entry.Certificate.IssuerName), 12, Ui.Muted));
            if (entry.Certificate != null) metadata.Children.Add(Ui.Fingerprint(entry.Sha256, "SavedPinFingerprint"));
            if (entry.Certificate != null)
                metadata.Children.Add(Ui.Text(Role(entry), 12, Ui.Muted));
            var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            if (entry.Certificate != null && _showCard != null)
            {
                var details = Ui.IconButton("info", Get("cert_label_certificate_details"), () => _showCard(entry.Certificate));
                details.Margin = new Thickness(0, 0, 8, 0);
                actions.Children.Add(details);
            }
            if (entry.Certificate != null)
            {
                var change = Ui.Button(Get("Token_ActionChangeSavedPin"), () => _changeSaved?.Invoke(entry));
                change.IsEnabled = _changeSaved != null;
                change.ToolTip = Get("Token_ActionChangeSavedPinDetail");
                change.Margin = new Thickness(0, 0, 8, 0);
                AutomationProperties.SetAutomationId(change, "ChangeSavedPin");
                actions.Children.Add(change);
            }
            var forget = Ui.Button(T("Șterge PIN-ul", "Forget PIN", "Удалить PIN-код"), () => Forget(entry));
            AutomationProperties.SetAutomationId(forget, "ForgetSavedPin");
            AutomationProperties.SetAutomationId(metadata, "SavedPinCertificate");
            actions.Children.Add(forget);
            var card = Ui.Card(Ui.Stack(metadata, actions));
            card.Margin = new Thickness(0, 0, 0, 10);
            Children.Add(card);
        }
    }

    /// <summary>Every saved PIN is on exactly one of the two pages, so each can be deleted.</summary>
    internal static bool IsToken(LegacySavedPin entry) =>
        entry.Family != null || entry.Account.StartsWith("token-v1:", StringComparison.Ordinal);

    /// <summary>One row per token certificate: connected first, then the ones only known by their saved PIN.</summary>
    private void Tokens()
    {
        var live = _connected().Where(card => card.Family is TokenFamily.EPass2003 or TokenFamily.IdPrime).ToList();
        var saved = _vault.SavedPins().Where(IsToken).ToList();
        var rows = saved.Select(entry => (Entry: (LegacySavedPin?)entry, Card: (LegacyCertificate?)live.FirstOrDefault(card => LegacyPinVault.Account(card) == entry.Account))).ToList();
        rows.AddRange(live.Where(card => saved.All(entry => entry.Account != LegacyPinVault.Account(card)))
            .Select(card => (Entry: (LegacySavedPin?)null, Card: (LegacyCertificate?)card)));
        if (rows.Count == 0)
        {
            var empty = Ui.Card(Ui.Text(Get("Token_SavedPinsEmpty"), 14, Ui.Muted));
            empty.Margin = new Thickness(0, 12, 0, 0);
            Children.Add(empty);
            return;
        }
        foreach (var (entry, card) in rows.OrderByDescending(row => row.Card != null)) Children.Add(TokenRow(entry, card));
    }

    private Border TokenRow(LegacySavedPin? entry, LegacyCertificate? card)
    {
        var details = card?.Details ?? entry?.Certificate;
        var signature = card?.UsesSignaturePin ?? entry!.UsesSignaturePin ||
            entry?.Account.StartsWith("token-v1:idprime:signature:", StringComparison.Ordinal) == true;
        var provider = card == null && entry != null && (entry.UsesMpassSacPin || entry.Account.StartsWith("token-v1:sac-mpass:", StringComparison.Ordinal) ||
            entry.Account.StartsWith("token-v1:safenet-client:", StringComparison.Ordinal) || entry.Account.StartsWith("token-v1:cryptomate-client:", StringComparison.Ordinal));
        var family = card?.Family ?? entry?.Family ?? (entry!.Account.StartsWith("token-v1:epass2003:", StringComparison.Ordinal) ? TokenFamily.EPass2003
            : entry.Account.StartsWith("token-v1:cryptomate-client:", StringComparison.Ordinal) ? TokenFamily.CryptoMate64 : TokenFamily.IdPrime);
        var role = provider ? Role(entry!) : Get(signature ? "Token_SignaturePin" : "Token_UserPin");
        string[] lines = details == null ? [role] : [role, Get("Card_LabelValidUntil") + " " + details.NotAfter.ToString("dd MM yyyy", System.Globalization.CultureInfo.InvariantCulture)];
        var header = TokenHeader.Create(family, details?.SigningHolder ?? T("Înregistrare indisponibilă", "Unavailable record", "Недоступная запись"), lines);
        var metadata = new StackPanel { Children = { header } };
        AutomationProperties.SetAutomationId(metadata, entry == null ? "ConnectedToken" : "SavedPinCertificate");
        var state = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        if (card != null) state.Children.Add(Ui.Text(Get("Token_ConnectedLabel"), 12, Ui.Success, bold: true));
        state.Children.Add(Ui.Text(Get(entry == null ? "Token_PinNotSavedLabel" : "Token_PinSavedLabel"), 12, entry == null ? Ui.Muted : Ui.Brand, bold: true));
        foreach (TextBlock badge in state.Children) badge.TextAlignment = TextAlignment.Right;

        var summary = Ui.Row(metadata, state);
        summary.Margin = new Thickness(16, 14, 16, 14);
        // One group: which token, then its actions as full-width rows.
        var body = new StackPanel { Children = { summary } };
        void Add(string icon, string key, string detail, string id, bool enabled, Action click, bool destructive = false)
        {
            var action = Ui.ActionRow(icon, Get(key), detail, click, destructive);
            action.IsEnabled = enabled;
            AutomationProperties.SetAutomationId(action, id);
            body.Children.Add(Ui.Line());
            body.Children.Add(action);
        }
        if (!provider)
        {
            // A row that cannot be used says why in its second line.
            Add("key", "Token_ActionChangePin", Get(signature ? "Token_SignaturePinNoChange" : card == null ? "Token_ConnectToChange" : "Token_ActionChangePinDetail"),
                "SavedTokenPinChange", card != null && _changePin != null && LegacySigningService.CanManageTokenPin(card) &&
                    LegacySigningService.TokenPinCapability(card).IsAvailable, () => { if (card != null) _changePin?.Invoke(card); });
            if (entry?.Certificate != null) Add("edit", "Token_ActionChangeSavedPin", Get("Token_ActionChangeSavedPinDetail"),
                "ChangeSavedPin", _changeSaved != null, () => _changeSaved?.Invoke(entry));
        }
        if (entry != null) Add("delete", "Token_ActionDeletePin", Get("Token_SavedPin"), "ForgetSavedPin", true, () => Forget(entry), destructive: true);
        var technical = new StackPanel { Margin = new Thickness(46, 2, 16, 12) };
        technical.Children.Add(Ui.Fingerprint(card?.Sha256 ?? entry!.Sha256, "SavedTokenFingerprint"));
        if (details != null) technical.Children.Add(Ui.Text(CardDetailsView.Display(details.IssuerName), 12, Ui.Muted));
        if (entry != null) technical.Children.Add(Ui.Text("Windows DPAPI", 12, Ui.Muted));
        if (details != null && _showCard != null)
        {
            var open = Ui.Button(Get("cert_label_certificate_details"), () => _showCard(details));
            open.HorizontalAlignment = HorizontalAlignment.Left;
            open.Margin = new Thickness(0, 6, 0, 0);
            technical.Children.Add(open);
        }
        body.Children.Add(Ui.Line());
        technical.Visibility = Visibility.Collapsed;
        var more = Ui.ActionRow("info", Get("Token_MoreDetails"), "", () =>
            technical.Visibility = technical.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible);
        AutomationProperties.SetAutomationId(more, "SavedTokenPinDetails");
        body.Children.Add(more);
        body.Children.Add(technical);
        var row = Ui.Card(body);
        row.Padding = new Thickness(0);
        row.Margin = new Thickness(0, 12, 0, 0);
        return row;
    }

    private void Forget(LegacySavedPin entry)
    {
        var consequence = entry.UsesSignaturePin || entry.UsesMpassSacPin || entry.Family is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64
            ? Get("card_remove_pin_question") : T("Ștergi PIN-ul salvat și autorizarea de 10 minute pentru acest certificat?",
            "Forget this certificate's saved PIN and ten-minute authorization?",
            "Удалить сохранённый PIN-код и разрешение на 10 минут для этого сертификата?");
        var question = (entry.Certificate == null ? Get("Token_SavedPin") : CardDetailsView.Display(entry.Certificate.Holder)) +
            "\n" + Role(entry) + (entry.Sha256.Length > 0 ? "\n" + MoldSign.Desktop.CertificateFingerprint.Labelled(entry.Sha256) : "") + "\n\n" + consequence;
        if (MessageBox.Show(Window.GetWindow(this), question, "eSemnBun", MessageBoxButton.YesNo,
                MessageBoxImage.Question, MessageBoxResult.No) != MessageBoxResult.Yes) return;
        if (!_vault.Forget(entry.Account))
            _notify(T("PIN-ul nu a putut fi șters. Închide celelalte aplicații eSemnBun și încearcă manual din nou.",
                "The PIN could not be removed. Close other eSemnBun instances and try again manually.",
                "Не удалось удалить PIN-код. Закройте другие экземпляры eSemnBun и повторите вручную."));
        Refresh();
    }

    private static string Role(LegacySavedPin entry) => entry.Family switch
    {
        _ when entry.Account.StartsWith("token-v1:sac-mpass:", StringComparison.Ordinal) => Get("Token_MpassSacPinLabel"),
        _ when entry.Account.StartsWith("token-v1:safenet-client:", StringComparison.Ordinal) => "SafeNet eToken · " + Get("Token_ProviderPinRole"),
        _ when entry.Account.StartsWith("token-v1:cryptomate-client:", StringComparison.Ordinal) => "CryptoMate64 · " + Get("Token_ProviderPinRole"),
        _ when entry.Account.StartsWith("token-v1:epass2003:", StringComparison.Ordinal) => "ePass2003 · " + Get("Token_UserPin"),
        _ when entry.Account.StartsWith("token-v1:idprime:", StringComparison.Ordinal) => "SafeNet eToken · " +
            Get(entry.Account.StartsWith("token-v1:idprime:signature:", StringComparison.Ordinal) ? "Token_SignaturePin" : "Token_UserPin"),
        TokenFamily.IdPrime when entry.UsesMpassSacPin => Get("Token_MpassSacPinLabel"),
        TokenFamily.SafeNetJava => "SafeNet eToken · " + Get("Token_ProviderPinRole"),
        TokenFamily.CryptoMate64 => "CryptoMate64 · " + Get("Token_ProviderPinRole"),
        TokenFamily.EPass2003 => "ePass2003 · " + Get("Token_UserPin"),
        TokenFamily.IdPrime => "SafeNet eToken · " + Get(entry.UsesSignaturePin ? "Token_SignaturePin" : "Token_UserPin"),
        _ => T("Carte de identitate · PIN QSCD", "Identity card · QSCD PIN", "Удостоверение личности · PIN-код QSCD")
    };
}
