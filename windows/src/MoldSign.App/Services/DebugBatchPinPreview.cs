#if DEBUG
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using System.Text.Json;
using MoldSign.Core;
using Microsoft.UI.Xaml.Controls;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using Windows.Graphics;

namespace MoldSign.App.Services;

/// <summary>Standalone UI fixture: no app services, signing, reader, credential vault or biometric request.</summary>
internal static class DebugBatchPinPreview
{
    internal static async Task ShowAsync()
    {
        var appearance = Environment.GetEnvironmentVariable("MSIGN_DEMO_DARK") == "1" ? ElementTheme.Dark : ElementTheme.Light;
        WindowHelpers.PreviewTheme = appearance == ElementTheme.Dark ? "dark" : "light";
        var role = Environment.GetEnvironmentVariable("MSIGN_DEMO_PIN_ROLE");
        if (role == "review") { await ShowReviewAsync(); return; }
        if (role is "help-epass" or "help-signature" or "help-generic") { await ShowReviewAsync(role); return; }
        TokenFamily? family = role switch
        {
            "epass" => TokenFamily.EPass2003, "user" or "signature" or "mpass" => TokenFamily.IdPrime,
            "client" => TokenFamily.SafeNetJava, "cryptomate" => TokenFamily.CryptoMate64, _ => null,
        };
        string[] details = role is "signature" or "client" or "cryptomate" or "mpass" ? ["authentication.txt · XAdES-T"]
            : ["contract.pdf · PAdES-T", "cerere.pdf · PAdES-T", "anexa.txt · XAdES-BES"];
        var holder = Desktop.Identity.DemoIdentity.Certificate() with
        {
            CommonName = "POPESCU ION", IsEPass2003 = family == TokenFamily.EPass2003, IsIDPrime = family == TokenFamily.IdPrime,
            IsSafeNetClient = family == TokenFamily.SafeNetJava, IsCryptoMateClient = family == TokenFamily.CryptoMate64, UsesSignaturePin = role == "signature",
        };
        var site = Environment.GetEnvironmentVariable("MSIGN_DEMO_PIN_SITE");
        int? attempts = int.TryParse(Environment.GetEnvironmentVariable("MSIGN_DEMO_PIN_ATTEMPTS"), out var left) ? left : null;
        var window = new PinWindow(holder, string.IsNullOrEmpty(site) ? null : Loc.Format("Consent_Title", site), details,
            remember: false, attemptsLeft: attempts, appearance: appearance, tokenFamily: family, usesSignaturePin: role == "signature", usesMpassSac: role == "mpass");
        window.ClearPreviewPlaceholder();
        var readyPath = Environment.GetEnvironmentVariable("MSIGN_DEMO_READY_FILE");
        var frames = 0;
        EventHandler<object>? rendered = null;
        rendered = (_, _) =>
        {
            if (window.Content is not FrameworkElement { IsLoaded: true } root || !window.HasEmptyPin) return;
            window.ClearPreviewPlaceholder();
            root.UpdateLayout();
            if (++frames < 3) return;
            CompositionTarget.Rendering -= rendered;
            if (string.IsNullOrEmpty(readyPath)) return;
            File.WriteAllText(readyPath, JsonSerializer.Serialize(new
            {
                Page = "pin", ActualPage = nameof(PinWindow), Scenario = "batch-pin",
                ProcessId = Environment.ProcessId, Window = WindowHelpers.Handle(window).ToInt64(),
                BlankPin = true, CarouselsCentered = true,
            }));
        };
        CompositionTarget.Rendering += rendered;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        try
        {
            // Only the dialog is displayed; its result is deliberately discarded.
            await window.ShowAsync(timeout.Token);
        }
        catch (Exception error)
        {
            AppLog.Error(error);
        }
        finally
        {
            CompositionTarget.Rendering -= rendered;
            Application.Current.Exit();
        }
    }

    private static async Task ShowReviewAsync(string? helpRole = null)
    {
        using var key = RSA.Create(2048);
        var issuer = new CertificateRequest("CN=Fictional token holder", key, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        using var certificate = issuer.CreateSelfSigned(DateTimeOffset.UtcNow.AddDays(-1), DateTimeOffset.UtcNow.AddDays(1));
        var selected = CertificateSummary.FromDer(certificate.Export(X509ContentType.Cert)) with
        { IsEPass2003 = helpRole == "help-epass", IsIDPrime = helpRole != "help-epass", UsesSignaturePin = helpRole != "help-epass" };
        var root = new Grid { RequestedTheme = ElementTheme.Light };
        var window = new Window { Title = "eSemnBun · Fictional saved-token review", Content = root };
        window.AppWindow.Resize(new SizeInt32(1000, 900));
        window.AppWindow.Move(new PointInt32(80, 20));
        window.Activate();
        if (!root.IsLoaded)
        {
            var loaded = new TaskCompletionSource(TaskCreationOptions.RunContinuationsAsynchronously);
            root.Loaded += (_, _) => loaded.TrySetResult();
            await loaded.Task;
        }
        var dialog = helpRole is not null ? TokenPinHelpDialog.Create(root, helpRole == "help-generic" ? null : selected)! : SavedPinReview.Create(root, new ConsentRequest
        {
            Requester = "https://example.test", Certificate = selected, Documents = ["authentication.txt"], Format = "XAdES-T",
        });
        var readyPath = Environment.GetEnvironmentVariable("MSIGN_DEMO_READY_FILE");
        dialog.Opened += async (_, _) =>
        {
            await Task.Delay(250);
            if (string.IsNullOrEmpty(readyPath)) return;
            File.WriteAllText(readyPath, JsonSerializer.Serialize(new
            {
                Page = helpRole is null ? "token-review" : "token-help", ActualPage = helpRole is null ? nameof(SavedPinReview) : nameof(TokenPinHelpDialog), ProcessId = Environment.ProcessId,
                Window = WindowHelpers.Handle(window).ToInt64(), NoCredentialLookup = true,
            }));
        };
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        using var cancellation = timeout.Token.Register(() => window.DispatcherQueue.TryEnqueue(dialog.Hide));
        try { await dialog.ShowAsync(); }
        finally { window.Close(); Application.Current.Exit(); }
    }
}
#endif
