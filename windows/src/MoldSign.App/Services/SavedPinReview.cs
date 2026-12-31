using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using MoldSign.Core;
using MoldSign.Desktop;

namespace MoldSign.App.Services;

/// <summary>Document consent is separate from the subsequent protected credential release.</summary>
internal static class SavedPinReview
{
    internal static ContentDialog Create(FrameworkElement owner, ConsentRequest request)
    {
        var documents = new StackPanel { Spacing = 12 };
        void Line(string text, string id)
        {
            var line = new TextBlock { Text = text, TextWrapping = TextWrapping.Wrap };
            AutomationProperties.SetAutomationId(line, id);
            documents.Children.Add(line);
        }
        if (request.Requester != "Tu") Line(Loc.Format("Consent_Title", request.Requester), "TokenReviewOrigin");
        Line(request.Certificate.SigningLabel, "TokenReviewIdentity");
        if (TokenPinIdentity.FromCertificate(request.Certificate, request.UsesMpassSac) is { } identity)
        {
            Line($"{identity.Product} · {Loc.Get(identity.RoleKey)}", "TokenReviewRole");
            Line(Loc.Format("Token_SavedPinReference", CertificateFingerprint.Full(identity.CertificateSha256)), "TokenReviewCertificate");
        }
        Line(SignatureLabels.Human(request.Format), "TokenReviewFormat");
        foreach (var document in request.Documents) Line(document, "TokenReviewDocument");
        var dialog = new ContentDialog
        {
            XamlRoot = owner.XamlRoot, RequestedTheme = owner.ActualTheme, Title = Loc.Get("Action_Sign"),
            Content = new ScrollViewer { MaxHeight = 280, Content = documents,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled },
            PrimaryButtonText = Loc.Get("Action_Sign"), CloseButtonText = Loc.Get("Action_Cancel"),
            DefaultButton = ContentDialogButton.Close,
        };
        AutomationProperties.SetAutomationId(dialog, "SavedPinDocumentReview");
        return dialog;
    }
}
