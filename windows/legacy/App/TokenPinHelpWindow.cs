using System.Windows;
using System.Windows.Automation;
using System.Windows.Controls;
using System.Windows.Media;
using MoldSign.Core;
using static MoldSign.Legacy.TextCatalog;

namespace MoldSign.Legacy;

/// <summary>Read-only instructions; the only affirmative action opens existing saved-PIN management.</summary>
internal static class TokenPinHelpWindow
{
    internal static bool Supports(LegacyCertificate? certificate) =>
        certificate?.Family is TokenFamily.EPass2003 or TokenFamily.IdPrime;

    internal static bool Show(Window owner, LegacyCertificate? certificate = null)
    {
        if (certificate != null && !Supports(certificate)) return false;
        var work = SystemParameters.WorkArea;
        var window = new Window { Owner = owner, Title = Get("Token_PinChangeHelpTitle"), Width = Math.Min(620, work.Width),
            MaxHeight = work.Height, SizeToContent = SizeToContent.Height, WindowStartupLocation = WindowStartupLocation.CenterOwner,
            ShowInTaskbar = false, ResizeMode = ResizeMode.NoResize, Background = Ui.Canvas, Foreground = Ui.Ink,
            FontFamily = new FontFamily("Segoe UI"), FontSize = 14 };
        AutomationProperties.SetAutomationId(window, "TokenPinHelp");
        var body = new StackPanel();
        void Text(string text, string id)
        {
            var element = Ui.Text(text, 14);
            element.Margin = new Thickness(0, 0, 0, 12);
            AutomationProperties.SetAutomationId(element, id);
            body.Children.Add(element);
        }
        if (certificate != null)
        {
            Text(certificate.SigningHolder, "TokenPinHelpIdentity");
            Text((certificate.Family == TokenFamily.EPass2003 ? "ePass2003" : "SafeNet eToken") + " · " +
                Get(certificate.UsesSignaturePin ? "Token_SignaturePin" : "Token_UserPin"), "TokenPinHelpRole");
            var reference = Ui.Fingerprint(certificate.Sha256, "TokenPinHelpReference");
            reference.Margin = new Thickness(0, 0, 0, 12);
            body.Children.Add(reference);
        }
        Text(Get("Token_PinChangeHelpDetail"), "TokenPinHelpReadOnly");
        if (certificate?.Family == TokenFamily.EPass2003) Text(Get("Token_PinChangeHelpEpass"), "TokenPinHelpFamily");
        else if (certificate != null)
            Text(Get(certificate.UsesSignaturePin ? "Token_PinChangeHelpSafenetSignature" : "Token_PinChangeHelpSafenetUser"), "TokenPinHelpFamily");
        else
        {
            Text(Get("Token_PinChangeHelpEpass"), "TokenPinHelpEpass");
            Text(Get("Token_PinChangeHelpSafenet"), "TokenPinHelpSafenet");
        }
        if (certificate?.Family != TokenFamily.EPass2003) Text(Get("Token_PinChangeHelpLinked"), "TokenPinHelpLinked");
        Text(Get("Token_PinChangeHelpSaved"), "TokenPinHelpSaved");
        var close = Ui.Button(Get("saved_close"), () => window.DialogResult = false);
        close.IsCancel = true; close.IsDefault = true;
        AutomationProperties.SetAutomationId(close, "TokenPinHelpClose");
        var manage = Ui.Button(Get("Token_ManageSavedPins"), () => window.DialogResult = true);
        AutomationProperties.SetAutomationId(manage, "TokenPinHelpManage");
        var actions = Ui.Row(close, manage);
        actions.Margin = new Thickness(0, 16, 0, 0);
        var layout = new DockPanel { Margin = new Thickness(24, 18, 24, 20) };
        var title = Ui.Text(Get("Token_PinChangeHelpTitle"), 22, bold: true);
        title.Margin = new Thickness(0, 0, 0, 16);
        DockPanel.SetDock(title, Dock.Top); DockPanel.SetDock(actions, Dock.Bottom);
        layout.Children.Add(title); layout.Children.Add(actions);
        layout.Children.Add(new ScrollViewer { Content = body, MaxHeight = Math.Min(400, Math.Max(160, work.Height - 200)),
            HorizontalScrollBarVisibility = ScrollBarVisibility.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Auto });
        window.Content = layout;
        return window.ShowDialog() == true;
    }
}
