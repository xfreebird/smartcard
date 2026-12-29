using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Public certificate metadata and forgetting only. PIN values are never displayed or copied.</summary>
internal sealed class SavedPinsPage : StackPanel
{
    private readonly LegacyPinVault _vault;
    private readonly Action<string> _notify;
    private readonly Action<LegacyCardDetails>? _showCard;
    private readonly bool _tokensOnly;

    internal SavedPinsPage(LegacyPinVault vault, Action<string> notify, Action<LegacyCardDetails>? showCard = null,
        bool tokensOnly = false)
    {
        _vault = vault;
        _notify = notify;
        _showCard = showCard;
        _tokensOnly = tokensOnly;
        AutomationProperties.SetAutomationId(this, tokensOnly ? "SavedTokenPinsPanel" : "SavedPinsPage");
        Loaded += (_, _) => Refresh();
    }

    internal void Refresh()
    {
        Children.Clear();
        Children.Add(Ui.Text(_tokensOnly ? Get("Token_SavedPinsTitle") :
            T("PIN-uri salvate", "Saved PINs", "Сохранённые PIN-коды"), 18, bold: true));
        var guide = Ui.Text(T(
            "PIN-urile sunt criptate cu DPAPI pentru contul tău Windows și legate de certificatul complet și rolul PIN. Un senzor de amprentă înscris poate autoriza deblocarea. Fără el, alege explicit protecția doar prin contul Windows sau introdu PIN-ul manual. Confirmarea documentelor rămâne separată.",
            "DPAPI encrypts PINs for your Windows account, bound to the complete certificate and PIN role. An enrolled fingerprint can authorize unlocking. Without an enrolled sensor, choose account-only protection explicitly or enter the PIN manually. Document approval remains separate.",
            "DPAPI шифрует PIN-коды для вашей учётной записи Windows с привязкой к полному сертификату и роли PIN-кода. Зарегистрированный отпечаток может разрешить разблокировку. Без датчика явно выберите защиту только учётной записью Windows или введите PIN-код вручную. Подтверждение документов выполняется отдельно."), 13, Ui.Muted);
        guide.Margin = new Thickness(0, 12, 0, 12);
        Children.Add(guide);
        var entries = _vault.SavedPins().Where(entry => !_tokensOnly ||
            entry.Family is TokenFamily.EPass2003 or TokenFamily.IdPrime || entry.Account.StartsWith("token-v1:", StringComparison.Ordinal)).ToArray();
        if (entries.Length == 0)
        {
            Children.Add(Ui.Card(Ui.Text(_tokensOnly ? Get("Token_SavedPinsEmpty") : T("Niciun PIN salvat. Poți salva un PIN eligibil după confirmarea unei semnături.",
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
                    CardDetailsView.Display(entry.Certificate.IssuerName) + "\nSHA-256  " + entry.Sha256, 12, Ui.Muted));
            if (entry.Certificate != null)
                metadata.Children.Add(Ui.Text(Role(entry), 12, Ui.Muted));
            var actions = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
            if (entry.Certificate != null && _showCard != null)
            {
                var details = Ui.IconButton("info", Get("cert_label_certificate_details"), () => _showCard(entry.Certificate));
                details.Margin = new Thickness(0, 0, 8, 0);
                actions.Children.Add(details);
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

    private void Forget(LegacySavedPin entry)
    {
        var consequence = entry.UsesSignaturePin || entry.UsesMpassSacPin || entry.Family is TokenFamily.SafeNetJava or TokenFamily.CryptoMate64
            ? Get("card_remove_pin_question") : T("Ștergi PIN-ul salvat și autorizarea de 10 minute pentru acest certificat?",
            "Forget this certificate's saved PIN and ten-minute authorization?",
            "Удалить сохранённый PIN-код и разрешение на 10 минут для этого сертификата?");
        var question = (entry.Certificate == null ? Get("Token_SavedPin") : CardDetailsView.Display(entry.Certificate.Holder)) +
            "\n" + Role(entry) + (entry.Sha256.Length >= 16 ? "\nSHA-256  " + entry.Sha256.Substring(0, 16) : "") + "\n\n" + consequence;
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
