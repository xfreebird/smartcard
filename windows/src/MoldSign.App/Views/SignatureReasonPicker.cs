using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using MoldSign.App.Services;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Views;

/// <summary>
/// Standard, Approved, Endorsed, or the person's own words (at most 80 characters): the same two controls in the
/// stamp editor and in Settings (spec/pdf/visible-signature.md, "Reason, pages, picture").
/// </summary>
internal sealed class SignatureReasonPicker
{
    private PdfSignatureReason _last;

    public SignatureReasonPicker(PdfSignatureReason? reason, string header, string automationId)
    {
        Kind = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var key in (string[])["Reason_Standard", "Reason_Approved", "Reason_Endorsed", "Reason_Custom"]) Kind.Items.Add(Loc.Get(key));
        OwnWords = new TextBox { PlaceholderText = Loc.Get("Reason_CustomField"), HorizontalAlignment = HorizontalAlignment.Stretch };
        AutomationProperties.SetAutomationId(Kind, automationId);
        AutomationProperties.SetAutomationId(OwnWords, automationId + "Text");
        AutomationProperties.SetName(OwnWords, Loc.Get("Reason_CustomField"));
        Kind.SelectedIndex = SignatureReasonChoice.Index(reason);
        OwnWords.Text = reason?.CustomText ?? "";
        _last = Reason;
        Show();
        Kind.SelectionChanged += (_, _) => { Show(); Report(); };
        OwnWords.TextChanged += (_, _) =>
        {
            // Counted as a reader counts: a letter is never cut from its accent.
            var limited = SignatureReasonChoice.Limit(OwnWords.Text);
            if (limited != OwnWords.Text)
            {
                OwnWords.Text = limited;
                OwnWords.SelectionStart = limited.Length;
                return;
            }
            Report();
        };
    }

    public ComboBox Kind { get; }
    public TextBox OwnWords { get; }

    /// <summary>The reason as the two controls show it.</summary>
    public PdfSignatureReason Reason => SignatureReasonChoice.From(Kind.SelectedIndex, OwnWords.Text);

    /// <summary>The person chose another reason or changed their own words.</summary>
    public event Action<PdfSignatureReason>? Changed;

    public bool IsEnabled { set => Kind.IsEnabled = OwnWords.IsEnabled = value; }

    private void Show() =>
        OwnWords.Visibility = Kind.SelectedIndex == SignatureReasonChoice.Custom ? Visibility.Visible : Visibility.Collapsed;

    private void Report()
    {
        var reason = Reason;
        if (reason == _last) return;
        _last = reason;
        Changed?.Invoke(reason);
    }
}
