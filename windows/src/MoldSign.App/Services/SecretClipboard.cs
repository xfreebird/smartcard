using Windows.ApplicationModel.DataTransfer;

namespace MoldSign.App.Services;

/// <summary>Private text on the clipboard of this computer only: not in the clipboard history, not on other devices.</summary>
internal static class SecretClipboard
{
    private static string? s_expiring;

    internal static bool Copy(string text)
    {
        if (string.IsNullOrEmpty(text)) return false;
        var data = new DataPackage { RequestedOperation = DataPackageOperation.Copy };
        data.SetText(text);
        // False when another program holds the clipboard.
        try { return Clipboard.SetContentWithOptions(data, new ClipboardContentOptions { IsAllowedInHistory = false, IsRoamable = false }); }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or UnauthorizedAccessException) { return false; }
    }

    /// <summary>The same for a token shown once: taken back after a minute, unless something else was copied since.</summary>
    internal static bool CopyForAMinute(string text)
    {
        if (!Copy(text)) return false;
        s_expiring = text;
        _ = ExpireAsync(text);
        return true;
    }

    /// <summary>Called when the app ends: nothing of ours stays behind.</summary>
    internal static Task ExpireNowAsync() => s_expiring is { } text ? ClearAsync(text) : Task.CompletedTask;

    private static async Task ExpireAsync(string text)
    {
        await Task.Delay(TimeSpan.FromSeconds(60));
        await ClearAsync(text);
    }

    private static async Task ClearAsync(string text)
    {
        if (!ReferenceEquals(s_expiring, text)) return;
        try
        {
            var content = Clipboard.GetContent();
            if (content.Contains(StandardDataFormats.Text) && await content.GetTextAsync() == text) Clipboard.Clear();
            s_expiring = null;
        }
        catch (Exception error) when (error is System.Runtime.InteropServices.COMException or UnauthorizedAccessException) { }
    }
}
